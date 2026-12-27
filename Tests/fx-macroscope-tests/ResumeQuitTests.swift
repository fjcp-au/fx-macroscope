import Foundation
import MacroHarness
import Testing

@testable import fx_macroscope
import MacsModel

/// Quit with agents mid-turn (fx-agents-arch's `docs/2026-12-06-quit-and-close-when-turns-end-design.md`):
/// the one question, naming each macrospace, and its answers; no question when nothing is
/// mid-turn; and the bounded wait of Quit When Their Turns End.
@MainActor
struct ResumeQuitTests {
  typealias FakeConnection = WindowHarnessTests.FakeConnection

  private final class Made { var value: [FakeConnection] = [] }

  private static let hello =
    #"{"type":"hello","protocol":1,"version":"0.8.1","kinds":["agent","mover","terminal"],"root":"/tmp/resume-quit","client":1}"#

  static func agent(
    _ session: String, at location: String, state: String, title: String? = nil,
    staysAwake: Bool = false
  ) -> String {
    let titled = (title.map { #""title":"\#($0)","# } ?? "") + (staysAwake ? #""stay_awake":true,"# : "")
    return
      #"{"session":"\#(session)","kind":"agent","location":"\#(location)","watchers":0,"pid":4400,"summary":{"state":"\#(state)",\#(titled)"conversation":"2026-11-07-101010+1100"}}"#
  }

  /// A file session (`editor` or `viewer`) on `path` in the microspace at `microspace`,
  /// its agent awake in `agentState`, or asleep when nil.
  private static func file(
    _ session: String, kind: String, path: String, in microspace: String, agentState: String?
  ) -> String {
    let agent =
      agentState.map { #""agent":"awake","agent_summary":{"state":"\#($0)"}"# }
      ?? #""agent":"asleep""#
    return
      #"{"session":"\#(session)","kind":"\#(kind)","location":"\#(microspace)/docs","watchers":0,"pid":4400,"summary":{"path":"\#(path)","microspace":"\#(microspace)","state":"ok",\#(agent)}}"#
  }

  /// A started harness that lists `agents` (JSON objects).
  private func harness(agents: [String]) async throws -> WindowHarness {
    let made = Made()
    let harness = WindowHarness(root: URL(fileURLWithPath: "/tmp/resume-quit")) { _, deliver in
      let connection = FakeConnection(deliver: deliver)
      made.value.append(connection)
      return connection
    }
    try harness.start()
    let connection = try #require(made.value.last)
    connection.feed(Self.hello)
    await settleMainQueue()
    connection.feed(
      #"{"type":"sessions","req":"\#(connection.lastReq(of: "list") ?? "?")","sessions":[\#(agents.joined(separator: ","))]}"#
    )
    await settleMainQueue()
    return harness
  }

  /// A manager with one window whose harness lists `agents` (JSON objects).
  func manager(agents: [String]) async throws -> WindowManager {
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.validate = { .success($0) }
    manager.settings = MacroSpaceSettings(defaults: UserDefaults(suiteName: "rq-\(UUID())")!)
    try await addMacrospace(to: manager, agents: agents)
    return manager
  }

  /// Another macrospace's window on `manager`, its harness listing `agents`.
  @discardableResult
  private func addMacrospace(to manager: WindowManager, agents: [String]) async throws -> AppModel {
    let harness = try await harness(agents: agents)
    let model = manager.makeModel(factory: FakeSessionPaneFactory())
    manager.register(model: model, window: nil)
    model.windowHarness = harness
    return model
  }

  /// The questions `quitPlan` asked.
  private final class Asked {
    var questions: [EndQuestion] = []
  }

  // MARK: Who is mid-turn

  @Test func theWorkingApprovingAndWaitingAreMidTurn() async throws {
    let manager = try await manager(agents: [
      Self.agent("s1", at: "microagent/alpha", state: "working"),
      Self.agent("s2", at: "microagent/beta", state: "approval"),
      Self.agent("s3", at: "microagent/gamma", state: "waiting"),
      Self.agent("s4", at: "microagent/delta", state: "idle"),
      Self.agent("s5", at: "microagent/epsilon", state: "paused"),
    ])
    #expect(manager.midTurnAgentNames() == ["alpha", "beta", "gamma"])
  }

  @Test func theRootsOwnAgentIsNamedByTheRoot() async throws {
    let manager = try await manager(agents: [Self.agent("s1", at: ".", state: "working")])
    #expect(manager.midTurnAgentNames() == ["resume-quit"])
  }

  @Test func twoAgentsInOneMicrospaceAreNamedByTheirConversations() async throws {
    let manager = try await manager(agents: [
      Self.agent("s1", at: "microagent/alpha", state: "working", title: "2026-11-07-101010+1100"),
      Self.agent("s2", at: "microagent/alpha", state: "working", title: "2026-11-08-090000+1100"),
      Self.agent("s3", at: "microagent/beta", state: "idle", title: "2026-11-08-090000+1100"),
    ])
    #expect(
      manager.midTurnAgentNames()
        == ["alpha/2026-11-07-101010+1100", "alpha/2026-11-08-090000+1100"],
      "no name twice, and an idle agent is not named")
  }

  @Test func aNameIsNotListedTwice() async throws {
    let manager = try await manager(agents: [
      Self.agent("s1", at: "microagent/alpha", state: "working", title: "c1"),
      Self.agent("s2", at: "microagent/alpha", state: "approval", title: "c1"),
    ])
    #expect(manager.midTurnAgentNames() == ["alpha/c1"])
  }

  /// macs-21: two windows on one macrospace share its agents; each counts once.
  @Test func aSecondWindowOnTheMacrospaceCountsEachAgentOnce() async throws {
    let manager = try await manager(agents: [
      Self.agent("s1", at: "microagent/alpha", state: "working"),
      Self.agent("s2", at: "microagent/beta", state: "approval"),
    ])
    let model = try #require(manager.models.first)
    manager.register(model: model, window: nil, macroWindow: model.addWindow())
    #expect(manager.entries.count == 2)
    #expect(manager.models.count == 1)
    #expect(manager.midTurnAgentNames() == ["alpha", "beta"])
    let question = try #require(manager.quitQuestion())
    #expect(question.message.hasPrefix("FXMacroscope: alpha and beta are mid-turn.\n\n"))
  }

  /// Backlog 20261125012915: a file agent mid-turn counts, by its microspace and file, as
  /// its row names it; an asleep or idle one doesn't.
  @Test func aFileAgentMidTurnIsNamedByItsFile() async throws {
    let manager = try await manager(agents: [
      Self.file("e1", kind: "editor", path: "docs/notes.md", in: "microagent/alpha", agentState: "working"),
      Self.file("v1", kind: "viewer", path: "docs/plan.md", in: "microagent/beta", agentState: "approval"),
      Self.file("e2", kind: "editor", path: "docs/idle.md", in: "microagent/alpha", agentState: "idle"),
      Self.file("e3", kind: "editor", path: "docs/asleep.md", in: "microagent/alpha", agentState: nil),
      Self.agent("s1", at: "microagent/gamma", state: "working"),
    ])
    #expect(manager.midTurnAgentNames() == ["alpha/notes.md", "beta/plan.md", "gamma"])
    #expect(manager.midTurnFileAgentNames() == ["alpha/notes.md", "beta/plan.md"])
  }

  /// A quit with only a file agent mid-turn asks the question, naming it and not the idle
  /// one, with the note that its turn doesn't resume; Quit Now goes on.
  @Test func aQuitWithOnlyAFileAgentMidTurnAsks() async throws {
    let manager = try await manager(agents: [
      Self.file("e1", kind: "editor", path: "docs/notes.md", in: "microagent/alpha", agentState: "working"),
      Self.file("v1", kind: "viewer", path: "docs/idle.md", in: "microagent/alpha", agentState: "idle"),
    ])
    let asked = Asked()
    let plan = manager.quitPlan(source: .human) { question in
      asked.questions.append(question)
      return .now
    }
    #expect(asked.questions.count == 1)
    let message = try #require(asked.questions.first?.message)
    #expect(message.hasPrefix("FXMacroscope: alpha/notes.md is mid-turn."))
    #expect(!message.contains("idle.md"))
    #expect(message.contains("alpha/notes.md is a file's agent"))
    #expect(!message.contains("carry on when"), "a file agent's turn doesn't")
    #expect(plan == .goOn)
  }

  // MARK: The question's words

  @Test func theQuitQuestionNamesEachMacrospaceWithAnAgentMidTurn() throws {
    let question = try #require(
      EndQuestion.quit([
        .init(name: "fx-agents", midTurn: ["maha/engineer", "arch/comms"]),
        .init(name: "home", midTurn: []),
        .init(name: "work", midTurn: ["notes"]),
      ]))
    #expect(question.title == "Quit FXMacroscope?")
    #expect(
      question.message
        == "fx-agents: maha/engineer and arch/comms are mid-turn.\nwork: notes is mid-turn.\n\n"
        + "Agents mid-turn carry on when FXMacroscope opens again.")
  }

