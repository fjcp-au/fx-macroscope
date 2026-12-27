import Foundation
import MacsSharedCore
import MicroProtocol
import Testing
import UserNotifications

@testable import fx_macroscope
import MacsModel
@testable import MacsTerminal

/// Approve, Approve for 5 Minutes and Deny on the Mac's approval notifications: the categories, what a banner
/// carries, and the answer going to the right ask (or nowhere, for a stale one).
@MainActor
struct ApprovalNotificationTests {
  // MARK: The category and the payload

  @Test func theApprovalCategoryHasApproveThenDenyAndNeitherOpensTheApp() throws {
    let categories = ApprovalNotification.categories
    #expect(
      Set(categories.map(\.identifier))
        == [
          "approval", "approval-timed", "question", "macromail", ApprovalNotification.mcpCategory,
          "cold-resume", "yes-no-cancel",
        ])
    let category = try #require(categories.first { $0.identifier == "approval" })
    #expect(category.actions.map(\.identifier) == ["approve", "deny"])
    #expect(category.actions.map(\.title) == ["Approve", "Deny"])
    for action in category.actions {
      #expect(!action.options.contains(.foreground), "\(action.title) leaves the app where it is")
    }
    #expect(category.actions[0].options.contains(.authenticationRequired))
    #expect(category.actions[1].options.isEmpty, "Deny works from the lock screen")
  }

  @Test func theTimedCategoryPutsFiveMinutesBetweenApproveAndDeny() throws {
    let category = try #require(
      ApprovalNotification.categories.first { $0.identifier == "approval-timed" })
    #expect(category.actions.map(\.identifier) == ["approve", "five-minutes", "deny"])
    #expect(category.actions.map(\.title) == ["Approve", "Approve for 5 Minutes", "Deny"])
    for action in category.actions {
      #expect(!action.options.contains(.foreground), "\(action.title) leaves the app where it is")
    }
    #expect(category.actions[1].options.contains(.authenticationRequired))
    #expect(category.actions[2].options.isEmpty)
    #expect(ApprovalNotification.category(fiveMinutes: true) == "approval-timed")
    #expect(ApprovalNotification.category(fiveMinutes: false) == "approval")
  }

  @Test func theActionsMapToTheAnswer() {
    #expect(ApprovalNotification.decision(forAction: "approve") == .approve)
    #expect(ApprovalNotification.decision(forAction: "five-minutes") == .approveForFiveMinutes)
    #expect(ApprovalNotification.decision(forAction: "deny") == .deny)
    #expect(
      ApprovalNotification.decision(forAction: UNNotificationDefaultActionIdentifier) == nil,
      "a click stays a click: it opens the session")
    #expect(ApprovalNotification.decision(forAction: UNNotificationDismissActionIdentifier) == nil)
  }

  @Test func anApprovalCarriesTheSessionAndTheAsk() throws {
    let id = UUID()
    let info = ApprovalNotification.userInfo(session: id, ask: "17")
    #expect(info["instance"] == id.uuidString, "the key a click already routes by")
    #expect(info["ask"] == "17")
    let target = try #require(ApprovalNotification.target(in: info))
    #expect(target.session == id)
    #expect(target.ask == "17")
  }

  @Test func aPlainNotificationNamesNoAsk() {
    #expect(ApprovalNotification.target(in: ["instance": UUID().uuidString]) == nil)
    #expect(ApprovalNotification.target(in: ["instance": UUID().uuidString, "ask": ""]) == nil)
    #expect(ApprovalNotification.target(in: ["held": "m1"]) == nil)
    #expect(ApprovalNotification.target(in: ["instance": "nonsense", "ask": "17"]) == nil)
  }

  @Test func aNotificationCarriesItsAgentsConversationForTheClick() {
    let id = UUID()
    let approval = ApprovalNotification.userInfo(session: id, ask: "17", conversation: "2026-11-21-asks")
    #expect(approval == ["instance": id.uuidString, "ask": "17", "conversation": "2026-11-21-asks"])
    #expect(
      ApprovalNotification.click(in: approval)
        == AttentionClick(session: id, conversation: "2026-11-21-asks", isApproval: true))
    // A plain one, and a session with no conversation: only what there is.
    let plain = ApprovalNotification.userInfo(session: id, conversation: "2026-11-21-asks")
    #expect(plain["ask"] == nil)
    #expect(
      ApprovalNotification.click(in: plain)
        == AttentionClick(session: id, conversation: "2026-11-21-asks"))
    #expect(ApprovalNotification.userInfo(session: id, conversation: "") == ["instance": id.uuidString])
    // The microspace says where the conversation is, and travels only with one.
    let placed = ApprovalNotification.userInfo(
      session: id, conversation: "2026-11-21-asks", microspace: "/tmp/ws-a")
    #expect(placed["microspace"] == "/tmp/ws-a")
    #expect(
      ApprovalNotification.click(in: placed)
        == AttentionClick(session: id, conversation: "2026-11-21-asks", microspace: "/tmp/ws-a"))
    #expect(
      ApprovalNotification.userInfo(session: id, microspace: "/tmp/ws-a") == ["instance": id.uuidString])
    // One posted before conversations were carried still routes by its session.
    #expect(ApprovalNotification.click(in: ["instance": id.uuidString]) == AttentionClick(session: id))
    #expect(ApprovalNotification.click(in: ["held": "m1"]) == nil)
    #expect(ApprovalNotification.click(in: ["instance": "nonsense"]) == nil)
  }

  @Test func aClickThatFindsNothingSaysWhatHasGone() {
    #expect(AttentionClick(session: UUID(), isApproval: true).gone.title == "That approval has gone")
    #expect(AttentionClick(session: UUID()).gone.title == "That request has gone")
    #expect(AttentionClick(session: UUID()).gone.message.contains("no longer open"))
  }

  @Test func aNotAnsweredNotificationSaysWhyThenTheAsk() {
    let approve = ApprovalNotification.notAnswered(
      verdict: .approve, why: "That approval has already been answered.", alert: "approve? git push")
    #expect(approve.title == "Not approved")
    #expect(approve.body == "That approval has already been answered.\napprove? git push")
    let deny = ApprovalNotification.notAnswered(verdict: .deny, why: "Gone.", alert: "")
    #expect(deny.title == "Not denied")
    #expect(deny.body == "Gone.")
    let five = ApprovalNotification.notAnswered(verdict: .approveForFiveMinutes, why: "Gone.", alert: "")
    #expect(five.title == "Not approved")
  }

  // MARK: Which banners get the buttons

  private let wsA = URL(fileURLWithPath: "/tmp/ws-a")

  /// A model with one session, off screen (the app in the background), and its pane.
  private func makeModel(
    notifier: FakeAttentionNotifier, factory: FakeSessionPaneFactory
  ) throws -> (AppModel, Session.ID) {
    notifier.isAppActive = false
    let model = AppModel(factory: factory, validate: { .success($0) }, notifier: notifier)
    model.openMicroSpace(at: wsA)
    let id = try #require(model.store.selectedSessionID)
    factory.made[0].emit(.activityChanged(.working))
    return (model, id)
  }

  @Test func anApprovalWithAnAskGetsTheCategoryAndAQuestionDoesNot() throws {
    let factory = FakeSessionPaneFactory()
    let notifier = FakeAttentionNotifier()
    let (model, id) = try makeModel(notifier: notifier, factory: factory)
    defer { withExtendedLifetime(model) {} }
    let pane = factory.made[0]
    pane.openApprovalAsk = "17"
    pane.emit(.notificationReceived(title: "", body: "approve? git push"))
    pane.emit(.activityChanged(.approval))
    #expect(notifier.notifiedApprovals.count == 1)
    #expect(notifier.notifiedApprovals.first?.id == id)
    #expect(notifier.notifiedApprovals.first?.ask == "17")
    #expect(notifier.notifiedApprovals.first?.body == "approve? git push")
    #expect(notifier.notifiedApprovals.first?.fiveMinutes == false)

    // The same session's question: no approval gate, so no ask, and the plain banner.
    pane.emit(.activityChanged(.working))
    pane.openApprovalAsk = nil
    pane.emit(.notificationReceived(title: "", body: "question: which tmp?"))
    pane.emit(.activityChanged(.question))
    #expect(notifier.notifiedApprovals.count == 1, "the question added none")
    #expect(notifier.notified.last?.body == "question: which tmp?")
  }

  @Test func anApprovalThatOffersFiveMinutesSaysSo() throws {
    let factory = FakeSessionPaneFactory()
    let notifier = FakeAttentionNotifier()
    let (model, _) = try makeModel(notifier: notifier, factory: factory)
    defer { withExtendedLifetime(model) {} }
    let pane = factory.made[0]
    pane.openApprovalAsk = "17"
    pane.openApprovalOffersFiveMinutes = true
    pane.emit(.notificationReceived(title: "", body: "approve? git push"))
    pane.emit(.activityChanged(.approval))
    #expect(notifier.notifiedApprovals.first?.fiveMinutes == true)
  }

  @Test func anApprovalWithNoAskKeepsThePlainBanner() throws {
    let factory = FakeSessionPaneFactory()
    let notifier = FakeAttentionNotifier()
    let (model, _) = try makeModel(notifier: notifier, factory: factory)
    defer { withExtendedLifetime(model) {} }
    let pane = factory.made[0]
    pane.openApprovalAsk = nil  // an older harness's gate, or a terminal's
    pane.emit(.notificationReceived(title: "", body: "approve? git push"))
    pane.emit(.activityChanged(.approval))
    #expect(notifier.notifiedApprovals.isEmpty)
    #expect(notifier.notified.count == 1)
  }

  // MARK: The model's answer

  @Test func theModelAnswersTheAskOfTheSessionTheNotificationNames() throws {
    let factory = FakeSessionPaneFactory()
    let notifier = FakeAttentionNotifier()
    let (model, id) = try makeModel(notifier: notifier, factory: factory)
    let pane = factory.made[0]
    #expect(model.answerApproval(id, ask: "17", verdict: .approve) == .sent)
    #expect(model.answerApproval(id, ask: "18", verdict: .deny) == .sent)
    #expect(model.answerApproval(id, ask: "19", verdict: .approveForFiveMinutes) == .sent)
    #expect(pane.approvalAnswers.map(\.ask) == ["17", "18", "19"])
    #expect(pane.approvalAnswers.map(\.verdict) == [.approve, .deny, .approveForFiveMinutes])
  }

  @Test func thePanesRefusalIsPassedOnAndWithdrawsNothing() throws {
    let factory = FakeSessionPaneFactory()
    let notifier = FakeAttentionNotifier()
    let (model, id) = try makeModel(notifier: notifier, factory: factory)
    factory.made[0].approvalOutcome = .notAnswered("That approval has already been answered.")
    #expect(
      model.answerApproval(id, ask: "17", verdict: .approve)
        == .notAnswered("That approval has already been answered."))
  }

  @Test func aSessionThatHasGoneSendsNothing() throws {
    let factory = FakeSessionPaneFactory()
    let notifier = FakeAttentionNotifier()
    let (model, _) = try makeModel(notifier: notifier, factory: factory)
    #expect(model.answerApproval(UUID(), ask: "17", verdict: .approve) == .notAnswered("That agent has gone."))
    #expect(factory.made[0].approvalAnswers.isEmpty)
  }

  @Test func theWindowThatHasTheSessionAnswersItAndANotificationForNoneIsStale() throws {
    let factory = FakeSessionPaneFactory()
    let notifier = FakeAttentionNotifier()
    let manager = WindowManager(notifier: notifier)
    manager.validate = { .success($0) }
    let first = manager.makeModel(factory: factory)
    let second = manager.makeModel(factory: factory)
    manager.register(model: first, window: nil)
    manager.register(model: second, window: nil)
    first.openMicroSpace(at: wsA)
    let id = try #require(first.store.sessions.first).id
    let pane = factory.made[0]

    // Through the notifier's own slot, as a button reaches it.
    let decide = try #require(notifier.onDecide)
    let heard = Heard<ApprovalOutcome>()
    #expect(decide(id, "17", .approve) { heard.add($0) } == .sent)
    #expect(pane.approvalAnswers.map(\.ask) == ["17"])
    #expect(decide(UUID(), "17", .approve) { heard.add($0) } == .notAnswered("That agent has gone."))
    #expect(pane.approvalAnswers.count == 1)

    // The harness's answer reaches the notifier's callback, through the window.
    let tell = try #require(pane.approvalOutcomes.first)
    tell(.refused("no five-minute pass"))
    #expect(heard.all == [.refused("no five-minute pass")])
  }
}

