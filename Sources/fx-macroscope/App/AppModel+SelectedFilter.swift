import Foundation
import MacsModel
import MacsSharedCore

/// The Selected level (item 042437; fx-agents-arch's
/// `docs/2026-12-02-navigation-rows-design.md`, "A Selected filter"): only the selected rows,
/// each with the rows above it.
///
/// - **One rule:** under `.selected` a row is listed only when it is on the selected path
///   (`selectedPath`): a selected row, or a row above one.
/// - **Nothing selected:** only the macrospace's row (or the list root's) shows.
/// - **Shells:** an agent's shells hide, unless one of them is selected.
/// - **Open above the selection:** when the tab becomes Selected, the rows above each selected
///   row open (`openAboveSelected`), so a selection under a closed folder shows itself, not
///   only that folder.
/// - **Built from `selectedRowIDs`,** with the ancestors from the tree's keys: never from the
///   listed rows, which ask this rule (a loop).
extension AppModel {
  /// The rows on the selected path: every selected row's id and the ids of the rows above it.
  var selectedPath: Set<AnyHashable> {
    var path: Set<AnyHashable> = [AnyHashable(MacroSpaceTree.rootKey)]
    func insert<S: Sequence>(_ keys: S) where S.Element == String {
      for key in keys { path.insert(AnyHashable(key)) }
    }
    for id in selectedRowIDs {
      path.insert(id)
      insert(selectedAncestors(of: id))
    }
    // A selected shell's agent shows too, with the rows above it.
    for case let place as ShellPlace in selectedRowIDs.map(\.base) {
      path.insert(AnyHashable(place.owner))
      insert(selectedAncestors(of: AnyHashable(place.owner)))
    }
    // A selected file agent's file shows too (084222): its open file's row, when open.
    for case let row as FileAgentRowID in selectedRowIDs.map(\.base) {
      for viewer in rowViewerIDs(ofFileKey: row.fileKey) { path.insert(AnyHashable(viewer)) }
    }
    for id in selectedRowIDs {
      if let group = id.base as? ServicesGroupID {
        path.insert(AnyHashable(group))
      } else if let scope = Self.servicesScope(of: id) {
        path.insert(AnyHashable(ServicesGroupID(scope: scope)))
      }
    }
    return path
  }

  /// Opens the rows above each selected row (`setAgentFilter` calls it when the filter becomes
  /// Selected): its folders, microspace and agent, as `revealFavourite` opens a favourite's;
  /// a selected shell's agent's shell rows; a selected service's group. Saves once.
  func openAboveSelected() {
    var keys: Set<String> = [MacroSpaceTree.rootKey]
    for id in selectedRowIDs {
      keys.formUnion(selectedAncestors(of: id))
      if let place = id.base as? ShellPlace {
        keys.formUnion(selectedAncestors(of: AnyHashable(place.owner)))
        setShellsExpanded(place.owner, true)
      }
      if let row = id.base as? FileAgentRowID {
        // A file's row opens its agent's, not as a folder.
        keys.remove(row.fileKey)
        setFileAgentExpanded(row.fileKey, true)
      }
      if let scope = Self.servicesScope(of: id) { keys.insert(ServicesGroupID.key(scope)) }
    }
    setExpanded(keys, true)
  }

  /// The row is on the selected path (`selectedPath`).
  func isOnSelectedPath(_ id: AnyHashable) -> Bool { selectedPath.contains(id) }

  /// The tree keys (and the Notes row's id) above a selected row, from the tree, not the
  /// listed rows. A service's group is added by `selectedPath`; the services' rows are
  /// under the root or beside it, so they need only the root, which is always there.
  private func selectedAncestors(of id: AnyHashable) -> Set<String> {
    if Self.servicesScope(of: id) != nil || id.base is ServicesGroupID { return [] }
    if let orphan = id.base as? FileOrphan {
      return treeKeys(down: orphan.microspaceID, workdir: orphan.folder)
    }
    // A file's agent: its file's row (a closed file's key) and the rows above it.
    if let row = id.base as? FileAgentRowID {
      if isScratchNoteKey(row.fileKey) { return [Self.scratchNotesRowID] }
      return Self.keysAbove(row.fileKey).union([row.fileKey])
    }
    if let uuid = id.base as? UUID {
      if let session = store.session(uuid) { return treeKeys(down: session) }
      if let viewer = viewer(uuid) {
        if isScratchNote(viewer) { return [Self.scratchNotesRowID] }
        return treeKeys(down: viewer.microspaceID, workdir: viewer.folder)
      }
      return []
    }
    guard let key = id.base as? String, key != Self.scratchNotesRowID else { return [] }
    if isScratchNoteKey(key) { return [Self.scratchNotesRowID] }
    return Self.keysAbove(key)
  }

  /// A scratch note's file row key (`scratchNoteItems`): under the shared scratch
  /// microspace's notes folder, or a `note:` key when it has no tree key.
  private func isScratchNoteKey(_ key: String) -> Bool {
    if key.hasPrefix("note:") { return true }
    guard let shared = sharedScratchMicrospace, let base = microspaceKey(shared.id) else {
      return false
    }
    return key.hasPrefix(SidebarFiles.childKey(base, ScratchNotes.folderName) + "/")
  }

  /// `items` as the level lists them: all of them, except under Selected, where only those
  /// on the selected path (`selectedPath`, worked out once).
  func listedOnSelectedPath(_ items: [SidebarItem]) -> [SidebarItem] {
    guard macroWindow.agentFilter == .selected else { return items }
    let path = selectedPath
    return items.filter { path.contains($0.id) }
  }
}
