import Foundation
import MacsModel

/// One `fx-macroscope://open?path=…[&conversation=…]` handoff from the `macs` shim
/// (restructuring 9): a path to open, in its macrospace. An older shim's `shell=1` (plain
/// shells went in v1.105.0) is ignored: the path opens as without it.
struct OpenRequest: Equatable {
  /// The path, without its `:conversation` suffix, tilde expanded.
  let path: URL
  /// The conversation to start: the path's `:suffix`, else the URL's `conversation`.
  let conversation: String?

  /// Nil for anything that isn't an open handoff with a path.
  @MainActor init?(url: URL) {
    guard url.scheme == AppModel.openURLScheme, url.host == "open",
      let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
      let raw = items.first(where: { $0.name == "path" })?.value
    else { return nil }
    let value = { (name: String) in items.first(where: { $0.name == name })?.value }
    let (path, suffix) = Self.splitConversation(raw)
    self.path = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
    conversation = suffix ?? value("conversation")
  }

  /// Splits the CLI path's `:conversation` suffix — everything after the LAST colon
  /// (a conversation id contains none, but a path may: `/a/b:c:d` is path `/a/b:c`,
  /// conversation `d`). An empty suffix means no conversation, and a leading colon is
  /// part of the path. The shim applies the same rules.
  static func splitConversation(_ raw: String) -> (path: String, conversation: String?) {
    guard let colon = raw.lastIndex(of: ":") else { return (raw, nil) }
    let before = String(raw[..<colon])
    let after = String(raw[raw.index(after: colon)...])
    if after.isEmpty { return (before, nil) }
    if before.isEmpty { return (raw, nil) }
    return (before, after)
  }

  /// Several paths handed over at once (File › Open…'s selection, a Dock drop, a drop on
  /// the sidebar), each as the folder it means (a file means its folder, as one alone
  /// does), in their order, each folder once. A path that doesn't exist stays as it is,
  /// so it alerts as one alone would.
  static func folders(_ paths: [URL], fileManager: FileManager = .default) -> [URL] {
    var seen: Set<String> = []
    return paths.compactMap { path in
      var folder = path.standardizedFileURL.resolvingSymlinksInPath()
      var isDirectory: ObjCBool = true
      if fileManager.fileExists(atPath: folder.path, isDirectory: &isDirectory),
        !isDirectory.boolValue
      {
        folder = folder.deletingLastPathComponent()
      }
      return seen.insert(folder.path).inserted ? folder : nil
    }
  }

  /// Where it opens: the macrospace holding the path, the microspace holding it when
  /// no macrospace does, or else its folder as a plain one (both in the "(no
  /// macrospace)" window), or why it can't.
  enum Target: Equatable {
    case macrospace(root: URL)
    case loneMicroSpace(URL)
    case plainFolder(URL)
    case missing(URL)
    /// The home folder or one holding it: MICA won't open it anonymously.
    case holdsHome(URL)
  }

  func target(
    fileManager: FileManager = .default,
    macrospaceRoot: (URL) -> URL? = { MacroSpaceFolder.root(containing: $0) }
  ) -> Target {
    Self.place(of: path, fileManager: fileManager, macrospaceRoot: macrospaceRoot)
  }

  /// Where `path` opens, for a `macs` handoff and a folder from Finder or File › Open…
  /// alike: the nearest macrospace at or above it, else the nearest microspace at or
  /// above it (outside every macrospace), else the path's folder (a file's folder) as a
  /// plain folder (step 3: an anonymous microspace), unless that is the home folder or
  /// holds it.
  static func place(
    of path: URL, fileManager: FileManager = .default,
    macrospaceRoot: (URL) -> URL? = { MacroSpaceFolder.root(containing: $0) },
    home: URL = FileManager.default.homeDirectoryForCurrentUser
  ) -> Target {
    var isDirectory: ObjCBool = false
    guard fileManager.fileExists(atPath: path.path, isDirectory: &isDirectory) else {
      return .missing(path)
    }
    if let root = macrospaceRoot(path) { return .macrospace(root: root) }
    if let microspace = AnonymousMacroSpace.microspace(containing: path, fileManager: fileManager) {
      return .loneMicroSpace(microspace)
    }
    let folder = AnonymousMacroSpace.standard(
      isDirectory.boolValue ? path : path.deletingLastPathComponent())
    if AnonymousMacroSpace.holdsHome(folder, home: home) { return .holdsHome(folder) }
    return .plainFolder(folder)
  }
}
