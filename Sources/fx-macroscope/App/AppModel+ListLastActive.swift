import Foundation
import MacsModel

extension MicroSpaceStore {
  /// The time an agent's row shows as its last activity: its last output while it runs
  /// here, else its last write on disk, else its start. Never a usage limit's lift time.
  func shownLastActivity(of session: Session) -> Date {
    session.state == .inactive
      ? session.lastActiveOnDisk ?? session.createdAt
      : lastActivity(session.id) ?? session.createdAt
  }
}

/// What the list's Last active column shows for the rows that aren't agents' (the
/// navigation columns design, step 3). Last active belongs to agents, and to the spaces
/// that hold them.
///
/// - **A microspace:** the latest last activity of its agents; nothing when it has none.
/// - **The macrospace:** the latest last activity of every agent in the window.
/// - **A file's agent** (084222): its last output while it runs, else its conversation's
///   last write; nothing when it has neither.
/// - **Every other row** (a file, folder, directory or favourite since 120819; an orphan,
///   a shell, the suite's rows): blank. A file's modified date is not an activity.
/// - **An agent's or an open file's row** draws its own time, as before (`ListSlotCell`).
extension AppModel {
  /// Whether `listLastActive(of:)` can answer a date for a row of this kind. The others
  /// are always blank, so their cell needs no 10 s tick.
  static func listMayHaveLastActive(_ kind: SidebarItem.Kind) -> Bool {
    switch kind {
    case .microspace, .root, .fileAgent: true
    default: false
    }
  }

  /// The row's Last active date, or nil for a blank cell.
  func listLastActive(of kind: SidebarItem.Kind) -> Date? {
    switch kind {
    case .microspace(let id, _):
      return latestAgentActivity(store.sessions(in: id))
    case .root:
      return latestAgentActivity(store.microspaces.flatMap { store.sessions(in: $0.id) })
    case .fileAgent(let place):
      return liveAgent(of: place).map(store.shownLastActivity(of:))
        ?? fileConversation(path: place.path, in: place.microspaceID)?.lastActive
    default:
      return nil
    }
  }

  /// The latest of the agents' last activity; shells don't count.
  private func latestAgentActivity(_ sessions: [Session]) -> Date? {
    sessions.lazy.filter { $0.kind == .microAgent }.map(store.shownLastActivity(of:)).max()
  }
}
