import AppKit

/// The Help menu's items (the tour's finding 48), after macOS's own menu search: the app's
/// help, which is its functional design on GitHub, and the running version's release notes.
/// Each item has an explicit target, this object; no key equivalents, so ⌘? stays with the
/// search. URLs open through `open`, which tests replace, so no test opens a browser.
@MainActor
final class HelpMenuOwner: NSObject {
  static let shared = HelpMenuOwner()

  static let helpURL = URL(
    string: "https://github.com/fjcp-au/fx-macroscope/blob/main/docs/functional-design.md")!
  static let releasesURL = URL(string: "https://github.com/fjcp-au/fx-macroscope/releases")!
  static let releaseNotesTitle = "Release Notes"
  static var helpTitle: String { "\(MainMenu.appName) Help" }

  /// Opens a URL in the browser.
  var open: (URL) -> Void
  /// The running version (the bundle's `CFBundleShortVersionString`); nil opens the
  /// releases page instead of one release's.
  let version: String?

  init(
    open: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) },
    version: String? = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString")
      as? String
  ) {
    self.open = open
    self.version = version
    super.init()
  }

  /// The GitHub release of the running version, or the releases page with no version.
  /// A local build keeps `Support/Info.plist`'s placeholder, so its link may find no
  /// release (`scripts/stamp-version` sets the real one at release).
  var releaseNotesURL: URL {
    guard let version, !version.isEmpty else { return Self.releasesURL }
    return Self.releasesURL.appending(path: "tag/v\(version)")
  }

  /// The menu's items, new each call (an item can be in one menu only).
  func items() -> [NSMenuItem] {
    [
      item(Self.helpTitle, #selector(showHelp(_:))),
      item(Self.releaseNotesTitle, #selector(showReleaseNotes(_:))),
    ]
  }

  @objc func showHelp(_ sender: Any?) { open(Self.helpURL) }

  @objc func showReleaseNotes(_ sender: Any?) { open(releaseNotesURL) }

  private func item(_ title: String, _ action: Selector) -> NSMenuItem {
    let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
    item.target = self
    return item
  }
}