/// What a callback heard, in order.
@MainActor
final class Heard<T> {
  private(set) var all: [T] = []
  func add(_ value: T) { all.append(value) }
}

/// The notifier's wait on the harness's answer to a notification's answer (110859): a
/// refusal or silence is said once, a taken answer never.
@MainActor
struct ApprovalAnswerWaitTests {
  @Test func aRefusalIsSaidOnceAsASentence() {
    let said = Heard<String>()
    let wait = ApprovalAnswerWait(ask: "17", timeout: .seconds(60)) { said.add($0) }
    wait.answered(.refused("the approval opens no five-minute pass"))
    wait.answered(.refused("again"))
    #expect(said.all == ["The approval opens no five-minute pass."])
    #expect(wait.isSettled)
  }

  @Test func aTakenAnswerSaysNothing() async throws {
    let said = Heard<String>()
    let wait = ApprovalAnswerWait(ask: "17", timeout: .milliseconds(50)) { said.add($0) }
    wait.answered(.decided)
    try await Task.sleep(for: .milliseconds(200))
    #expect(said.all.isEmpty, "the timer was stopped")
  }

  @Test func noAnswerInTimeSaysTheHarnessDidntAnswer() async throws {
    let said = Heard<String>()
    let wait = ApprovalAnswerWait(ask: "17", timeout: .milliseconds(50)) { said.add($0) }
    // Up to 5 s, for a loaded machine.
    for _ in 0..<250 where said.all.isEmpty {
      try await Task.sleep(for: .milliseconds(20))
    }
    #expect(said.all == [ApprovalAnswerWait.noAnswer])
    wait.answered(.refused("too late"))
    #expect(said.all == [ApprovalAnswerWait.noAnswer], "a late answer is not said again")
  }

