import AppKit
import MacroHarness
import MacsModel
import MacsShared
import MacsSharedCore
import MacsTestSupport
import MicroProtocol
import Testing

@testable import fx_macroscope

/// The transcript's cursor in a real window (020349): the pointing hand over every kind of
/// entry, at its middle, its corners, the column's padding and the gap between two entries;
/// the arrow only where no entry is; never the I-beam.
///
/// - **The cursor is the real one:** the pointer sets it as in the app (`setCursor` left as it
///   is), and the test reads `NSCursor.current` after each move.
/// - **It starts from the I-beam,** as when the pointer comes from the panel's text, so a move
///   that set nothing would show.
///
/// Outside: it needs a real window.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideTranscriptCursorTests {
  typealias Fixture = OutsideStaticTranscriptTests.Fixture

  /// A transcript with one entry of each kind: a note, the agent's text, a tool call and an
  /// unsandboxed call waiting for its approval.
  private func entriesOfEachKind() -> Fixture {
    let list = Fixture()
    list.atPrompt()
    list.transcript.apply(
      .message(.notice(text: "A note from the harness", voice: .harness, blankAfter: false, separate: false)))
    list.transcript.apply(.message(.answer(text: "A plain reply with no link.")))
    list.transcript.apply(
      .message(
        .toolBanner(
          name: "READ FILE", args: "docs/notes.md", attention: .plain, tool: "read-file",
          arguments: ["path": .string("docs/notes.md")], call: "toolu_03")))
    list.transcript.apply(
      .message(
        .toolBanner(
          name: "RUN SHELL", args: "rm a", attention: .stop, tool: "run-shell",
          arguments: ["command": .string("rm a")], call: "toolu_04", sandboxed: false)))
    list.transcript.apply(.message(.approve(command: "rm a", detail: "", ask: nil)))
    return list
  }

  /// The frame, in the document's coordinates, of each entry's row that is mounted.
  private func entryFrames(_ list: Fixture) -> [CGRect] {
    list.transcript.entries.compactMap { entry in
      list.expectedRows.firstIndex(of: .entry(entry.id)).map { list.rowViews[$0].frame }
    }.filter { $0.height > 0 }
  }

  @Test func theHandShowsOverEveryEntryAndTheGapsAndNeverTheIBeam() async throws {
    let list = entriesOfEachKind()
    list.show()
    defer { list.close() }
    try await list.settle()
    let pointer = try #require(list.controller.linkPointer)
    let window = try #require(list.controller.document.window)
    let document = list.controller.document
    var seen: [String] = []
    func cursor(at point: CGPoint, _ what: String) -> NSCursor {
      pointer.moved(at: document.convert(point, to: nil), in: window)
      let current = NSCursor.current
      if current == .iBeam { seen.append(what) }
      return current
    }
    NSCursor.iBeam.set()
    let frames = entryFrames(list)
    try #require(frames.count >= 4, "the entries are mounted")
    for (index, frame) in frames.enumerated() {
      let points = [
        ("middle", CGPoint(x: frame.midX, y: frame.midY)),
        ("left padding", CGPoint(x: 1, y: frame.midY)),
        ("right padding", CGPoint(x: document.bounds.maxX - 1, y: frame.midY)),
        ("top left", CGPoint(x: frame.minX + 1, y: frame.minY + 1)),
        ("bottom right", CGPoint(x: frame.maxX - 1, y: frame.maxY - 1)),
      ]
      for (what, point) in points {
        #expect(cursor(at: point, "entry \(index), \(what)") == .pointingHand, "entry \(index), \(what)")
      }
    }
    for (above, below) in zip(frames, frames.dropFirst()) where below.minY > above.maxY {
      let gap = CGPoint(x: above.midX, y: (above.maxY + below.minY) / 2)
      #expect(cursor(at: gap, "the gap at y \(gap.y)") == .pointingHand, "the gap at y \(gap.y)")
    }
    #expect(seen.isEmpty, "never the I-beam over the transcript: \(seen)")
  }

  /// Where no entry is (below the last one), the arrow, set by the transcript itself even
  /// when the pointer comes from the panel's I-beam.
  @Test func theArrowShowsWhereNoEntryIs() async throws {
    let list = entriesOfEachKind()
    list.show()
    defer { list.close() }
    try await list.settle()
    let pointer = try #require(list.controller.linkPointer)
    let window = try #require(list.controller.document.window)
    let document = list.controller.document
    let clip = list.controller.scrollView.contentView
    let visible = document.convert(clip.bounds, from: clip)
    let margin = StaticTranscriptStyle.entryGap / 2 + 4
    let empty: CGPoint
    if visible.maxY > document.bounds.maxY + margin + 1 {
      empty = CGPoint(x: visible.midX, y: document.bounds.maxY + margin)
    } else {
      try #require(visible.minY < document.bounds.minY - margin - 1, "the transcript shows empty room")
      empty = CGPoint(x: visible.midX, y: document.bounds.minY - margin)
    }
    NSCursor.iBeam.set()
    pointer.moved(at: document.convert(empty, to: nil), in: window)
    #expect(NSCursor.current == .arrow)
  }
}
