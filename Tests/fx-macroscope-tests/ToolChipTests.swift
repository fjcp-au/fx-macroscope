import AppKit
import MacsShared
import MacsSharedCore
import MicroProtocol
import Testing

@testable import fx_macroscope

/// A tool call drawn as a chip (item 101059), with no window: its shape, its states, which
/// call is marked, and which row of an entry is the chip.
@MainActor
struct ToolChipTests {
  private typealias S = StaticTranscriptStyle

  private let call = TranscriptLine(label: "run-shell", detail: "cargo test --workspace")
  private let failedCall = TranscriptLine(label: "run-shell", detail: "cargo test", failure: "failed (exit 1)")

  @discardableResult
  private func laid(_ painted: StaticPaintedRow, width: CGFloat = 600) -> CGFloat {
    painted.layout(forWidth: width)
  }

  private func chip(
    _ line: TranscriptLine, selected: Bool = false, hovered: Bool = false, width: CGFloat = 600
  ) -> StaticPaintedRow {
    let painted = StaticSharedRows.chip(line, state: .init(selected: selected, hovered: hovered))
    laid(painted, width: width)
    return painted
  }

  // MARK: Shape

  @Test func aChipAndANoteAreCellsOfOneHeightAndTheChipKeepsTheCallsWords() {
    let painted = chip(call)
    let plain = StaticSharedRows.line(call)
    #expect(laid(painted) == laid(plain))
    #expect(laid(painted) == S.cellRowHeight)
    #expect(painted.drawnFills.first?.frame.width == 600, "full width")
    #expect(painted.drawnStrings == ["run-shell", "cargo test --workspace"], "the tag's name, then the details")
    #expect(painted.drawnGlyphs.first?.glyph == .terminal)
  }

  /// 020349 (S5.6): the cross is the only sign of a failure; the words are the panel's.
  @Test func aFailedChipShowsTheCrossNotItsFailureWords() {
    let failed = chip(failedCall)
    #expect(failed.drawnGlyphs.last?.glyph == .markFailed)
    #expect(failed.drawnStrings.allSatisfy { !$0.contains("failed (exit 1)") }, "\(failed.drawnStrings)")
  }

  @Test func aNarrowChipCutsItsDetailToOneLine() {
    let narrow = chip(call, width: 200)
    #expect(laid(narrow, width: 200) == laid(chip(TranscriptLine(label: "a", detail: "b"), width: 200), width: 200))
    let detail = narrow.drawnStrings.dropFirst().first ?? ""
    #expect(!detail.contains("\n"))
    #expect(detail.count < "cargo test --workspace".count, "\(detail)")
  }

  @Test func theNameIsRegularInTheTagInk() {
    func nameFont(_ painted: StaticPaintedRow) -> NSFont? {
      painted.drawnTexts.first?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
    }
    func nameColor(_ painted: StaticPaintedRow) -> NSColor? {
      painted.drawnTexts.first?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
    }
    let normal = chip(call)
    let failed = chip(failedCall)
    #expect(nameFont(normal)?.fontDescriptor.symbolicTraits.contains(.bold) == false)
    #expect(nameColor(failed) == S.tagInk, "no red")
    #expect(nameColor(normal) == S.tagInk)
    #expect(failed.drawnGlyphs.last?.glyph == .markFailed)
    #expect(normal.drawnGlyphs.last?.glyph == .markOK)
  }

  // MARK: States

  @Test func aNormalChipHasTheCellFillTheTagAndTheHairline() {
    let painted = chip(call)
    #expect(painted.drawnFills.map(\.color) == [S.cellFill, S.tagFill, S.tagFill])
    #expect(painted.drawnStrokes.map(\.color) == [S.cellStroke])
  }

  @Test func aSelectedChipHasTheClickedLook() {
    let painted = chip(call, selected: true)
    #expect(painted.drawnFills.map(\.color) == [S.clickedFill, S.accent, S.accent])
    #expect(painted.drawnStrokes.map(\.color) == [S.accent])
  }

  @Test func aFailedChipIsNotTintedAndASelectedFailedOneHasTheClickedLook() {
    let failed = chip(failedCall)
    #expect(failed.drawnFills.map(\.color) == [S.cellFill, S.tagFill, S.tagFill])
    let both = chip(failedCall, selected: true)
    #expect(both.drawnFills.map(\.color) == [S.clickedFill, S.accent, S.accent])
    #expect(both.drawnStrokes.map(\.color) == [S.accent])
  }

  @Test func aHoveredChipTakesTheHoverLook() {
    let hovered = chip(call, hovered: true)
    #expect(hovered.drawnFills.map(\.color) == [S.hoverFill, S.tagHoverFill, S.tagHoverFill])
    #expect(hovered.drawnStrokes.map(\.color) == [S.hoverStroke])
  }

  // MARK: Which row is the chip

