import AppKit
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// A focused tab closed with Delete hands the keyboard to the tab now at its place (153335).
/// Outside the sandbox: it needs a real window's first responder.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideSlotTabFocusTests {
  /// The strip's tabs, which the test changes after the strip reads them.
  final class Titles: @unchecked Sendable {
    var list = ["one", "two", "three"]
  }

  private static func models(_ titles: [String]) -> [PanelTabView.Model] {
    titles.map {
      PanelTabView.Model(
        title: $0, symbol: nil, isSelected: false, help: $0, accessibility: $0, progress: nil,
        popOut: nil, close: {}, select: {})
    }
  }

  @Test("closing the focused tab focuses its neighbour")
  func closingTheFocusedTabFocusesItsNeighbour() throws {
    let saved = PanelTabView.keyboardNavigation
    defer { PanelTabView.keyboardNavigation = saved }
    PanelTabView.keyboardNavigation = { true }
    _ = NSApplication.shared
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 600, height: 40), styleMask: [.titled],
      backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    let titles = Titles()
    let strip = PanelTabStrip(tabs: { Self.models(titles.list) })
    strip.frame = NSRect(x: 0, y: 0, width: 600, height: 40)
    window.contentView = strip
    strip.show(Self.models(titles.list))
    let before = strip.subviews.compactMap { $0 as? PanelTabView }
    #expect(window.makeFirstResponder(before[1]))

    titles.list.remove(at: 1)
    strip.show(Self.models(titles.list))

    let after = strip.subviews.compactMap { $0 as? PanelTabView }
    #expect(after.count == 2)
    #expect(window.firstResponder === after[1])
  }
}
