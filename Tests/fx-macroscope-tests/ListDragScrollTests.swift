import AppKit
import Foundation
import MacroHarness
import MacsModel
import MacsShared
import MacsSharedCore
import Testing

@testable import fx_macroscope

/// Column 1's list scrolls while a drag nears its top or bottom (item 134109): the speeds
/// (`ListDragScroll`), the list and its headings taking every row's drag, and a row with no
/// file still dropping nowhere.
@MainActor
struct ListDragScrollTests {
  /// The list's unobscured part, flipped: its top at 100, its bottom at 500.
  let visible = NSRect(x: 0, y: 100, width: 300, height: 400)
  let full = ListDragScroll.maxSpeed

  private func speed(_ y: CGFloat) -> CGFloat {
    ListDragScroll.speed(pointerY: y, visible: visible, band: 48)
  }

  // MARK: The speeds

  @Test func noScrollOutsideTheBands() {
    for y: CGFloat in [148, 300, 452] {
      #expect(speed(y) == 0, "at \(y)")
    }
  }

  @Test func upInTheTopBandDownInTheBottomOne() {
    #expect(speed(120) < 0)
    #expect(speed(480) > 0)
  }

  @Test func fasterNearerTheEdge() {
    #expect(speed(105) < speed(130))
    #expect(speed(495) > speed(470))
  }

  @Test func fullSpeedAtTheEdgeAndPastIt() {
    #expect(speed(100) == -full)
    #expect(speed(500) == full)
    #expect(speed(60) == -full, "above the list")
    #expect(speed(560) == full, "below the list")
  }

  @Test func theSpeedRisesWithClosenessSquared() {
    #expect(speed(124) == -full / 4, "halfway into the top band")
    #expect(speed(476) == full / 4, "halfway into the bottom band")
  }

  @Test func aShortListSplitsItsBandsInHalf() {
    let short = NSRect(x: 0, y: 0, width: 300, height: 60)
    #expect(ListDragScroll.speed(pointerY: 29, visible: short, band: 48) < 0)
    #expect(ListDragScroll.speed(pointerY: 31, visible: short, band: 48) > 0)
    #expect(ListDragScroll.speed(pointerY: 0, visible: .zero, band: 48) == 0, "nothing to scroll")
  }

  @Test func aStepCoversAtMostATenthOfASecond() {
    #expect(ListDragScroll.step(speed: 1200, elapsed: 0.05) == 60)
    #expect(ListDragScroll.step(speed: 1200, elapsed: 1) == 120, "a stalled update never jumps")
    #expect(ListDragScroll.step(speed: -1200, elapsed: 0.5) == -120)
    #expect(ListDragScroll.step(speed: 1200, elapsed: -1) == 0)
  }

  @Test func theTopBandStartsAtTheHeadingsBottomEdge() {
    // The clip view scrolled to the top: its bounds start under the 28 pt headings.
    let bounds = NSRect(x: 0, y: -28, width: 300, height: 400)
    let insets = NSEdgeInsets(top: 28, left: 0, bottom: 0, right: 0)
    let shown = ListDragScroll.unobscured(bounds: bounds, insets: insets)
    #expect(shown == NSRect(x: 0, y: 0, width: 300, height: 372))
    #expect(ListDragScroll.speed(pointerY: 0, visible: shown) == -full, "the first row's top edge")
    #expect(ListDragScroll.speed(pointerY: 47, visible: shown) < 0)
    #expect(ListDragScroll.speed(pointerY: 48, visible: shown) == 0, "two rows down")
  }

  // MARK: Scrolling the list

