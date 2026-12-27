import AppKit
import MacsTestSupport
import MicroProtocol
import Testing

@testable import fx_macroscope

/// A click on the details panel's header scrolls the picked cell back into view (162410,
/// 113518's follow-up), in a real window on `OutsideStaticTranscriptTests.Fixture`. The
/// design's edge cases: a cell already in view is not moved, and with no picked cell the
/// click does nothing.
///
/// Host-only: it needs a real window.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideStaticTranscriptHeaderClickTests {
  typealias Fixture = OutsideStaticTranscriptTests.Fixture

  /// A transcript of notes with one tool call among them, shown and laid out; the call's
  /// entry id.
  private func transcriptWithACall(_ f: Fixture) async throws -> Int {
    f.notes(40)
    f.pane.receive(
      .output(
        .message(
          .toolBanner(
            name: "RUN SHELL", args: "cargo test", attention: .plain,
            arguments: ["command": .string("cargo test")], call: "toolu_header"))))
    let entry = try #require(f.transcript.entries.last?.id)
    f.notes(40, from: 41)
    f.show()
    try await f.settle()
    return entry
  }

  /// The entry's row frame in the document.
  private func frame(of entry: Int, in f: Fixture) throws -> NSRect {
    let index = try #require(f.expectedRows.firstIndex(of: .entry(entry)), "the call's row")
    return f.rowViews[index].frame
  }

  private func isInView(_ entry: Int, in f: Fixture) throws -> Bool {
    let row = try frame(of: entry, in: f)
    return row.minY >= f.clip.bounds.minY && row.maxY <= f.clip.bounds.maxY
  }

  /// There is nothing to wait for when nothing should happen: wait a short fixed time.
  private func letItSettle() async throws {
    try await Task.sleep(for: .milliseconds(400))
  }

  @Test("a header click scrolls a picked cell that is out of view back into view")
  func aClickBringsThePickedCellBack() async throws {
    let f = Fixture()
    defer { f.close() }
    let entry = try await transcriptWithACall(f)
    f.pane.toolCallsPick.onScreen = true
    f.pane.toolCallsPick.entry = entry
    try await letItSettle()

    f.scrollAsUser(to: 0)
    try await f.wait(for: "the top of the transcript") { f.clip.bounds.minY <= 1 }
    #expect(try !isInView(entry, in: f), "the cell is scrolled out of view")

    f.pane.toolCallsPick.requestScrollBack()
    try await f.wait(for: "the picked cell back in view") { (try? isInView(entry, in: f)) == true }
    #expect(try isInView(entry, in: f))
  }

  @Test("a header click leaves a picked cell that is already in view where it is")
  func aClickDoesNotMoveACellInView() async throws {
    let f = Fixture()
    defer { f.close() }
    let entry = try await transcriptWithACall(f)
    f.pane.toolCallsPick.onScreen = true
    f.pane.toolCallsPick.entry = entry
    try await letItSettle()

    let row = try frame(of: entry, in: f)
    f.scrollAsUser(to: max(0, row.minY - 100))
    try await f.wait(for: "the cell in view") { (try? isInView(entry, in: f)) == true }
    let before = f.clip.bounds.minY

    f.pane.toolCallsPick.requestScrollBack()
    try await letItSettle()
    #expect(f.clip.bounds.minY == before, "a cell in view is not scrolled")
  }

  @Test("a header click with the panel not on screen, so no cell marked, does nothing")
  func aClickWithThePanelOffScreenDoesNothing() async throws {
    let f = Fixture()
    defer { f.close() }
    _ = try await transcriptWithACall(f)
    // The panel is not on screen, so the transcript marks no cell.
    f.pane.toolCallsPick.onScreen = false
    try await letItSettle()

    f.scrollAsUser(to: 0)
    try await f.wait(for: "the top of the transcript") { f.clip.bounds.minY <= 1 }
    let before = f.clip.bounds.minY

    f.pane.toolCallsPick.requestScrollBack()
    try await letItSettle()
    #expect(f.clip.bounds.minY == before, "nothing is scrolled")
  }
}
