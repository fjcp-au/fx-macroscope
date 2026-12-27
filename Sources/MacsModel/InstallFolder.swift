import Darwin
import Foundation

/// Where the suite's programs (`fx-microharness`, `fx-macromail`, `fx-macroharness`) are
/// found (175403, part of 164851).
///
/// - Production: unchanged; a bare name, found on the login shell's `PATH`.
/// - Last known good: when this app's bundle really sits in
///   `~/.local/share/fx-agents/last-known-good/Applications/`, the programs are the ones in
///   that folder's `bin/`, by absolute path.
/// - Found from the real path of the bundle, never from an environment variable (anything
///   that starts the app could set one): a development build, a candidate in scratch space
///   and a test home are not under that exact folder, so they behave as production does.
package enum InstallFolder {
  /// The last-known-good root under `home`.
  package static func lastKnownGoodRoot(home: URL) -> URL {
    home.appendingPathComponent(".local/share/fx-agents/last-known-good", isDirectory: true)
  }

  /// `<root>/bin` when `bundle` (resolved through links) is directly inside
  /// `<root>/Applications` of the last-known-good root under `home`; otherwise nil.
  package static func binDirectory(forBundle bundle: URL, home: URL) -> URL? {
    let root = lastKnownGoodRoot(home: home).resolvingSymlinksInPath().standardizedFileURL
    let real = bundle.resolvingSymlinksInPath().standardizedFileURL
    let apps = real.deletingLastPathComponent()
    guard apps.lastPathComponent == "Applications",
      apps.deletingLastPathComponent().path == root.path
    else { return nil }
    return root.appendingPathComponent("bin", isDirectory: true)
  }

  /// The user's real home folder, from the account database, not from `HOME`.
  package static var accountHome: URL {
    if let entry = getpwuid(getuid()), let dir = entry.pointee.pw_dir {
      return URL(fileURLWithPath: String(cString: dir), isDirectory: true)
    }
    return URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
  }

  /// What a test puts in force in place of the running app's own `bin`:
  /// `InstallFolder.$override.withValue(Override(bin: …)) { … }`.
  package struct Override: Sendable {
    package var bin: URL?
    package init(bin: URL?) { self.bin = bin }
  }

  @TaskLocal package static var override: Override?

  /// The running app's own `bin`, or nil in production.
  private static let appBin: URL? = binDirectory(
    forBundle: Bundle.main.bundleURL, home: accountHome)

  /// The `bin` in force: a test's override, else the running app's own; nil in production.
  package static var bin: URL? {
    if let override { return override.bin }
    return appBin
  }

  /// `name` as a word for a shell command line: the bare name in production, the quoted
  /// absolute path under `bin` in last known good.
  package static func shellWord(_ name: String, bin: URL?) -> String {
    guard let bin else { return name }
    return ShellQuote.quote(bin.appendingPathComponent(name).path)
  }

  /// `shellWord` for this app's own install.
  package static func shellWord(_ name: String) -> String { shellWord(name, bin: bin) }
}
