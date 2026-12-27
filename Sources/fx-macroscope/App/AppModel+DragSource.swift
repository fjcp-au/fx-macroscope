import AppKit
import Foundation
import MacsModel
import MacsSharedCore

/// Column 1 as a drag source (macs-10, item 084226; fx-agents-arch's panel drag and filter
/// design, "The drag source"): what a dragged row carries, which agents it carries that may
/// not move now, and the operations offered inside and outside the app. A window's strip
/// and side panel take the drops (macs-27, `AppModel+ColumnDrops.swift`).
///
/// - **Every row** writes the private type, `ListDragItem`: its item and the macrospace, so
///   any row can go to a column.
/// - **A file or folder row** adds its file URL; **a folder agent's row** its package's.
/// - **Outside the app:** copy, move and generic, and delete (the Dock's Bin) when every row
///   can go to the Bin; nothing while an agent carried is working or waiting on you; copy
///   alone for a microspace, the macrospace, or a folder holding a microspace, which never
///   moves out of the macrospace.
/// - **Inside the app:** copy and move; a drop target refuses a working agent's move itself.
extension AppModel {
  /// What `item`'s row writes to a drag's pasteboard; nil for a row with nothing to carry
  /// (a heading, a Services group).
  func dragPasteboardItem(of item: SidebarItem) -> NSPasteboardItem? {
    let key = dragKey(of: item)
    let url = dragURL(of: item)
    guard key != nil || url != nil else { return nil }
    let written = NSPasteboardItem()
    if let macrospace = dragMacrospace,
      let data = try? JSONEncoder().encode(ListDragItem(macrospace: macrospace, item: key))
    {
      written.setData(data, forType: ListDragItem.type)
    }
    if let url {
      written.setString(url.absoluteString, forType: .fileURL)
    }
    return written
  }

  /// What a drag from this window names its macrospace by (`ListDragItem.macrospace`):
  /// the root folder's path, or the anonymous macrospace's key, which is not a path; nil
  /// for the empty window. A drop compares it with its own window's.
  var dragMacrospace: String? {
    macrospace?.root.standardizedFileURL.path
      ?? (anonymous != nil ? AnonymousMacroSpace.settingsKey : nil)
  }

  /// The item a row stands for, as a column takes it; nil for a folder or a heading.
  func dragKey(of item: SidebarItem) -> ItemKey? {
    switch item.kind {
    case .root: .macrospace
    case .macromail: .macromail
    case .audit: .audit
    case .pacer: .pacer
    case .providers: .providers
    case .microspace(let id, _): .microspace(id: id)
    case .session(let id), .viewer(let id): itemKey(of: .agent(id))
    case .file(let file): place(of: file.url).map { .viewer(microspace: $0.0.id, path: $0.1) }
    case .fileAgent(let place): .viewer(microspace: place.microspaceID, path: place.path)
    case .shell(let place):
      agentKey(of: place.owner).map { .shell(microspace: $0.microspace, stamp: $0.stamp, name: place.name) }
    default: nil
    }
  }

  /// The file URL a row carries out of the app: a file's or a folder's (`listFileURL`), a
  /// folder agent's package; nil for the rest.
  func dragURL(of item: SidebarItem) -> URL? {
    if case .session(let id) = item.kind {
      return store.session(id).flatMap(packageURL(of:))
    }
    return listFileURL(of: item)
  }

  /// A folder agent's package folder, `<slug>.agent`; an absolute package path is taken as
  /// it is. Nil for a shell, an old-store agent, or a remote microspace.
  func packageURL(of session: Session) -> URL? {
    guard session.kind == .microAgent, let package = session.package, !package.isEmpty,
      let root = store.microspace(session.microspaceID)?.url, root.isFileURL
    else { return nil }
    return package.hasPrefix("/")
      ? URL(fileURLWithPath: package, isDirectory: true).standardizedFileURL
      : root.appendingPathComponent(package, isDirectory: true).standardizedFileURL
  }

  // MARK: Agents that may not move

  /// The agents a row carries that may not move now: the row's own agent, a file's agent,
  /// or every agent whose package is in a folder.
  func dragBlockers(of item: SidebarItem) -> [DragBlocker] {
    switch item.kind {
    case .session(let id):
      guard let session = store.session(id), session.kind == .microAgent else { return [] }
      return DragBlocker(session).map { [$0] } ?? []
    case .file, .viewer, .folder, .directory, .microspace:
      guard let url = listFileURL(of: item) else { return [] }
      return dragBlockers(at: url)
    default:
      return []
    }
  }

  /// The agents at `url` or inside it that may not move now: the live agents attached to
  /// its open files, then folder agents, by their packages; each once.
  func dragBlockers(at url: URL) -> [DragBlocker] {
    let attached = fileSessions(at: url).filter { primaryViewer(of: $0) === $0 }
      .flatMap { attachedAgents(ofFile: $0.path, in: $0.microspaceID) }
    var seen = Set<Session.ID>()
    return (attached + packagedAgents(under: url)).filter { seen.insert($0.id).inserted }
      .compactMap { DragBlocker($0) }
  }

