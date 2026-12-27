import AppKit
import Foundation
import MacsModel
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// A window that counts the drags asked of it instead of moving.
final class DragRecordingWindow: NSWindow {
  var drags = 0
  /// A test process is never the active app, so the window would never be key, and AppKit
  /// gives a click on a control of a window that isn't key to the window alone (it makes it
  /// key; the control never acts). In the app the window is key (021405). Opt-in, so
  /// `OutsideDividerGrabTests` keeps AppKit's own answers. AppKit asks the key state through
  /// Objective-C methods the SDK doesn't declare, so those answer too (as `KeyQuietWindow`).
  var actsAsKey = false
  override var isKeyWindow: Bool { actsAsKey || super.isKeyWindow }
  override var canBecomeKey: Bool { actsAsKey || super.canBecomeKey }
  @objc(hasKeyAppearance) func actsHasKeyAppearance() -> Bool { actsAsKey || super.isKeyWindow }
  @objc(_hasKeyAppearance) func actsPrivateHasKeyAppearance() -> Bool { actsAsKey || super.isKeyWindow }
  @objc(_isKeyWindow) func actsPrivateIsKeyWindow() -> Bool { actsAsKey || super.isKeyWindow }
  @objc(_hasActiveAppearance) func actsHasActiveAppearance() -> Bool { actsAsKey || super.isKeyWindow }
  override func performDrag(with event: NSEvent) { drags += 1 }
}

