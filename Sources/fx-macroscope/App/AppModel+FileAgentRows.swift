import Foundation
import MacsModel

/// A file's agent as a row of its own (084222, macs-13; fx-agents-arch's
/// `docs/2026-12-02-one-kind-of-agent-design.md`): a child row under its file's row.
///
/// - **The file's row stands for its view:** its name, its icon, its editor mark; no agent
///   sparkle and no close X (the open/closed state went with this step).
/// - **The agent's row** is under it, while the file has an agent: the live agent attached
///   to it, or an inactive one (a conversation about the file). A file runs no agent of its
///   own (103935): the row's state is the attached agent's, from the store. Its icon is the
///   agent's sparkle, its marks the mail envelopes, its chevron its shells.
/// - **The file's chevron** opens and closes its agent's row: open by default, closed rows
///   kept as the folders' are (`collapsedFolders`, by `fileAgentKey`).
/// - **A click on the agent's row** shows the file's view, as the file's row does, with the
///   agent's row selected (`selectsFileAgent`); a file with nothing open opens first, and
///   its file's row is selected. An attached agent's transcript beside the view is
///   `AppModel+AttachedAgents.swift` (macs-14).
/// - **A scratch note's agent** has the same child row, under the note's row
///   (`scratchNoteItems`), keyed by the note's tree key (`scratchNoteKey`).
extension AppModel {
  /// A file agent's row id: by its file's tree key, so it stays one row whether or not the
  /// file is open.
  struct FileAgentRowID: Hashable {
    let fileKey: String
  }

  /// A file agent's row: its file and, while the file is open, the file's first session
  /// (`primaryViewer`).
  struct FileAgentPlace: Hashable {
    /// The file's tree key (`SidebarFiles.childKey`).
    let fileKey: String
    let microspaceID: MicroSpace.ID
    /// The file's path, relative to its microspace's root.
    let path: String
    /// The file on disk, when it is known.
    let url: URL?
    /// The file's first session, while the file is open.
    let viewer: ViewerSession.ID?
    /// The agent's conversation (its directory's name), when it has one.
    let conversation: String?
    /// MICA's title for the conversation, from the open file's summary; nil when the file
    /// is closed or the agent has none.
    var title: String? = nil

    var id: FileAgentRowID { FileAgentRowID(fileKey: fileKey) }
  }

  /// The chevron key of a file's agent row: kept with the folders' keys, under the
  /// macrospace's own state, as a shell's chevron is.
  static func fileAgentKey(_ fileKey: String) -> String { "agent:" + fileKey }

  /// The file's agent row is shown: open by default.
  func fileAgentExpanded(_ fileKey: String) -> Bool {
    !macroWindow.collapsedFolders.contains(Self.fileAgentKey(fileKey))
  }

  /// Opens or closes a file's agent row.
  func setFileAgentExpanded(_ fileKey: String, _ expanded: Bool) {
    let key = Self.fileAgentKey(fileKey)
    let window = macroWindow
    guard window.collapsedFolders.contains(key) == expanded else { return }
    if expanded { window.collapsedFolders.remove(key) } else { window.collapsedFolders.insert(key) }
    // Its row goes from the list: the selection goes back to its file's row.
    if !expanded, window.selectsFileAgent, let id = window.selectedViewerID,
      fileAgentRowID(of: id)?.fileKey == fileKey
    {
      window.selectsFileAgent = false
    }
    saveSidebarState()
  }

  /// A scratch note's tree key: under its microspace's Notes folder, else `note:` and its
  /// name (a microspace outside the tree).
  func scratchNoteKey(_ name: String, in id: MicroSpace.ID) -> String {
    microspaceKey(id).map {
      SidebarFiles.childKey(SidebarFiles.childKey($0, ScratchNotes.folderName), name)
    } ?? "note:" + name
  }

  /// The tree key of the file open in `viewer`: a note's own (`scratchNoteKey`), else its
  /// file's (`fileKey(for:)`).
  func rowFileKey(of viewer: ViewerSession) -> String? {
    if isScratchNote(viewer) { return scratchNoteKey(viewer.name, in: viewer.microspaceID) }
    return viewer.fileURL.flatMap(fileKey(for:))
  }

  /// The live agent attached to the file of an agent row (103935): the row is its row.
  func liveAgent(of place: FileAgentPlace) -> Session? {
    attachedAgents(ofFile: place.path, in: place.microspaceID).first
  }

  /// Whose shells and reminders hang under a file's agent row: its live attached agent's;
  /// else, while the file is open, its first session's, which finds an inactive agent's
  /// reminders by the file's conversation (`reminderStamp(of:)`).
  func fileAgentOwner(of place: FileAgentPlace) -> UUID? {
    liveAgent(of: place)?.id ?? place.viewer
  }