  @Test func aCancelledWaitSaysNothing() async throws {
    let said = Heard<String>()
    let wait = ApprovalAnswerWait(ask: "17", timeout: .milliseconds(50)) { said.add($0) }
    wait.cancel()
    try await Task.sleep(for: .milliseconds(200))
    wait.answered(.refused("no"))
    #expect(said.all.isEmpty)
  }

  @Test func theHarnessWordsBecomeASentence() {
    #expect(ApprovalAnswerWait.sentence("gate already answered") == "Gate already answered.")
    #expect(ApprovalAnswerWait.sentence("Done.") == "Done.")
    #expect(ApprovalAnswerWait.sentence("  ") == "The harness refused it.")
  }
}

/// The pane's side: `ProtocolPane` answers the open approval by its ask's id, as the card's
/// buttons do, and sends nothing for a stale one.
@MainActor
struct ProtocolPaneApprovalAnswerTests {
  private func pane(
    decidesInHarness: Bool = true, gate: MicaMessage = .approve(command: "ls", detail: "", ask: "17")
  ) -> (ProtocolPane, DecideByIdTests.Channel) {
    let channel = DecideByIdTests.Channel(decidesInHarness: decidesInHarness)
    let pane = ProtocolPane()
    pane.agentChannel = { channel }
    pane.start(LaunchCommand(executable: "/usr/bin/true", arguments: [], environment: [:]))
    pane.receive(.message(.hello(protocolVersion: 2, version: "1.109.0", features: [])))
    pane.receive(.message(gate))
    return (pane, channel)
  }

