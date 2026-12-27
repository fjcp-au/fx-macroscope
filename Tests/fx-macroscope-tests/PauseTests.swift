import Foundation
import MicroProtocol
import Testing

@testable import fx_macroscope
import MacsModel

/// Pause (the human, 28 Oct): what three blank Enters at MICA's prompt do, from a menu —
/// one session, a microspace's inactive sessions, or every window's.
@MainActor
struct PauseTests {
  // MARK: The pane

  private static let prompt = MicaOutput.message(
    .testPrompt())

  /// A pane as MICA leaves it after a turn: an idle title, then a fresh prompt.
  private func idlePane() -> ProtocolPane {
    let pane = ProtocolPane()
    pane.transcript.started()
    pane.receive(.message(.title(activity: .idle)))
    pane.receive(Self.prompt)
    return pane
  }

  /// MICA's answer to a blank Enter with nothing to resend: a title, then the prompt.
  private func answerBlank(_ pane: ProtocolPane, activity: MicaActivity) {
    pane.receive(.message(.title(activity: activity)))
    pane.receive(Self.prompt)
  }

  @Test func pauseSendsBlankEntersUntilMICASaysAway() {
    let pane = idlePane()
    #expect(pane.canPause)
    #expect(pane.pause())
    #expect(pane.transcript.gate == nil, "the first blank went: the gate closed")
    #expect(pane.isPausing)

    answerBlank(pane, activity: .idle)
    #expect(pane.transcript.gate == nil, "the second blank went")
    answerBlank(pane, activity: .idle)
    #expect(pane.transcript.gate == nil, "the third blank went")
    #expect(!pane.isPausing, "three sent: nothing more owed")

    answerBlank(pane, activity: .away)
    #expect(pane.transcript.gate == .prompt, "paused: MICA waits at its prompt")
    #expect(pane.transcript.activity == .away)
    #expect(!pane.canPause, "already paused")
  }

  @Test func aPauseStopsEarlyWhenMICAIsAlreadyAway() {
    // The human had hit Enter twice already: MICA says away after the first blank.
    let pane = idlePane()
    pane.pause()
    answerBlank(pane, activity: .away)
    #expect(!pane.isPausing)
    #expect(pane.transcript.gate == .prompt, "no blank sent past the pause")
  }

  @Test func blankEntersFileNothing() {
    let pane = idlePane()
    pane.pause()
    answerBlank(pane, activity: .idle)
    #expect(pane.history.isEmpty, "a blank is no message for ↑/↓")
    #expect(!pane.transcript.entries.contains { if case .submission = $0.content { true } else { false } })
  }

  @Test func aResendStopsThePause() {
    // The last turn failed: MICA resends it on a blank Enter, so a turn's traffic
    // arrives instead of a bare prompt — the pause gives up rather than resend again.
    let pane = idlePane()
    pane.pause()
    pane.receive(.message(.thinkingDot))
    #expect(!pane.isPausing)
    pane.receive(.message(.answer(text: "retried")))
    answerBlank(pane, activity: .idle)
    #expect(pane.transcript.gate == .prompt, "no further blank after the resend")
  }

  @Test func onlyAnIdlePromptCanPause() {
    let working = ProtocolPane()
    working.transcript.started()
    working.receive(.message(.toolBanner(name: "RUN SHELL", args: "sleep 30", attention: .plain)))
    #expect(!working.canPause, "mid-turn")
    #expect(!working.pause())

    let asking = idlePane()
    asking.submit("go")
    asking.receive(.message(.approve(command: "rm -rf tmp", detail: "")))
    #expect(!asking.canPause, "an open approval is the human's to answer")

    let ended = idlePane()
    ended.receive(.exited(0))
    #expect(!ended.canPause)
  }

  @Test func theHumansOwnMessageEndsAPause() {
    let pane = idlePane()
    pane.pause()
    // The human types while a blank is in flight: his message ends the pause.
    _ = pane.submit("actually, one more thing")
    #expect(!pane.isPausing)
    answerBlank(pane, activity: .idle)
    #expect(pane.transcript.gate == .prompt, "the prompt is his, not another blank's")

    let fresh = idlePane()
    fresh.pause()
    answerBlank(fresh, activity: .idle)  // gate closed again by the second blank
    fresh.interrupt()
    #expect(!fresh.isPausing, "Stop ends a pause too")
  }

  @Test func aQueuedMessageEndsAPause() {
    let pane = idlePane()
    pane.pause()
    #expect(pane.transcript.enqueue("next thought"))
    answerBlank(pane, activity: .idle)
    #expect(!pane.isPausing)
    #expect(pane.transcript.queuedMessages.isEmpty, "the queue drained at the prompt instead")
    pane.receive(.message(.entry(MicaRecordEntry(seq: 1, at: "t", body: .user(text: "next thought")))))
    #expect(pane.transcript.entries.last?.content == .submission("next thought"), "as MICA filed it")
  }

  // MARK: The model: one session, a microspace, the macrospace

  private let wsA = URL(fileURLWithPath: "/tmp/pause-a")
  private let wsB = URL(fileURLWithPath: "/tmp/pause-b")

  /// A model whose sessions are real protocol panes that never launch MICA: the
  /// executable doesn't exist, so each start fails and the test drives the transcript.
  private func makeModel() -> AppModel {
    AppModel(
      factory: ProtocolPaneFactory(),
      launch: { _, microspace, _ in
        LaunchCommand(
          executable: "/nonexistent/fx-microharness", arguments: [], environment: [:],
          currentDirectory: microspace.url ?? URL(fileURLWithPath: "/tmp"))
      },
      validate: { .success($0) })
  }

  /// Brings a session's pane to MICA's idle prompt.
  private func idle(_ model: AppModel, _ id: Session.ID) throws {
    let pane = try #require(model.pane(for: id) as? ProtocolPane)
    pane.transcript.started()
    pane.receive(.message(.title(activity: .idle)))
    pane.receive(Self.prompt)
  }

  @Test func pausingOneSession() throws {
    let model = makeModel()
    model.openMicroSpace(at: wsA)
    let id = try #require(model.store.sessions(in: wsA.path).first?.id)
    #expect(!model.canPauseSession(id), "not at a prompt yet")
    #expect(!model.pauseSession(id))
    try idle(model, id)
    #expect(model.canPauseSession(id))
    #expect(model.pauseSession(id))
    #expect(!model.canPauseSession(id), "in flight")
  }

  @Test func pauseInactiveSessionsLeavesBusyOnesAlone() throws {
    let model = makeModel()
    model.openMicroSpace(at: wsA)
    let a1 = try #require(model.store.sessions(in: wsA.path).first?.id)
    let a2 = try #require(model.newSessionInCurrentMicroSpace())
    model.openMicroSpace(at: wsB)
    let b1 = try #require(model.store.sessions(in: wsB.path).first?.id)
    try idle(model, a1)
    try idle(model, b1)
    // a2 is mid-turn: started, no prompt.
    (model.pane(for: a2) as? ProtocolPane)?.transcript.started()

    #expect(model.inactiveSessionIDs(in: wsA.path) == [a1])
    #expect(Set(model.inactiveSessionIDs()) == [a1, b1])
    #expect(model.pauseInactiveSessions(in: wsA.path) == 1)
    #expect(model.inactiveSessionIDs() == [b1], "a1 is pausing; b1 is another microspace's")
    #expect(model.pauseInactiveSessions() == 1)
    #expect(model.inactiveSessionIDs().isEmpty)
  }

}