  /// The folder agents whose package (an old-store agent's home) is at `url` or inside it;
  /// every one of a microspace for its root.
  func packagedAgents(under url: URL) -> [Session] {
    guard let (microspace, relative) = place(of: url) else {
      // A folder above the microspaces: every agent of each microspace inside it.
      let base = url.standardizedFileURL.path
      return store.microspaces.filter { space in
        guard let path = space.url?.standardizedFileURL.path else { return false }
        return path.hasPrefix(base + "/")
      }.flatMap { store.sessions(in: $0.id) }.filter { $0.kind == .microAgent }
    }
    let agents = store.sessions(in: microspace.id).filter { $0.kind == .microAgent }
    guard relative != MacroSpaceTree.rootKey else { return agents }
    let base = url.standardizedFileURL.path
    return agents.filter { session in
      guard let place = session.package ?? session.home, !place.isEmpty else { return false }
      // An absolute package path is taken as it is.
      return place.hasPrefix("/")
        ? place == base || place.hasPrefix(base + "/")
        : Self.isKey(place, atOrUnder: relative)
    }
  }

  // MARK: Operations

  /// What a drag of `items` offers: inside the app copy and move (the targets refuse what
  /// may not move); outside it, nothing while an agent carried is working or waiting on
  /// you, copy alone when a row is or holds a microspace, else what the Finder offers its
  /// own drags, with delete (the Dock's Bin) only when every row can go to the Bin.
  func dragOperations(of items: [SidebarItem], outside: Bool) -> NSDragOperation {
    guard outside else { return [.copy, .move] }
    guard !items.isEmpty, items.allSatisfy({ dragBlockers(of: $0).isEmpty }) else { return [] }
    if items.contains(where: { item in dragURL(of: item).map(isSpaceRoot) ?? false }) {
      return .copy
    }
    var operations: NSDragOperation = [.copy, .move, .generic]
    // An agent's Bin asks first, so a drag to the Dock's Bin never offers it.
    let targets = items.map { target(of: $0) }
    let hasAgent = targets.contains { if case .session = $0 { true } else if case .dormant = $0 { true } else { false } }
    if !hasAgent, targets.allSatisfy({ canPerform(.moveToBin, on: $0) }) {
      operations.insert(.delete)
    }
    return operations
  }
}

/// The private pasteboard type every row of column 1 writes (macs-10): the row's item and
/// the macrospace it is in, so a drop in another macrospace's window can refuse it. A
/// column's header writes it too (macs-27), with its view's id (`showing`), and nothing else.
struct ListDragItem: Codable, Equatable {
  static let type = NSPasteboard.PasteboardType("au.fjcp.fx-macroscope.item")

  /// The macrospace's root folder, or the anonymous one's key (`AppModel.dragMacrospace`).
  var macrospace: String
  /// The row's item; nil for a folder, which carries its file URL alone.
  var item: ItemKey?
  /// A column header's view (macs-27); nil for a row.
  var showing: UUID?

  /// The item on `pasteboardItem`, if it carries one.
  init?(_ pasteboardItem: NSPasteboardItem) {
    guard let data = pasteboardItem.data(forType: Self.type),
      let read = try? JSONDecoder().decode(Self.self, from: data)
    else { return nil }
    self = read
  }

  init(macrospace: String, item: ItemKey?, showing: UUID? = nil) {
    self.macrospace = macrospace
    self.item = item
    self.showing = showing
  }
}

/// An agent a drag carries that may not move now, and the popover's words for it.
struct DragBlocker: Equatable {
  enum Reason: Equatable {
    /// Working, starting, or winding down.
    case working
    case approval
    case question
    /// Held by another session, which may be mid-turn.
    case elsewhere
    /// A state a newer harness sent that this version doesn't know.
    case unknown
  }

  let name: String
  let reason: Reason

  /// The popover's text, as the design gives it.
  var text: String {
    let quoted = "\u{201C}\(name)\u{201D}"
    return switch reason {
    case .working: "\(quoted) is working. It can move when its turn ends."
    case .approval: "\(quoted) is waiting on an approval. It can move when its turn ends."
    case .question: "\(quoted) is waiting on an answer. It can move when its turn ends."
    case .elsewhere: "\(quoted) is open elsewhere. It can move when it is closed there."
    case .unknown: "\(quoted) is in a state this version doesn't know, so it can't move."
    }
  }

  /// Why an agent in this state may not move; nil when it may (idle, asleep, paused,
  /// stopped, failed, inactive).
  static func reason(_ status: AgentStatus) -> Reason? {
    switch status {
    case .needsApproval: return .approval
    case .hasQuestion: return .question
    case .activeElsewhere: return .elsewhere
    case .unknown: return .unknown
    default:
      switch status.level2() {
      case .working, .waking, .windingDown: return .working
      default: return nil
      }
    }
  }

  init(name: String, reason: Reason) {
    self.name = name
    self.reason = reason
  }

  /// An agent's, from its state; nil when it may move.
  init?(_ session: Session) {
    guard let reason = Self.reason(session.agentState) else { return nil }
    self.init(name: session.title, reason: reason)
  }
}
