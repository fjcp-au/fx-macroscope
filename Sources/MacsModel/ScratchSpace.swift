import Foundation

/// The scratch macrospace (fx-microprotocol `docs/scratch.md`, mitp 1.95.0; served by
/// fx-macroharness 1.92.0): `$(user-state)/scratch/`, for ad hoc conversations that belong
/// to no project. It is a macrospace like any other, one per machine, with a window of its
/// own that no other macrospace shares; its harness starts sessions there by their absolute
/// paths. Since fx-macroharness 1.125.0 every new scratch agent goes into the one shared
/// microspace `scratch/scratch` (`sharedName`); since fx-macroharness 1.175.0 the older
/// dated microspaces are merged into it, and one it skipped shows by its folder name.
package enum ScratchSpace {

  /// The shared scratch microspace's folder name: every new scratch agent's home.
  package static let sharedName = "scratch"

  /// `$(user-state)/scratch/`: `$XDG_STATE_HOME/fx-agents/scratch`, else
  /// `~/.local/state/fx-agents/scratch`.
  package static func folder(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
    AnonymousMacroSpace.stateDirectory(environment: environment)
      .appending(path: "scratch", directoryHint: .isDirectory)
  }

  /// Makes sure the scratch macrospace `folder` exists and is a macrospace: the folder, and
  /// its `.macrospace/config.toml` (the default one) unless it has a `.macrospace` already,
  /// which is left alone, as the harness leaves it. The second place MACS writes a config.
  package static func ensureMacrospace(at folder: URL, fileManager: FileManager = .default) throws {
    try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
    guard !MacroSpaceFolder.hasMarker(folder, fileManager: fileManager) else { return }
    try MacroSpaceFolder.create(at: folder, fileManager: fileManager)
  }

  /// `url` standardised, links resolved, as paths are compared here.
  package static func standard(_ url: URL) -> String {
    url.standardizedFileURL.resolvingSymlinksInPath().path
  }

  /// The scratch microspace at or above `url` in the scratch macrospace `scratch`: the
  /// folder directly in it (`scratch::is_scratch`); nil outside it, and for the
  /// macrospace's own folder.
  package static func microspace(containing url: URL, in scratch: URL) -> URL? {
    let base = standard(scratch)
    let path = standard(url)
    guard path.hasPrefix(base + "/") else { return nil }
    guard let first = path.dropFirst(base.count + 1).split(separator: "/").first else {
      return nil
    }
    return URL(fileURLWithPath: base + "/" + first, isDirectory: true)
  }

  /// Whether `url` is a scratch microspace of `scratch` itself (not a folder inside one).
  package static func isScratch(_ url: URL, in scratch: URL) -> Bool {
    microspace(containing: url, in: scratch).map(standard) == standard(url)
  }

  /// Whether `url` is the shared scratch microspace of `scratch` (`scratch/scratch`).
  package static func isShared(_ url: URL, in scratch: URL) -> Bool {
    isScratch(url, in: scratch) && url.lastPathComponent == sharedName
  }

  /// The scratch microspaces: each folder directly in `scratch` holding `.microspace/`,
  /// in Finder's order of their names (date first, so the oldest first). None when the
  /// macrospace isn't made yet.
  package static func microspaces(in scratch: URL, fileManager: FileManager = .default) -> [URL] {
    let base = URL(fileURLWithPath: standard(scratch), isDirectory: true)
    let names = (try? fileManager.contentsOfDirectory(atPath: base.path)) ?? []
    return names.filter { !$0.hasPrefix(".") }
      .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
      .map { base.appending(path: $0, directoryHint: .isDirectory) }
      .filter { folder in
        var isDirectory: ObjCBool = false
        return fileManager.fileExists(
          atPath: folder.appending(path: ".microspace").path, isDirectory: &isDirectory)
          && isDirectory.boolValue
      }
  }

  /// The time a stamp says (`2026-11-14-101500+1100`, exactly); nil for anything else.
  package static func date(ofStamp stamp: some StringProtocol) -> Date? {
    guard stamp.count == 22 else { return nil }
    return stampFormatter.date(from: String(stamp))
  }

  private static let stampFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd-HHmmssZ"
    return formatter
  }()
}
