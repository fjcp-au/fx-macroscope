import Foundation
import MacroHarness
import MacsSharedCore
import Testing

@testable import MacsModel

/// Agents starting agents, as Macs shows it (fx-microprotocol's `docs/agent-starting.md`):
/// the "started by" words, and what the store keeps of who started a session and its
/// progress. (The agent records are the Audit trail's now, read through scopekit.)
@MainActor
struct AgentStartingTests {
  // MARK: Started by

  @Test func anAgentsStarterAndRoleAreSaid() {
    let summary = HarnessSessionSummary(starter: "arch/arch", role: .review)
    #expect(StartedBy.text(for: summary) == "arch/arch, review")
  }

  @Test func theRoleOtherIsLeftOut() {
    let summary = HarnessSessionSummary(starter: "arch/arch", role: .other)
    #expect(StartedBy.text(for: summary) == "arch/arch")
  }

  @Test func aStarterWithoutARoleIsJustTheStarter() {
    #expect(StartedBy.text(for: HarnessSessionSummary(starter: "arch/arch")) == "arch/arch")
  }

  @Test func nothingIsSaidWhenHumanStartedItOrTheFieldsAreAbsent() {
    #expect(StartedBy.text(for: nil) == nil)
    #expect(StartedBy.text(for: HarnessSessionSummary()) == nil)
    #expect(StartedBy.text(for: HarnessSessionSummary(starter: "felix")) == nil)
    #expect(StartedBy.text(for: HarnessSessionSummary(starter: "felix", role: .review)) == nil)
    #expect(StartedBy.text(for: HarnessSessionSummary(starter: "")) == nil)
    #expect(StartedBy.text(for: HarnessSessionSummary(role: .review)) == nil)
  }

  // MARK: Ends itself (item 004700)

  @Test func aHelperAnotherAgentStartedEndsItselfOnACleanExit() {
    #expect(StartedBy.endsItselfOnCleanExit(HarnessSessionSummary(starter: "arch/arch", role: .review)))
    #expect(StartedBy.endsItselfOnCleanExit(HarnessSessionSummary(starter: "arch/arch")))
    #expect(StartedBy.endsItselfOnCleanExit(HarnessSessionSummary(starter: "arch/arch", role: .design)))
  }

  @Test func anEngineerIsAStandingAgent() {
    #expect(!StartedBy.endsItselfOnCleanExit(HarnessSessionSummary(starter: "arch/arch", role: .coding)))
  }

  @Test func anAgentThatStaysAwakeIsAStandingAgent() {
    let summary = HarnessSessionSummary(starter: "arch/arch", role: .review, stayAwake: true)
    #expect(!StartedBy.endsItselfOnCleanExit(summary))
  }

  @Test func humansOwnAgentNeverEndsItself() {
    #expect(!StartedBy.endsItselfOnCleanExit(nil))
    #expect(!StartedBy.endsItselfOnCleanExit(HarnessSessionSummary()))
    #expect(!StartedBy.endsItselfOnCleanExit(HarnessSessionSummary(starter: "felix", role: .review)))
  }

  @Test func theSentenceReadsAsHelp() {
    #expect(StartedBy.sentence("arch/arch, review") == "started by arch/arch, review")
  }

  @Test func theStoreRecordsAndClearsWhoStartedASession() throws {
    let store = MicroSpaceStore()
    let space = store.openMicroSpace(at: URL(fileURLWithPath: "/tmp/ws-a"))
    let session = try #require(store.addSession(to: space.id))
    #expect(store.session(session.id)?.startedBy == nil)
    store.recordStartedBy(session.id, "arch/arch, review")
    #expect(store.session(session.id)?.startedBy == "arch/arch, review")
    store.recordStartedBy(session.id, nil)
    #expect(store.session(session.id)?.startedBy == nil)
  }

