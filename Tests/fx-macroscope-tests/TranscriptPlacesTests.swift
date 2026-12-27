import MacroHarness
import MacsSharedCore
import MicroProtocol
import Observation
import Testing

@testable import fx_macroscope

/// The places and reveals the app keeps for its life (fx-agents-arch's
/// `2026-11-27-scroll-position-memory-design.md` and `2026-11-27-audit-call-link-design.md`):
/// the keys, a reveal taken once, and the audit link's words. The controller's use of them
/// is in `OutsideStaticTranscriptTests`.
@MainActor
struct TranscriptPlacesTests {
  static let layout = AgentLayoutKey(microspace: "/ms", stamp: "2026-11-27-120000+1100")

  @Test func aConversationsKeyIsItsMicrospaceAndStamp() {
    let key = TranscriptPlaces.key(Self.layout)
    #expect(key == PlaceKey(scope: "/ms", item: "2026-11-27-120000+1100"))
    #expect(key != TranscriptPlaces.key(AgentLayoutKey(microspace: "/other", stamp: Self.layout.stamp)))
  }

  @Test func aFilesKeyIsItsMicrospaceAndPath() {
    #expect(ViewerPlaces.key(microspace: "/ms", path: "docs/a.md") == PlaceKey(scope: "/ms", item: "docs/a.md"))
  }

  @Test func aRevealIsTakenOnceAndALaterOneReplacesIt() {
    let places = TranscriptPlaces()
    let key = TranscriptPlaces.key(Self.layout)
    #expect(!places.hasReveal(for: key))
    places.reveal("toolu_a", in: key)
    places.reveal("toolu_b", in: key)
    #expect(places.hasReveal(for: key))
    #expect(places.takeReveal(for: key) == CallLink(callID: "toolu_b"))
    #expect(!places.hasReveal(for: key))
    #expect(places.takeReveal(for: key) == nil)
  }

  /// The Auditor's "Show in Details" (design 133730) asks for the tab with the call.
  @Test func aRevealCanAskForTheToolCallsTab() {
    let places = TranscriptPlaces()
    let key = TranscriptPlaces.key(Self.layout)
    places.reveal("toolu_a", in: key, toolCalls: true)
    #expect(places.takeReveal(for: key) == CallLink(callID: "toolu_a", toolCalls: true))
  }

  /// Taking a reveal that isn't there must not wake what watches the table: every
  /// transcript pane watches the one shared table and takes from it when woken, so a
  /// no-op take that fired observation looped them all on the main thread (100% CPU).
  @Test func takingAnAbsentRevealDoesNotWakeItsWatchers() {
    let places = TranscriptPlaces()
    let key = TranscriptPlaces.key(Self.layout)
    let woken = Woken()
    withObservationTracking { _ = places.hasReveal(for: key) } onChange: { woken.set() }
    #expect(places.takeReveal(for: key) == nil)
    #expect(!woken.value)
  }

  @Test func takingAWaitingRevealWakesItsWatchers() {
    let places = TranscriptPlaces()
    let key = TranscriptPlaces.key(Self.layout)
    places.reveal("toolu_a", in: key)
    let woken = Woken()
    withObservationTracking { _ = places.hasReveal(for: key) } onChange: { woken.set() }
    #expect(places.takeReveal(for: key)?.callID == "toolu_a")
    #expect(woken.value)
  }

  @Test func aRevealIsForItsConversationOnly() {
    let places = TranscriptPlaces()
    let other = TranscriptPlaces.key(AgentLayoutKey(microspace: "/ms", stamp: "2026-11-27-130000+1100"))
    places.reveal("toolu_a", in: TranscriptPlaces.key(Self.layout))
    #expect(!places.hasReveal(for: other))
    #expect(places.takeReveal(for: other) == nil)
  }

  @Test func aPlaceIsRememberedAndForgotten() {
    let places = TranscriptPlaces()
    let key = TranscriptPlaces.key(Self.layout)
    places.memory.set(.following, for: key)
    #expect(places.memory.place(for: key) == .following)
    places.memory.set(nil, for: key)
    #expect(places.memory.place(for: key) == nil)
  }

  // MARK: The audit's link

  private func entry(callID: String?) -> AuditEntry {
    var fields: [String: AuditValue] = ["tool": .string("read-file")]
    if let callID { fields["call_id"] = .string(callID) }
    return AuditEntry(seq: 1, at: "2026-11-27 08:00:00+11:00", kind: AuditKind.toolCall, fields: fields)
  }

  @Test func anEntryWithACallShowsItInTheTranscriptAndInToolCalls() {
    let entry = entry(callID: "toolu_x")
    #expect(AuditEntryDetail.linkTitle(entry) == "Show in Transcript")
    #expect(AuditEntryDetail.linkHelp(entry) == "Open this agent's conversation at the call toolu_x")
    #expect(AuditEntryDetail.toolCallsLinkTitle(entry) == "Show in Details")
    #expect(AuditEntryDetail.toolCallsLinkHelp(entry) == "Show the call toolu_x in this agent's Details")
  }

  @Test func anEntryWithoutACallOpensTheConversation() {
    let entry = entry(callID: nil)
    #expect(AuditEntryDetail.linkTitle(entry) == "Open the Conversation")
    #expect(AuditEntryDetail.linkHelp(entry) == "Open this agent's conversation")
    #expect(AuditEntryDetail.toolCallsLinkTitle(entry) == nil)
  }

  // MARK: A place's new lines skip the replay's end line

  /// A replay of two entries (one omitted before them, so it ends with an end line).
  private func replayed() -> MicaTranscript {
    let transcript = MicaTranscript()
    transcript.started()
    for message: MicaMessage in [
      .hello(
        protocolVersion: 2, version: "1.70.0",
        features: [MicaFeature.replayRequests, MicaFeature.liveEntries]),
      .historyBegin(conversation: Self.layout.stamp, reason: .start),
      .history(MicaRecordEntry(seq: 2, at: "t", body: .assistant(text: "one", calls: 0))),
      .history(MicaRecordEntry(seq: 3, at: "t", body: .assistant(text: "two", calls: 0))),
      .historyDone(omitted: 1),
    ] {
      transcript.apply(.message(message))
    }
    return transcript
  }

  @Test func theEndLineAfterAPlaceIsSkipped() throws {
    let entries = replayed().entries
    let end = try #require(entries.last { $0.content == .historyEnd })
    let before = try #require(entries.last { $0.id < end.id && $0.content != .historyEnd })
    #expect(StaticTranscriptController.pastEndLines(before.id, in: entries) == end.id)
  }

  @Test func withNoEndLineAfterItThePlaceStands() throws {
    let entries = replayed().entries
    let first = try #require(entries.first { $0.content != .historyEnd })
    #expect(StaticTranscriptController.pastEndLines(first.id, in: entries) == first.id)
  }

  @Test func aPlaceNotInTheTranscriptStands() {
    #expect(StaticTranscriptController.pastEndLines(9999, in: replayed().entries) == 9999)
  }

  @Test func onlyTheEndLineIsSkippedNotARealEntryAfterIt() throws {
    let transcript = replayed()
    transcript.note("after the replay")
    let entries = transcript.entries
    let end = try #require(entries.last { $0.content == .historyEnd })
    let before = try #require(entries.last { $0.id < end.id && $0.content != .historyEnd })
    #expect(entries.last.map { $0.id > end.id } == true)
    #expect(StaticTranscriptController.pastEndLines(before.id, in: entries) == end.id)
  }
}

/// Whether an observation's onChange ran.
private final class Woken: @unchecked Sendable {
  private(set) var value = false
  func set() { value = true }
}
