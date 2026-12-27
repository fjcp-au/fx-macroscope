import AppKit
import Foundation
import MacroHarness
import MacsModel
import MacsSharedCore
import MacsTestSupport
import MicroProtocol
import Testing

@testable import fx_macroscope

/// The Tab View / Column View button at the far right of the title bar, clicked for real
/// (item 101616): a regression guard for the human's steps (open an agent, open an SVG in the
/// content panel, click the button). They pass on main; the report did not reproduce.
/// Real clicks through the app's queue, in a key window built as
/// `OutsideTitleBarDragWindowTests` builds one.
///
/// - **Control:** the same click with no file open flips the arrangement, so a failure of the
///   second test is the SVG's, not the harness's.
/// - **What it tells:** a failure says the click was taken (a drag started) or never acted.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideArrangementButtonTests {
  typealias FakeConnection = WindowHarnessTests.FakeConnection
  private final class Made { var value: [FakeConnection] = [] }

  let scratch: ScratchDir
  let manager: WindowManager
  let window: DragRecordingWindow
  let root: MainSplitViewController
  let model: AppModel
  let ms: MicroSpace.ID

  init() throws {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    scratch = try ScratchDir()
    let msRoot = scratch.url.appendingPathComponent("ms").standardizedFileURL
    try scratch.dir("ms/a")
    try scratch.file("ms/a/picture.svg")
    manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.validate = { .success($0) }
    manager.settings = MacroSpaceSettings(
      defaults: UserDefaults(suiteName: "arrangement-button-\(UUID())")!)
    // A real pane factory: the toolbar acts on the shown ProtocolPane. Its process never starts.
    model = AppModel(
      factory: ProtocolPaneFactory(),
      launch: { _, microspace, _ in
        LaunchCommand(
          executable: "/nonexistent/fx-microharness", arguments: [], environment: [:],
          currentDirectory: microspace.url ?? msRoot)
      },
      validate: { .success($0) })
    model.settings = manager.settings
    let made = Made()
    model.makeHarness = { root in
      WindowHarness(root: root) { _, deliver in
        let connection = FakeConnection(deliver: deliver)
        made.value.append(connection)
        return connection
      }
    }
    model.openTestMacrospace(msRoot.path, microspaces: [msRoot.appendingPathComponent("a").path])
    try #require(model.windowHarness).start()
    let connection = try #require(made.value.last)
    connection.feed(
      #"{"type":"hello","protocol":1,"version":"0.9.0","kinds":["agent","mover","terminal","viewer","editor"],"root":"\#(msRoot.path)","client":1}"#
    )
    ms = try #require(model.store.microspaces.first?.id)
    let agent = try #require(model.newSession(in: ms, conversation: "2026-12-03-120000+1100"))

    window = DragRecordingWindow(
      contentRect: NSRect(origin: QuietWindow.offscreenOrigin, size: NSSize(width: 1200, height: 640)),
      styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
      backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.actsAsKey = true
    window.title = "fx-agents"
    window.toolbarStyle = .unified
    root = MainSplitViewController(model: model, manager: manager)
    window.contentViewController = root
    // In the window's own state: the window reads its selection, not the model's first.
    model.within(root.macroWindow) { model.select(agent) }
    root.toolbar.install(in: window)
    window.setContentSize(NSSize(width: 1200, height: 640))
    window.makeKeyAndOrderFront(nil)
    Self.settle(0.5)
    model.within(root.macroWindow) { model.select(agent) }
    Self.settle(0.3)
    root.toolbar.track()
  }

  func finish() {
    window.close()
    Self.settle(0.1)
  }

  /// Runs the main run loop, nested, for `seconds` (see `OutsideTitleBarDragWindowTests`).
  private static func settle(_ seconds: TimeInterval) {
    let end = Date(timeIntervalSinceNow: seconds)
    while case let left = end.timeIntervalSinceNow, left > 0 {
      CFRunLoopRunInMode(.defaultMode, left, false)
    }
  }

  /// The arrangement button's frame, in window coordinates: the view in the title bar that
  /// carries its tooltip.
  private func buttonFrame() throws -> NSRect {
    let tips = [PanelArrangement.tabs, .columns].map(PanelArrangementButton.help)
    var found: NSView?
    func walk(_ view: NSView) {
      guard view !== window.contentView, found == nil else { return }
      if let tip = view.toolTip, tips.contains(tip), !view.isHiddenOrHasHiddenAncestor { found = view }
      view.subviews.forEach(walk)
    }
    walk(try #require(window.contentView?.superview))
    let view = try #require(found, "no view in the title bar carries the arrangement tooltip")
    return view.convert(view.bounds, to: nil)
  }

  /// Clicks at `point` (window coordinates): down and up through the app's queue. Returns
  /// the drags it started.
  private func click(at point: NSPoint) throws -> Int {
    let before = window.drags
    let events = try [NSEvent.EventType.leftMouseDown, .leftMouseUp].map { type in
      try #require(NSEvent.mouseEvent(
        with: type, location: point, modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
        context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
    }
    CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue) {
      MainActor.assumeIsolated {
        for event in events { NSApp.postEvent(event, atStart: false) }
        while let event = NSApp.nextEvent(
          matching: .any, until: Date(timeIntervalSinceNow: 0.05), inMode: .default, dequeue: true)
        {
          NSApp.sendEvent(event)
        }
      }
    }
    CFRunLoopRunInMode(.defaultMode, 2, true)
    Self.settle(0.05)
    return window.drags - before
  }

  /// What the click did, for a failure's message.
  private func state(_ frame: NSRect) -> String {
    let panels = model.within(root.macroWindow) { model.selectedPanels }
    return "button \(frame), arrangement \(String(describing: panels?.arrangement)), "
      + "toolbar \(String(describing: root.toolbar.arrangementHelp)), "
      + "selected viewer \(String(describing: root.macroWindow.selectedViewerID)), key \(window.isKeyWindow)"
  }

  private var arrangement: PanelArrangement? {
    model.within(root.macroWindow) { model.selectedPanels?.arrangement }
  }

  /// The control: with the agent alone, one click flips Columns to Tabs.
  @Test func theButtonSwitchesTheAgentsView() throws {
    defer { finish() }
    root.toolbar.track()
    let frame = try buttonFrame()
    try #require(arrangement == .columns, "\(state(frame))")
    let point = NSPoint(x: frame.midX, y: frame.midY)
    #expect(try click(at: point) == 0, "taken as a drag: \(state(frame))")
    #expect(arrangement == .tabs, "\(state(frame))")
  }

  /// The human's steps (101616): an SVG opened in the content panel, then the click.
  @Test func theButtonStillSwitchesTheViewWithAnSVGOpen() throws {
    defer { finish() }
    model.openSideViewer(FilePlace(microspaceID: ms, path: "picture.svg"), at: 0, focusing: true)
    Self.settle(0.5)
    root.toolbar.track()
    let frame = try buttonFrame()
    try #require(arrangement == .columns, "\(state(frame))")
    let point = NSPoint(x: frame.midX, y: frame.midY)
    #expect(try click(at: point) == 0, "taken as a drag: \(state(frame))")
    #expect(arrangement == .tabs, "the click did nothing: \(state(frame))")
  }

  /// The analysis's test 2 (S1, 101616): the SVG open, a mouse-down at the button's frame
  /// goes through the window's own title drag (`TitleBarTitleDrag.handle`), which must leave
  /// it to the button: false, and no drag.
  @Test func theTitleDragLeavesTheButtonItsMouseDownWithAnSVGOpen() throws {
    defer { finish() }
    model.openSideViewer(FilePlace(microspaceID: ms, path: "picture.svg"), at: 0, focusing: true)
    Self.settle(0.5)
    root.toolbar.track()
    let frame = try buttonFrame()
    let drag = try #require(root.toolbar.titleDrag, "the toolbar watches the title bar")
    let point = NSPoint(x: frame.midX, y: frame.midY)
    let down = try #require(NSEvent.mouseEvent(
      with: .leftMouseDown, location: point, modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
      context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    let before = window.drags
    #expect(!drag.handle(down), "the title bar took the button's mouse-down: \(state(frame))")
    #expect(window.drags == before, "a drag started: \(state(frame))")
  }
}