  @Test func theStoreRecordsAnAgentsProgressAndDropsItWhenTheSessionEnds() throws {
    let store = MicroSpaceStore()
    let space = store.openMicroSpace(at: URL(fileURLWithPath: "/tmp/ws-a"))
    let session = try #require(store.addSession(to: space.id))
    #expect(store.session(session.id)?.progress == nil)
    let progress = HarnessAgentProgress(done: 3, total: 7, label: "tests")
    store.recordProgress(session.id, progress)
    #expect(store.session(session.id)?.progress == progress)
    store.markExited(session.id, code: 0)
    #expect(store.session(session.id)?.progress == nil)
  }

  // MARK: Tool call (item 140832)

  /// The first `tool` true sets the time, a repeat keeps it, false clears it; each says
  /// when to look again while the call is under its second.
  @Test func theFirstSeenToolTimeIsSetKeptAndCleared() {
    var seen = ToolCallSeen()
    #expect(seen.take(open: true, now: 10) == 11)
    #expect(seen.startedAt == 10 && !seen.shown)
    #expect(seen.take(open: true, now: 10.5) == 11)
    #expect(seen.startedAt == 10 && !seen.shown, "a repeat keeps the first time")
    #expect(seen.lookAgain(now: 11) == nil)
    #expect(seen.shown, "a second on, the call shows")
    #expect(seen.take(open: false, now: 12) == nil)
    #expect(seen.startedAt == nil && !seen.shown)
  }

  @Test func aCallUnderASecondStaysWorking() {
    var seen = ToolCallSeen()
    seen.take(open: true, now: 10)
    seen.lookAgain(now: 10.9)
    seen.take(open: false, now: 10.95)
    #expect(!seen.shown)
    #expect(seen.lookAgain(now: 11.5) == nil && !seen.shown)
  }

  @Test func theStoreKeepsAnAgentsToolCallAndDropsItWhenTheSessionEnds() throws {
    let store = MicroSpaceStore()
    let space = store.openMicroSpace(at: URL(fileURLWithPath: "/tmp/ws-a"))
    let session = try #require(store.addSession(to: space.id))
    #expect(store.recordToolCall(session.id, open: true, now: 10) == 11)
    #expect(store.session(session.id)?.toolCall.shown == false)
    #expect(store.lookAgainAtToolCall(session.id, now: 11) == nil)
    #expect(store.session(session.id)?.toolCall.shown == true)
    store.markExited(session.id, code: 0)
    #expect(store.session(session.id)?.toolCall == ToolCallSeen())
  }

  // MARK: The open call (114833)

  /// The summary's `open_call` is kept while a call is open, replaced as it changes, and
  /// dropped with the call; one that arrives with no call open is never kept.
  @Test func theOpenCallLivesAndDiesWithTheToolCall() {
    let gate = OpenCall(tool: "release-gate", call: "c1", more: 2)
    var seen = ToolCallSeen()
    seen.take(openCall: gate)
    #expect(seen.openCall == nil, "no call open: a stale name is not kept")
    seen.take(open: true, now: 10)
    seen.take(openCall: gate)
    #expect(seen.openCall == gate)
    seen.take(open: true, now: 11)
    #expect(seen.openCall == gate, "a repeat of tool true keeps the name")
    seen.take(open: false, now: 12)
    #expect(seen.openCall == nil)
  }

  @Test func theStoreKeepsAnAgentsOpenCall() throws {
    let store = MicroSpaceStore()
    let space = store.openMicroSpace(at: URL(fileURLWithPath: "/tmp/ws-a"))
    let session = try #require(store.addSession(to: space.id))
    let gate = OpenCall(tool: "release-gate", call: "c1")
    store.recordToolCall(session.id, open: true, now: 10)
    store.recordOpenCall(session.id, gate)
    #expect(store.session(session.id)?.toolCall.openCall == gate)
    store.recordToolCall(session.id, open: false, now: 20)
    #expect(store.session(session.id)?.toolCall.openCall == nil)
  }
}
