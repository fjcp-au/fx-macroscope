import Foundation
import MacsModel

/// The stops a close's wait sets (Close When Their Turns End, item 040533): Stop After This
/// Turn for each active agent of the macrospace with no stop on it yet (a mid-turn one stops
/// once its current tool call ends, an idle one at once), so none starts a turn from mail while the wait
/// runs. It keeps the agents it stopped, and lifts only those.
@MainActor
final class CloseStops {
  struct Agent: Equatable {
    let subject: AgentSubject
    /// Its `CODE/STAMP` address, kept: an agent gone inactive may have no row to ask.
    let address: String
  }

  /// The agents this wait stopped, and no others.
  private(set) var stopped: [Agent] = []
  private let runs: @MainActor (AgentSubject) -> Bool
  private let carryOn: @MainActor (String) -> Void

  /// Stops each of `agents` that `canStop` (it runs and has no stop yet) and has an
  /// `address`; `runs` says whether a session still runs an agent, and `carryOn` lifts a stop.
  init(
    agents: [AgentSubject], canStop: (AgentSubject) -> Bool, address: (AgentSubject) -> String?,
    stop: (String) -> Void, runs: @escaping @MainActor (AgentSubject) -> Bool,
    carryOn: @escaping @MainActor (String) -> Void
  ) {
    self.runs = runs
    self.carryOn = carryOn
    for subject in agents where canStop(subject) {
      guard let address = address(subject) else { continue }
      stop(address)
      stopped.append(Agent(subject: subject, address: address))
    }
  }

  /// Cancel, or a quit during the wait: Carry On for every agent this wait stopped.
  func liftAll() { lift(stopped) }

  /// The close: Carry On for each agent this wait stopped that no session runs any more.
  /// The close's own Stop ends the others' sessions, and the harness drops a stop's mark
  /// then; an agent that went inactive keeps its mark, so without this it stays deaf to
  /// mail until the human's Carry On.
  func liftGone() { lift(stopped.filter { !runs($0.subject) }) }

  private func lift(_ agents: [Agent]) {
    stopped = []
    for agent in agents { carryOn(agent.address) }
  }
}

extension AppModel {
  /// The agents a close would stop: every agent session that runs, here or unwatched, an
  /// agent attached to a file among them (`agentRuns`).
  func activeAgentSubjects() -> [AgentSubject] {
    store.sessions.filter { $0.kind == .microAgent }.map { AgentSubject.session($0.id) }
      .filter { agentRuns($0) }
  }

  /// Whether a close leaves the agent running: it stays awake (the cup) or is standing, so
  /// the next harness resumes it, as after a quit (081024, 175802). Read from the row's
  /// flag, else the harness's summary of its session (watched, or the run of an unwatched
  /// one): `WindowHarness.closeSpares`.
  func closeLeavesAwake(_ subject: AgentSubject) -> Bool {
    guard case .session(let id) = subject, let row = store.session(id) else { return false }
    if row.showsStaysAwake { return true }
    guard let session = harnessSessionID(of: row) else { return false }
    return windowHarness?.closeSpares(session) == true
  }

  /// Stops this macrospace's active agents after their turns, for a close's wait, except
  /// the kept-awake and standing ones: a close doesn't stop those, so the wait neither
  /// stops them nor waits for their turns.
  func stopAgentsForClose() -> CloseStops {
    CloseStops(
      agents: activeAgentSubjects().filter { !closeLeavesAwake($0) }, canStop: { canStopAfterTurn($0) },
      address: { controlAddress(of: $0) },
      stop: { [weak self] in self?.windowHarness?.stopAfterTurn(agent: $0) },
      runs: { [weak self] in self?.agentRuns($0) ?? false },
      carryOn: { [weak self] in self?.windowHarness?.carryOn(agent: $0) })
  }
}
