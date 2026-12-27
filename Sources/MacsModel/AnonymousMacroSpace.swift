import Foundation

/// The anonymous macrospace (fx-agents-arch's `open-without-macrospace` item, steps 2 and
/// 3): the one "(no macrospace)" window, which gathers every microspace and every plain
/// folder opened from outside every macrospace. It has no folder: its list of folders,
/// and its sidebar's state, are kept in MACS's own settings (`MacroSpaceSettings`), never
/// on disk in the folders. It has no mail mover, so its microspaces' mail isn't moved. A
/// plain folder (no `.microspace/`) runs as an anonymous microspace (`mica --anonymous`),
/// whose conversations MICA keeps in its state dir (`conversationsDirectory(of:)`).
package struct AnonymousMacroSpace: Equatable, Sendable {
  package init(folders: [URL] = []) {
    self.folders = folders
  }

  /// The window's name, as its root row and title show it.
  package static let name = "(no macrospace)"
  /// Its key among this Mac's settings (selection, window frame), beside the
  /// `local:<path>` keys of the folder macrospaces.
  package static let settingsKey = "anonymous"
  /// What stands for it in the list of open macrospaces: not a path, so no folder can
  /// clash with it.
  package static let openRootsEntry = "anonymous:"

  /// The folders in it, standardized and symlink-resolved, in the order they were added.
  package var folders: [URL] = []

  /// `url` added, at the end; already there, nothing changes.
  package func adding(_ url: URL) -> AnonymousMacroSpace {
    let folder = Self.standard(url)
    guard !folders.contains(folder) else { return self }
    return AnonymousMacroSpace(folders: folders + [folder])
  }

  /// `url` taken out (Remove from Window).
  package func removing(_ url: URL) -> AnonymousMacroSpace {
    let folder = Self.standard(url)
    return AnonymousMacroSpace(folders: folders.filter { $0 != folder })
  }

  /// The folders still worth showing: those `isFolder` still takes (a folder that
  /// exists and doesn't hold the home folder).
  package func kept(isFolder: (URL) -> Bool) -> AnonymousMacroSpace {
    AnonymousMacroSpace(folders: folders.filter(isFolder))
  }

  /// Whether `url` may be in the window: an existing folder that isn't the home folder
  /// nor one holding it (MICA refuses to open those anonymously).
  package static func canHold(_ url: URL, fileManager: FileManager = .default) -> Bool {
    var isDirectory: ObjCBool = false
    return fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory)
      && isDirectory.boolValue && !holdsHome(url)
  }

  /// Whether `url` is the home folder or holds it (`/` included).
  package static func holdsHome(
    _ url: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser
  ) -> Bool {
    let folder = standard(url).pathComponents
    let home = standard(home).pathComponents
    return folder.count <= home.count && Array(home.prefix(folder.count)) == folder
  }

  /// The alert's words for a folder `holdsHome` refuses, as MICA words it.
  package static func holdsHomeMessage(_ url: URL) -> String {
    "Refusing to open \(standard(url).path) anonymously: it holds the home folder. Open a "
      + "folder inside it instead."
  }

  // MARK: A plain folder's conversations

  /// Where a folder's conversations are: its `.microspace/agents/` (else `convos/`), or,
  /// for a plain folder, MICA's anonymous state dir's `agents/` (else `convos/`)
  /// (`$(user-state)/anonymous/<slug>/…`), as fx-macroharness reads them.
  package static func conversationsDirectory(
    of folder: URL, fileManager: FileManager = .default,
    environment: [String: String] = ProcessInfo.processInfo.environment
  ) -> URL {
    if MacroSpaceFolder.isMicroSpace(folder, fileManager: fileManager) {
      return ConversationIndex.directory(of: folder, fileManager: fileManager)
    }
    return ConversationIndex.storeDirectory(
      in: stateDirectory(environment: environment)
        .appending(path: "anonymous", directoryHint: .isDirectory)
        .appending(path: slug(standard(folder).path), directoryHint: .isDirectory),
      fileManager: fileManager)
  }

  /// `$(user-state)`, the suite's state dir (config v2): `$XDG_STATE_HOME/fx-agents`, else
  /// `~/.local/state/fx-agents`.
  package static func stateDirectory(
    environment: [String: String] = ProcessInfo.processInfo.environment
  ) -> URL {
    let nonEmpty = { (name: String) in environment[name].flatMap { $0.isEmpty ? nil : $0 } }
    let base =
      nonEmpty("XDG_STATE_HOME").map { URL(fileURLWithPath: $0) }
      ?? URL(fileURLWithPath: nonEmpty("HOME") ?? NSHomeDirectory())
      .appending(path: ".local/state", directoryHint: .isDirectory)
    return base.appending(path: "fx-agents", directoryHint: .isDirectory)
  }

  /// The longest the readable part of a slug gets (its tail is kept).
  package static let slugTail = 200

  /// A folder's slug, ported from fx-microprotocol's `anonymous_slug` (the one rule MICA
  /// and fx-macroharness use): the absolute path without its leading `/`, each `/` turned
  /// to `-` and every other character outside `[A-Za-z0-9._-]` to `_`, cut to its last
  /// `slugTail` characters ("root" when nothing is left); then `-` and the path's FNV-1a
  /// 64-bit hash (of its UTF-8 bytes, without a trailing `/`) as 16 lower-case hex digits.
  package static func slug(_ path: String) -> String {
    var trimmed = Substring(path)
    while trimmed.hasSuffix("/") { trimmed = trimmed.dropLast() }
    let path = trimmed.isEmpty ? "/" : String(trimmed)
    let readable = String(
      path.drop { $0 == "/" }.unicodeScalars.map { scalar -> Character in
        if scalar == "/" { return "-" }
        if scalar.isASCII,
          CharacterSet.alphanumerics.contains(scalar) || "._-".unicodeScalars.contains(scalar)
        {
          return Character(scalar)
        }
        return "_"
      })
    let tail = String(readable.suffix(slugTail))
    let hash = String(fnv1a64(Array(path.utf8)), radix: 16)
    let padded = String(repeating: "0", count: 16 - hash.count) + hash
    return "\(tail.isEmpty ? "root" : tail)-\(padded)"
  }

  /// FNV-1a, 64-bit.
  package static func fnv1a64(_ bytes: [UInt8]) -> UInt64 {
    bytes.reduce(0xcbf2_9ce4_8422_2325) { ($0 ^ UInt64($1)) &* 0x0100_0000_01b3 }
  }

  package static func standard(_ url: URL) -> URL {
    url.standardizedFileURL.resolvingSymlinksInPath()
  }

  /// The nearest folder at or above `path` that is a microspace (holds a `.microspace/`
  /// folder): what a path outside every macrospace opens.
  package static func microspace(containing path: URL, fileManager: FileManager = .default) -> URL? {
    var components = standard(path).pathComponents
    while !components.isEmpty {
      let dir = URL(fileURLWithPath: NSString.path(withComponents: components), isDirectory: true)
      if MacroSpaceFolder.isMicroSpace(dir, fileManager: fileManager) {
        return dir.standardizedFileURL
      }
      components.removeLast()
    }
    return nil
  }
}
