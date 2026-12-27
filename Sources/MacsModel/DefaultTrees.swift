import Foundation

/// The default content tree of each kind of item (050702, "Defaults are data"), read from a
/// file beside the layouts. An item with no tree of its own of its kind takes the one here;
/// a kind with none keeps today's look, drawn from the item's row.
package struct DefaultTrees: Codable, Equatable, Sendable {
  package enum Kind: String, Codable, CaseIterable, Sendable {
    case folderAgent, fileAgent, macromail, audit, other
  }

  /// What reading the file found.
  package enum Loaded: Equatable, Sendable {
    /// No file: the built-in defaults, which are today's look.
    case missing
    case file(DefaultTrees)
    /// Unreadable or of a newer format: moved aside to `….bad`; the built-in defaults. The
    /// reason is for the log.
    case setAside(reason: String)
  }

  /// `~/.config/fx-macroscope/`, where the file lives: the human writes it by hand, so it is
  /// config, beside `hosts.toml`.
  package static func defaultDirectory() -> URL {
    URL.homeDirectory.appendingPathComponent(".config/fx-macroscope", isDirectory: true)
  }

  package static let currentVersion = 1
  package static let fileName = "default-layouts.json"

  package var version: Int
  /// One tree per kind, by `Kind.rawValue`; a kind that is missing, or whose key this build
  /// doesn't know, has none.
  package var trees: [String: ContentTree]

  package init(trees: [Kind: ContentTree] = [:]) {
    version = Self.currentVersion
    self.trees = Dictionary(uniqueKeysWithValues: trees.map { ($0.key.rawValue, $0.value) })
  }

  package func tree(for kind: Kind) -> ContentTree? { trees[kind.rawValue] }

  /// Whether the item has an agent whose Tool Calls it can show: a folder agent.
  package static func hasAgent(_ item: ItemKey) -> Bool { kind(of: item) == .folderAgent }

  /// The kind an item has. A folder agent has no file; a viewer is a file's own item.
  package static func kind(of item: ItemKey) -> Kind {
    switch item {
    case .agent, .newAgent, .freshAgent: Kind.folderAgent
    case .viewer: Kind.fileAgent
    case .macromail: Kind.macromail
    case .audit: Kind.audit
    default: Kind.other
    }
  }

  package func tree(for item: ItemKey) -> ContentTree? { tree(for: Self.kind(of: item)) }

  /// Reads `name` in `directory` without following a link. A file that can't be read, or is
  /// newer than this build, is set aside as `….bad` and never overwritten unread.
  package static func load(directory: URL, root: URL? = nil) -> Loaded {
    let root = root ?? directory.deletingLastPathComponent()
    guard let folder = try? NoFollow.openDirectory(directory, root: root) else { return .missing }
    var reason = ""
    do {
      guard let data = try NoFollow.readFile(named: fileName, in: folder) else { return .missing }
      do {
        let read = try decode(data)
        if read.version <= currentVersion { return .file(read) }
        reason = "version \(read.version) is newer than this build's \(currentVersion)"
      } catch {
        reason = "not readable as default layouts: \(error)"
      }
    } catch {
      // A link, a folder or a pipe at the name: set aside below, like a bad file.
      reason = "not a plain file: \(error)"
    }
    let aside = fileName + ".bad"
    try? NoFollow.removeFile(named: aside, in: folder)
    try? NoFollow.rename(fileName, to: aside, in: folder)
    return .setAside(reason: reason)
  }
}
