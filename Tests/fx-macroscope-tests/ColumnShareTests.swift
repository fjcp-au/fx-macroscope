import AppKit
import Foundation
import MacsModel
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// A double-click on a divider shares out the room (item 044341; the content columns
/// design, "Equal shares"; on the row since 153923): the scaling, the double-click on a
/// grab zone and on the main split view's dividers, and the row's widths the model keeps.
/// The even share inside the row is `ItemRowLayoutTests`'.
@MainActor
struct ColumnShareTests {
  let divider = ColumnShare.divider
  /// A side column's least.
  let least = SideColumnLayout.minimumWidth
  /// The conversation's least.
  let conversationLeast = FolderPaneView.conversationLeast

  // MARK: The share

  @Test func aScaledColumnKeepsItsShareWithItsDivider() {
    #expect(ColumnShare.scaled(300, by: 2, least: least) == (300 + divider) * 2 - divider)
    #expect(ColumnShare.scaled(300, by: 0.5, least: least) == least)
  }

  @Test func theListAndTheDetailShareEqually() {
    let share = { (both: CGFloat) in
      ColumnShare.equalList(both: both, minimum: 220, maximum: 800, detailMinimum: 300)
    }
    #expect(share(1000) == 500)
    #expect(share(1001) == 500)
    // The list at its maximum: the detail takes the rest.
    #expect(share(2000) == 800)
    // The detail's least comes first, then the list's.
    #expect(share(600) == 300)
    #expect(share(500) == 220)
  }

  // MARK: The double-click

  private func click(_ count: Int, at x: CGFloat, _ type: NSEvent.EventType = .leftMouseDown) throws
    -> NSEvent
  {
    try #require(
      NSEvent.mouseEvent(
        with: type, location: NSPoint(x: x, y: 10), modifierFlags: [], timestamp: 0,
        windowNumber: 0, context: nil, eventNumber: 0, clickCount: count, pressure: 1))
  }

  @Test func aDoubleClickOnAGrabZoneSharesAndStartsNoDrag() throws {
    let grab = DividerGrabView(frame: NSRect(x: 0, y: 0, width: 9, height: 100))
    var shared = 0
    var drags: [CGFloat] = []
    grab.onDoubleClick = { shared += 1 }
    grab.onDrag = { drags.append($0) }
    grab.mouseDown(with: try click(2, at: 4))
    grab.mouseDragged(with: try click(2, at: 30, .leftMouseDragged))
    #expect(shared == 1)
    #expect(drags.isEmpty)
  }

  /// With no double-click set (`FileSessionSplit`), a second click is a press as before.
  @Test func aGrabZoneWithNoDoubleClickStillDrags() throws {
    let grab = DividerGrabView(frame: NSRect(x: 0, y: 0, width: 9, height: 100))
    var drags: [CGFloat] = []
    grab.onDrag = { drags.append($0) }
    grab.mouseDown(with: try click(2, at: 4))
    grab.mouseDragged(with: try click(1, at: 30, .leftMouseDragged))
    #expect(drags == [26])
  }

  /// The main split view finds the divider whose grab zone a point is in.
  @Test func theSplitViewFindsTheDividerUnderAPoint() {
    let split = BannerSplitView(frame: NSRect(x: 0, y: 0, width: 1000, height: 100))
    let widths: [CGFloat] = [100, 300, 598]
    var x: CGFloat = 0
    for width in widths {
      let column = NSView(frame: NSRect(x: x, y: 0, width: width, height: 100))
      split.addArrangedSubview(column)
      column.frame = NSRect(x: x, y: 0, width: width, height: 100)
      x += width + 1
    }
    #expect(split.divider(at: NSPoint(x: 100.5, y: 50)) == 0)
    #expect(split.divider(at: NSPoint(x: 401 + 3, y: 50)) == 1)
    #expect(split.divider(at: NSPoint(x: 401 - 3, y: 50)) == 1)
    #expect(split.divider(at: NSPoint(x: 250, y: 50)) == nil)
  }

  // MARK: The row's widths kept

  /// Macromail selected, its row the conversation, `conversation` wide (nil: none kept), and
  /// Tool Calls, `toolCalls` wide.
  private func row(conversation: Double?, toolCalls: Double?) throws -> AppModel {
    let manager = WindowManager(notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.validate = { .success($0) }
    let model = manager.makeModel()
    model.selectMacromail()
    model.showInRow(.toolCalls)
    model.setRowColumnWidth(conversation, at: 0)
    model.setRowColumnWidth(toolCalls, at: 1)
    try #require(model.selectedRow?.columns.map(\.content) == [.conversation, .toolCalls])
    return model
  }

  private func widths(_ model: AppModel) -> [Double?] {
    model.selectedRow?.columns.map(\.width) ?? []
  }

  /// The navigation divider's double-click widens the content panel: a kept width keeps its
  /// share of it, the conversation's too; a column with none still shares what is left.
  @Test func aKeptWidthKeepsItsShareOfAWiderPanel() throws {
    let model = try row(conversation: 500, toolCalls: nil)
    model.scaleContentColumns(from: 1600, to: 2000)
    let kept = try #require(widths(model).first ?? nil)
    #expect(
      abs(kept - Double(ColumnShare.scaled(500, by: 2000 / 1600, least: conversationLeast)))
        < 0.001)
    #expect(widths(model).last == .some(nil))
  }

  /// A kept width the row draws narrower (too little room) scales from what is drawn: the
  /// conversation's 1500 is drawn 771 beside Tool Calls' least, in 1000 less a divider.
  @Test func aKeptWidthScalesFromWhatIsDrawn() throws {
    let model = try row(conversation: 1500, toolCalls: nil)
    model.scaleContentColumns(from: 1000, to: 2000)
    let kept = try #require(widths(model).first ?? nil)
    #expect(
      abs(kept - Double(ColumnShare.scaled(1000 - divider - least, by: 2, least: conversationLeast)))
        < 0.001)
  }

  /// A narrower panel: no column goes below its least, the conversation's 280.
  @Test func aNarrowerPanelKeepsEachColumnsLeast() throws {
    let model = try row(conversation: 300, toolCalls: nil)
    model.scaleContentColumns(from: 1000, to: 500)
    #expect(widths(model).first == .some(Double(conversationLeast)))
  }

  /// 480 points fit the conversation alone: it hosts Tool Calls as a tab and is drawn the
  /// whole 480, so it scales from that; Tool Calls, drawn nowhere on its own, keeps its width.
  @Test func aSpilledTabKeepsItsWidth() throws {
    let model = try row(conversation: 300, toolCalls: 300)
    model.scaleContentColumns(from: 480, to: 960)
    let host = try #require(widths(model).first ?? nil)
    #expect(abs(host - Double(ColumnShare.scaled(480, by: 2, least: conversationLeast))) < 0.001)
    #expect(widths(model).last == .some(300))
  }
}
