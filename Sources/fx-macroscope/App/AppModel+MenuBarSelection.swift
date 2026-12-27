import Foundation
import MacsModel
import MacsSharedCore

/// The menu bar acting on the selected rows, as Finder's does (fx-agents-arch's
/// `docs/2026-11-30-macroscope-agent-menus-design.md`, macs-d). An item acts on every
/// selected row through `SelectionAction`, as a several-row right-click does. It is enabled
/// when every selected row offers it and some row can do it now; else it is greyed out with
/// a note. A right-click hides such an item instead.
extension AgentItem {
  /// The several-row action this agent item is, if the multiple selection has it.
  var selectionAction: SelectionAction? {
    switch self {
    case .start: .start
    case .restart: .restart
    case .putToSleep: .pause
    case .stop: .stop
    case .delete: .delete
    default: nil
    }
  }
}

extension AppModel {
  /// Why a menu-bar item is greyed out: some selected row doesn't offer it.
  nonisolated static let notEveryRowNote = "Not every selected row can do this"
  /// Why a menu-bar item is greyed out: every row offers it, but none can do it now.
  nonisolated static let noneCanNowNote = "No selected row can do this now"

  // MARK: Selection actions

  /// The menu-bar item for `action` is enabled: every selected row offers it, and some
  /// row can do it now.
  func menuBarCan(_ action: SelectionAction) -> Bool {
    let targets = selectedTargets
    return commonActions(for: targets).contains(action)
      && isSelectionActionEnabled(action, on: targets)
  }

  /// Why the menu-bar item for `action` is greyed out; nil when it is enabled, or when no
  /// row is selected.
  func menuBarNote(_ action: SelectionAction) -> String? {
    let targets = selectedTargets
    guard !targets.isEmpty else { return nil }
    if !commonActions(for: targets).contains(action) { return Self.notEveryRowNote }
    return isSelectionActionEnabled(action, on: targets) ? nil : Self.noneCanNowNote
  }

  /// What File › Move to Bin does on the selected rows (macs-15): bins their files or
  /// folders, else their agents, after a question (was Agent › Move Agent to Bin…).
  var menuBarBinAction: SelectionAction {
    !menuBarCan(SelectionAction.moveToBin) && menuBarCan(SelectionAction.delete) ? .delete : .moveToBin
  }

  /// Does `action` on every selected row, as a several-row right-click does: one question
  /// for the lot, and the failures reported together.
  func menuBarPerform(_ action: SelectionAction) {
    guard menuBarCan(action) else { return }
    performSelection(action, on: selectedTargets)
  }

  // MARK: Agent items

  /// The selected rows as agents, in the sidebar's order; nil when a row isn't an agent's.
  var selectedAgents: [AgentSubject]? {
    var agents: [AgentSubject] = []
    for target in selectedTargets {
      switch target {
      case .session(let id): agents.append(.session(id))
      // A file's row is its live attached agent's (103935); with none it isn't an agent's.
      case .viewer(let id):
        guard let agent = attachedAgentSubject(ofViewer: id) else { return nil }
        agents.append(agent)
      default: return nil
      }
    }
    return agents
  }

  /// The Agent menu's item is enabled on the selected rows. An item for one agent alone is
  /// greyed out; one the multiple selection has goes by its action; Wake, Stop After This
  /// Turn and Carry On need every row to offer them, and some row able to do them now.
  func menuBarCan(_ item: AgentItem) -> Bool {
    if item.needsOneAgent { return false }
    if let action = item.selectionAction { return menuBarCan(action) }
    guard let agents = selectedAgents, !agents.isEmpty,
      agents.allSatisfy({ offers(item, for: $0) })
    else { return false }
    return agents.contains { canDo(item, on: $0) }
  }

  /// Why the Agent menu's item is greyed out on the selected rows; nil when it is enabled.
  func menuBarNote(_ item: AgentItem) -> String? {
    if item.needsOneAgent { return Self.selectOneNote }
    if let action = item.selectionAction { return menuBarNote(action) }
    guard let agents = selectedAgents, !agents.isEmpty,
      agents.allSatisfy({ offers(item, for: $0) })
    else { return Self.notEveryRowNote }
    return agents.contains { canDo(item, on: $0) } ? nil : Self.noneCanNowNote
  }

  /// Does the Agent menu's item on every selected row that can take it now. Wake on agents
  /// other agents stopped warns once for them all (`confirmLift`; macs-10).
  func menuBarPerform(
    _ item: AgentItem,
    confirmLift: @MainActor (StopLiftQuestion) -> Bool = { confirmModal($0) }
  ) {
    guard menuBarCan(item) else { return }
    if let action = item.selectionAction {
      menuBarPerform(action)
      return
    }
    let agents = (selectedAgents ?? []).filter { canDo(item, on: $0) }
    if let verb = StopLiftVerb(item) {
      guard confirmStopLift(verb, on: agents, confirm: confirmLift).proceed else { return }
    }
    for agent in agents {
      perform(item, on: agent, confirmLift: { _ in true })
    }
  }

  // MARK: Sleep Idle Agents

  /// The selected microspaces, in the sidebar's order: Sleep Idle Agents acts on
  /// these when there are any, else on every window.
  var selectedMicrospaceIDs: [MicroSpace.ID] {
    selectedTargets.compactMap { target in
      if case .microspace(let id) = target { id } else { nil }
    }
  }
}
