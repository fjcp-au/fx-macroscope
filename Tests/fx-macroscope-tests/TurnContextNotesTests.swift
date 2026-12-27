import Foundation
import MicroProtocol
import Testing

@testable import fx_macroscope
import MacsModel
@testable import MacsTerminal

/// The turn-context notes rows (UX wave 3, macs-3): a `[resumed: …]` or `[restart: …]`
/// line in a `user` entry's context draws as a small harness row under the message
/// (`MicaTranscript.noteRow`, a harness notice), live and in replay alike; a harness-origin
/// entry (mail's nudge) draws as the harness's row, and one with no words draws its notes
/// alone, never an empty message.
@MainActor
struct TurnContextNotesTests {
  static let resumed = "[resumed: cut off at 21:40; 1 call's effect unknown]"
  static let restart = "[restart: MICA restarted]"
  static let context = "[now: 2026-11-23 13:05:00+11:00 (Mon)]\n\(resumed)\n[cwd: $/]"

  private func pane() -> ProtocolPane {
    let pane = ProtocolPane()
    pane.agentChannel = { UnpauseTests.Channel(inHarness: false) }
    pane.start(LaunchCommand(executable: "/usr/bin/true", arguments: [], environment: [:]))
    pane.receive(.message(.hello(protocolVersion: 2, version: "5.17.0", features: [])))
    return pane
  }

  private func contents(_ pane: ProtocolPane) -> [MicaTranscript.Content] {
    pane.transcript.entries.map(\.content)
  }

  private static func user(
    _ seq: Int, _ text: String, origin: String? = nil, context: String? = context
  ) -> MicaRecordEntry {
    MicaRecordEntry(
      seq: seq, at: "2026-11-23T02:05:00Z", body: .user(text: text), origin: origin,
      context: context)
  }

  @Test func theNoteRowIsASmallHarnessNotice() {
    #expect(MicaTranscript.noteRow(Self.resumed) == .notice(Self.resumed, .harness, .info))
  }

  @Test func aLiveEntrysNoteShowsUnderTheMessage() {
    let pane = pane()
    pane.receive(.message(.entry(Self.user(1, "carry on"))))
    let shown = contents(pane)
    let message = shown.firstIndex(of: .submission("carry on")) ?? .max
    let note = shown.firstIndex(of: MicaTranscript.noteRow(Self.resumed)) ?? -1
    #expect(message < note, "the note under the message: \(shown)")
    #expect(!shown.contains(where: { "\($0)".contains("[now: ") }), "routine lines stay hidden")
  }

  @Test func aRestartNoteShowsToo() {
    let pane = pane()
    pane.receive(.message(.entry(Self.user(1, "hello", context: Self.restart))))
    #expect(contents(pane).contains(MicaTranscript.noteRow(Self.restart)))
  }

  @Test func replayDrawsTheSameRowsAsLive() {
    let live = pane()
    live.receive(.message(.entry(Self.user(1, "carry on"))))
    let replayed = pane()
    replayed.receive(.message(.historyBegin(conversation: "2026-11-23-130500+1100", reason: .start)))
    replayed.receive(.message(.history(Self.user(1, "carry on"))))
    replayed.receive(.message(.historyDone(omitted: 0)))
    let note = MicaTranscript.noteRow(Self.resumed)
    #expect(contents(replayed).contains(note))
    #expect(contents(replayed).contains(.submission("carry on")))
    #expect(
      contents(live).filter { $0 == note }.count == contents(replayed).filter { $0 == note }.count)
  }

  @Test func aHarnessOriginEntryShowsAsTheHarnesssRow() {
    let pane = pane()
    pane.receive(.message(.entry(Self.user(1, "check your macromail", origin: MicaOrigin.mail))))
    let shown = contents(pane)
    #expect(shown.contains(.harnessLine("check your macromail", origin: MicaOrigin.mail)))
    #expect(!shown.contains(.submission("check your macromail")), "not as the human's message")
    #expect(shown.contains(MicaTranscript.noteRow(Self.resumed)))
  }

  @Test func aHarnessOriginEntryWithNoWordsDrawsOnlyItsNotes() {
    let pane = pane()
    let before = contents(pane).count
    pane.receive(.message(.entry(Self.user(1, "", origin: MicaOrigin.mail))))
    let added = Array(contents(pane).dropFirst(before))
    #expect(added == [MicaTranscript.noteRow(Self.resumed)], "never an empty message: \(added)")
  }

  @Test func thePlainTextViewHasTheNote() {
    let pane = pane()
    pane.receive(.message(.entry(Self.user(1, "carry on"))))
    #expect(pane.transcriptText.contains(Self.resumed))
    #expect(pane.transcriptText.contains("carry on"))
  }
}
