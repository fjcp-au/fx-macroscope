import EditorCore
import Foundation
import MacroHarness
import MacsModel
import MacsSharedCore

/// An attached agent's transcript beside its file (084222, macs-14; fx-agents-arch's
/// `docs/2026-12-02-one-kind-of-agent-design.md`).
///
/// - **Every agent is a folder agent;** an attached one's summary names its file (`about`,
///   relative to its package's folder). Its session's `attachedFile` holds that file from the
///   microspace root (`AttachedFile.path`), told through the mica channel.
/// - **Paired by path:** the file's view (its first session, `primaryViewer`) shows the
///   transcript of the live agent attached to its path, else a Start box (103935,
///   `AppModel+FileStart.swift`).
/// - **Selecting an attached agent** shows its file's view, with the agent's transcript beside
///   it; the deck stays hidden under it (`deckSelection`), so the agent has one composer.
/// - **The switch to the terminal:** the view's tab bar has a Terminal tab while an attached
///   agent's transcript is beside it (`ViewerSession.showsTerminal`).
/// - **In a column** (macs-30): an attached agent's column shows its transcript beside one
///   view of its file (`Placements.fileView(at:)`), and that view counts as the file's. The
///   registry learns each agent's file from the store (`syncAttachedFiles`); a detach leaves
///   the view as a column of its own beside the agent's.
enum AttachedFile {
  /// The file an agent's summary says it is attached to, from the microspace root, in
  /// `WorkdirForm`'s form; nil for a detached agent, or a path that leaves the microspace.
  static func path(of summary: HarnessSessionSummary) -> String? {
    guard let path = summary.attachedFilePath, let form = WorkdirForm.normalise(path),
      form != WorkdirForm.root
    else { return nil }
    return form
  }

  /// An agent's name away from the tree (arch's decision, 2 Dec): an attached agent's
  /// conversation title, else its file's name; any other session's title, as before. The
  /// column header and the restart question read it; only the tree's child row under a file
  /// says "Agent".
  static func agentName(of session: Session) -> String {
    guard let path = session.attachedFile else { return session.title }
    if let title = session.conversationTitle, !title.isEmpty { return title }
    let name = (path as NSString).lastPathComponent
    return name.isEmpty ? session.title : name
  }
}

extension AppModel {
  /// The live agents attached to the file at `path` in `microspaceID`, in the store's order.
  func attachedAgents(ofFile path: String, in microspaceID: MicroSpace.ID) -> [Session] {
    store.sessions(in: microspaceID).filter {
      $0.kind == .microAgent && $0.state.isLive && $0.attachedFile == path
    }
  }

  /// The files whose star shows: each one's first live attached agent (as in
  /// `attachedAgents(ofFile:in:)`) is starred. One pass over the store's sessions, so a
  /// sidebar pass asks it once rather than once a file (144653, 103935).
  func starredFiles() -> Set<FilePlace> {
    var seen: Set<FilePlace> = []
    var starred: Set<FilePlace> = []
    for session in store.sessions where session.kind == .microAgent && session.state.isLive {
      guard let path = session.attachedFile else { continue }
      let place = FilePlace(microspaceID: session.microspaceID, path: path)
      guard seen.insert(place).inserted else { continue }
      if session.showsStar { starred.insert(place) }
    }
    return starred
  }

  /// The attached agent beside `viewer`'s file, with its pane: the first live one attached to
  /// it that no column of the active window shows (a column shows its agent beside the file
  /// itself, macs-30; another window's column doesn't count, macs-20; a second attached
  /// agent shows in the deck, as before); nil when none is.
  func attachedAgent(beside viewer: ViewerSession) -> (session: Session, pane: ProtocolPane)? {
    let first = primaryViewer(of: viewer)
    for session in attachedAgents(ofFile: first.path, in: first.microspaceID) where !isInColumn(session.id) {
      if let pane = pane(for: session.id) as? ProtocolPane { return (session, pane) }
    }
    return nil
  }