  /// A list of 100 rows of 20 points, in a 400-point scroll view whose headings cover
  /// the top 28: 2000 points of content. No header view: the inset stands for the headings
  /// (a default one would add its own height to the top's offset).
  private func scrollingList() -> (ListOutlineView, NSClipView, TallRows) {
    let rows = TallRows()
    let outline = ListOutlineView(frame: NSRect(x: 0, y: 0, width: 300, height: 400))
    let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
    outline.addTableColumn(column)
    outline.outlineTableColumn = column
    outline.rowHeight = 20
    outline.headerView = nil
    outline.dataSource = rows
    let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 300, height: 400))
    scroll.automaticallyAdjustsContentInsets = false
    scroll.contentInsets = NSEdgeInsets(top: 28, left: 0, bottom: 0, right: 0)
    scroll.documentView = outline
    outline.reloadData()
    return (outline, scroll.contentView, rows)
  }

  /// A sixteenth of a second, which a Double holds exactly: 1200 pt/s moves 75 points.
  @Test func twoUpdatesASixteenthApartMoveTheListSeventyFivePoints() {
    let (outline, clip, rows) = scrollingList()
    defer { withExtendedLifetime(rows) {} }
    let start = clip.bounds.origin.y
    outline.autoscroll(speed: full, now: 10)
    #expect(clip.bounds.origin.y == start, "the first update only starts the clock")
    outline.autoscroll(speed: full, now: 10.0625)
    #expect(clip.bounds.origin.y == start + 75)
  }

  @Test func scrollingUpStopsAtTheTopUnderTheHeadings() {
    let (outline, clip, rows) = scrollingList()
    defer { withExtendedLifetime(rows) {} }
    outline.autoscroll(speed: full, now: 10)
    outline.autoscroll(speed: full, now: 10.1)
    for tick in 1...5 {
      outline.autoscroll(speed: -full, now: 10.1 + Double(tick) * 0.1)
    }
    #expect(clip.bounds.origin.y == -28, "-contentInsets.top")
  }

  @Test func aZeroSpeedRestartsTheClock() {
    let (outline, clip, rows) = scrollingList()
    defer { withExtendedLifetime(rows) {} }
    outline.autoscroll(speed: full, now: 10)
    outline.autoscroll(speed: 0, now: 10.05)
    let start = clip.bounds.origin.y
    outline.autoscroll(speed: full, now: 10.1)
    #expect(clip.bounds.origin.y == start, "no time is counted from before the stop")
  }

  // MARK: The list and its headings

  /// The list, loaded but in no window.
  private func loadedList() -> ListNavigatorController {
    let manager = WindowManager(notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.validate = { .success($0) }
    let controller = ListNavigatorController(model: manager.makeModel(), manager: manager)
    controller.view.frame = NSRect(x: 0, y: 0, width: 320, height: 400)
    controller.view.layoutSubtreeIfNeeded()
    return controller
  }

  @Test func theListAndItsHeadingsTakeEveryRowsDrag() throws {
    let list = loadedList()
    let header = try #require(list.outline.headerView as? ListHeaderView)
    for view in [list.outline, header] as [NSView] {
      #expect(view.registeredDraggedTypes.contains(.fileURL))
      #expect(view.registeredDraggedTypes.contains(ListDragItem.type))
    }
  }

  @Test func aMacromailRowDroppedOnTheListOffersNoDrop() throws {
    let list = loadedList()
    let board = NSPasteboard(name: NSPasteboard.Name("fxma-list-drag-scroll-macromail"))
    board.clearContents()
    let item = NSPasteboardItem()
    item.setData(
      try JSONEncoder().encode(ListDragItem(macrospace: "/m", item: .macromail)), forType: ListDragItem.type)
    board.writeObjects([item])
    let drag = FakeDrag(board, source: list.outline)
    let offered = list.outlineView(list.outline, validateDrop: drag, proposedItem: nil, proposedChildIndex: -1)
    #expect(offered == [])
  }

  /// The control: the same call does offer a drop for the Finder's file on blank space.
  @Test func aFindersFileOnBlankSpaceStillOffersOne() throws {
    let list = loadedList()
    let board = NSPasteboard(name: NSPasteboard.Name("fxma-list-drag-scroll-finder"))
    board.clearContents()
    // Plain URLs through the controller's seam: a named pasteboard can't be written sandboxed.
    list.droppedURLsProvider = { _ in [URL(fileURLWithPath: "/tmp/notes.md")] }
    let drag = FakeDrag(board, source: nil)
    let offered = list.outlineView(list.outline, validateDrop: drag, proposedItem: nil, proposedChildIndex: -1)
    #expect(offered == .generic)
  }
}

/// A hundred plain rows, for a list tall enough to scroll.
@MainActor
private final class TallRows: NSObject, NSOutlineViewDataSource {
  let items: [NSString] = (0..<100).map { "row \($0)" as NSString }

  func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
    item == nil ? items.count : 0
  }

  func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
    items[index]
  }

  func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool { false }
}

/// A drag over the list, as AppKit would hand it to the data source: its pasteboard and
/// source alone. Main-actor, like the drag AppKit hands over; `@preconcurrency` since the
/// protocol mixes main-actor and nonisolated requirements.
@MainActor
private final class FakeDrag: NSObject, @preconcurrency NSDraggingInfo {
  let draggingPasteboard: NSPasteboard
  let draggingSource: Any?
  var draggingFormation: NSDraggingFormation = .default
  var animatesToDestination = false
  var numberOfValidItemsForDrop = 1

  init(_ pasteboard: NSPasteboard, source: Any?) {
    draggingPasteboard = pasteboard
    draggingSource = source
  }

  var draggingDestinationWindow: NSWindow? { nil }
  var draggingSourceOperationMask: NSDragOperation { .every }
  var draggingLocation: NSPoint { .zero }
  var draggedImageLocation: NSPoint { .zero }
  var draggedImage: NSImage? { nil }
  var draggingSequenceNumber: Int { 1 }
  var springLoadingHighlight: NSSpringLoadingHighlight { .none }
  func slideDraggedImage(to screenPoint: NSPoint) {}
  func enumerateDraggingItems(
    options enumOpts: NSDraggingItemEnumerationOptions, for view: NSView?, classes classArray: [AnyClass],
    searchOptions: [NSPasteboard.ReadingOptionKey: Any],
    using block: @escaping (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
  ) {}
  func resetSpringLoading() {}
}
