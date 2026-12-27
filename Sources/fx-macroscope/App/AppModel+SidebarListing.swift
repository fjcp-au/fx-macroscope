import Foundation
import MacsSharedCore
import MacsModel

/// Which agent rows the list shows beyond the harness's own say (item 034051, after
/// fx-agents-arch `docs/2026-12-02-panel-drag-and-filter-design.md`). Which folders,
/// microspaces and directories show is the harness tree's (scki's `listedKeys`, read by
/// `SidebarNav`; macs-13 dropped the app's own rule with the disk merge).
extension AppModel {
  /// The tree keys where the listed agents' rows sit: each listed session's folder, and each
  /// listed file agent's file (`listsFileAgent`), and each file agent with a reminder. Under
  /// All Agents an orphaned file agent's file as well. A walk of every microspace.
  var listedAgentKeys: [String] {
    var keys: [String] = []
    for microspace in store.microspaces {
      guard let base = microspaceKey(microspace.id) else { continue }
      for session in store.sessions(in: microspace.id) where isListed(session) {
        keys.append(sidebarPlace(session).map { base + "/" + $0 } ?? base)
      }
      guard macroWindow.agentFilter != .active else { continue }
      for conversation in fileConversations[microspace.id] ?? [] {
        if let path = conversation.about?.path { keys.append(base + "/" + path) }
      }
    }
    for viewer in rowViewers
    where isLiveFileAgent(viewer) || hasReminders(stamp: reminderStamp(of: viewer.id)) {
      if let base = microspaceKey(viewer.microspaceID) { keys.append(base + "/" + viewer.path) }
    }
    return keys
  }

  /// A file's agent row is listed: under Active only while a live agent is attached to the
  /// file, or it has a reminder (or it is selected); under every other level whenever it
  /// has one.
  func listsFileAgent(_ place: FileAgentPlace) -> Bool {
    guard macroWindow.agentFilter == .active else { return true }
    if isOnSelectedPath(AnyHashable(place.id)) { return true }
    if hasReminders(stamp: place.viewer.flatMap(reminderStamp(of:))) { return true }
    return place.viewer.flatMap { viewer($0) }.map(isLiveFileAgent) ?? false
  }

  /// A live agent is attached to the file open in `viewer` (103935: the store says).
  func isLiveFileAgent(_ viewer: ViewerSession) -> Bool {
    !attachedAgents(ofFile: viewer.path, in: viewer.microspaceID).isEmpty
  }
}
