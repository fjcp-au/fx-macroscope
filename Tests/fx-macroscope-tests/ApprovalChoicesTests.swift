import Foundation
import MacsSharedCore
import MicroProtocol
import Testing

@testable import fx_macroscope
import MacsModel
@testable import MacsTerminal

/// An approval with choices (macs-7; fx-microprotocol 6.6.0, the cold-resume gate): the
/// card's buttons in the Mac's order, and each answer sent as the choice's id.
@MainActor
struct ApprovalChoicesTests {
  private let cold = MicaChoices(
    items: [
      MicaChoice(id: "send", label: "Send"), MicaChoice(id: "compact", label: "Compact first"),
      MicaChoice(id: "clear", label: "Clear context"), MicaChoice(id: "cancel", label: "Cancel"),
    ], defaultID: "send")

  // MARK: The buttons

  @Test func noChoicesKeepsYesAndNo() {
    #expect(ApprovalChoiceButtons(nil) == nil)
  }

  /// Cancel first (the cancel button), the rest in the wire's order, the default last (the
  /// default button), as Deny and Approve sit on a plain card.
  @Test func cancelFirstTheDefaultLast() throws {
    let buttons = try #require(ApprovalChoiceButtons(cold)).buttons
    #expect(buttons.map(\.id) == ["cancel", "compact", "clear", "send"])
    #expect(buttons.map(\.label) == ["Cancel", "Compact first", "Clear context", "Send"])
    #expect(buttons.map(\.isCancel) == [true, false, false, false])
    #expect(buttons.map(\.isDefault) == [false, false, false, true])
    #expect(ApprovalChoiceButtons(cold)?.defaultID == "send")
  }

