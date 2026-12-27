import Foundation
import MicroProtocol
import Testing
import MacsTestSupport

@testable import fx_macroscope
import MacsModel
@testable import MacsTerminal

/// Protocol sessions (MICA over the JSONL protocol, drawn as a transcript): how they
/// launch, open, save, reopen as the other kind, and how their pane speaks to the app.
@MainActor
struct ProtocolSessionTests {
  let factory = FakeSessionPaneFactory()
  let model: AppModel
  let wsA = URL(fileURLWithPath: "/tmp/ws-a")
  let host = SSHHost(name: "laptop", destination: "user@laptop.local")

  init() {
    model = AppModel(factory: factory, validate: { .success($0) })
  }

  private var store: MicroSpaceStore { model.store }

  // MARK: Launching

  @Test func aLocalProtocolSessionRunsMICAWithServe() {
    let cmd = LaunchCommand.session(
      .microAgent, in: MicroSpace(url: wsA),
      resume: .init(conversation: "dev-docs"))
    #expect(cmd.executable == "/bin/zsh")
    #expect(
      cmd.arguments == [
        "-l", "-i", "-c", #"exec fx-microharness "$1""#, "zsh", "dev-docs",
      ])
  }

  @Test func aRemoteProtocolSessionUsesPipesNotATTY() {
    let cmd = LaunchCommand.session(
      .microAgent, in: MicroSpace(host: host, path: "/srv/x"))
    #expect(Array(cmd.arguments.prefix(3)) == ["-T", "-o", "BatchMode=yes"])
    #expect(!cmd.arguments.contains("-tt"))
    #expect(
      cmd.arguments.last
        == #"cd '/srv/x' && exec "$SHELL" -l -i -c 'exec fx-microharness "$1"' sh '-'"#)
  }

  // MARK: Opening

  @Test func newProtocolSessionMakesAProtocolPane() throws {
    model.openMicroSpace(at: wsA)
    let id = try #require(model.newSessionInCurrentMicroSpace())
    #expect(factory.made.count == 2, "each MICA session has its pane")
    #expect(store.session(id) != nil)
    #expect(factory.made[1].started.first?.arguments[3] == #"exec fx-microharness "$1""#)
  }

  // MARK: Cores

  /// One kind of agent session (v1.38.0): MACS never picks a core. A new conversation
  /// runs on MICA's configured one, and `/provider claude-code` moves it.
  @Test func aNewAgentSessionLeavesTheCoreToMICA() throws {
    model.openMicroSpace(at: wsA)
    _ = try #require(model.newSessionInCurrentMicroSpace())
    #expect(factory.made[1].started.first?.arguments[3] == #"exec fx-microharness "$1""#)
    let remote = LaunchCommand.session(.microAgent, in: MicroSpace(host: host, path: "/srv/x"))
    #expect(remote.arguments.last?.contains("--core") == false)
  }

  // MARK: The pane's events

  /// The pane's activity statements: each MicaActivity as the title-vocabulary enum
  /// the rows read, nil passing through (no statement yet).
  @Test func theWireActivityMapsOntoTheTitleVocabulary() {
    #expect(TitleActivity(.working) == .working)
    #expect(TitleActivity(.idle) == .idle)
    #expect(TitleActivity(.question) == .waiting)
    #expect(TitleActivity(.approval) == .approval)
    #expect(TitleActivity(.away) == .paused)
    #expect(TitleActivity(nil) == nil)
    #expect(TitleActivity(.working)?.wire == .working)
    #expect(TitleActivity(.question)?.wire == .question)
    #expect(TitleActivity(.approval)?.wire == .approval)
    #expect(TitleActivity(nil)?.wire == nil)
  }

  /// A sidebar click embeds the pane's view, which asks the transcript for focus; the
  /// composer and card views watch the same bump. The analogue of a terminal pane
  /// becoming first responder on embed.
  @Test func anEmbedRequestsFocusThroughTheTranscript() {
    let pane = ProtocolPane(activityInterval: 3600)
    #expect(pane.transcript.focusRequest == 0)
    pane.viewDidEmbed()
    #expect(pane.transcript.focusRequest == 1)
    pane.viewDidEmbed()
    #expect(pane.transcript.focusRequest == 2)
  }

  @Test func protocolOutputsBecomeTheEventsTheAppTracks() {
    let pane = ProtocolPane(activityInterval: 3600)
    var events: [SessionEvent] = []
    pane.onEvent = { events.append($0) }
    pane.transcript.started()
    pane.receive(.message(.conversationChanged(id: "dev-docs")))
    pane.receive(.message(.title(activity: .idle)))
    pane.receive(.message(.title(activity: .idle)))
    pane.receive(.message(.title(activity: .working)))
    pane.receive(.message(.approve(command: "git push", detail: "")))
    pane.decide("y")
    pane.receive(.message(.reply(request: "Which branch?")))
    pane.receive(.exited(0))
    // Activity is stated directly now, as the enum the transcript decoded: the title
    // events for the two protocol states, the gates for the asks, and no more
    // composed "🛑 dev-docs" strings for the store to re-parse.
    #expect(
      events == [
        .conversationChanged("dev-docs"), .output,
        .activityChanged(.idle),
        .activityChanged(.working),
        .notificationReceived(title: "", body: "approve? git push"),
        .activityChanged(.approval),
        // The answer, for the attention log (110859); no ask id on a plain gate.
        .approvalClicked(answer: "y", ask: nil),
        .activityChanged(.working),
        .notificationReceived(title: "", body: "question: Which branch?"),
        .activityChanged(.question),
        .exited(code: 0),
      ])
    #expect(!pane.isRunning)
  }

  @Test func aRefusedStartIsNotedAndReported() {
    let pane = ProtocolPane(activityInterval: 3600)
    var events: [SessionEvent] = []
    pane.onEvent = { events.append($0) }
    pane.transcript.started()
    pane.receive(.diagnostic("error: rule a.md is defined at two levels"))
    pane.receive(.diagnostic("hint: try --safe-mode"))
    pane.receive(.exited(1))
    #expect(events.contains(.startRefused("rule a.md is defined at two levels")))
    #expect(events.last == .exited(code: 1))
    #expect(
      pane.transcript.entries.map(\.content)
        .contains(.status(StartRefusal.note("rule a.md is defined at two levels"))))
  }

  @Test func anExitAfterTheStartIsNoRefusal() {
    let pane = ProtocolPane(activityInterval: 3600)
    var events: [SessionEvent] = []
    pane.onEvent = { events.append($0) }
    pane.transcript.started()
    pane.receive(.message(.conversationChanged(id: "dev-docs")))
    pane.receive(.diagnostic("error: lost the provider"))
    pane.receive(.exited(1))
    #expect(!events.contains(.startRefused("lost the provider")))
  }

  @Test func theAppTreatsAProtocolPaneLikeATerminal() throws {
    let notifier = FakeAttentionNotifier()
    notifier.isAppActive = false
    let model = AppModel(factory: factory, validate: { .success($0) }, notifier: notifier)
    model.openMicroSpace(at: wsA)
    let id = try #require(model.store.selectedSessionID)
    let pane = factory.made[0]
    // ProtocolPane's order for an approval: the gate note, then the statement.
    pane.emit(.activityChanged(.working))
    pane.emit(.notificationReceived(title: "", body: "approve? git push"))
    pane.emit(.activityChanged(.approval))
    let session = try #require(model.store.session(id))
    #expect(session.activity == .approval)
    #expect(session.conversationID == nil, "display-only titles carry no conversation")
    #expect(session.lastNotification == "approve? git push")
    #expect(session.needsAttention)
    #expect(notifier.notified.last?.body == "approve? git push")
  }

  /// The honest-activity guarantee: the enum the pane stated is what the row reads,
  /// with no composed title in between to re-parse — and an answered ask settles the
  /// attention episode exactly as the title path did.
  @Test func theStoreCarriesTheStatedActivityEndToEnd() throws {
    let model = AppModel(factory: factory, validate: { .success($0) })
    model.openMicroSpace(at: wsA)
    let id = try #require(model.store.selectedSessionID)
    let pane = factory.made[0]
    pane.emit(.activityChanged(.working))
    #expect(model.store.session(id)?.activity == .working)
    pane.emit(.activityChanged(.approval))
    #expect(model.store.session(id)?.activity == .approval)
    pane.emit(.activityChanged(.working))
    #expect(model.store.session(id)?.activity == .working)
    #expect(model.store.session(id)?.needsAttention == false, "the ask closed")
    // The idle bug that named this item: a stated idle is NOT lost to a title
    // template that paints a stale ❓ — the enum is the whole truth now.
    pane.emit(.activityChanged(.idle))
    #expect(model.store.session(id)?.activity == .idle)
    #expect(model.store.session(id)?.title == Session.newAgentName, "no title was ever composed")
  }

  /// Item 20261026204045's diagnosis ("rows say Running even when idle"): a real
  /// ProtocolPane fed MICA's wire, read as the row and the phone read it. Idle is never
  /// lost: MICA's `title` idle before each prompt reaches the row. It is *labelled*
  /// "Idle" (`SessionRowPresentation`'s table, `.running` for the phone) — the word,
  /// not a stuck state, is what the human saw.
  @Test func theRowWordFollowsMICAThroughATurn() throws {
    // The session is the fake factory's (no launch to fail); its events come from a
    // real ProtocolPane, wired to the app as the pane's own would be.
    model.openMicroSpace(at: wsA)
    let id = try #require(store.selectedSessionID)
    let pane = ProtocolPane(activityInterval: 3600)
    pane.onEvent = { [model] in model.handle($0, from: id) }
    pane.transcript.started()
    func row() -> String {
      guard let session = model.store.session(id) else { return "gone" }
      return SessionRowPresentation(session).stateLabel
    }
    let prompt = MicaMessage.testPrompt()

    #expect(row() == "Starting")
    pane.receive(.message(.title(activity: .idle)))
    pane.receive(.message(prompt))
    #expect(row() == "Idle", "idle at the prompt reads Idle")
    pane.receive(.message(.title(activity: .working)))
    #expect(row() == "Working")
    pane.receive(.message(.approve(command: "git push", detail: "")))
    #expect(row() == "Needs approval")
    pane.send("y\r")  // no MICA process: nothing is written, but the gate is answered
    #expect(row() == "Working", "answered: back to the turn's working")
    pane.receive(.message(.title(activity: .idle)))
    pane.receive(.message(prompt))
    #expect(row() == "Idle", "the turn's end clears Working")
    pane.receive(.message(.title(activity: .away)))
    #expect(row() == "Asleep")
    pane.receive(.message(.title(activity: .working)))
    #expect(row() == "Working")
    pane.receive(.exited(0))
    #expect(row() == "Exited", "an exit mid-turn doesn't leave Working behind")
  }

  @Test func thePhonesKeystrokesAnswerTheTranscriptsGate() {
    let pane = ProtocolPane()
    pane.transcript.started()
    pane.receive(.message(.approve(command: "x", detail: "")))
    pane.send("y\r")  // no session: nothing is written, but the gate is answered
    #expect(pane.transcript.gate == nil)
    #expect(pane.transcript.entries.last?.content == .decision("Approved"))
  }

  // MARK: Composer history (the composer's ↑/↓ walk)

  private func panewithPromptGate() -> ProtocolPane {
    let pane = ProtocolPane()
    pane.transcript.started()
    pane.receive(.message(.testPrompt()))
    return pane
  }

  /// MICA reopens the gate with a fresh `.prompt` line after every turn — without it a
  /// second submit finds no open gate (and files nothing), which is the real shape.
  private func reopenPrompt(_ pane: ProtocolPane) {
    pane.receive(.message(.testPrompt()))
  }

  @Test func submittedMessagesAreFiledForTheWalk() {
    let pane = panewithPromptGate()
    pane.submit("first")
    reopenPrompt(pane)
    pane.submit("second")
    #expect(pane.history == ["first", "second"])
    #expect(pane.historyIndex == nil, "a send leaves the walk")
  }

  @Test func emptyAndNonPromptSendsAreNotFiled() {
    let pane = panewithPromptGate()
    pane.submit("   ")
    #expect(pane.history.isEmpty, "whitespace-only is not a message")
    let other = ProtocolPane()
    other.transcript.started()
    other.receive(.message(.approve(command: "x", detail: "")))
    other.submit("approved")
    #expect(other.history.isEmpty, "a decision is not a composed message")
  }

  @Test func theWalkEntersAtTheNewestAndStepsBothWays() {
    let pane = panewithPromptGate()
    pane.submit("first")
    reopenPrompt(pane)
    pane.submit("second")
    #expect(pane.walkHistory(up: true) == "second", "first ↑ shows the newest")
    #expect(pane.walkHistory(up: true) == "first")
    #expect(pane.walkHistory(up: true) == "first", "holding at the oldest")
    #expect(pane.walkHistory(up: false) == "second", "↓ steps back forward")
    #expect(pane.walkHistory(up: false) == "", "↓ past the newest lands on the (empty) draft")
    #expect(pane.historyIndex == nil, "the walk is over")
    #expect(pane.walkHistory(up: false) == nil, "↓ with no walk belongs to the field")
  }

  /// The composer as the view drives it: every text it shows is mirrored into
  /// `pane.draft` (onChange(of: text)), so a key's returned text lands there too.
  private func press(_ up: Bool, on pane: ProtocolPane) -> String? {
    let shown = pane.walkHistory(up: up)
    if let shown { pane.draft = shown }
    return shown
  }

  /// The human, 6 Nov: ↑ while typing a new message brought back history, and ↓ never
  /// returned to the half-typed one. The draft is the walk's bottom entry, unchanged.
  @Test func aHalfTypedDraftComesBackUnchangedAfterTheWalk() {
    let pane = panewithPromptGate()
    pane.submit("first")
    reopenPrompt(pane)
    pane.submit("second")
    pane.draft = "half-typed\nsecond line"
    #expect(press(true, on: pane) == "second")
    #expect(press(true, on: pane) == "first")
    #expect(press(false, on: pane) == "second")
    #expect(press(false, on: pane) == "half-typed\nsecond line", "home to the draft")
    #expect(pane.draft == "half-typed\nsecond line")
    #expect(pane.draftBeforeWalk == nil)

    // Editing an entry mid-walk changes neither the history nor the draft set aside.
    #expect(press(true, on: pane) == "second")
    pane.draft = "second, edited"
    #expect(press(false, on: pane) == "half-typed\nsecond line")
    #expect(pane.history == ["first", "second"])
  }

  @Test func aNewWalkSetsAsideTheDraftAsItIsThen() {
    let pane = panewithPromptGate()
    pane.submit("sent")
    pane.draft = "one"
    #expect(press(true, on: pane) == "sent")
    #expect(press(false, on: pane) == "one")
    pane.draft = "one, then more"
    #expect(press(true, on: pane) == "sent")
    #expect(press(false, on: pane) == "one, then more")
  }

  @Test func leavingTheWalkAnyOtherWayDropsTheSetAsideDraft() {
    let pane = panewithPromptGate()
    pane.submit("sent")
    pane.draft = "draft"
    #expect(press(true, on: pane) == "sent")
    pane.historyIndex = nil
    #expect(pane.draftBeforeWalk == nil)
  }

  @Test func theWalkIsPerPaneAndSurvivesNothing() {
    let pane = panewithPromptGate()
    pane.submit("kept while the session lives")
    pane.start(LaunchCommand.microAgent(in: wsA))  // a restart resets the walk position
    #expect(pane.historyIndex == nil, "the walk position dies with the session")
    #expect(
      pane.history == ["kept while the session lives"],
      "the history itself is the pane's, in memory only")
  }

  @Test func anEmptyHistoryLeavesArrowsToTheField() {
    let pane = panewithPromptGate()
    #expect(pane.walkHistory(up: true) == nil)
    #expect(pane.walkHistory(up: false) == nil)
  }

  @Test func theHistoryTextIsThePhonesViewAndAResetClearsIt() {
    let pane = ProtocolPane()
    pane.receive(.message(.answer(text: "fresh answer")))
    #expect(pane.historyText?.contains("fresh answer") == true)
    pane.reset()
    #expect(pane.transcript.entries.isEmpty)
  }

  @Test func aMissingExecutableFailsToStart() {
    let pane = ProtocolPane()
    var events: [SessionEvent] = []
    pane.onEvent = { events.append($0) }
    pane.start(
      LaunchCommand(
        executable: "/nonexistent/zsh", arguments: [], environment: [:],
        currentDirectory: URL(fileURLWithPath: "/tmp")))
    guard case .failedToStart = events.first else {
      Issue.record("expected failedToStart, got \(events)")
      return
    }
    #expect(!pane.isRunning)
  }

  // MARK: The mid-turn message queue

  /// A pane mid-turn: started, and MICA visibly working (no prompt gate open).
  private func workingPane() -> ProtocolPane {
    let pane = ProtocolPane()
    pane.transcript.started()
    pane.receive(.message(.toolBanner(name: "RUN SHELL", args: "sleep 30", attention: .stop)))
    return pane
  }

  /// MICA files a sent message and sends it back as an `entry`, which draws it.
  private func filed(_ pane: ProtocolPane, _ seq: Int, _ text: String) {
    pane.receive(.message(.entry(MicaRecordEntry(seq: seq, at: "t", body: .user(text: text)))))
  }

  @Test func aMidTurnSendParksInTheQueueAndDrainsAtTheNextPrompt() {
    let pane = workingPane()
    #expect(pane.transcript.enqueue("do the thing"))
    #expect(pane.transcript.queuedMessages == ["do the thing"])

    // The turn ends: MICA's fresh prompt drains the head — through the ordinary
    // submit path, so the message is a submission entry and lands in the history.
    reopenPrompt(pane)
    #expect(pane.transcript.queuedMessages.isEmpty)
    filed(pane, 1, "do the thing")
    #expect(pane.transcript.entries.last?.content == .submission("do the thing"))
    #expect(submissions(pane, "do the thing") == 1, "the drained line's row, once (153645)")
    #expect(pane.history == ["do the thing"])
  }

  /// Item 153645: a line sent at the prompt draws at once (scopekit), and the harness's echo
  /// of it claims that row rather than drawing a second.
  @Test func aSentLineDrawsAtOnceAndItsEchoAddsNoSecondRow() {
    let pane = panewithPromptGate()
    pane.submit("hello")
    #expect(submissions(pane, "hello") == 1, "drawn at once")
    filed(pane, 1, "hello")
    #expect(submissions(pane, "hello") == 1, "the echo claims the row")
    #expect(pane.transcript.pendingSubmissionRows.isEmpty)
  }

  /// Item 112602: a sent line whose session ends before the harness files it is marked
  /// "Not sent"; a filed one is not, and neither is one still in flight.
  @Test func aLineNeverFiledShowsAsUnsentOnceItsSessionEnds() throws {
    let pane = panewithPromptGate()
    pane.submit("filed")
    filed(pane, 1, "filed")
    reopenPrompt(pane)
    pane.submit("lost")
    let filedRow = try #require(pane.transcript.entries.first { $0.content == .submission("filed") })
    let lostRow = try #require(pane.transcript.entries.first { $0.content == .submission("lost") })
    #expect(!StaticRowFactory.inputs(for: lostRow, in: pane).notSent, "still in flight")
    pane.receive(.exited(0))
    #expect(StaticRowFactory.inputs(for: lostRow, in: pane).notSent)
    #expect(!StaticRowFactory.inputs(for: filedRow, in: pane).notSent)
    pane.reset()
    #expect(pane.unsent.rows.isEmpty)
  }

  /// Item 112602: a mark goes once its row is no longer pending: a late echo claims it, or a
  /// refusal drops it.
  @Test func anUnsentMarkGoesWhenItsLineIsFiledOrRefusedAfterAll() throws {
    for refusal in [false, true] {
      let pane = panewithPromptGate()
      pane.submit("lost")
      let row = try #require(pane.transcript.entries.first { $0.content == .submission("lost") })
      pane.receive(.exited(0))
      #expect(pane.unsent.rows == [row.id])
      if refusal {
        pane.receive(.refused(.line("lost"), message: "no session"))
      } else {
        filed(pane, 1, "lost")
      }
      #expect(pane.unsent.rows.isEmpty, refusal ? "refused" : "filed late")
    }
  }

  /// Item 112602: a new conversation before the echo leaves the line unfiled too.
  @Test func aLineSentBeforeANewConversationShowsAsUnsent() throws {
    let pane = panewithPromptGate()
    pane.submit("lost")
    let row = try #require(pane.transcript.entries.first { $0.content == .submission("lost") })
    pane.receive(.message(.conversationDivider(id: "c2", fresh: true)))
    #expect(StaticRowFactory.inputs(for: row, in: pane).notSent)
  }

  private func submissions(_ pane: ProtocolPane, _ text: String) -> Int {
    pane.transcript.entries.filter { $0.content == .submission(text) }.count
  }

  @Test func oneMessageDrainsPerReturnedPrompt() {
    let pane = workingPane()
    pane.transcript.enqueue("first")
    pane.transcript.enqueue("second")

    reopenPrompt(pane)
    #expect(pane.transcript.queuedMessages == ["second"], "the head only — MICA works it as its own turn")
    filed(pane, 1, "first")
    #expect(pane.transcript.entries.last?.content == .submission("first"))

    reopenPrompt(pane)
    #expect(pane.transcript.queuedMessages.isEmpty)
    filed(pane, 2, "second")
    #expect(pane.transcript.entries.last?.content == .submission("second"))
  }

  @Test func enqueueRefusesAtThePromptAndForAnEndedSession() {
    let pane = panewithPromptGate()
    #expect(!pane.transcript.enqueue("now"), "at the prompt: send it, don't queue it")

    let ended = workingPane()
    ended.receive(.exited(0))
    #expect(!ended.transcript.enqueue("too late"))
    #expect(ended.transcript.queuedMessages.isEmpty, "exit clears the queue")
  }

  @Test func anEnqueuedMessageSurvivesOrdinaryTurnTraffic() {
    let pane = workingPane()
    pane.transcript.enqueue("queued")
    // The turn's ordinary traffic (title updates) must not disturb the queue.
    pane.receive(.message(.title(activity: .idle)))
    #expect(pane.transcript.queuedMessages == ["queued"])
  }

  @Test func recallingTheHeadReturnsItToTheComposerUnfiled() {
    let pane = workingPane()
    pane.transcript.enqueue("first")
    pane.transcript.enqueue("second")

    #expect(pane.transcript.recallQueuedHead() == "first")
    #expect(pane.transcript.queuedMessages == ["second"])
    reopenPrompt(pane)
    #expect(pane.history == ["second"], "only the drained message files — the recalled one never does")
    filed(pane, 1, "second")
    #expect(pane.transcript.entries.last?.content == .submission("second"))
    #expect(!pane.transcript.entries.contains { $0.content == .submission("first") })
  }

  @Test func anArbitraryQueuedMessageCanBeRemoved() {
    let pane = workingPane()
    pane.transcript.enqueue("first")
    pane.transcript.enqueue("second")
    pane.transcript.enqueue("third")

    #expect(pane.transcript.removeQueued(at: 1) == "second")
    #expect(pane.transcript.queuedMessages == ["first", "third"])
    #expect(pane.transcript.removeQueued(at: 9) == nil)
  }
}