  @Test func onlyACallsOwnLineIsAChipNotItsNetworkLines() {
    let content = MicaTranscript.Content.tool(name: "fetch-url", args: "x", attention: .plain, log: [])
    func row(_ id: String) -> TranscriptRow { TranscriptRow(id: id, entry: 7, kind: .line(call)) }
    // The row-id rule is scopekit's (`TranscriptRowModel`, `add(_:suffix:)`): the call's own
    // line has the entry's id, its network lines a suffix.
    #expect(StaticSharedRows.isCallLine(row("7"), entry: 7, content: content))
    #expect(!StaticSharedRows.isCallLine(row("7.network"), entry: 7, content: content))
    #expect(!StaticSharedRows.isCallLine(row("7.blocked.0"), entry: 7, content: content))
    let notice = MicaTranscript.Content.stray("x")
    #expect(!StaticSharedRows.isCallLine(row("7"), entry: 7, content: notice))
  }

  /// Scopekit's real rows: each call's own row is a chip, whatever the row-id rule is.
  @Test func eachCallsOwnRowFromScopekitIsAChip() throws {
    let (transcript, first, second) = try transcriptWithTwoCalls()
    let rows = TranscriptRows.rows(of: transcript)
    for entry in transcript.entries where [first, second].contains(entry.id) {
      let own = rows.filter { $0.entry == entry.id && StaticSharedRows.isCallLine($0, entry: entry.id, content: entry.content) }
      #expect(own.count == 1, "one chip for entry \(entry.id)")
    }
  }

  // MARK: Which call is marked

  private func transcriptWithTwoCalls() throws -> (MicaTranscript, first: Int, second: Int) {
    let transcript = MicaTranscript()
    var ids: [Int] = []
    for (index, name) in ["notes.md", "todo.md"].enumerated() {
      transcript.apply(
        .message(
          .toolBanner(
            name: "WEB SEARCH", args: name, attention: .plain, tool: "web-search",
            arguments: ["query": .string(name)], call: "toolu_0\(index)")))
      ids.append(try #require(transcript.entries.last?.id))
    }
    return (transcript, ids[0], ids[1])
  }

  @Test func theMarkIsThePickedCallWhileTheTabIsOnScreen() throws {
    let (transcript, first, _) = try transcriptWithTwoCalls()
    let pick = ToolCallsPick()
    pick.onScreen = true
    pick.entry = first
    #expect(pick.markedEntry(in: transcript) == first)
  }

  @Test func underFollowTheMarkIsTheLatestCall() throws {
    let (transcript, _, second) = try transcriptWithTwoCalls()
    let pick = ToolCallsPick()
    pick.onScreen = true
    #expect(pick.markedEntry(in: transcript) == second)
  }

  @Test func withTheTabHiddenNoChipIsMarked() throws {
    let (transcript, first, _) = try transcriptWithTwoCalls()
    let pick = ToolCallsPick()
    pick.entry = first
    #expect(pick.markedEntry(in: transcript) == nil)
    pick.onScreen = true
    #expect(pick.markedEntry(in: transcript) == first)
    pick.onScreen = false
    #expect(pick.markedEntry(in: transcript) == nil)
  }

  // MARK: The measured cut and the result mark

  @Test func aLongDetailIsCutByMeasureAndEndsInAnEllipsisWithinTheRoom() throws {
    let long = TranscriptLine(label: "run-shell", detail: String(repeating: "wide words ", count: 40))
    let width: CGFloat = 300
    let painted = chip(long, width: width)
    let text = try #require(painted.drawnTexts.dropFirst().first, "the details follow the name")
    #expect(text.string.hasSuffix("…"), "\(text.string)")
    // The details run from x 130 to 8 before the mark, which starts 26 from the edge.
    let room = width - S.markInset - 8 - S.detailX
    #expect(S.idealWidth(text) <= room + 0.5, "\(S.idealWidth(text)) in \(room)")
  }

  @Test func theResultMarksAreDistinctAndNoCallIsTinted() {
    func marks(_ result: StaticSharedRows.CallResult) -> (glyph: TranscriptGlyph?, fills: [NSColor]) {
      let painted = StaticSharedRows.chip(call, state: .init(result: result))
      laid(painted)
      return (painted.drawnGlyphs.last?.glyph, painted.drawnFills.map(\.color))
    }
    let plain = [S.cellFill, S.tagFill, S.tagFill]
    #expect(marks(.done).glyph == .markOK)
    #expect(marks(.failed).glyph == .markFailed)
    #expect(marks(.running).glyph == .spinner(step: 0))
    #expect(marks(.denied).glyph == .markDenied)
    #expect(marks(.waiting).glyph == .markWaiting)
    for result in [StaticSharedRows.CallResult.done, .failed, .running, .denied, .waiting] {
      #expect(marks(result).fills == plain, "\(result) is a plain cell")
    }
  }
}
