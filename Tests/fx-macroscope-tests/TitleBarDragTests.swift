import AppKit
import Testing

@testable import fx_macroscope

/// 110138: the main window's columns let the title bar move the window. Inside the
/// sandbox, with no window: a root view stands in for the window, and the strip's
/// geometry is given. The drag itself is checked by hand on the build.
@MainActor
struct TitleBarDragTests {
  /// root (the window's stand-in) › middle, off the origin › container › content. The
  /// tests hit-test the root in its own coordinates (it has no superview; `hitTest` takes
  /// its point in the superview's), so the point reaches the container's `hitTest` in
  /// middle's coordinates, 100 left and 40 down of the root's. The container spans the
  /// root's x 150 to 550 and y 50 to 550.
  private func views(
    contentTop: CGFloat = 500, fullScreen: Bool = false
  ) -> (root: NSView, middle: NSView, container: TitleBarDragView, content: NSView) {
    let root = NSView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
    let middle = NSView(frame: NSRect(x: 100, y: 40, width: 600, height: 540))
    root.addSubview(middle)
    let container = TitleBarDragView(frame: NSRect(x: 50, y: 10, width: 400, height: 500))
    middle.addSubview(container)
    let content = NSView(frame: container.bounds)
    container.addSubview(content)
    container.strip = { _ in (contentTop, fullScreen) }
    return (root, middle, container, content)
  }

  @Test func aPointInTheStripHitsTheContainer() {
    let (root, _, container, _) = views()
    // The root's y 520: in the strip (at or above 500).
    #expect(root.hitTest(NSPoint(x: 300, y: 520)) === container)
  }

  @Test func aPointBelowTheStripHitsTheContent() {
    let (root, _, _, content) = views()
    // The root's y 490: below the strip.
    #expect(root.hitTest(NSPoint(x: 300, y: 490)) === content)
  }

  @Test func thePointIsConvertedToTheWindowsCoordinates() {
    // The container sees the root's y 510 as middle's 470, under a strip from 505:
    // only converted back to the root's (the window's, with no window) is it in it.
    let (root, _, container, _) = views(contentTop: 505)
    #expect(root.hitTest(NSPoint(x: 300, y: 510)) === container)
    #expect(root.hitTest(NSPoint(x: 300, y: 500)) !== container)
  }

