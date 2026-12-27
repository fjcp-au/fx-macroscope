import Foundation
import MicroProtocol
import Testing

@testable import fx_macroscope
import MacsModel
@testable import MacsTerminal

/// scopekit 2.x in the app: an approval answered by its ask's id (maha's `decide`), Pause
/// as an input, a harness-sent line, and the usage board's newest-wins rule.
@MainActor
struct DecideByIdTests {
  /// A MICA that records what the pane sends it, and what it asks the harness to decide.
  final class Channel: MicaChannel {
    var sent: [MicaInput] = []
    var decided: [(ask: String, approve: Bool)] = []
    var readPassed: [String] = []
    var fiveMinuted: [String] = []
    let decidesInHarness: Bool
    init(decidesInHarness: Bool) { self.decidesInHarness = decidesInHarness }
    func start(_ deliver: @escaping @MainActor (MicaChannelEvent) -> Void) throws {}
    func send(_ input: MicaInput) { sent.append(input) }
    func end() {}
    var processID: pid_t? { nil }
    func decide(ask: String, approve: Bool) { decided.append((ask, approve)) }
    func decideReadPass(ask: String) { readPassed.append(ask) }
    func decideFiveMinutes(ask: String) { fiveMinuted.append(ask) }
  }

  private func pane(
    decidesInHarness: Bool, ask: String? = "17", features: [String] = [],
    readPassHost: String? = nil, command: String = "ls"
  ) -> (ProtocolPane, Channel) {
    let channel = Channel(decidesInHarness: decidesInHarness)
    let pane = ProtocolPane()
    pane.agentChannel = { channel }
    pane.start(LaunchCommand(executable: "/usr/bin/true", arguments: [], environment: [:]))
    pane.receive(.message(.hello(protocolVersion: 2, version: "1.109.0", features: features)))
    pane.receive(
      .message(
        .approve(command: command, detail: "list", ask: ask, readPassHost: readPassHost)))
    return (pane, channel)
  }

  // MARK: Chrome read pass

  @Test func theOfferNamesTheHostAndHidesFiveMinutes() {
    let (pane, _) = pane(decidesInHarness: true, readPassHost: "docs.rs")
    let offer = pane.transcript.approvalOffer
    #expect(offer?.offersReadPass == true)
    #expect(offer?.readPassTitle == "Approve reads on docs.rs")
    #expect(offer?.offersFiveMinutes == false)

    let (tabs, _) = self.pane(decidesInHarness: true, readPassHost: "")
    #expect(tabs.transcript.approvalOffer?.readPassTitle == "Approve reads")

    let (plain, _) = self.pane(decidesInHarness: true)
    #expect(plain.transcript.approvalOffer?.offersReadPass == false)
    #expect(plain.transcript.approvalOffer?.offersFiveMinutes == true)
  }

