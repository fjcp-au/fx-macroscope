import MacsShared
import MicroProtocol
import Testing

@testable import fx_macroscope

/// What a right-click Copy takes (21 Nov, 1.161.0): the row under the pointer, or the block
/// of an answer under it, and never the whole transcript (which the row's Copy took until
/// then, whatever its comment said).
@MainActor
struct TranscriptCopyTextTests {
  private let transcript = MicaTranscript()

  private func blocks(_ markdown: String) -> [MarkdownBlock] { MarkdownBlocks.parse(markdown) }

  private func only(_ markdown: String) throws -> MarkdownBlock {
    let parsed = blocks(markdown)
    #expect(parsed.count == 1)
    return try #require(parsed.first)
  }

  // MARK: Rows

  @Test func aRowsCopyIsThatRowAlone() {
    let pane = ProtocolPane()
    pane.transcript.started()
    pane.receive(.message(.answer(text: "the first answer")))
    pane.receive(.message(.answer(text: "the second answer")))
    let second = pane.transcript.entries.last { $0.content == .answer("the second answer") }
    let content = second?.content ?? .historyEnd
    let text = TranscriptCopyText.row(content, in: pane.transcript)
    #expect(text == "the second answer", "the row, not the transcript: \(text)")
    #expect(pane.transcriptText.contains("the first answer"), "which the whole transcript still has")
  }

  @Test func anAnswersRowCopyIsItsMarkdownAsSaved() {
    let markdown = "A paragraph with `code`.\n\n- one\n- two"
    #expect(TranscriptCopyText.row(.answer(markdown), in: transcript) == markdown)
  }

  @Test func aToolRowsCopyIsTheCallAndTheOutputItHolds() {
    let quiet = MicaTranscript.Content.tool(
      name: "mcp__mica__read-file", args: "a.swift", attention: .plain, log: [])
    #expect(TranscriptCopyText.row(quiet, in: transcript) == "⏺ read-file a.swift", "the bare name, as the row")
    let loud = MicaTranscript.Content.tool(name: "read-file", args: "a.swift", attention: .plain, log: ["42 lines"])
    #expect(TranscriptCopyText.row(loud, in: transcript) == "⏺ read-file a.swift\n42 lines")
  }

  /// The arguments MICA sent say more than the headline: Copy has them, as the opened row.
  @Test func aToolRowsCopyHasTheFullArgumentsTheOpenedRowShows() {
    let arguments: [String: MicaJSONValue] = [
      "path": .string("notes.txt"), "content": .string("the whole content\nof the file"),
    ]
    let text = TranscriptCopyText.tool(name: "write-file", args: "notes.txt", arguments: arguments, log: [])
    let body = TranscriptCopyText.toolBody(name: "write-file", args: "notes.txt", arguments: arguments)
    #expect(!body.isEmpty, "the opened row has body lines for these arguments")
    #expect(text == (["⏺ write-file notes.txt"] + body.map(\.text)).joined(separator: "\n"))
    #expect(text.contains("the whole content"), "the content is in the copy: \(text)")
    #expect(text.contains("of the file"))
  }

  @Test func aShellRowsCopyIsTheCommandItsOutputAndAFailingExit() {
    let ran = MicaTranscript.Content.shell(command: "ls", shared: false, output: "a\nb\n", code: 2)
    #expect(TranscriptCopyText.row(ran, in: transcript) == "$ ls\na\nb\n[exit code 2]")
  }

  @Test func aCardsCopyIsItsTextWithoutItsLabel() {
    let shown = ShownText(format: .text, text: "test result: ok\n12 passed")
    #expect(TranscriptCopyText.row(.shown(label: "Output of cargo test", shown), in: transcript) == shown.text)
  }

  @Test func aNoticesCopyIsItsText() {
    #expect(TranscriptCopyText.row(.status("the process ended"), in: transcript) == "the process ended")
    #expect(TranscriptCopyText.row(.historyEnd, in: transcript).isEmpty, "the divider is not text")
  }

