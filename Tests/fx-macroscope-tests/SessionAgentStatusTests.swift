import Foundation
import MacroHarness
import MacsModel
import MacsSharedCore
import MacsTerminal
import MicroProtocol
import Testing

@testable import fx_macroscope

/// The agent and worker states (macs-1; fx-agents-arch's `docs/2026-12-01-agent-states-design.md`):
/// a row's Level 3 state, the fallback for an older maha, a shell's state, and the output
/// ticks that turn the shells' cogs (the review's F6).
@MainActor
@Suite("Session agent status")
struct SessionAgentStatusTests {
  private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

  private func session(_ state: Session.State, agentStatus: AgentStatus? = nil) -> Session {
    var s = Session(id: UUID(), microspaceID: "/Users/x/proj", ordinal: 1, createdAt: t0)
    s.state = state
    s.agentStatus = agentStatus
    return s
  }

  // MARK: The agent's state

  @Test func aRunningAgentTakesMahasStatus() {
    #expect(session(.running, agentStatus: .restarting).agentState == .restarting)
    #expect(session(.running, agentStatus: .exiting).agentState == .exiting)
    #expect(session(.starting, agentStatus: .hasQuestion).agentState == .hasQuestion)
  }

  @Test func aRunningAgentWithNoStatusAndNoActivityYetIsStarting() {
    #expect(session(.running).agentState == .starting, "104435: before the first title")
  }

  @Test func aRunningAgentWithNoStatusTakesTheFallback() {
    var plain = session(.running)
    plain.statedActivity = .idle
    #expect(plain.agentState == Session.agentState(plain.status))
    #expect(plain.agentState == .idle)
  }

  @Test func anUnwatchedRunTakesItsSummarysStatus() {
    var row = session(.inactive)
    row.harnessRun = Session.HarnessRun(session: "s1", status: .waiting, agentStatus: .needsApproval)
    #expect(row.agentState == .needsApproval)
    row.harnessRun = Session.HarnessRun(session: "s1", status: .waiting)
    #expect(row.agentState == Session.agentState(row.status), "an older maha: the fallback")
  }

  @Test func anEndedSessionIgnoresAStaleStatus() {
    let ended = session(.exited(code: 0), agentStatus: .waitingOnAI)
    #expect(ended.agentState == Session.agentState(ended.status))
  }

  @Test(arguments: [
    (Session.Status.inactive, AgentStatus.inactive),
    (.elsewhere, .activeElsewhere),
    (.starting, .starting),
    (.working, .waitingOnAI),
    (.waiting, .hasQuestion),
    (.approval, .needsApproval),
    (.paused, .asleep),
    (.limited(LimitStatus(kind: .window)), .pausedTillReset),
    (.limited(LimitStatus(kind: .credit)), .pausedForCredit),
    (.held(.pace), .pausedByPacer),
    (.held(.other("mail")), .idle),
    (.stopped, .stopped),
    (.running, .idle),
    (.failed, .failed),
  ])
  func theFallbackMapsEachStatus(status: Session.Status, expected: AgentStatus) {
    #expect(Session.agentState(status) == expected)
  }

  @Test func theFallbackReadsTheStopAndTheToolCall() {
    #expect(Session.agentState(.working, stopping: true) == .stopsAfterTurn)
    #expect(Session.agentState(.working, inToolCall: true) == .waitingOnWorker)
    #expect(
      Session.agentState(.exited(code: 2))
        == AgentStatus(noSession: SessionStatusKind(exitCode: 2)))
  }

  // MARK: A shell's state

  @Test func anAsleepShellHasTheAgentsMoonOnItsCog() {
    let asleep = ShellState.asleep
    #expect(asleep.displayName() == AgentStatus.asleep.name)
    #expect(asleep.look.shape == .cog)
    #expect(asleep.look.badge == AgentStatus.asleep.look().badge)
    #expect(asleep.worker == nil)
    #expect(ShellState.worker(.idle).worker == .idle)
  }

  /// 112110: the moon sits on a filled disc, and Paused by pacer is a bare turtle (no disc).
  @Test func theMoonHasADiscAndThePacersPauseIsABareTurtle() {
    #expect(AgentStatus.asleep.look().badge?.style == .disc)
    #expect(AgentStatus.asleep.look().badge?.symbol == "moon.fill")
    let turtle = AgentStatus.pausedByPacer.look().badge
    #expect(turtle?.style == .bare)
    #expect(turtle?.symbol == "tortoise.fill")
  }

  // MARK: Recording

  @Test func recordAgentStatusKeepsMahasStatus() {
    let store = MicroSpaceStore()
    let space = MicroSpace(url: URL(fileURLWithPath: "/tmp/macrospace/agent-status"))
    store.openMicroSpace(space)
    store.reconcile(
      space.id, with: [Conversation(id: "2026-12-01-100000+1100", lastActive: nil, lock: .free)])
    let id = store.sessions(in: space.id)[0].id
    store.recordAgentStatus(id, .hasQuestion)
    #expect(store.session(id)?.agentStatus == .hasQuestion)
    store.recordAgentStatus(id, nil)
    #expect(store.session(id)?.agentStatus == nil)
  }

  // MARK: Output ticks

  @Test func outputTicksTurnOnlyTheNamedWorkersShells() {
    let shells = FolderShells()
    shells.update([
      HarnessShell(name: "1", worker: "w1"), HarnessShell(name: "2", worker: "w2"),
      HarnessShell(name: "3"),
    ])
    shells.noteOutput(workers: ["w1"], at: t0)
    #expect(shells.outputAt == ["1": t0])
  }

  @Test func theModelPassesOutputTicksToItsAgentsShells() throws {
    let model = AppModel(
      factory: ProtocolPaneFactory(),
      launch: { _, microspace, _ in
        LaunchCommand(
          executable: "/nonexistent/fx-microharness", arguments: [], environment: [:],
          currentDirectory: microspace.url ?? URL(fileURLWithPath: "/tmp"))
      },
      validate: { .success($0) })
    let ws = URL(fileURLWithPath: "/tmp/agent-status-\(UUID())")
    model.openMicroSpace(at: ws)
    let id = try #require(model.store.sessions(in: ws.path).first?.id)
    let pane = try #require(model.pane(for: id) as? ProtocolPane)
    pane.shells.update([HarnessShell(name: "1", worker: "w1"), HarnessShell(name: "2")])
    model.noteShellOutput(workers: ["w1", "w9"], at: t0)
    #expect(pane.shells.outputAt == ["1": t0])
  }
}