  @Test func aReadPassGoesToTheHarnessByTheAsksId() {
    let (pane, channel) = pane(decidesInHarness: true, readPassHost: "docs.rs")
    #expect(pane.decide("r"))
    #expect(channel.readPassed == ["17"])
    #expect(channel.decided.isEmpty)
    #expect(channel.sent.isEmpty)
    #expect(pane.transcript.gate == nil)
    #expect(
      pane.transcript.entries.contains { $0.content == .decision("Approved reads on docs.rs") })
  }

  @Test func aReadPassWithoutTheHarnessGoesAsTheRawDecision() {
    let (pane, channel) = pane(decidesInHarness: false, readPassHost: "docs.rs")
    #expect(pane.decide("r"))
    #expect(channel.readPassed.isEmpty)
    #expect(channel.sent == [.decision("r")])

    let (commented, commentedChannel) = self.pane(decidesInHarness: true, readPassHost: "docs.rs")
    #expect(commented.decide("r", comment: "just reading"))
    #expect(commentedChannel.readPassed.isEmpty)
    #expect(commentedChannel.sent == [.decision("r: just reading")])
  }

  @Test func aReadPassIsNeverSentForAGateThatDidNotOfferIt() {
    let (pane, channel) = pane(decidesInHarness: true)
    #expect(!pane.decide("r"))
    #expect(channel.readPassed.isEmpty)
    #expect(channel.sent.isEmpty)
    #expect(pane.transcript.gate != nil, "the approval is still open")
  }

  @Test func aPlainYesGoesByTheAsksId() {
    let (pane, channel) = pane(decidesInHarness: true)
    #expect(pane.decide("y"))
    #expect(channel.decided.map(\.ask) == ["17"])
    #expect(channel.decided.map(\.approve) == [true])
    #expect(channel.sent.isEmpty, "no input line: it can't land on a later gate")
    #expect(pane.transcript.gate == nil)
    #expect(
      pane.transcript.entries.contains { $0.content == .decision("Approved") },
      "the row is drawn as before")
  }

  @Test func aNoIsADeny() {
    let (pane, channel) = pane(decidesInHarness: true)
    #expect(pane.decide("n"))
    #expect(channel.decided.map(\.approve) == [false])
    #expect(channel.sent.isEmpty)
  }

  // MARK: Approve for 5 Minutes

  @Test func fiveMinutesGoesToTheHarnessByTheAsksId() {
    let (pane, channel) = pane(decidesInHarness: true)
    #expect(pane.offersFiveMinutes)
    #expect(pane.decide("5"))
    #expect(channel.fiveMinuted == ["17"])
    #expect(channel.decided.isEmpty)
    #expect(channel.sent.isEmpty, "no input line: it can't land on a later gate")
    #expect(pane.transcript.gate == nil)
  }

  @Test func fiveMinutesIsNeverSentWhereItIsntOffered() {
    // A read pass is offered instead.
    let (reads, readsChannel) = pane(decidesInHarness: true, readPassHost: "docs.rs")
    #expect(!reads.offersFiveMinutes)
    #expect(!reads.decide("5"))
    #expect(readsChannel.fiveMinuted.isEmpty)
    #expect(readsChannel.sent.isEmpty)
    #expect(reads.transcript.gate != nil, "the approval is still open")
    // A Chrome command: MICA opens no pass for it.
    let (chrome, chromeChannel) = pane(decidesInHarness: true, command: "chrome-open-unsandboxed")
    #expect(!chrome.offersFiveMinutes)
    #expect(!chrome.decide("5"))
    #expect(chromeChannel.fiveMinuted.isEmpty)
    #expect(chromeChannel.sent.isEmpty)
    // And from a notification, said why.
    #expect(
      chrome.answerApproval(ask: "17", verdict: .approveForFiveMinutes)
        == .notAnswered("That approval can't open five minutes of approvals."))
    #expect(chromeChannel.fiveMinuted.isEmpty)
  }

  @Test func fiveMinutesWithoutTheHarnessGoesAsTheRawDecision() {
    let (pane, channel) = pane(decidesInHarness: false)
    #expect(pane.decide("5"))
    #expect(channel.fiveMinuted.isEmpty)
    #expect(channel.sent == [.decision("5")])
  }

  @Test func commentsStillGoAsInput() {
    let (five, fiveChannel) = pane(decidesInHarness: true)
    #expect(five.decide("5", comment: "for the build"))
    #expect(fiveChannel.fiveMinuted.isEmpty)
    #expect(fiveChannel.sent == [.decision("5: for the build")])

    let (commented, commentedChannel) = pane(decidesInHarness: true)
    #expect(commented.decide("n", comment: "not now"))
    #expect(commentedChannel.decided.isEmpty)
    #expect(commentedChannel.sent == [.decision("n: not now")])
  }

  @Test func withoutAnAskTheAnswerGoesAsInput() {
    let (pane, channel) = pane(decidesInHarness: true, ask: nil)
    #expect(pane.decide("y"))
    #expect(channel.decided.isEmpty)
    #expect(channel.sent == [.decision("y")])
  }

  @Test func aChannelThatCantDecideSendsInput() {
    let (pane, channel) = pane(decidesInHarness: false)
    #expect(pane.decide("y"))
    #expect(channel.decided.isEmpty)
    #expect(channel.sent == [.decision("y")])
  }

  @Test func noOpenApprovalMeansNothingSent() {
    let (pane, channel) = pane(decidesInHarness: true)
    #expect(pane.decide("y"))
    #expect(!pane.decide("y"))
    #expect(channel.decided.count == 1)
  }

  // MARK: Pause

  @Test func aPauseIsOneInputWhenMICAAcceptsIt() {
    let channel = Channel(decidesInHarness: false)
    let pane = ProtocolPane()
    pane.agentChannel = { channel }
    pane.start(LaunchCommand(executable: "/usr/bin/true", arguments: [], environment: [:]))
    pane.receive(.message(.hello(protocolVersion: 2, version: "1.109.0", features: [MicaFeature.pause])))
    pane.receive(.message(.title(activity: .idle)))
    pane.receive(.message(.testPrompt()))
    #expect(pane.pause())
    #expect(channel.sent == [.pause])
  }

  // MARK: Harness lines

  @Test func aLineTheHarnessQueuedIsntTheHumans() {
    let pane = ProtocolPane()
    pane.transcript.started()
    let entry = MicaRecordEntry(
      seq: 1, at: "2026-11-16T09:00:00+11:00", body: .user(text: "check your macromail"),
      origin: MicaOrigin.mail)
    pane.receive(.message(.entry(entry)))
    #expect(
      pane.transcript.entries.contains {
        $0.content == .harnessLine("check your macromail", origin: MicaOrigin.mail)
      })
    #expect(!pane.transcript.entries.contains { $0.content == .submission("check your macromail") })
  }

  // MARK: Usage from connect

  @Test func aSlowerReportNeverBringsOlderFiguresBack() {
    let base = Date(timeIntervalSince1970: 1_794_402_300)
    func limits(_ at: TimeInterval, _ five: Double) -> MicaUsageLimits {
      MicaUsageLimits(
        source: MicaUsageLimits.claudeSubscription, observedAt: base + at,
        windows: [.init(name: "five_hour", utilization: five, resetsAt: base + 3600)])
    }
    let usage = UsageState()
    usage.board.keep(limits(60, 0.3))
    usage.board.keep(limits(0, 0.1))
    #expect(usage.board.newest.map(\.windows.first?.utilization) == [0.3])
    usage.board.keep(limits(120, 0.4))
    #expect(usage.board.newest.map(\.windows.first?.utilization) == [0.4])
  }
}
