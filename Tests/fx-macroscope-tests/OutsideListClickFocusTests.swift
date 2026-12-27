import AppKit
import Foundation
import MacsModel
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// A click between two agent rows in column 1 keeps their sparkles in their state colour
/// (item 20261130022949): the list took the keyboard on the click, so the rows drew as
/// selected in a focused list (the sparkle white), until the shown agent's composer took
/// the keyboard back (blue again). Real clicks through the app's event queue, in a key
/// window, with a stand-in field holding the keyboard as the composer does; the icons are
/// sampled all through the press.
///
/// With the explorer active (the list holding the keyboard), an arrow key or a click keeps
/// it in the list, through a real `PaneDeck` whose panes take the keyboard when shown
/// (item 20261130033805).
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideListClickFocusTests {
  let root = "/tmp/list-click-focus-ms"
  let model: AppModel
  let controller: ListNavigatorController
  let window: NSWindow
  let composer: NSTextField
  let first: Session.ID
  let second: Session.ID

  init() throws {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.validate = { .success($0) }
    model = manager.makeModel()
    model.openTestMacrospace(root, microspaces: [root + "/a"], collapsedWrites: CollapsedWrites())
    let space = MicroSpace(url: URL(fileURLWithPath: root + "/a")).id
    first = try #require(model.newSession(in: space))
    second = try #require(model.newSession(in: space))
    // A conversation each: since 153921 a row is a package's or a node's, and the fake tree
    // places an agent by its package, so an agent with none has no row.
    for (index, id) in [first, second].enumerated() {
      let stamp = "2026-12-07-02000\(index)+0800"
      model.store.recordConversation(id, conversation: "\(stamp)-agent", stamp: stamp)
    }
    model.setExpanded(model.treeKeys(down: space), true)
    model.select(second)
    model.select(first)
    controller = ListNavigatorController(
      model: model, manager: manager, columnsName: "list-click-focus-\(UUID())")
    let quiet = KeyQuietWindow(
      contentRect: NSRect(origin: QuietWindow.offscreenOrigin, size: NSSize(width: 640, height: 480)),
      styleMask: [.titled, .closable], backing: .buffered, defer: false)
    quiet.actsAsKey = true
    window = quiet
    let content = NSView(frame: NSRect(x: 0, y: 0, width: 640, height: 480))
    controller.view.frame = NSRect(x: 0, y: 0, width: 320, height: 480)
    composer = NSTextField(frame: NSRect(x: 340, y: 20, width: 280, height: 24))
    content.addSubview(controller.view)
    content.addSubview(composer)
    window.contentView = content
    window.makeKeyAndOrderFront(nil)
    controller.refresh()
    settle(0.3)
    window.makeFirstResponder(composer)
    settle(0.1)
  }

  /// Closes the window, and lets what that sets off run before the next test.
  func finish() {
    window.close()
    settle(0.1)
  }

  /// The stand-in composer holds the keyboard (as its field editor's delegate).
  var composerHasKeyboard: Bool {
    (window.firstResponder as? NSTextView)?.delegate === composer
  }

  /// `id`'s row in the outline.
  func row(_ id: Session.ID) throws -> Int {
    let outline = controller.outline
    return try #require(
      (0..<outline.numberOfRows).first {
        (outline.item(atRow: $0) as? ListNode)?.item.id == AnyHashable(id)
      }, "the agent's row is shown")
  }

  /// The rows whose sparkle is drawn white (selected in a focused list), by row index.
  var whiteRows: [Int] {
    let outline = controller.outline
    let name = outline.column(withIdentifier: ListNameCell.identifier)
    guard name >= 0 else { return [] }
    return (0..<outline.numberOfRows).filter {
      (outline.view(atColumn: name, row: $0, makeIfNecessary: false) as? ListNameCell)?
        .rowIcon.selected == true
    }
  }

  /// The middle of `row`'s name, in window coordinates.
  func middle(of row: Int) -> NSPoint {
    let outline = controller.outline
    let name = outline.column(withIdentifier: ListNameCell.identifier)
    let rect = outline.frameOfCell(atColumn: max(name, 0), row: row)
    return outline.convert(NSPoint(x: rect.minX + 40, y: rect.midY), to: nil)
  }

  /// Clicks `row` as the user would, the release 60 ms after the press, sampling the
  /// white rows every 5 ms from the press until well after the release. Returns each
  /// sample that had a white row.
  func click(_ row: Int) throws -> [[Int]] {
    let press = Press(point: middle(of: row), window: window.windowNumber, white: { whiteRows })
    let sampler = Timer(timeInterval: 0.005, repeats: true) { _ in
      MainActor.assumeIsolated { press.tick() }
    }
    RunLoop.main.add(sampler, forMode: .common)
    defer { sampler.invalidate() }
    // The events go out from a nested run of the main run loop, for the reason `settle`
    // gives: AppKit's table also re-posts the release when no drag starts.
    CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue) {
      MainActor.assumeIsolated {
        let end = Date(timeIntervalSinceNow: 0.4)
        while Date() < end {
          if let next = NSApp.nextEvent(
            matching: .any, until: Date(timeIntervalSinceNow: 0.01), inMode: .default,
            dequeue: true)
          {
            NSApp.sendEvent(next)
          }
        }
      }
    }
    CFRunLoopRunInMode(.defaultMode, 2, true)
    settle(0.05)
    press.sample()
    try #require(press.released, "the press and release were posted while the events were pumped")
    return press.samples
  }

  /// One press: its events, and the white rows sampled on each tick; the first tick
  /// presses the button and the thirteenth releases it. Both are posted from the sampler,
  /// inside a nested event loop, for the reason `click` gives.
  @MainActor final class Press {
    let point: NSPoint
    let window: Int
    let white: () -> [Int]
    private(set) var samples: [[Int]] = []
    private(set) var released = false
    private var ticks = 0

    init(point: NSPoint, window: Int, white: @escaping () -> [Int]) {
      self.point = point
      self.window = window
      self.white = white
    }

    func event(_ type: NSEvent.EventType) -> NSEvent? {
      NSEvent.mouseEvent(
        with: type, location: point, modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window,
        context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)
    }

    func sample() {
      let rows = white()
      if !rows.isEmpty { samples.append(rows) }
    }

    func tick() {
      ticks += 1
      if ticks == 1, let down = event(.leftMouseDown) { NSApp.postEvent(down, atStart: false) }
      sample()
      if ticks == 13, let up = event(.leftMouseUp) {
        NSApp.postEvent(up, atStart: false)
        released = true
      }
    }
  }

  /// The fault: the click selects the other agent, and no sparkle turns white on the way.
  @Test func aClickToAnotherAgentKeepsTheSparklesTheirColour() throws {
    defer { finish() }
    try #require(composerHasKeyboard, "the composer holds the keyboard")
    try #require(whiteRows.isEmpty, "no sparkle is white before the click")
    let samples = try click(row(second))
    #expect(samples.isEmpty, "sparkles drawn white during the selection change: \(samples)")
    #expect(model.store.selectedSessionID == second, "the click selected the other agent")
    #expect(composerHasKeyboard, "the keyboard moved to \(String(describing: window.firstResponder))")
  }

  /// The explorer stays: a click on the row already selected gives the list the keyboard,
  /// and its sparkle goes white, as AppKit draws a selection in a focused list.
  @Test func aClickOnTheSelectedRowGivesTheListTheKeyboard() throws {
    defer { finish() }
    let selected = try row(first)
    _ = try click(selected)
    #expect(window.firstResponder === controller.outline)
    #expect(whiteRows == [selected])
  }

  // MARK: Explorer active (item 20261130033805)

  /// The window's pane deck beside the list, the first agent's pane shown. Each pane's field
  /// takes the keyboard when the pane is shown, as a real pane's composer does.
  func makeDeck() async throws -> (PaneDeck, [Session.ID: FakeSessionPane]) {
    let deck = PaneDeck(frame: NSRect(x: 340, y: 60, width: 280, height: 400))
    var panes: [Session.ID: FakeSessionPane] = [:]
    for id in [first, second] {
      let pane = FakeSessionPane()
      let field = NSTextField(frame: NSRect(x: 10, y: 10, width: 200, height: 24))
      pane.theView.addSubview(field)
      pane.onEmbed = { field.window?.makeFirstResponder(field) }
      panes[id] = pane
    }
    window.contentView?.addSubview(deck)
    try await show(model.store.selectedSessionID, in: deck, panes)
    let shown = try #require(panes[first])
    try #require(
      (window.firstResponder as? NSView)?.isDescendant(of: shown.theView) == true,
      "the shown pane took the keyboard, not \(String(describing: window.firstResponder))")
    return (deck, panes)
  }

  /// What the window's `PaneDeckView` does on a selection change: shows `id`'s pane.
  /// - The deck hands the keyboard over on the main queue's next turn, which a nested
  ///   `settle` never gives: this test is itself running on the main queue.
  /// - So it awaits, which is safe with no posted event still to come.
  func show(
    _ id: Session.ID?, in deck: PaneDeck, _ panes: [Session.ID: FakeSessionPane]
  ) async throws {
    let all = [first, second].compactMap { panes[$0] }
    deck.show(id.flatMap { panes[$0] }, among: all)
    try await Task.sleep(for: .milliseconds(200))
  }

  /// The list takes the keyboard (explorer active), with the first agent selected.
  func focusList() throws {
    window.makeFirstResponder(controller.outline)
    settle(0.1)
    try #require(window.firstResponder === controller.outline, "the list holds the keyboard")
    try #require(model.store.selectedSessionID == first)
  }

  /// ↓ or ↑, whichever moves from the first agent's row to the second's, sent to the window
  /// as the keyboard would.
  func arrowToSecond() throws {
    let down = try row(second) > row(first)
    let key = down ? NSDownArrowFunctionKey : NSUpArrowFunctionKey
    let characters = String(Character(try #require(UnicodeScalar(key))))
    let event = try #require(
      NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: [.numericPad, .function],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
        context: nil, characters: characters, charactersIgnoringModifiers: characters,
        isARepeat: false, keyCode: down ? 125 : 126))
    window.sendEvent(event)
    settle(0.1)
  }

  /// The fault: an arrow key moves the selection, and the newly shown pane took the
  /// keyboard from the list, so the next arrow key went to its composer.
  @Test func anArrowKeyMoveKeepsTheKeyboardInTheList() async throws {
    defer { finish() }
    let (deck, panes) = try await makeDeck()
    try focusList()
    try arrowToSecond()
    try #require(model.store.selectedSessionID == second, "the arrow key selected the other agent")
    try await show(second, in: deck, panes)
    #expect(
      window.firstResponder === controller.outline,
      "the keyboard moved to \(String(describing: window.firstResponder))")
  }

  /// The same for a click on another row while the list holds the keyboard.
  @Test func aClickWhileTheListHasTheKeyboardKeepsIt() async throws {
    defer { finish() }
    let (deck, panes) = try await makeDeck()
    try focusList()
    _ = try click(row(second))
    try #require(model.store.selectedSessionID == second, "the click selected the other agent")
    try await show(second, in: deck, panes)
    #expect(
      window.firstResponder === controller.outline,
      "the keyboard moved to \(String(describing: window.firstResponder))")
  }

  /// Column 1 holding the keyboard counts as the explorer for the deck, but a click in
  /// column 0's source list asks about its own table, so the keyboard stays where it was.
  @Test func columnZerosClickAsksAboutItsOwnTable() throws {
    defer { finish() }
    let sidebar = FocusableTable(frame: NSRect(x: 340, y: 60, width: 200, height: 200))
    sidebar.style = .sourceList
    window.contentView?.addSubview(sidebar)
    try focusList()
    #expect(SidebarClickFocus.listHasFocus(in: window), "column 1 is the explorer for the deck")
    #expect(SidebarClickFocus.hasFocus(controller.outline, in: window))
    #expect(!SidebarClickFocus.hasFocus(sidebar, in: window), "column 0 doesn't hold it")
    try #require(window.makeFirstResponder(sidebar), "column 0 took the keyboard")
    #expect(SidebarClickFocus.hasFocus(sidebar, in: window))
    #expect(!SidebarClickFocus.hasFocus(controller.outline, in: window))
  }
}

/// Column 0's stand-in: a bare table (no rows, no columns) won't take the keyboard.
private final class FocusableTable: NSTableView {
  override var acceptsFirstResponder: Bool { true }
}

/// Runs the main run loop, nested, for `seconds`. A test that posts real events never
/// lets the run loop it runs on turn (no `await`, no event sent from its own level):
/// AppKit stops the running loop when an event is posted or arrives from the window
/// server, and a stop of that outer loop ends Swift Testing's run, and the process exits
/// with no result. Nested, a stop ends only one of these runs.
@MainActor func settle(_ seconds: TimeInterval) {
  let end = Date(timeIntervalSinceNow: seconds)
  while case let left = end.timeIntervalSinceNow, left > 0 {
    CFRunLoopRunInMode(.defaultMode, left, false)
  }
}