/// The title bar over column 1 moves the window (item 20261130022816): the window's title
/// sits there, mid-height, and AppKit's title field took the click and never moved the
/// window, while the strip's top and bottom edges did. Real clicks, through the app's event
/// queue, in a key window built as `spawnWindow` builds one.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideTitleBarDragWindowTests {
  let manager: WindowManager
  let window: DragRecordingWindow
  let root: MainSplitViewController

  init() throws {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.settings = MacroSpaceSettings(
      defaults: UserDefaults(suiteName: "title-bar-drag-window-\(UUID())")!)
    window = DragRecordingWindow(
      contentRect: NSRect(origin: QuietWindow.offscreenOrigin, size: NSSize(width: 1200, height: 640)),
      styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
      backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.actsAsKey = true
    window.title = "fx-agents"
    window.toolbarStyle = .unified
    root = MainSplitViewController(model: manager.makeModel(), manager: manager)
    window.contentViewController = root
    root.toolbar.install(in: window)
    window.setContentSize(NSSize(width: 1200, height: 640))
    window.makeKeyAndOrderFront(nil)
    Self.settle(0.5)
  }

  /// Closes the window, and lets what that sets off run before the next test.
  func finish() {
    window.close()
    Self.settle(0.1)
  }

  /// Runs the main run loop, nested, for `seconds`. These tests never let the run loop they
  /// run on turn (no `await`, no event posted from their own level): AppKit stops the running
  /// loop when an event is posted, and a stop of that outer loop ends Swift Testing's run, so
  /// the process exits with no result (`docs/hard-won-knowledge.md`).
  private static func settle(_ seconds: TimeInterval) {
    let end = Date(timeIntervalSinceNow: seconds)
    while case let left = end.timeIntervalSinceNow, left > 0 {
      CFRunLoopRunInMode(.defaultMode, left, false)
    }
  }

  /// Column 1's frame, in window coordinates.
  var column1: NSRect {
    let view = root.splitViewItems[1].viewController.view
    return view.convert(view.bounds, to: nil)
  }

  /// The strip's middle, where the title sits.
  var midStrip: CGFloat { (window.contentLayoutRect.maxY + window.frame.height) / 2 }

  /// Clicks at `point` (window coordinates) as the user would: down and up through the
  /// app's queue. Returns the drags it started. The events go out and are sent from a
  /// nested run of the main run loop, for the reason `settle` gives.
  func click(at point: NSPoint, count: Int = 1) throws -> Int {
    let before = window.drags
    let events = try [NSEvent.EventType.leftMouseDown, .leftMouseUp].map { type in
      try #require(NSEvent.mouseEvent(
        with: type, location: point, modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
        context: nil, eventNumber: 0, clickCount: count, pressure: type == .leftMouseDown ? 1 : 0))
    }
    CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue) {
      MainActor.assumeIsolated {
        for event in events { NSApp.postEvent(event, atStart: false) }
        while let event = NSApp.nextEvent(
          matching: .any, until: Date(timeIntervalSinceNow: 0.05), inMode: .default,
          dequeue: true)
        {
          NSApp.sendEvent(event)
        }
      }
    }
    CFRunLoopRunInMode(.defaultMode, 2, true)
    Self.settle(0.05)
    return window.drags - before
  }

  /// Has the toolbar show the model's state now. It follows a change from a main-actor task,
  /// which can't run while a synchronous test does, so Back, Forward and the filter would stay
  /// disabled (021405).
  func applyToolbar() { root.toolbar.track() }

  /// What a point (window coordinates) in the title bar hits, for a failure's message.
  func hit(at point: NSPoint) -> String {
    guard let frame = window.contentView?.superview, let view = frame.hitTest(point) else { return "nothing" }
    return String(describing: type(of: view))
  }

  /// Clicks across the title label itself: the filter beside it takes its own clicks.
  @Test func titleMovesTheWindow() throws {
    defer { finish() }
    let label = try #require(root.toolbar.titleView)
    let title = label.convert(label.bounds, to: nil)
    #expect(title.width > 20, "the title: \(title)")
    for x in stride(from: title.minX + 4, to: title.maxX - 2, by: 15) {
      let point = NSPoint(x: x, y: midStrip)
      #expect(try click(at: point) == 1, "x \(x) in \(title), hits \(hit(at: point))")
    }
  }

  /// The empty title bar past the filter moves the window too (item 104323): the sweep
  /// above covers the title alone. The arrangement switch, at the far right, is kept clear.
  @Test func emptySpacePastTheFilterMovesTheWindow() throws {
    defer { finish() }
    let item = try #require(
      window.toolbar?.items.first { $0.itemIdentifier == MainWindowToolbar.listBar })
    let view = try #require(item.view)
    let filter = view.convert(view.bounds, to: nil)
    let start = filter.maxX + 12
    let end = window.frame.width - 80
    try #require(end - start > 40, "no empty space past the filter \(filter) at width \(window.frame.width)")
    for x in stride(from: start, to: end, by: 60) {
      let point = NSPoint(x: x, y: midStrip)
      #expect(try click(at: point) == 1, "x \(x) past \(filter), hits \(hit(at: point))")
    }
  }

  @Test func doubleClickOnTheTitleFollowsTheSetting() throws {
    defer { finish() }
    let titleDrag = try #require(root.toolbar.titleDrag)
    var asked = 0
    titleDrag.doubleClickAction = {
      asked += 1
      return .nothing
    }
    // On the title label itself: under SDK 27 column 1's x 160 is the filter's.
    let label = try #require(root.toolbar.titleView)
    let title = label.convert(label.bounds, to: nil)
    #expect(try click(at: NSPoint(x: title.midX, y: midStrip), count: 2) == 0)
    #expect(asked == 1)
  }

  @Test func stripEdgesStillMoveTheWindow() throws {
    defer { finish() }
    // Not at column 1's x 160: under SDK 27 that is the filter's, whose viewer runs the
    // bar's full height (021405). Over the title label: a toolbar item's viewer, past the
    // filter, takes the edges too, so only the title's x is column 1's strip.
    let label = try #require(root.toolbar.titleView)
    let title = label.convert(label.bounds, to: nil)
    for y in [window.frame.height - 5, window.contentLayoutRect.maxY + 5] {
      let point = NSPoint(x: title.midX, y: y)
      #expect(try click(at: point) == 1, "y \(y), hits \(hit(at: point))")
    }
  }

  /// Back and Forward sit at column 1's leading end: a click on each is theirs, never a
  /// drag, and it goes back or forward. 160821: on 1.267.0 (SDK 27) neither did anything;
  /// the title bar's hit test there can answer with the glass container holding the title.
  @Test func backAndForwardStillClick() throws {
    defer { finish() }
    let model = root.model
    let place = { model.within(root.macroWindow) { model.currentPlace } }
    model.within(root.macroWindow) {
      model.selectProviders()
      model.recordPlace()
      model.selectLocation()
      model.recordPlace()
    }
    Self.settle(0.3)
    applyToolbar()
    try #require(root.macroWindow.places.canGoBack, "no place to go back to")
    // AppKit's own buttons since 160821: found in the title bar by their images.
    let buttons = try #require(OutsideTitleBarBandTests.historyButtons(in: window), "no Back and Forward")
    let frame = buttons.back.union(buttons.forward)
    let back = NSPoint(x: buttons.back.midX, y: buttons.back.midY)
    let forward = NSPoint(x: buttons.forward.midX, y: buttons.forward.midY)
    #expect(
      !TitleBarTitleDrag.isOnTitle(back, in: window, controls: root.toolbar.controlViews),
      "Back at \(back) in \(frame), hits \(hit(at: back))")
    #expect(try click(at: back) == 0, "Back at \(back), hits \(hit(at: back))")
    #expect(place() == .providers, "Back at \(back) in \(frame), hits \(hit(at: back))")
    // Forward is enabled by the toolbar's next apply.
    applyToolbar()
    #expect(try click(at: forward) == 0, "Forward at \(forward), hits \(hit(at: forward))")
    #expect(place() == .location, "Forward at \(forward) in \(frame), hits \(hit(at: forward))")
  }

  /// The filter sits under the same glass container as Back and Forward (160821): a click
  /// on a segment is the filter's, never a drag, and it picks that segment.
  @Test func aClickOnTheFilterIsTheFilters() throws {
    defer { finish() }
    let model = root.model
    // The control's choice (`chooseAgentFilter`) lands from a main-actor task, which can't
    // run while this synchronous test does: the choice waiting counts as the filter.
    let filter = {
      model.within(root.macroWindow) {
        root.macroWindow.agentFilterWaiting ?? root.macroWindow.agentFilter
      }
    }
    // The control is disabled with no macrospace open (macs-19): the (no macrospace)
    // window enables it.
    model.within(root.macroWindow) {
      model.anonymous = AnonymousMacroSpace(folders: [])
      model.setAgentFilter(.all)
    }
    Self.settle(0.3)
    applyToolbar()
    try #require(filter() == .all)
    let item = try #require(
      window.toolbar?.items.first { $0.itemIdentifier == MainWindowToolbar.listBar })
    let view = try #require(item.view)
    let frame = view.convert(view.bounds, to: nil)
    // The first of the four segments: Selected.
    let selected = NSPoint(x: frame.minX + frame.width / 8, y: frame.midY)
    let control = root.toolbar.filterControl
    let state = {
      "Selected at \(selected) in \(frame), hits \(hit(at: selected)), enabled "
        + "\(String(describing: control?.isEnabled)), segment \(String(describing: control?.selectedSegment)), "
        + "key \(window.isKeyWindow), waiting \(String(describing: root.macroWindow.agentFilterWaiting))"
    }
    #expect(try click(at: selected) == 0, "\(state())")
    #expect(filter() == .selected, "\(state())")
  }
}