  private func click(at point: NSPoint) throws -> NSEvent {
    try #require(
      NSEvent.mouseEvent(
        with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0, windowNumber: 0,
        context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
  }

  /// 043535: an empty area of a column (one SwiftUI doesn't hit-test, so the container is
  /// the hit below the strip) dragged the whole window. Only the strip moves it now.
  @Test func anEmptyAreaBelowTheStripNeverMovesTheWindow() throws {
    let (root, _, container, content) = views()
    content.removeFromSuperview()  // nothing of the column takes the click
    #expect(root.hitTest(NSPoint(x: 300, y: 490)) === container, "the container is the hit")
    var moves = 0
    container.moveWindow = { _ in moves += 1 }
    container.mouseDown(with: try click(at: NSPoint(x: 300, y: 490)))
    #expect(moves == 0, "below the strip: the window stays put")
    container.mouseDown(with: try click(at: NSPoint(x: 300, y: 520)))
    #expect(moves == 1, "the strip still moves it")
    #expect(!container.mouseDownCanMoveWindow, "nor does AppKit move it from the background")
  }

  @Test func inFullScreenTheStripHitsTheContent() {
    let (root, _, _, content) = views(fullScreen: true)
    #expect(root.hitTest(NSPoint(x: 300, y: 520)) === content)
  }

  @Test func outsideTheContainerNothingChanges() {
    let (root, middle, container, _) = views()
    // The root's x 600 is middle's 500, right of the container (50 to 450).
    let hit = root.hitTest(NSPoint(x: 600, y: 520))
    #expect(hit === middle, "right of the container: not its hit")
    #expect(hit !== container)
  }

  @Test func withNoWindowThereIsNoStrip() {
    let container = TitleBarDragView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
    let content = NSView(frame: container.bounds)
    container.addSubview(content)
    let root = NSView(frame: container.frame)
    root.addSubview(container)
    #expect(root.hitTest(NSPoint(x: 50, y: 99)) === content)
  }

  @Test func theControllerHoldsItsColumn() {
    let column = NSViewController()
    column.view = NSView(frame: NSRect(x: 0, y: 0, width: 240, height: 640))
    let controller = TitleBarDragController(column)
    #expect(controller.view is TitleBarDragView)
    #expect(column.view.superview === controller.view)
    #expect(controller.children.contains(column))
    #expect(controller.view.frame.size == NSSize(width: 240, height: 640))
  }

  @Test func theDoubleClickFollowsSystemSettings() {
    #expect(TitleBarDoubleClick.action(actionOnDoubleClick: "Maximize", miniaturizeOnDoubleClick: true) == .zoom)
    #expect(TitleBarDoubleClick.action(actionOnDoubleClick: "Fill", miniaturizeOnDoubleClick: nil) == .fill)
    #expect(TitleBarDoubleClick.action(actionOnDoubleClick: "Minimize", miniaturizeOnDoubleClick: false) == .minimize)
    #expect(TitleBarDoubleClick.action(actionOnDoubleClick: "None", miniaturizeOnDoubleClick: true) == .nothing)
  }

  /// The title's view (item 20261130022816): a label showing the title, or a view holding
  /// one; an editable field, another label or a control is not.
  @Test func aViewHoldsTheTitleThroughItsLabel() {
    let container = NSView()
    let label = NSTextField(labelWithString: "fx-agents")
    container.addSubview(label)
    #expect(TitleBarTitleDrag.holdsTitle(label, title: "fx-agents"))
    #expect(TitleBarTitleDrag.holdsTitle(container, title: "fx-agents"))
    #expect(!TitleBarTitleDrag.holdsTitle(NSTextField(labelWithString: "other"), title: "fx-agents"))
    #expect(!TitleBarTitleDrag.holdsTitle(NSTextField(string: "fx-agents"), title: "fx-agents"))
    #expect(!TitleBarTitleDrag.holdsTitle(NSButton(title: "Back", target: nil, action: nil), title: "fx-agents"))
  }

  /// 160821: under SDK 27 the title bar's hit test can answer with the glass container that
  /// holds every toolbar item, the title among them. A point on Back is Back's, though the
  /// container holds the title; the title, and the container's empty room, are still the
  /// title's. Laid out as `tmp/142137/frames-200.txt` found the window, in its coordinates.
  @Test func aPointOnAControlIsNeverTheTitlesThoughItsContainerHoldsTheTitle() {
    let root = NSView(frame: NSRect(x: 0, y: 0, width: 1000, height: 640))
    let container = NSView(frame: NSRect(x: 0, y: 588, width: 1000, height: 52))
    root.addSubview(container)
    let back = NSView(frame: NSRect(x: 208, y: 8, width: 73, height: 36))
    let label = NSTextField(labelWithString: "fx-agents")
    label.frame = NSRect(x: 285, y: 16, width: 44, height: 20)
    container.addSubview(back)
    container.addSubview(label)
    func isTitle(_ x: CGFloat) -> Bool {
      TitleBarTitleDrag.isTitle(container, at: NSPoint(x: x, y: 614), title: "fx-agents", controls: [back])
    }
    #expect(!isTitle(226), "on Back")
    #expect(!isTitle(262), "on Forward")
    #expect(isTitle(300), "on the title")
    #expect(isTitle(800), "on the empty title bar")
    back.isHidden = true
    #expect(isTitle(226), "a hidden control (in the overflow menu) takes no room")
    back.isHidden = false
    // The same frame in another tree (the overflow menu's window): its coordinates aren't
    // this window's.
    let elsewhere = NSView(frame: back.frame)
    NSView(frame: container.frame).addSubview(elsewhere)
    #expect(
      TitleBarTitleDrag.isTitle(
        container, at: NSPoint(x: 226, y: 614), title: "fx-agents", controls: [elsewhere]),
      "a control in another window takes no room")
  }

  /// 160821: Back and Forward are AppKit's own toolbar buttons, with no view of ours to name
  /// in `controls`. A point on a control the container holds is the control's; a label
  /// beside it, or a hidden control, takes no room.
  @Test func aPointOnAButtonTheContainerHoldsIsNeverTheTitles() {
    let root = NSView(frame: NSRect(x: 0, y: 0, width: 1000, height: 640))
    let container = NSView(frame: NSRect(x: 0, y: 588, width: 1000, height: 52))
    root.addSubview(container)
    let viewer = NSView(frame: NSRect(x: 208, y: 8, width: 36, height: 36))
    let back = NSButton(frame: viewer.bounds)
    viewer.addSubview(back)
    let label = NSTextField(labelWithString: "fx-agents")
    label.frame = NSRect(x: 285, y: 16, width: 44, height: 20)
    container.addSubview(viewer)
    container.addSubview(label)
    func isTitle(_ x: CGFloat) -> Bool {
      TitleBarTitleDrag.isTitle(container, at: NSPoint(x: x, y: 614), title: "fx-agents", controls: [])
    }
    #expect(!isTitle(226), "on Back")
    #expect(isTitle(300), "on the title")
    #expect(isTitle(800), "on the empty title bar")
    back.isHidden = true
    #expect(isTitle(226), "a hidden button takes no room")
  }

  @Test func withTheKeyAbsentTheLegacyKeyThenTheDefault() {
    #expect(TitleBarDoubleClick.action(actionOnDoubleClick: nil, miniaturizeOnDoubleClick: true) == .minimize)
    #expect(TitleBarDoubleClick.action(actionOnDoubleClick: nil, miniaturizeOnDoubleClick: false) == .zoom)
    #expect(TitleBarDoubleClick.action(actionOnDoubleClick: nil, miniaturizeOnDoubleClick: nil) == .zoom)
    #expect(TitleBarDoubleClick.systemDefault == .zoom)
  }
}
