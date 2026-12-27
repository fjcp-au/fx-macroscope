import AppKit
import MacsModel

/// Column 1's agent items on one agent's row (macs-13): which agent a row stands for, and
/// which of its Agent menu items show there (`AppModel.rowMenuPlan` adds them).
extension AppModel {
  /// The agent a row stands for: a folder agent's row; nil for every other row, the file's
  /// own among them. A file's agent's row is the live attached agent's (`rowAgentSubject`).
  nonisolated static func agentSubject(of kind: SidebarItem.Kind) -> AgentSubject? {
    if case .session(let id) = kind { return .session(id) }
    return nil
  }

  /// The agent a row's menu acts on (macs-2): a file's agent's row stands for the live agent
  /// attached to its file, when one is, so it gets a folder agent's items, Detach among them,
  /// whether the file is open or closed (103935: a file runs no agent of its own); else as
  /// `agentSubject(of:)`.
  func rowAgentSubject(of kind: SidebarItem.Kind) -> AgentSubject? {
    if case .fileAgent(let place) = kind,
      let live = attachedAgents(ofFile: place.path, in: place.microspaceID).first
    {
      return .session(live.id)
    }
    return Self.agentSubject(of: kind)
  }

  /// An agent item shows on a row when the agent offers it and it can act now, or when it
  /// is a tick that is on (the agent-menus design, decision 2: a right-click menu hides).
  func showsOnRow(_ item: AgentItem, for subject: AgentSubject) -> Bool {
    offers(item, for: subject)
      && (canDo(item, on: subject) || (item.isTick && isChosen(item, for: subject)))
  }

  /// A tick item's mark on a row: on while chosen, a dash while the agent is the
  /// recipient only by default (`isDashed`), else none.
  func rowMark(of item: AgentItem, for subject: AgentSubject) -> NSControl.StateValue {
    if isChosen(item, for: subject) { return .on }
    return isDashed(item, for: subject) ? .mixed : .off
  }
}
