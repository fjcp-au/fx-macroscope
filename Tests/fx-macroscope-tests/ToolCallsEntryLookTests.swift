import MicroProtocol
import Testing

@testable import fx_macroscope

/// The details panel's words (113518): a run-shell's commands as lines, a picked entry's parts
/// and band, which entry is marked, and which call is waiting on an approval.
@MainActor
struct ToolCallsEntryLookTests {
  private func transcript() -> MicaTranscript {
    let transcript = MicaTranscript()
    transcript.started()
    for message: MicaMessage in [
      .hello(protocolVersion: 2, version: "1.70.0", features: [MicaFeature.replayRequests, MicaFeature.liveEntries]),
      .historyBegin(conversation: "2026-12-01-160000+1100", reason: .start),
      .historyDone(omitted: 0),
      .title(activity: .idle),
      .prompt(percent: 1, provider: "p", conversation: "c"),
    ] {
      transcript.apply(.message(message))
    }
    return transcript
  }

  private func shellCall(_ args: String) -> CallDetail {
    CallDetail(entryID: 1, name: "RUN SHELL", args: args, running: false, ok: true)
  }

  // MARK: Commands

  @Test func commandsAreTheNonBlankLines() {
    #expect(ToolCallsLook.commands(in: "ls\n\n  \ncargo test\n") == ["ls", "cargo test"])
    #expect(ToolCallsLook.commands(in: "ls") == ["ls"])
  }

  @Test func aRunShellsLinesAfterTheFirstAreItsMoreCommands() {
    func more(_ args: String, name: String = "RUN SHELL") -> [String] {
      StaticSharedRows.moreCommands(of: .tool(name: name, args: args, attention: .plain, log: []))
    }
    #expect(more("ls").isEmpty, "one command")
    #expect(more("a\nb\nc") == ["b", "c"], "three")
    #expect(more("a\n\nb\n") == ["b"], "blank lines are no command")
    #expect(more("a\nb", name: "READ FILE").isEmpty, "not a run-shell")
  }

  @Test func severalCommandsGiveTheBandACount() {
    #expect(ToolCallsBand(call: shellCall("a\nb"), sandboxed: true) == .call(tool: "run-shell", unsandboxed: false, count: "2 commands"))
    #expect(ToolCallsBand(call: shellCall("a"), sandboxed: true) == .call(tool: "run-shell", unsandboxed: false, count: nil))
    #expect(ToolCallsBand(call: shellCall("a"), sandboxed: false) == .call(tool: "run-shell", unsandboxed: true, count: nil))
  }

  @Test func theBandBadgesACallThatAskedToRunOutsideWhenMICASaidNothing() {
    let call = CallDetail(
      entryID: 1, name: "RUN SHELL", args: "ls\nunsandboxed: true",
      arguments: ["command": .string("ls"), "unsandboxed": .bool(true)], running: false, ok: true)
    #expect(ToolCallsBand(call: call, sandboxed: nil) == .call(tool: "run-shell", unsandboxed: true, count: nil))
  }

  // MARK: A picked entry's parts and mark

  @Test func aSubmissionShowsHumansPartsAndAnotherEntryItsCopyText() throws {
    let transcript = transcript()
    _ = transcript.submit("hello there")
    transcript.apply(.message(.answer(text: "A reply.")))
    let submission = try #require(transcript.entries.first { $0.content == .submission("hello there") })
    let parts = ToolCallsLook.parts(of: submission, in: transcript, agent: "engineer", role: nil)
    #expect(parts.first == .value(label: ToolCallsParts.messageLabel, lines: ["hello there"]))
    #expect(parts.last == .value(label: ToolCallsParts.agentLabel, lines: ["engineer"]))
    #expect(ToolCallsBand(entry: submission) == .human)
    let answer = try #require(transcript.entries.last)
    let copy = TranscriptCopyText.row(answer.content, in: transcript)
    #expect(
      ToolCallsLook.parts(of: answer, in: transcript, agent: "engineer", role: nil)
        == [.field(label: ToolCallsLook.textLabel, lines: copy.components(separatedBy: "\n"))])
    #expect(ToolCallsBand(entry: answer) == .empty)
  }

  @Test func aPickedEntryThatIsNoCallIsMarked() throws {
    let transcript = transcript()
    transcript.apply(.message(.answer(text: "A reply.")))
    let answer = try #require(transcript.entries.last?.id)
    let pick = ToolCallsPick()
    pick.onScreen = true
    pick.entry = answer
    #expect(pick.markedEntry(in: transcript) == answer)
    pick.entry = 9999
    #expect(pick.markedEntry(in: transcript) == nil, "a pick the transcript doesn't have")
  }

  // MARK: Waiting

  @Test func onlyTheLatestRunningCallWaitsAndOnlyWhileAnApprovalIsOpen() {
    typealias R = StaticSharedRows
    #expect(R.waiting(.running, approving: true, latestCall: 4, entry: 4) == .waiting)
    #expect(R.waiting(.running, approving: false, latestCall: 4, entry: 4) == .running)
    #expect(R.waiting(.running, approving: true, latestCall: 5, entry: 4) == .running)
    #expect(R.waiting(.done, approving: true, latestCall: 4, entry: 4) == .done)
  }
}
