import AppKit
import MacsModel
import Testing

@testable import fx_macroscope

/// Item 044633: every column header puts its close first, left of the icon, where a tab's ✕
/// goes; with no close, or in a tab, the icon keeps the header's inset.
@MainActor
@Suite("Close on the left")
struct CloseOnTheLeftTests {
  let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })

  var chrome: ColumnChrome {
    ColumnChrome(
      showing: Showing(item: .item(.newAgent(session: "close-left"))), model: model,
      window: model.macroWindow)
  }

  @Test func theCloseSitsWhereATabsDoes() {
    let tabs = TabBarGeometry(
      bounds: CGRect(x: 0, y: 0, width: 300, height: ColumnHeaderLook.height), count: 1, front: 0)
    #expect(tabs.closeButton(0).minX == ColumnHeaderLook.closeX)
    #expect(tabs.closeButton(0).width == ColumnHeaderLook.closeSize)
  }

  // MARK: The SwiftUI header

  @Test func theSwiftUIHeadersCloseIsLeftOfItsIcon() {
    let placed = ColumnHeaderSlots.place(
      width: 400, leftMin: 40, leftIdeal: 120, middle: nil, right: 16,
      close: ColumnHeaderLook.closeSize)
    #expect(placed.closeX == ColumnHeaderLook.closeX)
    #expect(ColumnHeaderLook.closeX + ColumnHeaderLook.closeSize < placed.leftX)
    #expect(placed.leftWidth == 120)
  }

  @Test func withNoCloseTheSwiftUIHeadersIconKeepsTheInset() {
    let placed = ColumnHeaderSlots.place(
      width: 400, leftMin: 40, leftIdeal: 120, middle: nil, right: 16)
    #expect(placed.closeX == nil)
    #expect(placed.leftX == ColumnHeaderSlots.inset)
  }

  @Test func theCloseTakesItsRoomFromTheMiddle() {
    let leading = ColumnHeaderLook.closeX + ColumnHeaderLook.closeSize + ColumnHeaderLook.closeGap
    #expect(
      ColumnHeaderSlots.middleProposal(
        width: 600, leftMin: 20, right: 16, close: ColumnHeaderLook.closeSize)
        == 600 - ColumnHeaderSlots.inset - 16 - 8 - (leading + 20 + 8))
  }

  // MARK: The AppKit headers

  /// `view`'s frame in `header`'s space.
  private func frame(of view: NSView, in header: NSView) -> NSRect {
    header.convert(view.frame, from: view.superview)
  }

  private func layOut(_ header: NSView) {
    header.frame = NSRect(x: 0, y: 0, width: 400, height: ColumnHeaderLook.height)
    header.layoutSubtreeIfNeeded()
  }

  /// The close, in its slot, is where a tab's goes and left of the icon. Auto Layout places a
  /// view's alignment rect, not its frame; a symbol button's frame takes in the symbol's
  /// margins too, so its place and size are checked on the alignment rect.
  private func expectCloseLeftOfIcon(close slot: NSView, icon: NSView, in header: NSView) {
    #expect(!slot.isHidden)
    guard let button = slot.subviews.first else {
      Issue.record("the close's slot holds no button")
      return
    }
    let placed = header.convert(button.alignmentRect(forFrame: button.frame), from: button.superview)
    #expect(abs(placed.minX - ColumnHeaderLook.closeX) < 0.5)
    #expect(abs(placed.width - ColumnHeaderLook.closeSize) < 0.5)
    #expect(frame(of: button, in: header).maxX <= frame(of: icon, in: header).minX)
  }

  @Test func aFileHeadersCloseIsLeftOfItsIcon() {
    let header = FileColumnHeaderView(symbol: "doc")
    header.show(title: "a.md", help: "/ms/a.md", detail: nil)
    header.place(inTab: false, popOut: {}, close: {})
    layOut(header)
    expectCloseLeftOfIcon(close: header.closeSlot, icon: header.icon, in: header)
  }

  @Test func aFileHeadersChromeCloseIsLeftOfItsIcon() {
    let header = FileColumnHeaderView(symbol: "doc")
    header.show(title: "a.md", help: "/ms/a.md", detail: nil)
    header.place(inTab: false, popOut: nil, close: nil, chrome: chrome)
    layOut(header)
    expectCloseLeftOfIcon(close: header.closeSlot, icon: header.icon, in: header)
  }

  @Test func aFileHeaderWithNoCloseKeepsTheInset() {
    let header = FileColumnHeaderView(symbol: "doc")
    header.show(title: "a.md", help: "/ms/a.md", detail: nil)
    header.place(inTab: false, popOut: nil, close: nil)
    layOut(header)
    #expect(header.closeSlot.isHidden)
    #expect(abs(frame(of: header.icon, in: header).minX - ColumnHeaderSlots.inset) < 0.5)
  }

  @Test func aFileHeaderInATabHasNoClose() {
    let header = FileColumnHeaderView(symbol: "doc")
    header.show(title: "a.md", help: "/ms/a.md", detail: nil)
    header.place(inTab: true, popOut: {}, close: {})
    #expect(header.closeSlot.isHidden)
  }

  @Test func anAgentHeadersCloseIsLeftOfItsIcon() {
    let header = PaneHeaderView { PaneHeaderView.Content(title: "agent", symbol: "person") }
    header.chrome = chrome
    layOut(header)
    expectCloseLeftOfIcon(close: header.closeSlot, icon: header.icon, in: header)
    header.tearDown()
  }

  @Test func anAgentHeaderWithNoChromeKeepsTheInset() {
    let header = PaneHeaderView { PaneHeaderView.Content(title: "agent", symbol: "person") }
    layOut(header)
    #expect(header.closeSlot.isHidden)
    #expect(abs(frame(of: header.icon, in: header).minX - ColumnHeaderSlots.inset) < 0.5)
    header.tearDown()
  }
}
