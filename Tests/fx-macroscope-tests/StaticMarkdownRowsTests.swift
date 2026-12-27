import AppKit
import MacsShared
import MacsSharedCore
import Testing

@testable import fx_macroscope

/// The static transcript's markdown rows (`StaticMarkdownRows`): each builds, lays out at
/// narrow, normal and wide widths, keeps its subviews inside its height, and takes no
/// pointer (no hit test, no tracking areas, no SwiftUI hosting). No window, no drawing.
@MainActor
@Suite("Static markdown rows")
struct StaticMarkdownRowsTests {
  nonisolated static let widths: [CGFloat] = [240, 640, 1400]

  nonisolated static let longParagraph = Array(repeating: "A sentence long enough to wrap at a narrow width.", count: 12)
    .joined(separator: " ")

  /// One answer per block kind, and one with all of them.
  nonisolated static let answers: [String: String] = [
    "heading": "# Title\n\n### A deeper heading",
    "paragraph": longParagraph,
    "inline styles": "Some **bold**, *italic*, ***both***, `code`, ~~struck~~ and a [link](https://example.com).",
    "bullets": "- one\n- two **bold**\n  - nested\n  - nested two\n- three",
    "numbered": "1. first\n2. second\n3. third\n4. 4\n5. 5\n6. 6\n7. 7\n8. 8\n9. 9\n10. ten",
    "tasks": "- [x] done\n- [ ] to do\n\n1. [x] numbered done",
    "quote": "> A quoted line\n> that goes on, \(longParagraph)",
    "code": "```swift\nlet x = 1\nprint(x)\n```",
    "code without language": "```\nplain code\n```",
    "table": "| Name | Count | Note |\n|:-----|------:|:----:|\n| a | 1 | short |\n| b | 22 | \(longParagraph) |",
    "ragged table": "| A | B |\n|---|---|\n| only one |",
    "html": "<div>raw</div>",
    "image": "![alt text](https://example.com/p.png)",
    "everything": """
      # Heading

      A paragraph with **bold** and `code`.

      - a list
        1. nested numbered

      > a quote

      ```
      code
      ```

      | h1 | h2 |
      |----|----|
      | c1 | c2 |
      """,
  ]

  // MARK: Helpers

  private static func subtree(_ view: NSView) -> [NSView] {
    [view] + view.subviews.flatMap(subtree)
  }

  /// The contract's checks for one row at one width; its height.
  @discardableResult
  private static func check(_ row: some StaticTranscriptRow, width: CGFloat, _ label: String) -> CGFloat {
    let height = row.layout(forWidth: width)
    #expect(height.isFinite && height >= 0, "\(label) at \(width): \(height)")
    #expect(row.hitTest(NSPoint(x: 1, y: 1)) == nil, "\(label)")
    for view in subtree(row) {
      #expect(view.trackingAreas.isEmpty, "\(label): \(type(of: view)) tracks")
      #expect(!String(describing: type(of: view)).contains("NSHostingView"), "\(label): hosting view")
      #expect(view.constraints.isEmpty, "\(label): \(type(of: view)) has constraints")
      guard view !== row else { continue }
      // The sparkle takes hits itself (scopekit's, final); its holder refuses them for it.
      let heldCog = view is RowIconView && view.superview is HitlessHolder
      #expect(view.hitTest(NSPoint(x: 1, y: 1)) == nil || heldCog, "\(label): \(type(of: view)) hit")
      let frame = view.convert(view.bounds, to: row)
      #expect(frame.minY >= -0.5 && frame.maxY <= height + 0.5, "\(label) at \(width): \(frame) outside \(height)")
    }
    return height
  }

  // MARK: Answer

