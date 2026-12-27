import Foundation
import MacroHarness
import MacsModel

/// The emergency provider in a window (fx-agents-arch `docs/2026-11-28-accounts-and-limits-design.md`,
/// em-macs-1; as FXIsoscope's em-isos-1): an agent's Use Emergency Provider and Leave
/// Emergency Provider, the all-agents items, and the window's count. The harness answers
/// nothing: each agent's summary or listing carries its new state.
extension AppModel {
  /// A switch can be sent: the window's harness is connected.
  var canSwitchEmergency: Bool { windowHarness?.canSetEmergency == true }

  /// The window's emergency status: the providers named (the `claude-accounts` line's, else
  /// the agents') and how many agents are switched, each agent's row counted once.
  var emergencyStatus: EmergencyStatus {
    var agents: [(key: String, emergency: AgentEmergency)] = []
    for session in store.sessions {
      guard let conversation = session.conversationID else { continue }
      agents.append(("\(session.microspaceID)|\(Conversation.stamp(of: conversation))", session.emergency))
    }
    return EmergencyStatus.make(accounts: usage.claudeAccounts, agents: agents)
  }

  /// Why the agent's emergency item is greyed, nil when a switch can be sent: another MICA
  /// has it, the window isn't connected, or it has no address (no mail, as in a scratch or
  /// anonymous microspace).
  func emergencyHold(of subject: AgentSubject?) -> String? {
    if case .session(let id) = subject, store.session(id)?.activeElsewhere == true {
      return "Another MICA has this agent"
    }
    if !canSwitchEmergency { return EmergencyStatus.notSent }
    return controlAddress(of: subject) == nil ? EmergencyStatus.noAddress : nil
  }

  /// The agent's emergency item: on its provider when it isn't on it, off when it is. A
  /// refusal (`emergencyHold`) shows as an alert. The rows relist at once and again
  /// shortly after, as an inactive agent's new state comes only in a listing.
  func switchEmergency(_ subject: AgentSubject?) {
    let emergency = agentEmergency(of: subject)
    guard emergency.offer != nil else { return }
    let on = !emergency.on
    if let hold = emergencyHold(of: subject) { return emergencyRefused(on, hold) }
    guard let harness = windowHarness, let address = controlAddress(of: subject),
      harness.setEmergency(on, scope: .agents([address]))
    else { return emergencyRefused(on, EmergencyStatus.notSent) }
    relistAfterEmergency(in: agentMicrospace(of: subject).map { [$0] })
  }

  /// Emergency Provider for All (`on`) or Emergency Off for All: `all` agents of the
  /// harness. Not connected, an alert says so.
  func setEmergencyForAll(_ on: Bool) {
    guard let harness = windowHarness, harness.setEmergency(on, scope: .all) else {
      return emergencyRefused(on, EmergencyStatus.notSent, what: "the agents")
    }
    relistAfterEmergency(in: nil)
  }

  /// How long after a switch the rows relist a second time: the harness switches the
  /// inactive agents after it answers, so the first listing may come too soon.
  static let emergencyRelistDelay: Duration = .seconds(2)

  /// Relists the conversations of `ids` (nil: every microspace) now and again after
  /// `emergencyRelistDelay`: an inactive agent's new emergency state, or its lifted stop,
  /// comes only in a listing (a running one's comes in its summary).
  func relistAfterEmergency(in ids: [MicroSpace.ID]?) {
    refreshConversations(in: ids)
    Task { @MainActor [weak self] in
      try? await Task.sleep(for: Self.emergencyRelistDelay)
      self?.refreshConversations(in: ids)
    }
  }

  /// The microspace the agent is in.
  func agentMicrospace(of subject: AgentSubject?) -> MicroSpace.ID? {
    switch subject {
    case .session(let id): store.session(id)?.microspaceID
    case nil: nil
    }
  }

  /// `CODE/STAMP` for the agent: its microspace's mail code and its conversation's stamp.
  /// The emergency switch and the stops (Stop After This Turn, Carry On) both send it. An
  /// inactive package row's id is its package's path, so its stamp is the listed one
  /// (`Session.stamp`; 110258). A copy has none: its stamp is its original's, and the harness
  /// refuses its path, so its items are greyed (`copyStopNote`) rather than sent in vain.
  func controlAddress(of subject: AgentSubject?) -> String? {
    let place: (MicroSpace.ID, String?)? =
      switch subject {
      case .session(let id):
        store.session(id).flatMap { session in
          session.packageNotice == .copy ? nil : (session.microspaceID, session.stamp)
        }
      case nil: nil
      }
    guard let (microspace, stamp) = place, let root = store.microspace(microspace)?.url else {
      return nil
    }
    return EmergencyStatus.address(code: readMailAddress(root), stamp: stamp)
  }

  private func emergencyRefused(_ on: Bool, _ reason: String, what: String = "it") {
    alert = AppAlert(
      title: on ? "Couldn’t switch \(what) to the emergency provider" : "Couldn’t switch \(what) back",
      message: reason)
  }
}
