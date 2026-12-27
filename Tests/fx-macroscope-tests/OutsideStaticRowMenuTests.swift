import AppKit
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// A static transcript row's menu opens with its time greyed (in place of a hover tip).
/// Moved here from the move filter's tests when AppKit 3 removed the filter.
///
/// Host-only: it needs a real window.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideStaticRowMenuTests {
  typealias Fixture = OutsideStaticTranscriptTests.Fixture

  @Test func aRowsMenuOpensWithItsTimeGreyed() async throws {
    _ = NSApplication.shared
    let list = Fixture()
    defer { list.close() }
    list.notes(120)
    let size = OutsideStaticTranscriptTests.size
    let container = NSView(frame: NSRect(origin: .zero, size: size))
    list.scrollView.frame = NSRect(x: 0, y: 0, width: 380, height: size.height)
    container.addSubview(list.scrollView)
    list.show(in: container)
    try await list.settle()
    let document = list.controller.document
    // The middle of the row nearest the transcript's middle: one-line notes stand a line
    // gap apart (macs-5), so the middle itself can fall between two.
    let middle = document.convert(NSPoint(x: 190, y: 200), from: list.scrollView)
    let row = try #require(
      list.rowViews.min { abs($0.frame.midY - middle.y) < abs($1.frame.midY - middle.y) })
    let point = NSPoint(x: middle.x, y: row.frame.midY)
    let menu = try #require(list.controller.menu(at: point))
    let first = try #require(menu.items.first)
    // Scopekit's `TurnUsage.menuStamp` (7.21.0): the date, time, offset and English weekday.
    let shown = #/^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}[+-]\d{2}:\d{2} \([A-Z][a-z]{2}\)$/#
    #expect(
      first.title.wholeMatch(of: shown) != nil, "the date, time, offset and weekday: \(first.title)")
    #expect(!first.isEnabled, "greyed")
    let found = menu.items.firstIndex { $0.isSeparatorItem }
    let separator = try #require(found)
    let greyedAbove = menu.items[..<separator].allSatisfy { !$0.isEnabled }
    let enabledBelow = menu.items[(separator + 1)...].allSatisfy { $0.isEnabled }
    #expect(greyedAbove, "only greyed lines above it")
    #expect(enabledBelow, "the Copy items below it")
  }
}