/// Real protocol panes. Their launches fail (the test's launch command can't run), so
/// they are fed by hand.
@MainActor
final class ProtocolPaneFactory: SessionPaneFactory {
  func makePane() -> SessionPane { ProtocolPane(activityInterval: 3600) }
}

/// A real stand-in MICA through a real `ProtocolPane`: the pipes, the main-queue hop and
/// the events, end to end. The stand-in is the MicroProtocol package's fixture script, run
/// by python3 — a real process, so outside the sandbox like the PTY tests.
@MainActor
@Suite(.enabled(if: outsideTestsEnabled, "spawns a stand-in MICA; run via swift-test-outside"))
struct ProtocolPaneProcessTests {
  /// A copy of fx-scopekit's `Tests/MicroProtocolTests/Fixtures/stand-in-mica.py`, kept here so
  /// the GitHub runner needs no sibling checkout; `scripts/tests/test_fixture_copies.py` fails
  /// when the two differ.
  private func standIn() -> URL {
    URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .appendingPathComponent("Fixtures/stand-in-mica.py")
  }

  private func waitFor(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<500 {
      if condition() { return true }
      try? await Task.sleep(for: .milliseconds(20))
    }
    return condition()
  }

  @Test func aTurnRunsThroughTheStandIn() async throws {
    let pane = ProtocolPane(activityInterval: 0)
    var events: [SessionEvent] = []
    pane.onEvent = { events.append($0) }
    pane.start(
      LaunchCommand(
        executable: "/usr/bin/env", arguments: ["python3", standIn().path],
        environment: ProcessInfo.processInfo.environment,
        currentDirectory: FileManager.default.temporaryDirectory))
    #expect(await waitFor { pane.transcript.gate == .prompt })
    #expect(events.contains(.conversationChanged("c-1")))
    #expect(events.contains(.activityChanged(.idle)), "idle at the prompt, not an ask (v1.18.6)")
    #expect(pane.transcript.micaVersion == "0.0.0-stand-in")

    pane.submit("hello")
    #expect(
      await waitFor {
        pane.transcript.entries.contains { $0.content == .answer("you said: hello") }
      })
    pane.submit("approve me")
    #expect(await waitFor { pane.transcript.gateNote == "approve? git push" })
    #expect(events.contains(.activityChanged(.approval)), "the approval shows on the row")
    pane.decide("y")
    #expect(
      await waitFor { pane.transcript.entries.contains { $0.content == .answer("decision: y") } })
    // A real `$$` line through the human's zsh (so ~/.zshrc may add output of its own).
    pane.submit("$$echo hi")
    #expect(
      await waitFor {
        pane.transcript.entries.contains {
          if case .shell("echo hi", true, let output, 0) = $0.content {
            output.hasSuffix("hi\n")
          } else {
            false
          }
        }
      })
    #expect(
      await waitFor {
        pane.transcript.entries.contains {
          if case .notice(let text, _, _) = $0.content {
            text.hasPrefix("[client ran: echo hi, code 0, output ")
          } else {
            false
          }
        }
      }, "MICA got the run")

    pane.terminate()
    #expect(await waitFor { !pane.isRunning })
    #expect(events.last == .exited(code: 0))
  }

  /// The shell gate end to end: the pane runs the line (a stand-in run here) and
  /// answers MICA's `shell` gate with it; MICA (the stand-in) runs nothing itself.
  /// fx-microprotocol 1.65.0: a gate with a `cwd` runs the line there with a report, and
  /// the answer carries where its shell finished.
  @Test func aShellGatesDirectoryRunsTheLineThereAndComesBackInTheAnswer() async throws {
    let pane = ProtocolPane(activityInterval: 0)
    let runs = FakeShellEscapes()
    pane.startEscape = runs.start
    let directory = FileManager.default.temporaryDirectory
    var environment = ProcessInfo.processInfo.environment
    environment["MICA_STANDIN_CWD"] = "docs"
    pane.start(
      LaunchCommand(
        executable: "/usr/bin/env", arguments: ["python3", standIn().path],
        environment: environment, currentDirectory: directory))
    #expect(await waitFor { pane.transcript.gate == .prompt })

    pane.submit("$cd fixtures")
    #expect(await waitFor { runs.started.count == 1 })
    let run = try #require(runs.started.first)
    let marker = try #require(run.reportMarker)
    #expect(run.command.arguments[2] == LaunchCommand.reportingScript(marker: marker))
    runs.deliver(.finished(output: "", code: 0, report: "/w/ms/docs/fixtures\0/w/ms"))
    #expect(
      await waitFor {
        pane.transcript.entries.contains {
          $0.content == .notice("[client ran: cd fixtures, code 0, output '', cwd docs/fixtures]", .plain)
        }
      }, "MICA got where the shell finished")

    pane.terminate()
    #expect(await waitFor { !pane.isRunning })
  }

  @Test func aShellGateIsAnsweredWithThePanesRun() async throws {
    let pane = ProtocolPane(activityInterval: 0)
    let runs = FakeShellEscapes()
    pane.startEscape = runs.start
    let directory = FileManager.default.temporaryDirectory
    pane.start(
      LaunchCommand(
        executable: "/usr/bin/env", arguments: ["python3", standIn().path],
        environment: ProcessInfo.processInfo.environment, currentDirectory: directory))
    #expect(await waitFor { pane.transcript.gate == .prompt })

    pane.submit("$echo hi")
    #expect(await waitFor { runs.started.count == 1 })
    let marker = try #require(runs.started.first?.reportMarker, "every gate carries a directory")
    #expect(
      runs.started.first?.command.arguments
        == ["+m", "-ic", LaunchCommand.reportingScript(marker: marker), "zsh", "echo hi", directory.path])
    #expect(runs.started.first?.command.currentDirectory == directory)
    runs.deliver(.output("hi\n"))
    runs.deliver(.finished(output: "hi\n", code: 0))
    #expect(
      await waitFor {
        pane.transcript.entries.contains {
          $0.content == .notice("[client ran: echo hi, code 0, output 'hi\\n']", .plain)
        }
      }, "MICA got the run")
    #expect(
      pane.transcript.entries.contains {
        $0.content == .shell(command: "echo hi", shared: false, output: "hi\n", code: 0)
      })
    #expect(await waitFor { pane.transcript.gate == .prompt })

    pane.terminate()
    #expect(await waitFor { !pane.isRunning })
  }
}
