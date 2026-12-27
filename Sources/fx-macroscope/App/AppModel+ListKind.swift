import Foundation
import MacsModel

/// What the list's Kind column says for each row (the navigation columns design, step 1),
/// as Finder's Kind column does.
///
/// - **The macrospace:** "Macrospace"; a window with no macrospace, "Folder".
/// - **A microspace:** "Microspace"; a plain folder, "Folder".
/// - **A folder, directory or favourite, or Notes:** "Folder".
/// - **An agent:** "Agent"; a shell session, "Shell". One of an agent's shells: "Shell".
/// - **A file, or an open viewer or editor:** the file's kind as Finder names it ("Markdown
///   document"), read once per path (`FileKinds`). A file's agent, its own row under the
///   file (084222): "Agent".
/// - **A service** (the Pacer, the Audit trail, Providers, MCP Servers, Location, Macromail or the note
///   that mail isn't moved, Resuming): "Service"; a Services group, "Group" (the services
///   groups design).
/// - **The Favourites heading:** blank.
extension AppModel {
  /// The row's Kind, or nil for a blank cell.
  func listKind(of kind: SidebarItem.Kind, fileKinds: FileKinds) -> String? {
    switch kind {
    case .root:
      return macrospace == nil ? "Folder" : "Macrospace"
    case .microspace(let id, _):
      return isPlainFolder(id) ? "Folder" : "Microspace"
    case .folder, .directory, .favourite, .notes:
      return "Folder"
    case .session, .orphan, .fileAgent:
      return "Agent"
    case .shell:
      return "Shell"
    case .reminder:
      return "Reminder"
    case .file(let file):
      return fileKinds.kind(of: file.url)
    case .viewer(let id):
      return viewer(id)?.fileURL.flatMap(fileKinds.kind)
    case .pacer, .providers, .mcpServers, .location, .defaultProvider, .audit, .macromail, .mailNotMoved, .resuming,
      .process:
      return "Service"
    case .services:
      return "Group"
    case .favourites, .more:
      return nil
    }
  }
}

/// The kinds of the files a list has shown, by path: each is read once, for the list's
/// life. A rename gives a new path, so it is read again.
@MainActor
final class FileKinds {
  private var kinds: [String: String?] = [:]
  private let read: (URL) -> String?

  /// `read` names a file's kind; Finder's by default.
  init(read: @escaping (URL) -> String? = FileKinds.finderKind) {
    self.read = read
  }

  /// The kind of the file at `url`; nil once it has gone, or when macOS can't name it.
  func kind(of url: URL) -> String? {
    guard FileManager.default.fileExists(atPath: url.path) else { return nil }
    if let known = kinds[url.path] { return known }
    let kind = read(url)
    kinds[url.path] = kind
    return kind
  }

  /// Finder's Kind for the file at `url` (its `localizedTypeDescription`). Inside the
  /// sandbox Launch Services can't be reached, so this is nil there.
  nonisolated static func finderKind(of url: URL) -> String? {
    (try? url.resourceValues(forKeys: [.localizedTypeDescriptionKey]))?.localizedTypeDescription
  }
}