  /// Tells the registry each agent's file (macs-30): an attached agent's place then counts
  /// as its file's view. An agent detached while it runs leaves that view as a column of its
  /// own beside it (`Placements.detach`); one that stopped keeps its file, as its summary
  /// may just have gone. Called after the store changes, and as a file's sessions come and go.
  ///
  /// - **The kind is the file's default view** (`attachedKind`): what a plain open of it
  ///   uses, or its editor while it has one; the viewer while View › Viewer flipped the
  ///   agent's column to it (`fileAgentViewers`, macs-10). That mark goes once the file
  ///   has no editor, or the agent another file or none, so an editor opened later shows.
  /// - **An agent attached to another file** lets go of the old one, if nothing else shows
  ///   it (`letGoOfUnshownFile`).
  func syncAttachedFiles() {
    var next = placements
    var replaced: [Placed] = []
    var flipped: [ItemKey: String] = [:]
    for session in store.sessions where session.kind == .microAgent {
      guard let key = layoutKey(of: session.id)?.item else { continue }
      if let path = session.attachedFile {
        let usual = attachedKind(of: path, in: session.microspaceID)
        // Kept only while the file has an editor (macs-10).
        if usual == .editor, fileAgentViewers[key] == path { flipped[key] = path }
        let kind: MacsModel.AttachedFile.Kind = flipped[key] == nil ? usual : .viewer
        let file = MacsModel.AttachedFile(path: path, kind: kind)
        guard next.attached[key] != file else { continue }
        if let old = next.attached[key], old.path != path {
          replaced.append(.item(.viewer(microspace: session.microspaceID, path: old.path)))
        }
        next.attach(file, to: key)
      } else if next.attached[key] != nil, session.state.isLive {
        next.detach(key)
      }
    }
    fileAgentViewers = flipped
    guard next != placements else { return }
    placements = next
    openColumnFiles()
    for item in replaced { letGoOfUnshownFile(item) }
  }

  /// The view an attached agent's column shows of its file: its editor while the file has
  /// one (an agent's `/open-file-editor` keeps it in the agent's column), else a viewer,
  /// as a plain open gives (macs-9).
  func attachedKind(of path: String, in microspace: MicroSpace.ID) -> MacsModel.AttachedFile.Kind {
    let hasEditor = viewers.contains { $0.microspaceID == microspace && $0.path == path && $0.kind == .editor }
    return hasEditor ? .editor : .viewer
  }

  /// The agent pane beside `viewer`'s file: the attached agent's; nil with none.
  func filePane(of viewer: ViewerSession) -> ProtocolPane? {
    attachedAgent(beside: viewer)?.pane
  }

  /// The file a live session's agent is attached to; nil when it is detached or not live.
  func attachedFile(ofSession id: Session.ID) -> FilePlace? {
    guard let session = store.session(id), session.kind == .microAgent, session.state.isLive,
      let path = session.attachedFile
    else { return nil }
    return FilePlace(microspaceID: session.microspaceID, path: path)
  }

  /// Shows the file an attached agent is attached to, with the agent's transcript beside it:
  /// its open view, else a viewer opened for it. False for a detached agent, or a file no
  /// view can open here (a remote microspace's): the agent then shows in the deck as before.
  @discardableResult
  func showAttachedFile(ofSession id: Session.ID) -> Bool {
    // Only the file's first attached agent sits beside it; a second shows in the deck. One
    // in a column shows there, beside its file (macs-30).
    guard !isInColumn(id), let place = attachedFile(ofSession: id),
      attachedAgents(ofFile: place.path, in: place.microspaceID).first(where: { !isInColumn($0.id) })?.id == id
    else { return false }
    if let open = viewers.first(where: { $0.place == place }) {
      selectViewer(primaryViewer(of: open).id, keepingTab: true)
    } else if openViewer(path: place.path, in: place.microspaceID) == nil {
      return false
    }
    macroWindow.selectsFileAgent = true
    return true
  }

  /// An agent that learns its file while a window shows it selected, in the deck, shows
  /// beside its file there, as selecting it now would (`select(_:)`). After a relaunch the
  /// window's selection comes back before the agent's pane says its file (153923: the strip's
  /// column, which showed the file once it was known, is gone).
  func showAttachedFileWhereSelected(_ id: Session.ID) {
    for window in macroWindows where window.selectedSessionID == id && window.showsSession {
      within(window) { _ = showAttachedFile(ofSession: id) }
    }
  }

  /// Shows the attached agent's terminal in its file's view column, or the file again.
  func showAttachedTerminal(_ shows: Bool, of viewer: ViewerSession) {
    let first = primaryViewer(of: viewer)
    guard first.showsTerminal != shows else { return }
    first.showsTerminal = shows
  }
}
