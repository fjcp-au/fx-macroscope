import Foundation
import MacsModel
import MacsSharedCore

/// Stopping an agent after its turn, and letting it carry on (as-macs-3; fx-agents-arch
/// `docs/2026-11-29-agent-states-design.md`): the row menus' Stop After This Turn and Carry
/// On. The human, any agent, or the agent itself may stop an agent; here the human does. The harness
/// answers neither: the agent's summary carries its new `stop`.
extension AppModel {
  /// Why Stop After This Turn and Carry On are greyed: the agent has no address (no mail, as
  /// in a scratch or anonymous microspace).
  nonisolated static let agentStopNote = "Stopping an agent after its turn needs its address"

  /// Why they are greyed on a copy: it shares its original's stamp, and so its stop, and
  /// the harness takes only the original's address (110258).
  nonisolated static let copyStopNote = "A copy shares its original’s stop: carry on from the original"

  /// The row is a copy of a package.
  func isCopy(_ subject: AgentSubject?) -> Bool {
    guard case .session(let id) = subject else { return false }
    return store.session(id)?.packageNotice == .copy
  }

  /// The window's harness offers `stop-after-turn` and `carry-on` (`agent-stop` in its hello).
  var offersAgentStop: Bool { windowHarness?.offersAgentStop == true }

  /// The stop on the agent: its row's (from its summary, or an unwatched run's, else the
  /// listing's for an agent no session runs; 110258); nil when there is none.
  func agentStop(of subject: AgentSubject?) -> AgentStop? {
    switch subject {
    case .session(let id):
      store.session(id).flatMap { $0.stop ?? $0.harnessRun?.stop ?? $0.listedStop }
    case nil: nil
    }
  }

  /// The agent has stopped after a turn: Carry On stands in place of both stops.
  func isAgentStopped(_ subject: AgentSubject?) -> Bool { agentStop(of: subject)?.state == .stopped }

  /// The agent is running a turn or at its prompt, here or unwatched: a stop can be asked for.
  func agentRuns(_ subject: AgentSubject?) -> Bool {
    switch subject {
    case .session(let id):
      guard let session = store.session(id), session.kind == .microAgent else { return false }
      return session.state.isLive || session.harnessRun != nil
    case nil: return false
    }
  }

  /// Stop After This Turn can be sent: connected, the agent runs, has an address, and no
  /// stop is on it yet.
  func canStopAfterTurn(_ subject: AgentSubject?) -> Bool {
    offersAgentStop && agentRuns(subject) && agentStop(of: subject) == nil
      && controlAddress(of: subject) != nil
  }

  /// Carry On can be sent: a stop is on the agent, pending or done.
  func canCarryOn(_ subject: AgentSubject?) -> Bool {
    offersAgentStop && agentStop(of: subject) != nil && controlAddress(of: subject) != nil
  }

  /// Asks the harness to stop the agent once its current tool call ends (`stop-after-turn`), by its
  /// `CODE/STAMP` address; the harness takes a stamp as a name.
  func stopAfterTurn(_ subject: AgentSubject?) {
    guard canStopAfterTurn(subject), let address = controlAddress(of: subject) else { return }
    windowHarness?.stopAfterTurn(agent: address)
  }

  /// Asks the harness to lift the stop on the agent (`carry-on`). The harness answers
  /// nothing, and an inactive agent's stop comes only in a listing, so the rows relist now
  /// and again shortly after, as for the emergency switch (110258).
  func carryOn(_ subject: AgentSubject?) {
    guard canCarryOn(subject), let address = controlAddress(of: subject) else { return }
    windowHarness?.carryOn(agent: address)
    relistAfterEmergency(in: agentMicrospace(of: subject).map { [$0] })
  }
}