  @Test func noQuitQuestionWithNoAgentMidTurn() {
    #expect(EndQuestion.quit([]) == nil)
    #expect(EndQuestion.quit([.init(name: "fx-agents", midTurn: [])]) == nil)
  }

  @Test func theQuitQuestionAddsTheFileAgentsNote() throws {
    let question = try #require(
      EndQuestion.quit(
        [.init(name: "fx-agents", midTurn: ["alpha", "alpha/notes.md"])],
        fileAgents: ["alpha/notes.md"]))
    #expect(question.message.contains("Agents mid-turn carry on when FXMacroscope opens again."))
    #expect(question.message.hasSuffix("alpha/notes.md is a file's agent: its file reopens, but its turn doesn't resume; send it a message to carry on."))
    #expect(ResumeQuitNote.text(fileAgents: ["a.md", "b.md"])?.hasPrefix("a.md and b.md are") == true)
    #expect(ResumeQuitNote.text(fileAgents: []) == nil)
  }

  @Test func theQuitButtonsAreInTitleCaseQuitNowFirst() throws {
    let question = try #require(EndQuestion.quit([.init(name: "x", midTurn: ["alpha"])]))
    #expect(question.buttons.map(\.answer) == [.now, .whenTurnsEnd, .cancel])
    #expect(question.buttons.map(\.title) == ["Quit Now", "Quit When Their Turns End", "Cancel"])
  }

  @Test func theNamesAreJoinedAsASentence() {
    #expect(EndQuestion.namesText(["a"]) == "a")
    #expect(EndQuestion.namesText(["a", "b"]) == "a and b")
    #expect(EndQuestion.namesText(["a", "b", "c"]) == "a, b and c")
    #expect(EndQuestion.namesText(["a", "b", "c", "d", "e", "f", "g"]) == "a, b, c, d, e and 2 more")
  }

  @Test func theCloseQuestionNamesTheMacrospaceAndWhoIsMidTurn() throws {
    let question = try #require(
      EndQuestion.close("fx-agents", activeAgents: 5, midTurn: ["maha/engineer", "arch/comms"]))
    #expect(question.title == "Close fx-agents?")
    #expect(
      question.message
        == "Closing its last window stops its 5 active agents. When you reopen fx-agents, agents "
        + "set to stay awake or standing start at once, and the others when mail comes. "
        + "maha/engineer and arch/comms are mid-turn.")
    #expect(
      question.buttons.map(\.title) == ["Close When Their Turns End", "Close Now", "Cancel"])
    #expect(question.buttons.map(\.answer) == [.whenTurnsEnd, .now, .cancel], "waiting is the default")
  }

  @Test func theCloseQuestionWithIdleAgentsOnlyOffersClose() throws {
    let question = try #require(EndQuestion.close("home", activeAgents: 1, midTurn: []))
    #expect(question.message.hasPrefix("Closing its last window stops its active agent. "))
    #expect(!question.message.contains("mid-turn"))
    #expect(question.buttons.map(\.title) == ["Close", "Cancel"])
    #expect(question.buttons.map(\.answer) == [.now, .cancel])
  }

  @Test func noCloseQuestionWithNoActiveAgent() {
    #expect(EndQuestion.close("home", activeAgents: 0, midTurn: []) == nil)
  }

  // MARK: The plan

  @Test func aLiveSessionWithNoAgentMidTurnAsksNothing() async throws {
    let manager = try await manager(agents: [
      Self.agent("s1", at: "microagent/alpha", state: "idle")
    ])
    let model = try #require(manager.entries.first?.model)
    let space = model.store.openMicroSpace(at: URL(fileURLWithPath: "/tmp/resume-quit/agent"))
    _ = try #require(model.store.addSession(to: space.id, kind: .microAgent))
    var asks = 0
    let plan = manager.quitPlan(source: .human) { _ in
      asks += 1
      return .cancel
    }
    #expect(plan == .goOn, "an idle agent loses nothing")
    #expect(asks == 0)
  }

  @Test func quitNowGoesOnAfterOneQuestion() async throws {
    let manager = try await manager(agents: [
      Self.agent("s1", at: "microagent/alpha", state: "working"),
      Self.agent("s2", at: "microagent/beta", state: "working"),
    ])
    let asked = Asked()
    let plan = manager.quitPlan(source: .human) { question in
      asked.questions.append(question)
      return .now
    }
    #expect(plan == .goOn)
    #expect(asked.questions.count == 1)
    #expect(asked.questions.first?.message.hasPrefix("FXMacroscope: alpha and beta are mid-turn.") == true)
  }

  @Test func quitWhenTheirTurnsEndWaits() async throws {
    let manager = try await manager(agents: [
      Self.agent("s1", at: "microagent/alpha", state: "working")
    ])
    let plan = manager.quitPlan(source: .human) { _ in .whenTurnsEnd }
    #expect(plan == .wait)
  }

  @Test func cancelStopsTheQuit() async throws {
    let manager = try await manager(agents: [
      Self.agent("s1", at: "microagent/alpha", state: "working")
    ])
    let plan = manager.quitPlan(source: .human) { _ in .cancel }
    #expect(plan == .cancel)
  }

  @Test func noQuestionWhenNothingIsMidTurn() async throws {
    let manager = try await manager(agents: [
      Self.agent("s1", at: "microagent/alpha", state: "idle")
    ])
    var asks = 0
    let plan = manager.quitPlan(source: .human) { _ in
      asks += 1
      return .cancel
    }
    #expect(plan == .goOn, "nothing to cut")
    #expect(asks == 0)
  }

  @Test func noQuestionWithNoHarness() throws {
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    var asks = 0
    let plan = manager.quitPlan(source: .human) { _ in
      asks += 1
      return .cancel
    }
    #expect(plan == .goOn)
    #expect(asks == 0)
  }

  @Test func aQuitAnotherAppSendsAsksNothing() async throws {
    let manager = try await manager(agents: [
      Self.agent("s1", at: "microagent/alpha", state: "working")
    ])
    var asks = 0
    let plan = manager.quitPlan(source: .anotherApp) { _ in
      asks += 1
      return .cancel
    }
    #expect(plan == .goOn, "nobody is at the Mac: nothing asked, nothing waited for")
    #expect(asks == 0)
  }

  // MARK: The wait

  /// Runs a wait to its end and gives the outcome.
  private func outcome(
    names: [String] = ["alpha"], limit: Duration, look: @escaping @MainActor () -> [String],
    during: (@MainActor (TurnsWait) -> Void)? = nil
  ) async -> TurnsWait.Outcome {
    // The wait's task holds it only weakly until it runs (the manager owns it in the app),
    // so the test keeps it until it reports.
    var held: TurnsWait?
    let result = await withCheckedContinuation { continuation in
      let wait = TurnsWait(
        names: names, limit: limit, poll: .milliseconds(5), look: look,
        done: { continuation.resume(returning: $0) })
      held = wait
      wait.start()
      during?(wait)
    }
    withExtendedLifetime(held) {}
    return result
  }

  @Test func theWaitEndsWhenTheTurnsEnd() async {
    var looks = 0
    // A limit no loaded run can pass, yet a hang still fails in minutes.
    let result = await outcome(limit: .seconds(300)) {
      looks += 1
      return looks < 3 ? ["alpha"] : []
    }
    #expect(result == .turnsEnded)
    #expect(result.goesOn)
  }

  @Test func theWaitIsBoundedAndThenQuitsAnyway() async {
    let result = await outcome(limit: .milliseconds(40)) { ["alpha"] }
    #expect(result == .timedOut, "never an unbounded wait")
    #expect(result.goesOn)
  }

  @Test func quitNowEndsTheWait() async {
    let result = await outcome(limit: .seconds(300), look: { ["alpha"] }) { $0.endNow() }
    #expect(result == .endedNow)
    #expect(result.goesOn)
  }

  @Test func cancelDropsTheQuit() async {
    let result = await outcome(limit: .seconds(30), look: { ["alpha"] }) { $0.cancel() }
    #expect(result == .cancelled)
    #expect(!result.goesOn)
  }

  @Test func theWaitReportsOnceAndTheFirstOutcomeStands() {
    var heard: [TurnsWait.Outcome] = []
    let wait = TurnsWait(names: ["alpha"], look: { ["alpha"] }, done: { heard.append($0) })
    wait.endNow()
    wait.cancel()
    wait.endNow()
    #expect(heard == [.endedNow])
    #expect(wait.outcome == .endedNow)
  }

  @Test func theDeadlineIsTheLimitAfterNow() {
    let now = Date(timeIntervalSince1970: 1_000_000)
    let wait = TurnsWait(
      names: ["alpha"], limit: .seconds(300), now: now, look: { [] }, done: { _ in })
    #expect(wait.deadline == now.addingTimeInterval(300))
  }

  @Test func theMessageNamesWhoIsWaitedForAndWhenItGivesUp() throws {
    let utc = try #require(TimeZone(identifier: "UTC"))
    let now = Date(timeIntervalSince1970: 1_000_000)  // 1970-01-12 13:46:40 UTC
    let one = TurnsWait(
      names: ["alpha"], limit: .seconds(300), now: now, look: { [] }, done: { _ in })
    let oneMessage = one.message(timeZone: utc)
    #expect(oneMessage.contains("alpha"))
    #expect(oneMessage.contains("its turn"))
    #expect(oneMessage.contains("Quits anyway"))

    let two = TurnsWait(
      names: ["alpha", "beta"], limit: .seconds(300), now: now, look: { [] }, done: { _ in })
    let twoMessage = two.message(timeZone: utc)
    #expect(twoMessage.contains("alpha"))
    #expect(twoMessage.contains("beta"))
    #expect(twoMessage.contains("their turns"))
    #expect(one.nowTitle == "Quit Now")
  }

  @Test func aClosesMessageNamesTheMacrospace() throws {
    let utc = try #require(TimeZone(identifier: "UTC"))
    let now = Date(timeIntervalSince1970: 1_000_000)  // 1970-01-12 13:46:40 UTC
    let wait = TurnsWait(
      .close(name: "fx-agents"), names: ["arch/comms"], limit: .seconds(300), now: now,
      look: { [] }, done: { _ in })
    // The time's form follows the locale: only the words are checked.
    #expect(
      wait.message(timeZone: utc)
        .hasPrefix("Closing fx-agents when arch/comms finishes its turn. Closes anyway at "))
    #expect(wait.nowTitle == "Close Now")
  }

  // MARK: The wait, in the manager

  private final class Heard {
    var quits = 0
    var cancels = 0
  }

  @Test func aFinishedWaitLeavesTheQuitAnsweredOnce() async throws {
    let manager = try await manager(agents: [
      Self.agent("s1", at: "microagent/alpha", state: "working")
    ])
    let heard = Heard()
    manager.startQuitWait(
      limit: .seconds(30), poll: .milliseconds(5), quit: { heard.quits += 1 },
      cancelled: { heard.cancels += 1 })
    #expect(manager.quitWait != nil)
    manager.quitWait?.endNow()
    #expect(heard.quits == 1)
    #expect(heard.cancels == 0)
    #expect(manager.quitWait == nil)
    #expect(manager.takeQuitAnswer() == .human)
    #expect(manager.takeQuitAnswer() == nil, "the answer is taken once")
  }

  @Test func aCancelledWaitLeavesNoAnswer() async throws {
    let manager = try await manager(agents: [
      Self.agent("s1", at: "microagent/alpha", state: "working")
    ])
    let heard = Heard()
    manager.startQuitWait(
      limit: .seconds(30), poll: .milliseconds(5), quit: { heard.quits += 1 },
      cancelled: { heard.cancels += 1 })
    manager.quitWait?.cancel()
    #expect(heard.cancels == 1)
    #expect(heard.quits == 0)
    #expect(manager.quitWait == nil)
    #expect(manager.takeQuitAnswer() == nil)
  }

  @Test func aQuitDuringAWaitFromHumanChangesNothing() async throws {
    let manager = try await manager(agents: [
      Self.agent("s1", at: "microagent/alpha", state: "working")
    ])
    let heard = Heard()
    manager.startQuitWait(
      limit: .seconds(30), poll: .milliseconds(5), quit: { heard.quits += 1 },
      cancelled: { heard.cancels += 1 })
    #expect(manager.absorbQuit(source: .human), "the second ⌘Q is dropped")
    #expect(manager.quitWait?.outcome == nil, "the wait goes on")
    #expect(heard.quits == 0)
    manager.quitWait?.cancel()
  }

  @Test func aQuitFromAnotherAppDuringAWaitEndsItWithQuitNow() async throws {
    let manager = try await manager(agents: [
      Self.agent("s1", at: "microagent/alpha", state: "working")
    ])
    let heard = Heard()
    manager.startQuitWait(
      limit: .seconds(30), poll: .milliseconds(5), quit: { heard.quits += 1 },
      cancelled: { heard.cancels += 1 })
    #expect(manager.absorbQuit(source: .anotherApp))
    #expect(heard.quits == 1, "nobody is at the Mac to press Quit Now")
    #expect(manager.quitWait == nil)
    #expect(manager.takeQuitAnswer() == .anotherApp, "and nothing is asked on the way out")
  }

  @Test func aQuitWithNoWaitIsNotAbsorbed() async throws {
    let manager = try await manager(agents: [
      Self.agent("s1", at: "microagent/alpha", state: "working")
    ])
    #expect(!manager.absorbQuit(source: .human))
    #expect(!manager.absorbQuit(source: .anotherApp))
  }

  // MARK: Close When Their Turns End (040533)

  /// The carry-ons a close's fake stops heard, and which agents a session still runs.
  @MainActor
  private final class Lifts {
    var carryOns: [String] = []
    var running: Set<String> = []
    var closes = 0
    var asks = 0
  }

  /// Fake stops on `addresses`, as a close's wait sets them.
  private func stops(_ lifts: Lifts, _ addresses: [String]) -> CloseStops {
    let all = addresses.map { (AgentSubject.session(UUID()), $0) }
    let name = { (subject: AgentSubject) in all.first { $0.0 == subject }?.1 }
    return CloseStops(
      agents: all.map(\.0), canStop: { _ in true }, address: name, stop: { _ in },
      runs: { name($0).map(lifts.running.contains) ?? false },
      carryOn: { lifts.carryOns.append($0) })
  }

  /// Starts `model`'s close wait with fake stops on alpha and beta, and waits for its end.
  private func closeOutcome(
    _ manager: WindowManager, _ model: AppModel, _ lifts: Lifts, limit: Duration = .seconds(30)
  ) async -> TurnsWait.Outcome? {
    var wait: TurnsWait?
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
      manager.startCloseWait(
        model, limit: limit, poll: .milliseconds(5), stops: stops(lifts, ["code/alpha", "code/beta"]),
        close: {
          lifts.closes += 1
          continuation.resume()
        })
      wait = manager.closeWaits[ObjectIdentifier(model)]
    }
    return wait?.outcome
  }

  @Test func theCloseComesWhenNoneOfItsAgentsIsMidTurn() async throws {
    let manager = try await manager(agents: [Self.agent("s1", at: "microagent/alpha", state: "idle")])
    let model = try #require(manager.models.first)
    // A second macrospace's turn doesn't hold it.
    try await addMacrospace(
      to: manager, agents: [Self.agent("s9", at: "microagent/omega", state: "working")])
    let lifts = Lifts()
    lifts.running = ["code/alpha"]
    #expect(await closeOutcome(manager, model, lifts) == .turnsEnded)
    #expect(lifts.closes == 1)
    #expect(lifts.carryOns == ["code/beta"], "only the agent gone inactive is carried on")
    #expect(manager.closeWaits.isEmpty)
  }

  @Test func theCloseComesAtTheLimit() async throws {
    let manager = try await manager(agents: [
      Self.agent("s1", at: "microagent/alpha", state: "working")
    ])
    let model = try #require(manager.models.first)
    let lifts = Lifts()
    #expect(await closeOutcome(manager, model, lifts, limit: .milliseconds(40)) == .timedOut)
    #expect(lifts.closes == 1, "never an unbounded wait")
  }

  /// 081024: a kept-awake agent mid-turn is not stopped by a close, so the wait doesn't
  /// wait for its turn.
  @Test func theCloseDoesNotWaitForAKeptAwakeAgentsTurn() async throws {
    let manager = try await manager(agents: [
      Self.agent("s1", at: "microagent/alpha", state: "working", staysAwake: true)
    ])
    let model = try #require(manager.models.first)
    let lifts = Lifts()
    #expect(await closeOutcome(manager, model, lifts, limit: .seconds(1)) == .turnsEnded)
    #expect(lifts.closes == 1)
  }

  /// The close's question names only the turns its wait will wait for, and counts only the
  /// agents the close stops (175802): a kept-awake agent mid-turn alongside an idle plain
  /// one gives Close and Cancel, and names nobody.
  @Test func theCloseQuestionDoesNotNameAKeptAwakeAgentMidTurn() async throws {
    let manager = try await manager(agents: [
      Self.agent("s1", at: "microagent/alpha", state: "working", staysAwake: true),
      Self.agent("s2", at: "microagent/beta", state: "idle"),
    ])
    let model = try #require(manager.models.first)
    let question = try #require(manager.closeQuestion(for: model))
    #expect(question.buttons.map(\.answer) == [.now, .cancel])
    #expect(!question.message.contains("mid-turn"))
    #expect(question.message.contains("stops its active agent."), "the kept-awake one isn't counted")
  }

  /// 175802: with only kept-awake agents running, the close asks nothing.
  @Test func aCloseWithOnlyAKeptAwakeAgentAsksNothing() async throws {
    let manager = try await manager(agents: [
      Self.agent("s1", at: "microagent/alpha", state: "working", staysAwake: true)
    ])
    let model = try #require(manager.models.first)
    #expect(manager.closeQuestion(for: model) == nil)
  }

  @Test func cancellingTheCloseLiftsItsStopsAndKeepsTheWindows() async throws {
    let manager = try await manager(agents: [
      Self.agent("s1", at: "microagent/alpha", state: "working")
    ])
    let model = try #require(manager.models.first)
    let lifts = Lifts()
    lifts.running = ["code/alpha", "code/beta"]
    manager.startCloseWait(
      model, poll: .milliseconds(5), stops: stops(lifts, ["code/alpha", "code/beta"]),
      close: { lifts.closes += 1 })
    manager.turnsWait(for: model)?.cancel()
    #expect(lifts.carryOns == ["code/alpha", "code/beta"])
    #expect(lifts.closes == 0)
    #expect(manager.closeWaits.isEmpty)
    #expect(manager.models.count == 1)
  }

  @Test func aQuitDuringTheCloseLiftsItsStops() async throws {
    let manager = try await manager(agents: [
      Self.agent("s1", at: "microagent/alpha", state: "working")
    ])
    let model = try #require(manager.models.first)
    let lifts = Lifts()
    lifts.running = ["code/alpha"]
    manager.startCloseWait(
      model, poll: .milliseconds(5), stops: stops(lifts, ["code/alpha"]),
      close: { lifts.closes += 1 })
    let plan = manager.planQuit(source: .human) { _ in .now }
    #expect(plan == .goOn)
    #expect(lifts.carryOns == ["code/alpha"])
    #expect(lifts.closes == 0, "the Quit question covers it now")
    #expect(manager.closeWaits.isEmpty)
  }

  @Test func aQuitThatWaitsEndsTheCloseWaitsToo() async throws {
    let manager = try await manager(agents: [
      Self.agent("s1", at: "microagent/alpha", state: "working")
    ])
    let model = try #require(manager.models.first)
    let lifts = Lifts()
    lifts.running = ["code/alpha"]
    manager.startCloseWait(
      model, poll: .milliseconds(5), stops: stops(lifts, ["code/alpha"]),
      close: { lifts.closes += 1 })
    let plan = manager.planQuit(source: .human) { _ in .whenTurnsEnd }
    #expect(plan == .wait)
    #expect(lifts.carryOns == ["code/alpha"])
    #expect(manager.closeWaits.isEmpty)
  }

  /// 133819: a compaction's second pass that doesn't go on must not make the next quit skip
  /// its compaction.
  @Test func aQuitThatDoesNotGoOnClearsTheCompactionDoneFlag() async throws {
    let manager = try await manager(agents: [
      Self.agent("s1", at: "microagent/alpha", state: "working")
    ])
    manager.prepareColdDone = true
    #expect(manager.planQuit(source: .human) { _ in .cancel } == .cancel)
    #expect(!manager.prepareColdDone)
    manager.prepareColdDone = true
    #expect(manager.planQuit(source: .human) { _ in .whenTurnsEnd } == .wait)
    #expect(!manager.prepareColdDone)
  }

  /// A cancelled quit leaves everything as it was: the close the human asked to wait for still
  /// waits, its stops held (arch/leadarch, 2026-12-06).
  @Test func aCancelledQuitLeavesTheCloseWaiting() async throws {
    let manager = try await manager(agents: [
      Self.agent("s1", at: "microagent/alpha", state: "working")
    ])
    let model = try #require(manager.models.first)
    let lifts = Lifts()
    lifts.running = ["code/alpha"]
    manager.startCloseWait(
      model, poll: .milliseconds(5), stops: stops(lifts, ["code/alpha"]),
      close: { lifts.closes += 1 })
    var asks = 0
    let plan = manager.planQuit(source: .human) { _ in
      asks += 1
      #expect(manager.closeWaits.count == 1, "the question is asked with the close still waiting")
      return .cancel
    }
    #expect(plan == .cancel)
    #expect(asks == 1)
    #expect(lifts.carryOns.isEmpty, "its stops stay")
    #expect(manager.turnsWait(for: model)?.then == .close(name: model.displayName))
    manager.cancelCloseWaits()
  }

  @Test func theClosesBannerShowsOnlyInItsMacrospacesWindows() async throws {
    let manager = try await manager(agents: [
      Self.agent("s1", at: "microagent/alpha", state: "working")
    ])
    let model = try #require(manager.models.first)
    let other = try await addMacrospace(to: manager, agents: [])
    manager.startCloseWait(
      model, poll: .milliseconds(5), stops: stops(Lifts(), []), close: {})
    #expect(manager.turnsWait(for: model)?.then == .close(name: model.displayName))
    #expect(manager.turnsWait(for: other) == nil)
    manager.cancelCloseWaits()

    manager.startQuitWait(poll: .milliseconds(5), quit: {}, cancelled: {})
    #expect(manager.turnsWait(for: model)?.then == .quit, "a quit's shows in every window")
    #expect(manager.turnsWait(for: other)?.then == .quit)
    manager.quitWait?.cancel()
  }

  @Test func closeWhenTurnsEndStartsTheWaitAndKeepsTheWindow() async throws {
    let manager = try await manager(agents: [
      Self.agent("s1", at: "microagent/alpha", state: "working")
    ])
    let model = try #require(manager.models.first)
    let heard = Lifts()
    let ask: @MainActor (EndQuestion, @escaping @MainActor (EndAnswer) -> Void) -> Void = {
      question, answer in
      heard.asks += 1
      #expect(question.buttons.first?.answer == .whenTurnsEnd)
      answer(.whenTurnsEnd)
    }
    let closed = manager.mayCloseWindow(model, ask: ask, closeAgain: { heard.closes += 1 })
    #expect(!closed)
    #expect(manager.turnsWait(for: model) != nil, "the wait runs")
    #expect(heard.closes == 0, "the wait closes it, not the sheet")

    let closedAgain = manager.mayCloseWindow(model, ask: ask, closeAgain: { heard.closes += 1 })
    #expect(!closedAgain)
    #expect(heard.asks == 1, "while it waits, a second close asks nothing")
    manager.cancelCloseWaits()
  }

  @Test func theDefaultLimitIsScopekits() {
    #expect(ResumeQuitQuestion.waitLimit == .seconds(300))
  }
}