  @Test func withoutCancelOrADefaultTheFirstIsTheDefault() throws {
    let choices = try #require(
      MicaChoices(items: [MicaChoice(id: "a", label: "A"), MicaChoice(id: "b", label: "B")]))
    let buttons = try #require(ApprovalChoiceButtons(choices)).buttons
    #expect(buttons.map(\.id) == ["b", "a"])
    #expect(buttons.contains { $0.isCancel } == false)
  }

  @Test func aCancelThatIsTheDefaultIsTheDefaultButton() throws {
    let choices = try #require(
      MicaChoices(
        items: [MicaChoice(id: "go", label: "Go"), MicaChoice(id: "cancel", label: "Cancel")],
        defaultID: "cancel"))
    let buttons = try #require(ApprovalChoiceButtons(choices)).buttons
    #expect(buttons.map(\.id) == ["go", "cancel"])
    #expect(buttons.map(\.isDefault) == [false, true])
    #expect(buttons.map(\.isCancel) == [false, false], "one button, one role")
  }

  // MARK: The answers

  final class Channel: MicaChannel {
    var sent: [MicaInput] = []
    var decided: [(ask: String, approve: Bool)] = []
    var chosen: [(ask: String, choice: String)] = []
    var inHarness = true
    var knowsChoices = true
    var decidesInHarness: Bool { inHarness }
    func decidesChoiceInHarness(ask: String) -> Bool { knowsChoices }
    func start(_ deliver: @escaping @MainActor (MicaChannelEvent) -> Void) throws {}
    func send(_ input: MicaInput) { sent.append(input) }
    func end() {}
    var processID: pid_t? { nil }
    func decide(ask: String, approve: Bool) { decided.append((ask, approve)) }
    func decideReadPass(ask: String) {}
    func decideFiveMinutes(ask: String) {}
    func decideChoice(ask: String, choice: String) { chosen.append((ask, choice)) }
  }

  private func pane(
    choices: MicaChoices?, inHarness: Bool = true, knowsChoices: Bool = true
  ) -> (ProtocolPane, Channel) {
    let channel = Channel()
    channel.inHarness = inHarness
    channel.knowsChoices = knowsChoices
    let pane = ProtocolPane()
    pane.agentChannel = { channel }
    pane.start(LaunchCommand(executable: "/usr/bin/true", arguments: [], environment: [:]))
    pane.receive(.message(.hello(protocolVersion: 2, version: "1.200.0", features: [])))
    pane.receive(
      .message(.approve(command: "resume", detail: "", ask: "17", choices: choices)))
    return (pane, channel)
  }

  /// A choice goes to the harness by the gate's ask (scopekit 7.5.0's `decide` with
  /// `choice`), never as a plain approve or deny.
  @Test func aChoiceGoesToTheHarnessByItsAsk() {
    let (pane, channel) = pane(choices: cold)
    #expect(pane.transcript.gateChoices != nil)
    #expect(pane.decide("compact"))
    #expect(channel.chosen.map { $0.ask } == ["17"])
    #expect(channel.chosen.map { $0.choice } == ["compact"])
    #expect(channel.decided.isEmpty, "never as an approve or a deny")
    #expect(channel.sent.isEmpty)
    #expect(pane.transcript.gate == nil)
  }

  /// With no harness to decide, the choice goes as input, its id the answer.
  @Test func aChoiceWithoutTheHarnessGoesAsInput() {
    let (pane, channel) = pane(choices: cold, inHarness: false)
    #expect(pane.decide("compact"))
    #expect(channel.sent == [.decision("compact")])
    #expect(channel.chosen.isEmpty)
  }

  /// A harness that hasn't shown it knows choices for this ask (an older maha, which would
  /// approve: Cancel turned into Send) gets nothing; the choice goes as input.
  @Test func aChoiceUnderAnOlderHarnessGoesAsInput() {
    let (pane, channel) = pane(choices: cold, knowsChoices: false)
    #expect(pane.decide("cancel"))
    #expect(channel.sent == [.decision("cancel")])
    #expect(channel.chosen.isEmpty)
    #expect(channel.decided.isEmpty)
  }

  /// The harness's `decide` can't carry a comment, so a choice with one goes as input.
  @Test func aChoiceCarriesItsComment() {
    let (pane, channel) = pane(choices: cold)
    #expect(pane.decide("send", comment: "go on"))
    #expect(channel.sent == [.decision("send: go on")])
    #expect(channel.chosen.isEmpty)
  }

  /// A choice spelt like a plain answer is still the choice.
  @Test func aChoiceSpeltLikeYesIsStillAChoice() throws {
    let choices = try #require(
      MicaChoices(items: [MicaChoice(id: "y", label: "Yes"), MicaChoice(id: "cancel", label: "Cancel")]))
    let (pane, channel) = pane(choices: choices)
    #expect(pane.decide("y"))
    #expect(channel.chosen.map { $0.choice } == ["y"])
    #expect(channel.decided.isEmpty)
  }

  /// A banner posted with Approve and Deny at a gate with choices (an older app's, or one
  /// whose choices have no category of their own) still answers as the plain y and n by
  /// the ask (Send and Cancel at the cold gate), and never offers Approve for 5 Minutes.
  @Test func aChoiceGatesNotificationApprovesPlainly() {
    let (pane, channel) = pane(choices: cold)
    #expect(pane.openApprovalAsk == "17")
    #expect(!pane.openApprovalOffersFiveMinutes)
    #expect(pane.answerApproval(ask: "17", verdict: .approve) == .sent)
    #expect(channel.decided.map { $0.ask } == ["17"])
    #expect(channel.decided.map { $0.approve } == [true])
    #expect(channel.chosen.isEmpty)
  }

  /// A choice can't land on a later gate: it goes by the ask it was chosen at, and once
  /// that gate has closed nothing is sent.
  @Test func aStaleChoiceSendsNothing() {
    let (pane, channel) = pane(choices: cold)
    #expect(pane.decide("compact"))
    pane.receive(.message(.approve(command: "ls", detail: "", ask: "18", choices: nil)))
    #expect(!pane.decide("compact"), "not a choice of the new gate")
    #expect(channel.chosen.map { $0.ask } == ["17"])
    #expect(channel.decided.isEmpty)
    #expect(channel.sent.isEmpty)
  }

  @Test func aPlainGateKeepsItsNotificationButtons() {
    let (pane, _) = pane(choices: nil)
    #expect(pane.openApprovalAsk == "17")
  }

  @Test func aPlainGateStillDecidesInTheHarness() {
    let (pane, channel) = pane(choices: nil)
    #expect(pane.transcript.gateChoices == nil)
    #expect(pane.decide("y"))
    #expect(channel.decided.map { $0.approve } == [true])
    #expect(channel.sent.isEmpty)
  }
}

/// MICA's `limit` event (macs-7) reaches the window as `limitChanged`, and the store keeps it
/// for the row; the bare event lifts it.
@MainActor
struct LimitEventTests {
  @Test func theLimitEventReachesTheWindowAndTheBareOneLiftsIt() {
    let pane = ProtocolPane()
    var events: [SessionEvent] = []
    pane.onEvent = { events.append($0) }
    pane.receive(.message(.limit(MicaLimit(kind: .credit, topup: true))))
    pane.receive(.message(.limit(nil)))
    let limits: [LimitStatus?] = events.compactMap {
      if case .limitChanged(let limit) = $0 { limit } else { nil }
    }
    #expect(limits == [LimitStatus(kind: .credit, topup: true), nil])
  }

  @Test func theStoreKeepsTheLimitUntilItLifts() throws {
    let store = MicroSpaceStore()
    let space = store.openMicroSpace(at: URL(fileURLWithPath: "/tmp/macs-limit/ms"))
    let id = try #require(store.addSession(to: space.id)).id
    store.recordLimit(id, LimitStatus(kind: .credit))
    #expect(store.session(id)?.limit == LimitStatus(kind: .credit))
    store.recordLimit(id, nil)
    #expect(store.session(id)?.limit == nil)
  }
}
