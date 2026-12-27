import Foundation
import MacsModel

/// Archive Agent (fx-agents-arch's `docs/2026-12-02-archive-done-agents-design.md`, plan step
/// macs-6): an inactive or ended folder agent's row, with no question first, since nothing is lost;
/// the harness moves the agent's package into `z_archive/`, and its row goes.
extension AppModel {
  /// Why Archive Agent is greyed out while the agent runs.
  nonisolated static let archiveRunningNote = "Stop it first"
  /// Why Archive Agent is greyed out on an agent another app has.
  nonisolated static let archiveElsewhereNote = "Active in another app"

  /// Archive Agent is in the agent's menus: a folder agent's, when the window's harness
  /// offers `archive-conversation`. Not for a file's agent.
  func offersArchive(for subject: AgentSubject?) -> Bool {
    guard case .session = subject else { return false }
    return windowHarness?.offersArchive == true
  }

  /// Archive Agent applies: an agent's row with a conversation, not running (inactive, or
  /// ended here) and not held by another app.
  func canArchiveSession(_ id: Session.ID) -> Bool {
    guard let session = store.session(id) else { return false }
    return session.isConversationRow && !session.state.isLive && !session.activeElsewhere
      && windowHarness?.offersArchive == true
  }

  /// Why Archive Agent is greyed out on the row; empty when it applies.
  func archiveNote(forSession id: Session.ID) -> String {
    guard let session = store.session(id) else { return "" }
    if session.conversationID == nil { return "No conversation yet" }
    if session.activeElsewhere { return Self.archiveElsewhereNote }
    return session.state.isLive ? Self.archiveRunningNote : ""
  }

  /// Archives the row's agent: no question, the row goes once the harness has archived it,
  /// and a refusal comes up as an alert.
  func archiveConversation(_ id: Session.ID) {
    guard canArchiveSession(id), let session = store.session(id),
      let conversation = session.conversationID
    else { return }
    let title = session.title
    guard let harness = windowHarness, let root = store.microspace(session.microspaceID)?.url,
      let location = harness.location(of: root)
    else {
      let reason = "Archiving needs the window's harness, and this window has none."
      reportFailures("archive", of: 1, [SelectionFailure(name: title, reason: reason)])
      return
    }
    harness.archiveConversation(
      conversation: Conversation.stamp(of: conversation), location: location
    ) { [weak self] refusal in
      guard let self else { return }
      if let refusal {
        self.reportFailures("archive", of: 1, [SelectionFailure(name: title, reason: refusal)])
        return
      }
      // The row goes as a deleted agent's does, and the list is read again.
      self.conversationDeleted(id)
    }
  }
}