  @Test(arguments: Array(answers.keys).sorted())
  func anAnswerLaysOutAtEveryWidth(_ name: String) throws {
    let row = StaticMarkdownRows.answer(try #require(Self.answers[name]))
    #expect(row.isFlipped)
    #expect(row.wantsLayer)
    #expect(row.layerContentsRedrawPolicy == .onSetNeedsDisplay)
    let heights = Self.widths.map { Self.check(row, width: $0, name) }
    for height in heights { #expect(height > 0, "\(name)") }
    // Narrower never makes it shorter.
    #expect(heights[0] >= heights[1] && heights[1] >= heights[2], "\(name): \(heights)")
  }

  @Test func wrappingTextIsTallerWhenNarrower() {
    for name in ["paragraph", "quote", "table"] {
      let row = StaticMarkdownRows.answer(Self.answers[name]!)
      let narrow = row.layout(forWidth: 240)
      let wide = row.layout(forWidth: 1400)
      #expect(narrow > wide, "\(name): \(narrow) vs \(wide)")
    }
  }

  @Test func anEmptyAnswerDrawsNothing() {
    #expect(StaticMarkdownRows.answer("").layout(forWidth: 640) == 0)
  }

  @Test func aLayoutAtTheSameWidthIsTheSame() {
    let row = StaticMarkdownRows.answer(Self.answers["everything"]!)
    let first = row.layout(forWidth: 640)
    _ = row.layout(forWidth: 240)
    #expect(row.layout(forWidth: 640) == first)
  }

  @Test func eachTopLevelBlockIsOneViewStackedInOrder() {
    let row = StaticMarkdownRows.answer(Self.answers["everything"]!)
    let height = row.layout(forWidth: 640)
    let blocks = row.subviews
    #expect(blocks.count == MarkdownBlocks.parse(Self.answers["everything"]!).count)
    for (above, below) in zip(blocks, blocks.dropFirst()) {
      #expect(below.frame.minY >= above.frame.maxY)
    }
    #expect(blocks.last.map { abs($0.frame.maxY - height) < 0.5 } ?? false)
  }

  @Test func aLineIsSwiftUIsHeight() {
    // One short line of body text: SwiftUI's 16 pt at 13 pt, not AppKit's own.
    let row = StaticMarkdownRows.answer("One line.")
    #expect(row.layout(forWidth: 640) == StaticMarkdownLayout.lineHeight(StaticMarkdownLayout.bodyFont))
  }

  @Test func linksWearTheStandardBlueAndTakeNoClick() {
    let runs = [MarkdownBlock.Run(text: "here", linkDestination: "https://example.com")]
    let string = StaticMarkdownLayout.attributed(runs, size: 13, base: StaticMarkdownLayout.bodyFont)
    #expect(string.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == StandardBlue.nsColor)
    #expect(string.attribute(.link, at: 0, effectiveRange: nil) == nil)
    #expect(string.attribute(.underlineStyle, at: 0, effectiveRange: nil) == nil)
  }

  // MARK: Streaming

  @Test(arguments: [false, true])
  func theStreamingRowLaysOutAtEveryWidth(rendered: Bool) {
    let row = StaticMarkdownRows.streaming(Self.longParagraph, rendered: rendered)
    let heights = Self.widths.map { Self.check(row, width: $0, "streaming") }
    for height in heights { #expect(height > 0) }
    #expect(heights[0] > heights[2])
  }

  @Test func streamingWithNoTextDrawsNothing() {
    let row = StaticMarkdownRows.streaming("")
    #expect(row.layout(forWidth: 640) == 0)
    #expect(row.update(text: "Now some.") > 0)
  }

  @Test func anUpdateBeforeTheFirstLayoutLaysNothingOut() {
    let row = StaticMarkdownRows.streaming("a")
    #expect(row.update(text: "ab") == 0)
    #expect(row.layout(forWidth: 640) > 0)
  }

  @Test(arguments: [false, true])
  func growingTextNeverShrinksTheRow(rendered: Bool) {
    let row = StaticMarkdownRows.streaming("", rendered: rendered)
    _ = row.layout(forWidth: 640)
    var text = ""
    var last: CGFloat = 0
    for index in 0..<200 {
      text += index % 25 == 24 ? "word.\n\n" : "word "
      let height = row.update(text: text)
      #expect(height >= last, "at \(index): \(height) < \(last)")
      #expect(abs(height - row.frame.height) < 0.5)
      last = height
    }
    Self.check(row, width: 640, "streamed")
  }

  @Test func theStreamingUpdateIsTheSameAsAFreshRow() {
    let row = StaticMarkdownRows.streaming("start", rendered: true)
    _ = row.layout(forWidth: 640)
    let updated = row.update(text: Self.answers["everything"]!)
    let fresh = StaticMarkdownRows.streaming(Self.answers["everything"]!, rendered: true)
    #expect(updated == fresh.layout(forWidth: 640))
  }

  /// Plain mode measures only the tail on each update: after any run of updates its
  /// height is a fresh row's for the same text, and so after a reset that isn't growth.
  @Test func incrementalUpdatesMatchAFreshRow() {
    let line = StaticMarkdownLayout.lineHeight(StaticMarkdownLayout.bodyFont)
    let row = StaticMarkdownRows.streaming("")
    _ = row.layout(forWidth: 240)
    var text = ""
    for piece in ["one ", "two", "\n", "\n", "three ", Self.longParagraph, "\nfour", "\n"] {
      text += piece
      let fresh = StaticMarkdownRows.streaming(text).layout(forWidth: 240)
      #expect(row.update(text: text) == fresh, "after \(piece.prefix(10))")
    }
    // A change that isn't growth (a reset) measures it all again.
    #expect(row.update(text: "a\nb\n\nc") == 4 * line)
    #expect(row.update(text: "") == 0)
    #expect(row.update(text: "again") == line)
    // A width change after updates measures every line at the new width.
    _ = row.update(text: Self.longParagraph)
    #expect(row.layout(forWidth: 640) == StaticMarkdownRows.streaming(Self.longParagraph).layout(forWidth: 640))
  }

  @Test func eachLineIsOneLineHigh() {
    let line = StaticMarkdownLayout.lineHeight(StaticMarkdownLayout.bodyFont)
    #expect(StaticMarkdownRows.streaming("a\nb\n\nc").layout(forWidth: 640) == 4 * line)
    #expect(StaticMarkdownRows.streaming("a").layout(forWidth: 640) == line)
  }

  @Test func aThousandUpdatesAreCheap() {
    let row = StaticMarkdownRows.streaming("")
    _ = row.layout(forWidth: 640)
    var text = ""
    let elapsed = ContinuousClock().measure {
      for index in 0..<1000 {
        text += index % 40 == 39 ? "word.\n" : "word "
        row.update(text: text)
      }
    }
    #expect(elapsed < .seconds(3), "\(elapsed)")
  }

  // MARK: Working

  @Test(arguments: [true, false])
  func theWorkingRowLaysOutAtEveryWidth(working: Bool) {
    let row = StaticMarkdownRows.working(working: working, dotTimes: [1, 2], banked: 0, rate: 42)
    let heights = Self.widths.map { Self.check(row, width: $0, "working") }
    for height in heights { #expect(height > 0) }
    #expect(Set(heights).count == 1)
  }

  @Test func anUpdateNeverChangesTheWorkingRowsHeight() {
    let row = StaticMarkdownRows.working(working: false, dotTimes: [], banked: 0, rate: nil)
    let height = row.layout(forWidth: 640)
    row.update(working: true, dotTimes: [1], banked: 0.5, rate: 123.4, shown: false)
    row.update(working: true, dotTimes: [1, 2], banked: 0.5, rate: nil)
    #expect(row.frame.height == height)
    #expect(row.layout(forWidth: 640) == height)
    Self.check(row, width: 640, "working updated")
  }

  /// The cog is the rows' size (item 131522): centred at the left, the row as tall as the
  /// cog or the line, whichever is taller.
  @Test(arguments: [CGFloat(14), 16, 18, 30])
  func theWorkingRowsCogIsTheSizeItIsGiven(side: CGFloat) throws {
    let row = StaticMarkdownRows.working(
      working: true, dotTimes: [1], banked: 0, rate: 42, cogSide: side)
    let height = row.layout(forWidth: 640)
    let holder = try #require(row.subviews.first)
    #expect(row.cogSide == side)
    #expect(holder.frame.size == NSSize(width: side, height: side))
    #expect(holder.frame.minX == 0)
    #expect(abs(holder.frame.midY - height / 2) <= 0.5)
    #expect(height >= side)
    #expect(height >= StaticMarkdownLayout.lineHeight(StaticMarkdownLayout.bodyFont))
  }

  /// A new cog size says it changed once; laid out again, the row and its cog fit it.
  @Test func aNewCogSizeLaysTheWorkingRowOutToFit() throws {
    let row = StaticMarkdownRows.working(working: true, dotTimes: [], banked: 0, rate: nil)
    #expect(row.cogSide == StaticWorkingRow.mediumCogSide)
    let before = row.layout(forWidth: 640)
    #expect(row.setCogSide(30))
    #expect(!row.setCogSide(30))
    let after = row.layout(forWidth: 640)
    #expect(after == 30)
    #expect(after > before)
    #expect(try #require(row.subviews.first).frame.height == 30)
    Self.check(row, width: 640, "working with a bigger cog")
  }

  /// The working line draws the agent's sparkle (item 232958): pulsing while working,
  /// pulsing grey while starting (item 112312).
  @Test func theWorkingRowsSparklePulsesOnlyWhileWorking() {
    let working = StaticWorkingRow.look(working: true)
    #expect(working == AgentStatus.waitingOnAI.look())
    #expect(working.shape == .sparkle && working.motion == .pulse)
    let starting = StaticWorkingRow.look(working: false)
    #expect(starting == AgentStatus.starting.look())
    #expect(starting.tone == .idle && starting.motion == .pulse)
  }

  /// Item 140832: a call that has run a second ticks the sparkle; a shorter one, or none,
  /// changes nothing; a starting agent never ticks.
  @Test func aToolCallTicksTheSparkleOnlyAfterASecond() {
    #expect(!StaticWorkingRow.inToolCall(working: true, toolStartedAt: nil, now: 10))
    #expect(!StaticWorkingRow.inToolCall(working: true, toolStartedAt: 10, now: 10.9))
    #expect(StaticWorkingRow.inToolCall(working: true, toolStartedAt: 10, now: 11))
    #expect(!StaticWorkingRow.inToolCall(working: false, toolStartedAt: 10, now: 20))
    let tool = StaticWorkingRow.look(working: true, inToolCall: true)
    #expect(tool == AgentStatus.waitingOnWorker.look())
    #expect(tool.motion == .tick)
  }

  /// Item 140832: the label reads "Running a tool…" in a call of a second or more.
  @Test func theWorkingRowsLabelSaysItRunsATool() {
    #expect(StaticWorkingRow.labelString(working: true, inToolCall: true) == "Running a tool…")
    #expect(StaticWorkingRow.labelString(working: true, inToolCall: false) == "Working…")
    #expect(StaticWorkingRow.labelString(working: false, inToolCall: true) == "Connecting…")
  }

  /// Item 114833: the label names the open call, with the others counted; none named, as before.
  @Test func theWorkingRowsLabelNamesTheOpenCall() {
    let gate = OpenCall(tool: "release-gate", call: "c1")
    let more = OpenCall(tool: "release-gate", call: "c1", more: 2)
    #expect(StaticWorkingRow.labelString(working: true, inToolCall: true, openCall: gate) == "Running release-gate…")
    #expect(
      StaticWorkingRow.labelString(working: true, inToolCall: true, openCall: more)
        == "Running release-gate and 2 more…")
    #expect(StaticWorkingRow.labelString(working: true, inToolCall: false, openCall: gate) == "Working…")
  }

  /// Item 114833: the row says the call once it shows, and changes with the summary.
  @Test func theWorkingRowShowsTheCallsName() {
    let now = 101.0
    let row = StaticMarkdownRows.working(
      working: true, dotTimes: [], banked: 0, rate: nil, toolStartedAt: 99.5,
      openCall: OpenCall(tool: "release-gate", call: "c1"), clock: { now })
    #expect(row.labelText == "Running release-gate…")
    row.update(
      working: true, dotTimes: [], banked: 0, rate: nil, toolStartedAt: 99.5,
      openCall: OpenCall(tool: "xcode-test", call: "c2"))
    #expect(row.labelText == "Running xcode-test…")
    row.update(working: true, dotTimes: [], banked: 0, rate: nil, toolStartedAt: 99.5)
    #expect(row.labelText == "Running a tool…", "no call named: today's words")
  }

  /// Item 153646: before the turn works, the line says "Connecting…", not the agent state Starting.
  @Test func theWorkingRowsLabelSaysConnectingBeforeItWorks() {
    #expect(StaticWorkingRow.labelString(working: false, inToolCall: false) == "Connecting…")
  }

  /// Item 140832: the row reads the call's start on its clock: under a second it stays
  /// working; an update past the second ticks and says so; the call's end goes back.
  @Test func theWorkingRowShowsALongToolCall() {
    var now = 100.0
    let row = StaticMarkdownRows.working(
      working: true, dotTimes: [], banked: 0, rate: nil, toolStartedAt: 99.5, clock: { now })
    #expect(row.labelText == "Working…")
    #expect(row.cogLook == AgentStatus.waitingOnAI.look())
    now = 101
    row.update(working: true, dotTimes: [], banked: 0, rate: nil, toolStartedAt: 99.5)
    #expect(row.labelText == "Running a tool…")
    #expect(row.cogLook == AgentStatus.waitingOnWorker.look())
    row.update(working: true, dotTimes: [], banked: 0, rate: nil, toolStartedAt: nil)
    #expect(row.labelText == "Working…")
    #expect(row.cogLook == AgentStatus.waitingOnAI.look())
  }

  /// A call under the second books a look for when it reaches it, and that look ticks the
  /// sparkle with no update fed in (item 140832).
  @Test func theWorkingRowLooksAgainWhenTheCallReachesTheSecond() {
    var now = 100.0
    var booked: [(Double, @MainActor () -> Void)] = []
    let row = StaticMarkdownRows.working(
      working: true, dotTimes: [], banked: 0, rate: nil, toolStartedAt: 99.5, clock: { now },
      bookLook: { delay, look in booked.append((delay, look)) })
    #expect(booked.count == 1)
    #expect(abs(now + (booked.first?.0 ?? 0) - 100.5) < 1e-9, "booked for 100.5")
    #expect(row.labelText == "Working…")
    now = 100.6
    booked.first?.1()
    #expect(row.labelText == "Running a tool…")
    #expect(row.cogLook == AgentStatus.waitingOnWorker.look())
    #expect(booked.count == 1, "past the second: no more looks")
  }

  /// A narrow table's semibold headers keep their last letter (item 113833): each column is
  /// at least its widest word as the header's face sets it, so Queue and Paused stay on one line.
  @Test func aNarrowTableKeepsQueueAndPausedWhole() {
    let texts = [["Queue", "Paused"], ["a", "b"]]
    let widths = StaticMarkdownLayout.tableColumnWidths(texts, width: 1)
    let padding = CGFloat(TranscriptStyle.blockPadding)
    for (column, word) in texts[0].enumerated() {
      let string = NSAttributedString(string: word, attributes: [.font: StaticMarkdownLayout.headerFont])
      let oneLine = StaticMarkdownLayout.measure(string, width: .greatestFiniteMagnitude).height
      let inColumn = StaticMarkdownLayout.measure(string, width: widths[column] - 2 * padding).height
      #expect(inColumn == oneLine, "\(word): \(widths[column])")
    }
  }

  // MARK: The agent's text cell (020349, package D)

  private typealias S = StaticTranscriptStyle

  /// Words that wrap to two lines in a 608-wide cell (584 of text) and fit one line in 1400.
  private static let twoLines = Array(repeating: "word", count: 26).joined(separator: " ")

  /// A baseline of a text frame's line: AppKit puts a line's extra height above its glyphs.
  private func baseline(_ frame: CGRect, line: Int = 0) -> CGFloat {
    frame.minY + S.lineSpacing + StaticMarkdownLayout.bodyFont.descender + S.lineSpacing * CGFloat(line)
  }

  @Test func aTwoLineAnswersCellIsFiftySixTallWithBaselinesAt23And41() throws {
    let row = StaticMarkdownRows.answer(Self.twoLines, cell: true)
    let height = row.layout(forWidth: 608)
    let frame = try #require(row.textFrames.first)
    #expect(frame.height == 2 * S.lineSpacing, "two lines: \(frame)")
    #expect(abs(height - 56) < 0.01, "\(height)")
    #expect(abs(baseline(frame) - 23) < 0.01, "\(baseline(frame))")
    #expect(abs(baseline(frame, line: 1) - 41) < 0.01, "\(baseline(frame, line: 1))")
  }

  @Test func aOneLineAnswersCellIsAsTallAsACallsCell() {
    let row = StaticMarkdownRows.answer("One line.", cell: true)
    #expect(abs(row.layout(forWidth: 608) - S.cellRowHeight) < 0.01)
  }

  @Test func theCellsTextIsTwelveInFromEachSide() throws {
    let row = StaticMarkdownRows.answer(Self.twoLines, cell: true)
    _ = row.layout(forWidth: 608)
    let frame = try #require(row.textFrames.first)
    #expect(frame.minX == S.cellPadding)
    #expect(frame.maxX <= 608 - S.cellPadding + 0.5, "\(frame)")
  }

  @Test func aListsLinesAreEighteenApartInTheCell() throws {
    let row = StaticMarkdownRows.answer("- one\n- two", cell: true)
    _ = row.layout(forWidth: 608)
    // Each item: its marker, then its text.
    let texts = row.textFrames
    #expect(texts.count == 4, "\(texts)")
    let first = try #require(texts.dropFirst(1).first)
    let second = try #require(texts.dropFirst(3).first)
    #expect(first.height == S.lineSpacing)
    #expect(second.minY - first.minY == S.lineSpacing + S.innerGap, "items innerGap apart, on 18 lines")
  }

  @Test func outsideACellTheLinesKeepTheirHeight() {
    // The card's blocks and a reply in no cell keep SwiftUI's line height.
    let row = StaticMarkdownRows.answer("One line.")
    #expect(row.layout(forWidth: 640) == StaticMarkdownLayout.lineHeight(StaticMarkdownLayout.bodyFont))
    #expect(row.look == nil)
  }

  @Test func theCellTakesACallCellsLookForItsState() {
    let plain = StaticMarkdownRows.answer("Hi.", cell: true)
    #expect(plain.look == StaticSharedRows.cellLook(.init()))
    #expect(plain.look?.outline == S.cellStroke)
    #expect(plain.layer?.borderWidth == S.hairlineWidth)
    let hovered = StaticMarkdownRows.answer("Hi.", cell: true, hovered: true)
    #expect(hovered.look?.fill == S.hoverFill)
    let clicked = StaticMarkdownRows.answer("Hi.", cell: true, selected: true, hovered: true)
    #expect(clicked.look?.fill == S.clickedFill, "clicked wins over hovered")
    #expect(clicked.look?.outline == S.accent)
    #expect(clicked.layer?.borderWidth == S.clickedStroke)
    #expect(clicked.layer?.cornerRadius == S.cellRadius)
  }
}
