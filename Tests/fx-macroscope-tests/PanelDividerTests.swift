import AppKit
import Foundation
import MacsModel
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// Every divider that resizes panels or columns: a 1 pt line with a grab zone of about
/// 4 pt either side (item 20261202085332). The AppKit splits widen their dividers'
/// effective rects; the SwiftUI ones overhang their gaps. Inside the sandbox: the window
/// is never shown.
@MainActor
struct PanelDividerTests {
  /// A 1 pt line, as a vertical divider draws it.
  let vertical = NSRect(x: 300, y: 0, width: 1, height: 600)
  /// A 1 pt line, as a horizontal divider draws it.
  let horizontal = NSRect(x: 0, y: 200, width: 800, height: 1)

  // MARK: The grab zone

  @Test func aVerticalDividerGrowsAcross() {
    let rect = PanelDivider.grabRect(vertical, drawn: vertical, vertical: true)
    #expect(rect == NSRect(x: 296, y: 0, width: 9, height: 600))
  }

  @Test func aHorizontalDividerGrowsUpAndDown() {
    let rect = PanelDivider.grabRect(horizontal, drawn: horizontal, vertical: false)
    #expect(rect == NSRect(x: 0, y: 196, width: 800, height: 9))
  }

  /// A larger rect proposed by AppKit is kept, never narrowed.
  @Test func aWiderProposalIsKept() {
    let proposed = NSRect(x: 290, y: 0, width: 21, height: 600)
    #expect(PanelDivider.grabRect(proposed, drawn: vertical, vertical: true) == proposed)
  }

  /// A collapsed divider draws nothing, and gets no grab zone.
  @Test func anEmptyDividerKeepsTheProposal() {
    #expect(PanelDivider.grabRect(.zero, drawn: .zero, vertical: true) == .zero)
  }

  /// The SwiftUI dividers keep their layout gap; the grab view overhangs it so the zone
  /// reaches 4 pt past the line on each side.
  @Test(arguments: [(CGFloat(7), CGFloat(1)), (1, 4), (12, 0)])
  func theOverhangFillsOutTheZone(width: CGFloat, overhang: CGFloat) {
    #expect(PanelDivider.overhang(width: width) == overhang)
  }

  // MARK: The splits use it

  /// A main window that is never shown, as `MainWindowColumnsTests` makes one.
  private func mainWindow() -> (QuietWindow, MainSplitViewController) {
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.settings = MacroSpaceSettings(
      defaults: UserDefaults(suiteName: "panel-divider-\(UUID())")!)
    return MainWindowColumnsTests.window(model: manager.makeModel(), manager: manager)
  }

  @Test func theMainWindowsColumnDividersAreWidened() {
    let (window, split) = mainWindow()
    defer { window.close() }
    #expect(split.splitView.isVertical)
    for index in 0..<2 {
      let rect = split.splitView(
        split.splitView, effectiveRect: vertical, forDrawnRect: vertical, ofDividerAt: index)
      #expect(rect.contains(NSRect(x: 296, y: 0, width: 9, height: 600)), "divider \(index)")
    }
  }

  /// With Favourites hidden, its divider sits at the list's left edge: AppKit's rect is kept
  /// there, so that edge starts no drag. Column 1's divider is still widened.
  @Test func aCollapsedColumnsDividerIsNotWidened() throws {
    let (window, split) = mainWindow()
    defer { window.close() }
    try #require(split.favouritesItem).isCollapsed = true
    split.view.layoutSubtreeIfNeeded()
    let view = split.splitView
    let thickness = view.dividerThickness
    let listEdge = view.arrangedSubviews[1].frame.minX
    let drawn = NSRect(
      x: max(0, listEdge - thickness), y: 0, width: thickness, height: view.bounds.height)
    let kept = split.splitView(view, effectiveRect: drawn, forDrawnRect: drawn, ofDividerAt: 0)
    #expect(kept.width <= drawn.width, "AppKit's rect, not widened: \(kept)")
    let detailEdge = view.arrangedSubviews[2].frame.minX
    let second = NSRect(x: detailEdge - thickness, y: 0, width: thickness, height: view.bounds.height)
    let widened = split.splitView(view, effectiveRect: second, forDrawnRect: second, ofDividerAt: 1)
    #expect(widened.width >= second.width + 2 * PanelDivider.grab)
  }

  @Test func aSuitePanesDividerIsWidened() {
    let split = SuitePaneSplit(top: NSView(), bottom: NSView(), idealTop: 100)
    let rect = split.splitView(
      split, effectiveRect: horizontal, forDrawnRect: horizontal, ofDividerAt: 0)
    #expect(rect == NSRect(x: 0, y: 196, width: 800, height: 9))
  }
}