  /// The rows of a file's agent, at `depth`, while its file's chevron is open: its own row,
  /// then its shells' and reminders' rows (`fileAgentOwner(of:)`).
  func fileAgentRows(_ place: FileAgentPlace, depth: Int, hidden: Bool = false) -> [SidebarItem] {
    guard fileAgentExpanded(place.fileKey) else { return [] }
    let owner = fileAgentOwner(of: place)
    var rows = [
      SidebarItem(
        kind: .fileAgent(place), depth: depth, id: place.id,
        isExpanded: owner.map { shellsExpanded($0) } ?? false, isHidden: hidden)
    ]
    if let owner { rows += shellRows(of: owner, depth: depth + 1) }
    return rows
  }

  /// A file's row (`.file` or `.viewer`) at `depth`, its chevron its agent's when it has
  /// one.
  func fileRow(
    _ kind: SidebarItem.Kind, id: AnyHashable, depth: Int, hidden: Bool = false,
    agent: FileAgentPlace?
  ) -> SidebarItem {
    var item = SidebarItem(kind: kind, depth: depth, id: id, isHidden: hidden)
    if let agent {
      item.agentFileKey = agent.fileKey
      item.isExpanded = fileAgentExpanded(agent.fileKey)
    }
    return item
  }

  /// The agent row of a file with nothing open: only when it has a conversation.
  func fileAgentPlace(
    fileKey: String, microspaceID: MicroSpace.ID, path: String, url: URL
  ) -> FileAgentPlace? {
    guard let conversation = fileConversation(path: path, in: microspaceID) else { return nil }
    return FileAgentPlace(
      fileKey: fileKey, microspaceID: microspaceID, path: path, url: url, viewer: nil,
      conversation: conversation.id)
  }

  /// The agent row of an open file (its first session, `viewer`): when a live agent is
  /// attached to it, or it has a conversation.
  func fileAgentPlace(fileKey: String, viewer: ViewerSession) -> FileAgentPlace? {
    let live = attachedAgents(ofFile: viewer.path, in: viewer.microspaceID).first
    let conversation =
      live?.conversationID ?? fileConversation(path: viewer.path, in: viewer.microspaceID)?.id
    guard conversation != nil || live != nil else { return nil }
    return FileAgentPlace(
      fileKey: fileKey, microspaceID: viewer.microspaceID, path: viewer.path,
      url: viewer.fileURL, viewer: viewer.id, conversation: conversation,
      title: live?.conversationTitle)
  }

  /// The agent row of the file open in `viewerID` (its first session's), when the file has
  /// one.
  func fileAgentRowID(of viewerID: ViewerSession.ID) -> FileAgentRowID? {
    guard let viewer = viewer(viewerID) else { return nil }
    let first = primaryViewer(of: viewer)
    guard let key = rowFileKey(of: first),
      fileAgentPlace(fileKey: key, viewer: first) != nil
    else { return nil }
    return FileAgentRowID(fileKey: key)
  }

  /// The open file sessions with rows whose file's tree key is `fileKey`.
  func rowViewerIDs(ofFileKey fileKey: String) -> [ViewerSession.ID] {
    rowViewers.filter { rowFileKey(of: $0) == fileKey }.map(\.id)
  }

  /// The listed agent row with this id, if there is one.
  func fileAgentPlace(for id: FileAgentRowID) -> FileAgentPlace? {
    for item in selectableItems {
      if case .fileAgent(let place) = item.kind, place.id == id { return place }
    }
    return nil
  }

  /// A click (or an arrow key) on a file's agent row: the file's view, with the agent's row
  /// selected; a file with nothing open opens.
  func clickFileAgentRow(_ id: FileAgentRowID) {
    guard let place = fileAgentPlace(for: id) else { return }
    if let viewer = place.viewer, self.viewer(viewer) != nil {
      selectViewer(viewer, keepingTab: true)
      macroWindow.selectsFileAgent = true
      revealCount += 1
    } else if let url = place.url {
      openLinkedFile(url, other: false)
    }
  }

  /// The agent's name, as its row shows it: MICA's title for its conversation, else
  /// "Agent"; never its package's slug, which is the file's own name (`notes.md.agent`), and
  /// never a title that only repeats the file's name (as the iPhone's
  /// `HarnessRowText.attachedChildTitle` does).
  static func fileAgentName(_ place: FileAgentPlace) -> String {
    guard let title = place.title?.trimmingCharacters(in: .whitespaces), !title.isEmpty,
      title != (place.path as NSString).lastPathComponent
    else { return "Agent" }
    return title
  }
}