  @Test func onlyAnApprovalWithAnAskOnAHarnessChannelCanBeAnsweredFromANotification() {
    #expect(pane().0.openApprovalAsk == "17")
    #expect(pane(decidesInHarness: false).0.openApprovalAsk == nil)
    #expect(pane(gate: .approve(command: "ls", detail: "", ask: nil)).0.openApprovalAsk == nil)
    #expect(
      pane(gate: .reply(request: "Which branch?", ask: "18")).0.openApprovalAsk == nil,
      "a question keeps its plain banner")
  }

  @Test func approveAnswersTheOpenAskAsTheCardDoes() {
    let (pane, channel) = pane()
    #expect(pane.answerApproval(ask: "17", verdict: .approve) == .sent)
    #expect(channel.decided.map(\.ask) == ["17"])
    #expect(channel.decided.map(\.approve) == [true])
    #expect(channel.sent.isEmpty)
    #expect(pane.transcript.gate == nil)
    #expect(pane.transcript.entries.contains { $0.content == .decision("Approved") })
  }

  @Test func fiveMinutesAnswersTheOpenAskByItsId() {
    let (pane, channel) = pane()
    #expect(pane.openApprovalOffersFiveMinutes)
    #expect(pane.answerApproval(ask: "17", verdict: .approveForFiveMinutes) == .sent)
    #expect(channel.fiveMinuted == ["17"])
    #expect(channel.decided.isEmpty)
    #expect(channel.sent.isEmpty)
    #expect(pane.transcript.gate == nil)
  }

  @Test func denyAnswersItNo() {
    let (pane, channel) = pane()
    #expect(pane.answerApproval(ask: "17", verdict: .deny) == .sent)
    #expect(channel.decided.map(\.approve) == [false])
    #expect(pane.transcript.entries.contains { $0.content == .decision("Denied") })
  }

  @Test func anAskAnsweredAlreadyOrNotTheOpenOneSendsNothing() {
    let stale = "That approval has already been answered."
    let (pane, channel) = pane()
    #expect(pane.answerApproval(ask: "16", verdict: .approve) == .notAnswered(stale))
    #expect(channel.decided.isEmpty)
    #expect(pane.transcript.gate != nil, "the real ask is still open")

    #expect(pane.answerApproval(ask: "17", verdict: .approve) == .sent)
    #expect(pane.answerApproval(ask: "17", verdict: .approve) == .notAnswered(stale), "answered twice")
    #expect(channel.decided.count == 1)
  }

  @Test func aQuestionIsNeverAnsweredFromANotification() {
    let (pane, channel) = pane(gate: .reply(request: "Which branch?", ask: "17"))
    #expect(
      pane.answerApproval(ask: "17", verdict: .approve)
        == .notAnswered("That approval has already been answered."))
    #expect(channel.decided.isEmpty)
    #expect(channel.sent.isEmpty)
  }

  @Test func aChannelThatCantDecideByIdSendsNothing() {
    let (pane, channel) = pane(decidesInHarness: false)
    #expect(
      pane.answerApproval(ask: "17", verdict: .approve)
        == .notAnswered("The agent isn't connected to its harness."))
    #expect(channel.decided.isEmpty)
    #expect(channel.sent.isEmpty)
    #expect(pane.transcript.gate != nil)
  }

  // MARK: The harness's answer (110859)

  /// A channel that answers every `decide` at once, as the harness would: taken, or
  /// refused in its words.
  final class AnsweringChannel: MicaChannel {
    var refusal: String?
    /// Held answers wait for `answerHeld()`, as a harness slow to answer would.
    var holds = false
    var held: [String] = []
    var deliver: (@MainActor (MicaChannelEvent) -> Void)?
    init(refusal: String?) { self.refusal = refusal }
    func answerHeld() {
      let asks = held
      held = []
      for ask in asks { deliver?(.decideAnswered(ask: ask, refusal: refusal)) }
    }
    func start(_ deliver: @escaping @MainActor (MicaChannelEvent) -> Void) throws {
      self.deliver = deliver
    }
    func send(_ input: MicaInput) {}
    func end() {}
    var processID: pid_t? { nil }
    var decidesInHarness: Bool { true }
    func decide(ask: String, approve: Bool) { answer(ask) }
    func decideFiveMinutes(ask: String) { answer(ask) }
    private func answer(_ ask: String) {
      if holds { held.append(ask) } else { deliver?(.decideAnswered(ask: ask, refusal: refusal)) }
    }
  }

  private func answeringPane(
    refusal: String?, channel: AnsweringChannel? = nil
  ) -> ProtocolPane {
    let channel = channel ?? AnsweringChannel(refusal: refusal)
    let pane = ProtocolPane()
    pane.agentChannel = { channel }
    pane.start(LaunchCommand(executable: "/usr/bin/true", arguments: [], environment: [:]))
    pane.receive(.message(.hello(protocolVersion: 2, version: "1.109.0", features: [])))
    pane.receive(.message(.approve(command: "ls", detail: "", ask: "17")))
    return pane
  }

  /// The bug of 6 Dec, 13:07: Approve for 5 Minutes on a banner, refused by the harness
  /// (in maha's words), was said nowhere: no note, nothing in the transcript but a
  /// diagnostic. (That gate, `remember --- /remember 2026-12-06`, stops offering the five
  /// minutes with scopekit's fix; the refusal path is the same for any refusal.)
  @Test func aRefusedFiveMinutesIsSaidInThePaneAndToTheNotification() {
    let why = "the approval 17 opens no five-minute pass: answer it another way"
    let pane = answeringPane(refusal: why)
    let heard = Heard<ApprovalOutcome>()
    #expect(
      pane.answerApproval(ask: "17", verdict: .approveForFiveMinutes) { heard.add($0) } == .sent)
    #expect(heard.all == [.refused(why)])
    #expect(pane.transcript.entries.contains { $0.content == .status("Not sent: \(why).") })
    #expect(
      !pane.transcript.entries.contains {
        if case .diagnostic = $0.content { true } else { false }
      }, "no diagnostic line any more")
  }

  @Test func aTakenAnswerIsToldAndSaysNothing() {
    let pane = answeringPane(refusal: nil)
    let heard = Heard<ApprovalOutcome>()
    #expect(pane.answerApproval(ask: "17", verdict: .approve) { heard.add($0) } == .sent)
    #expect(heard.all == [.decided])
    #expect(
      !pane.transcript.entries.contains {
        if case .status(let text) = $0.content { text.hasPrefix("Not sent") } else { false }
      })
  }

  @Test func theCardsOwnAnswerIsRefusedInThePaneToo() {
    let pane = answeringPane(refusal: "gate already answered")
    #expect(pane.decide("y"))
    #expect(
      pane.transcript.entries.contains { $0.content == .status("Not sent: gate already answered.") })
  }

  @Test func anAnswerNeverSentIsNeverHeard() {
    let (pane, _) = pane(decidesInHarness: false)
    let heard = Heard<ApprovalOutcome>()
    #expect(pane.answerApproval(ask: "17", verdict: .approve) { heard.add($0) } != .sent)
    #expect(heard.all.isEmpty)
  }

  /// The reviewer's nit: an answer outstanding when the session ends is forgotten, so a
  /// late word from the harness tells nobody (the notification's wait times out alone).
  @Test func anAnswerOutstandingAtTheEndIsForgotten() {
    let channel = AnsweringChannel(refusal: "too late")
    channel.holds = true
    let pane = answeringPane(refusal: nil, channel: channel)
    let heard = Heard<ApprovalOutcome>()
    #expect(pane.answerApproval(ask: "17", verdict: .approve) { heard.add($0) } == .sent)
    pane.receive(.exited(0))
    channel.answerHeld()
    #expect(heard.all.isEmpty)
  }

  /// The reviewer's nit: a card key with no gate open answers nothing, so no click is
  /// logged.
  @Test func aKeyWithNoGateOpenIsNoClick() {
    let pane = ProtocolPane()
    pane.agentChannel = { AnsweringChannel(refusal: nil) }
    pane.start(LaunchCommand(executable: "/usr/bin/true", arguments: [], environment: [:]))
    pane.receive(.message(.hello(protocolVersion: 2, version: "1.109.0", features: [])))
    let clicks = Heard<String>()
    pane.onEvent = { event in
      if case .approvalClicked(let answer, _) = event { clicks.add(answer) }
    }
    #expect(!pane.decide("y"))
    #expect(clicks.all.isEmpty)
  }

  @Test func aKeyOnAnOpenGateIsAClick() {
    let pane = answeringPane(refusal: nil)
    let clicks = Heard<String>()
    pane.onEvent = { event in
      if case .approvalClicked(let answer, let ask) = event { clicks.add("\(answer) \(ask ?? "-")") }
    }
    #expect(pane.decide("y"))
    #expect(clicks.all == ["y 17"])
  }

  @Test func theLogNamesEachAnswer() {
    #expect(ProtocolPane.decisionWord("y") == "approve")
    #expect(ProtocolPane.decisionWord("n") == "deny")
    #expect(ProtocolPane.decisionWord("5") == "five-minutes")
    #expect(ProtocolPane.decisionWord(ApprovalOffer.readPassAnswer) == "read-pass")
    #expect(ProtocolPane.decisionWord("cancel") == "choice cancel")
  }

  @Test func aSessionThatHasEndedSendsNothing() {
    let (pane, channel) = pane()
    pane.receive(.exited(0))
    #expect(pane.answerApproval(ask: "17", verdict: .approve) == .notAnswered("The agent has stopped."))
    #expect(channel.decided.isEmpty)
  }
}
