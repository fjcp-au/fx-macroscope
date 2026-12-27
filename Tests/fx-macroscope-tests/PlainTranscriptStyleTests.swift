import AppKit
import MicroProtocol
import Testing

@testable import fx_macroscope

/// `PlainTranscriptStyle`: plain text in one font and colour, on scopekit's words.
@MainActor
@Suite("Plain transcript style")
struct PlainTranscriptStyleTests {
  let transcript = MicaTranscript()

  func styled(_ content: MicaTranscript.Content) -> NSAttributedString {
    PlainTranscriptStyle.attributed(content, text: transcript.text(content))
  }

  func font(_ text: NSAttributedString, at index: Int = 0) -> NSFont? {
    text.attribute(.font, at: index, effectiveRange: nil) as? NSFont
  }

  func color(_ text: NSAttributedString, at index: Int = 0) -> NSColor? {
    text.attribute(.foregroundColor, at: index, effectiveRange: nil) as? NSColor
  }

  func paragraph(_ text: NSAttributedString, at index: Int = 0) -> NSParagraphStyle? {
    text.attribute(.paragraphStyle, at: index, effectiveRange: nil) as? NSParagraphStyle
  }

  func isMono(_ font: NSFont?) -> Bool {
    font?.fontDescriptor.symbolicTraits.contains(.monoSpace) ?? false
  }

  nonisolated static let kinds: [MicaTranscript.Content] = [
    .submission("hello\nsecond line"),
    .harnessLine("check your macromail", origin: "mail"),
    .editorContext("File.swift · lines 1–2"),
    .decision("Approved"),
    .answer("Prose\n```swift\nlet x = 1\n```\nMore prose"),
    .notice("a notice", .harness),
    MicaTranscript.noteRow("[resumed: cut off]"),
    .tool(name: "read-file", args: "a.md", attention: .plain, log: []),
    .progress("Compacting... ", done: "done."),
    .shell(command: "ls", shared: false, output: "a\nb\n", code: 2),
    .stray("stray"),
    .diagnostic("warning"),
    .status("ended"),
  ]

  @Test(arguments: kinds)
  func theWordsAreScopekits(_ content: MicaTranscript.Content) {
    #expect(styled(content).string == transcript.text(content))
  }

  @Test func theDividerIsDrawnBetweenRules() {
    let content = MicaTranscript.Content.conversationDivider(id: "093512", fresh: true)
    let text = styled(content)
    #expect(text.string == "── \(transcript.text(content)) ──")
    #expect(text.string == PlainTranscriptStyle.shown(content, text: transcript.text(content)))
    #expect(paragraph(text)?.alignment == .natural, "plain text: not centred")
  }

  /// Plain text all the way (backlog 20261123002745): every kind in the one font and the
  /// one colour, at every character, with no tint, bold or accent anywhere.
  @Test(arguments: kinds + [.conversationDivider(id: "093512", fresh: true)])
  func everyKindIsOneFontAndOneColour(_ content: MicaTranscript.Content) {
    let text = styled(content)
    for index in 0..<text.length {
      #expect(font(text, at: index) == PlainTranscriptStyle.font)
      #expect(color(text, at: index) == PlainTranscriptStyle.color)
      #expect(paragraph(text, at: index)?.textBlocks.isEmpty == true)
      #expect(text.attribute(.backgroundColor, at: index, effectiveRange: nil) == nil)
    }
  }

  @Test func theOneFontIsTheEditorsMonospacedSystemSize() {
    #expect(isMono(PlainTranscriptStyle.font))
    #expect(PlainTranscriptStyle.font.pointSize == NSFont.systemFontSize)
    #expect(PlainTranscriptStyle.color == .textColor)
  }

  /// The only layout: the gap above an entry's first line; no line is indented, and every
  /// line wraps by word where the view wraps (whether it wraps is the view's).
  @Test func anEntrysFirstLineHasTheGapAndNoLineIsIndented() throws {
    let text = styled(.submission("hello\nsecond line"))
    let first = try #require(paragraph(text))
    let second = try #require(paragraph(text, at: text.length - 1))
    #expect(first.paragraphSpacingBefore == PlainTranscriptStyle.entryGap)
    #expect(second.paragraphSpacingBefore == 0)
    for style in [first, second] {
      #expect(style.firstLineHeadIndent == 0 && style.headIndent == 0)
      #expect(style.lineBreakMode == .byWordWrapping)
      #expect(style.minimumLineHeight == style.maximumLineHeight)
    }
  }

  @Test func aOneLineEntryIsAllFirstLine() {
    let text = styled(.decision("Approved"))
    #expect(paragraph(text, at: text.length - 1)?.paragraphSpacingBefore == PlainTranscriptStyle.entryGap)
  }

  @Test func emojisInTheTextStayAndNoneAreAdded() {
    let text = styled(.answer("Done 🎉\nnext"))
    #expect(text.string == "Done 🎉\nnext")
  }


  /// The gate line of a transcript holding `.approve(command, readPassHost)`, and the last
  /// line of its `plainText`.
  private func approval(_ command: String, readPassHost: String?) -> (line: String?, plain: String?) {
    let transcript = MicaTranscript()
    transcript.apply(
      .message(.approve(command: command, detail: "d", ask: "1", readPassHost: readPassHost)))
    let line = PlainTranscriptStyle.gateLine(transcript.gate, offer: transcript.approvalOffer)
    return (line, transcript.plainText.components(separatedBy: "\n").last)
  }

  @Test func theGateLineIsPlainTextsWords() {
    // Where the card and `plainText` agree, the line is `plainText`'s, so a change in
    // scopekit's words fails here.
    let plain = approval("rm x", readPassHost: nil)
    #expect(plain.line == "Approve? rm x [y/N/5]")
    #expect(plain.line == plain.plain)
    let read = approval("read", readPassHost: "docs.rs")
    #expect(read.line == "Approve? read [y/N/r]")
    #expect(read.line == read.plain)
    // As the card: no "5" for a `chrome-*` command (where `plainText` still says 5).
    #expect(approval("chrome-open url", readPassHost: nil).line == "Approve? chrome-open url [y/N]")
    let ask = MicaTranscript()
    ask.apply(.message(.reply(request: "Which?")))
    #expect(PlainTranscriptStyle.gateLine(ask.gate, offer: ask.approvalOffer) == ask.plainText.components(separatedBy: "\n").last)
    #expect(PlainTranscriptStyle.gateLine(.reply(request: "Which?"), offer: nil) == "Micah asks: Which?")
    #expect(PlainTranscriptStyle.gateLine(.prompt, offer: nil) == nil)
    #expect(PlainTranscriptStyle.gateLine(nil, offer: nil) == nil)
  }

  @Test func theGateAndTheStreamingReplyArePlainTextToo() {
    for text in [PlainTranscriptStyle.gate("Approve? x [y/N/5]"), PlainTranscriptStyle.streaming("partial")] {
      #expect(font(text) == PlainTranscriptStyle.font)
      #expect(color(text) == PlainTranscriptStyle.color)
    }
  }
}
