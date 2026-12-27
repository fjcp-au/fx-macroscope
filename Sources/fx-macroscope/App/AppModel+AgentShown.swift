import Foundation
import MacsModel

/// A file shows only its viewer, filling the content panel (103321). Its attached agent
/// shows beside it only while the file's "agent shown" switch is on: set by Attach and
/// Start an agent on this file, and toggled by the pane's button. A click never changes it.
extension AppModel {
  /// The file's place, as the switch keeps it.
  func filePlace(of viewer: ViewerSession) -> FilePlace {
    let first = primaryViewer(of: viewer)
    return FilePlace(microspaceID: first.microspaceID, path: first.path)
  }

  /// The attached agent shows beside `viewer`'s file in the active window.
  func isAgentShown(beside viewer: ViewerSession) -> Bool {
    macroWindow.agentShownFiles.contains(filePlace(of: viewer))
  }

  /// Turns the switch on or off for `file` in the active window. The selected file's row is
  /// its agent's while the agent shows (`slotOwner`), so the slots swap to it at once.
  func setAgentShown(_ shown: Bool, for file: FilePlace) {
    if shown {
      macroWindow.agentShownFiles.insert(file)
    } else {
      macroWindow.agentShownFiles.remove(file)
    }
    if macroWindow.panels.owner != slotOwner { syncItemLayout() }
    leaveRowFrontEditor()
  }

  /// Open in Content Panel on an agent attached to a file shows it beside that file in the
  /// active window (103321, designer-9). Nothing for any other item.
  func showAttachedFile(ofAgentIn item: Placed) {
    guard case .item(let key) = item else { return }
    let session: Session? =
      switch key {
      case .agent(let microspace, let stamp):
        store.sessions.first { $0.microspaceID == microspace && $0.stamp == stamp }
      case .newAgent(let id): UUID(uuidString: id).flatMap { store.session($0) }
      default: nil
      }
    guard let session, session.state.isLive, let path = session.attachedFile else { return }
    setAgentShown(true, for: FilePlace(microspaceID: session.microspaceID, path: path))
  }

  /// The pane's button: flips the switch for `viewer`'s file.
  func toggleAgentShown(beside viewer: ViewerSession) {
    setAgentShown(!isAgentShown(beside: viewer), for: filePlace(of: viewer))
  }
}

// MARK: Selecting another row closes the viewer (103321)

extension AppModel {
  /// `window` shows something else than the viewer `id`: the file's viewer closes, since
  /// nothing but a row selection keeps it open. It stays when it is pinned: its group has
  /// an editor (unsaved text and merges are never dropped), a column of any window shows
  /// the file, or another window shows it, or `window` shows it still (its other session).
  func closeViewerLeft(_ id: ViewerSession.ID, in window: MacroWindow) {
    guard !window.handsViewerOver, let viewer = viewer(id) else { return }
    let group = fileGroup(of: primaryViewer(of: viewer))
    guard !isPinnedOpen(group, leavingWindow: window) else { return }
    closeFileSessions(group)
  }

  /// Whether the file whose sessions are `group` stays open when `window` leaves it.
  func isPinnedOpen(_ group: [ViewerSession], leavingWindow window: MacroWindow) -> Bool {
    guard let first = group.first else { return true }
    if group.contains(where: { $0.editor != nil || $0.kind == .editor }) { return true }
    let ids = Set(group.map(\.id))
    if window.selectedViewerID.map(ids.contains) == true { return true }
    let file = FilePlace(microspaceID: first.microspaceID, path: first.path)
    for other in macroWindows {
      if other !== window, other.selectedViewerID.map(ids.contains) == true { return true }
      let inColumn = placements.window(other.id).columns.contains {
        Self.fileKey(of: $0.item) == file
      }
      if inColumn { return true }
    }
    // Not an unselected item's row: its columns open their files again when it comes back
    // (`loadStrip`, `openColumnFiles`), and a `.viewer` column has its own viewer (153923).
    return false
  }
}