  @Test func theRowItemNamesItsKindNeverBareCopy() {
    #expect(TranscriptCopyText.rowTitle(.answer("x")) == "Copy Answer")
    #expect(TranscriptCopyText.rowTitle(.status("x")) == "Copy Status")
    #expect(TranscriptCopyText.rowTitle(.submission("x")) == "Copy Message")
    #expect(TranscriptCopyText.rowTitle(.notice("x", .harness)) == "Copy Notice")
    #expect(
      TranscriptCopyText.rowTitle(.shell(command: "ls", shared: false, output: "", code: 0)) == "Copy Command")
  }

  // MARK: Blocks

  @Test func aParagraphIsItsWordsWithNoMarks() throws {
    let block = try only("A paragraph with `inline code`, **bold** and a [link](https://example.com).")
    #expect(TranscriptCopyText.blockTitle(block) == "Copy Paragraph")
    #expect(TranscriptCopyText.block(block) == "A paragraph with inline code, bold and a link.")
  }

  @Test func aHeadingAndAQuoteAreTheirWords() throws {
    let heading = try only("## The heading")
    #expect(TranscriptCopyText.blockTitle(heading) == "Copy Heading")
    #expect(TranscriptCopyText.block(heading) == "The heading")
    let quote = try only("> quoted words")
    #expect(TranscriptCopyText.blockTitle(quote) == "Copy Quote")
    #expect(TranscriptCopyText.block(quote) == "quoted words")
  }

  @Test func aCodeBlockIsItsCodeWithNoFence() throws {
    let block = try only("```swift\nlet a = 1\nlet b = 2\n```")
    #expect(TranscriptCopyText.blockTitle(block) == "Copy Code")
    #expect(TranscriptCopyText.block(block) == "let a = 1\nlet b = 2")
  }

  @Test func aListKeepsItsMarkersAndNesting() throws {
    let bullets = try only("- one\n- two\n  - under two\n- three")
    #expect(TranscriptCopyText.blockTitle(bullets) == "Copy List")
    #expect(TranscriptCopyText.block(bullets) == "- one\n- two\n  - under two\n- three")
    let numbers = try only("1. first\n2. second")
    #expect(TranscriptCopyText.block(numbers) == "1. first\n2. second")
    let tasks = try only("- [x] done\n- [ ] to do")
    #expect(TranscriptCopyText.block(tasks) == "- [x] done\n- [ ] to do")
    // scki 6.25.0's states copy as their marks; `[~]` and `[>]` as `[-]` and `[/]`.
    let states = try only("- [-] cancelled\n- [~] dropped\n- [/] going\n- [>] started")
    #expect(TranscriptCopyText.block(states) == "- [-] cancelled\n- [-] dropped\n- [/] going\n- [/] started")
    let numbered = try only("1. [/] going\n2. [x] done")
    #expect(TranscriptCopyText.block(numbered) == "1. [/] going\n2. [x] done")
  }

  @Test func aTableIsAPipeTable() throws {
    let block = try only("| a | b |\n| --- | --- |\n| 1 | x\\|y |")
    #expect(TranscriptCopyText.blockTitle(block) == "Copy Table")
    #expect(TranscriptCopyText.block(block) == "| a | b |\n| --- | --- |\n| 1 | x\\|y |")
  }

  @Test func eachBlockOfAnAnswerCopiesOnlyItself() {
    let parsed = blocks("First paragraph.\n\n- a point\n\nLast paragraph.")
    #expect(parsed.map(TranscriptCopyText.block) == ["First paragraph.", "- a point", "Last paragraph."])
  }

  @Test func aRuleHasNoCopyOfItsOwn() {
    let rule = MarkdownBlock(kind: .rule)
    #expect(TranscriptCopyText.blockTitle(rule) == nil)
    #expect(TranscriptCopyText.block(rule).isEmpty)
  }
}
