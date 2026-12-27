import Foundation
import MacroHarness
import MacsSharedCore
import MicroProtocol
import Testing
import UserNotifications

@testable import fx_macroscope
import MacsModel
@testable import MacsTerminal

/// A yes/no/cancel question (175823; arch's 053359 design): the banner's buttons, the answer
/// each one sends, the card's words and the cold-resume banner's buttons.
@MainActor
struct YesNoCancelTests {
  private let question = MicaChoices(
    items: [
      MicaChoice(id: "yes", label: "Yes"), MicaChoice(id: "no", label: "No"),
      MicaChoice(id: "cancel", label: "Cancel"),
    ], defaultID: "yes")
  private let cold = MicaChoices(
    items: [
      MicaChoice(id: "send", label: "Send"), MicaChoice(id: "compact", label: "Compact first"),
      MicaChoice(id: "clear", label: "Clear context"), MicaChoice(id: "cancel", label: "Cancel"),
    ], defaultID: "send")

  private func pane(
    command: String = "ask-yes-no: Merge it?", choices: MicaChoices?
  ) -> (ProtocolPane, ApprovalChoicesTests.Channel) {
    let channel = ApprovalChoicesTests.Channel()
    let pane = ProtocolPane()
    pane.agentChannel = { channel }
    pane.start(LaunchCommand(executable: "/usr/bin/true", arguments: [], environment: [:]))
    pane.receive(.message(.hello(protocolVersion: 2, version: "1.200.0", features: [])))
    pane.receive(
      .message(.approve(command: command, detail: "", ask: "17", choices: choices)))
    return (pane, channel)
  }

  // MARK: The banner's category

  @Test func theOpenGatesChoicesPickTheCategory() {
    #expect(pane(choices: question).0.openApprovalChoiceCategory == "yes-no-cancel")
    #expect(pane(command: "resume", choices: cold).0.openApprovalChoiceCategory == "cold-resume")
    #expect(
      pane(command: "ls", choices: nil).0.openApprovalChoiceCategory == nil,
      "a plain approval keeps Approve and Deny")
  }

  @Test func theBannerCarriesTheChoiceCategory() throws {
    let factory = FakeSessionPaneFactory()
    let notifier = FakeAttentionNotifier()
    notifier.isAppActive = false
    let model = AppModel(factory: factory, validate: { .success($0) }, notifier: notifier)
    defer { withExtendedLifetime(model) {} }
    model.openMicroSpace(at: URL(fileURLWithPath: "/tmp/ws-yes-no"))
    factory.made[0].emit(.activityChanged(.working))
    let pane = factory.made[0]
    pane.openApprovalAsk = "17"
    pane.openApprovalChoiceCategory = "yes-no-cancel"
    pane.emit(.notificationReceived(title: "", body: "approve? ask-yes-no: Merge it?"))
    pane.emit(.activityChanged(.approval))
    #expect(notifier.notifiedApprovalCategories == ["yes-no-cancel"])
  }

  // MARK: The buttons' actions

  @Test func aYesNoCancelBannerHasYesNoAndCancel() throws {
    let categories = ApprovalNotification.categories
    let category = try #require(categories.first { $0.identifier == "yes-no-cancel" })
    #expect(category.actions.map(\.title) == ["Yes", "No", "Cancel"])
    #expect(category.options.contains(.customDismissAction))
    // Cancel works from the lock screen, as the phone's does; Yes and No need the Mac unlocked.
    #expect(category.actions.map { $0.options.contains(.authenticationRequired) } == [true, true, false])
  }

  @Test func aColdResumeBannerHasCompactSendAndNotNow() throws {
    let category = try #require(
      ApprovalNotification.categories.first { $0.identifier == "cold-resume" })
    #expect(category.actions.map(\.title) == ["Compact first", "Send", "Not now"])
    #expect(category.actions.map { $0.options.contains(.authenticationRequired) } == [true, true, false])
  }

  @Test func eachActionStandsForItsChoice() {
    #expect(ApprovalNotification.decision(forAction: "yes-no-cancel-yes") == .choice("yes"))
    #expect(ApprovalNotification.decision(forAction: "yes-no-cancel-no") == .choice("no"))
    #expect(ApprovalNotification.decision(forAction: "yes-no-cancel-cancel") == .choice("cancel"))
    #expect(ApprovalNotification.decision(forAction: "cold-resume-compact") == .choice("compact"))
    #expect(ApprovalNotification.decision(forAction: "cold-resume-send") == .choice("send"))
    #expect(ApprovalNotification.decision(forAction: "cold-resume-cancel") == .choice("cancel"))
    #expect(ApprovalNotification.decision(forAction: "limited-try-now") == nil)
    #expect(ApprovalNotification.decision(forAction: "approve") == .approve)
    #expect(ApprovalNotification.decision(forAction: "com.apple.UNNotificationDefaultActionIdentifier") == nil)
  }

  // MARK: The answers

  /// A tap goes to the harness by the gate's ask, as the card's button does.
  @Test func aTapOfNoReachesTheAgentAsNo() {
    let (pane, channel) = pane(choices: question)
    #expect(pane.answerApproval(ask: "17", verdict: .choice("no")) == .sent)
    #expect(channel.chosen.map { $0.choice } == ["no"])
    #expect(channel.decided.isEmpty, "never as an approve or a deny")
    #expect(pane.transcript.gate == nil)
  }

  @Test func aStaleTapSendsNothing() {
    let (pane, channel) = pane(choices: question)
    #expect(pane.answerApproval(ask: "16", verdict: .choice("yes")) != .sent)
    #expect(channel.chosen.isEmpty)
  }

  @Test func aChoiceTheGateDidNotOfferSendsNothing() {
    let (pane, channel) = pane(choices: question)
    #expect(pane.answerApproval(ask: "17", verdict: .choice("send")) != .sent)
    #expect(channel.chosen.isEmpty)
    #expect(channel.sent.isEmpty)
  }

  @Test func textWithTheAnswerGoesAsYesColonText() {
    let (pane, channel) = pane(choices: question)
    #expect(pane.decide("yes", comment: "but squash it"))
    #expect(channel.sent == [.decision("yes: but squash it")])
  }

  @Test func aNotAnsweredNoteForAChoiceIsNotAnApprovalOrADenial() {
    let said = ApprovalNotification.notAnswered(verdict: .choice("no"), why: "gone", alert: "")
    #expect(said.title == "Not answered")
    #expect(ApprovalNotification.notAnswered(verdict: .deny, why: "gone", alert: "").title == "Not denied")
  }

  // MARK: The card's words

  @Test func theCardShowsAQuestionPlainUnderQuestion() {
    let card = ApprovalChoices.card(command: "ask-yes-no: Merge it?", choices: question)
    #expect(card.heading == "Question")
    #expect(card.text == "Merge it?")
    #expect(card.plain)
  }

  @Test func otherCardsReadAsBefore() {
    let plain = ApprovalChoices.card(command: "git push", choices: nil)
    #expect(plain.heading == "Approve?")
    #expect(plain.text == "git push")
    #expect(plain.plain == false)
    let resume = ApprovalChoices.card(command: "resume", choices: cold)
    #expect(resume.heading == "Choose")
    #expect(resume.plain == false)
  }
}
