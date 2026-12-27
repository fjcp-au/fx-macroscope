import AppKit
import Foundation
import MacsModel
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// Every divider in the main window takes a drag a few points either side of its line, the
/// same on both sides, as the system's split views do (item 043519; the HIG's Split views).
/// Real drags (down, dragged, up) through the app's queue, in a key window built as
/// `spawnWindow` builds one, at offsets from each divider's line; a drag "takes" when the
/// column beside the divider changes width by the drag.
///
/// - **D1:** the dividers between the content columns (the selected item's row), and the
///   one between the side panel and the first of them.
/// - **D2:** the divider between the navigation column and the content panel, which took a
///   drag a few points into the navigation column and none into the content panel.
/// - **The side slots' divider**, beside them.
/// - Where each probe landed is drawn over a capture of the window, green where it took and
///   red where it didn't, and saved as `docs/screenshots/divider-grab/`; what the window's
///   hit test gave at each probe is saved in `tmp/043519/`, to read when it fails.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideDividerGrabTests {
  static let root = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
  static let screenshots = root.appendingPathComponent("docs/screenshots/divider-grab")
  static let diagnostics = root.appendingPathComponent("tmp/043519")

  /// The offsets from a divider's line that must take a drag: 3 points either side, inside
  /// the 4 point grab zone (`PanelDivider.grab`).
  static let required: [CGFloat] = [-3, -2, -1, 0, 1, 2, 3]
  /// The offsets probed for the screenshot and the notes, beyond the required ones too.
  static let probed: [CGFloat] = [-6, -5, -4, -3, -2, -1, 0, 1, 2, 3, 4, 5, 6]
  /// How far each probe drags, to the right.
  static let distance: CGFloat = 20

  let manager: WindowManager
  let model: AppModel
  let window: DragRecordingWindow
  let root: MainSplitViewController

  init() throws {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.validate = { .success($0) }
    manager.settings = MacroSpaceSettings(
      defaults: UserDefaults(suiteName: "divider-grab-\(UUID())")!)
    window = DragRecordingWindow(
      contentRect: NSRect(origin: QuietWindow.offscreenOrigin, size: NSSize(width: 1600, height: 640)),
      styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
      backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.animationBehavior = .none
    window.title = "fx-agents"
    window.toolbarStyle = .unified
    window.appearance = NSAppearance(named: AppAppearance.name)
    model = manager.makeModel()
    root = MainSplitViewController(model: model, manager: manager)
    window.contentViewController = root
    root.toolbar.install(in: window)
    window.setContentSize(NSSize(width: 1600, height: 640))
    window.makeKeyAndOrderFront(nil)
    Self.settle(0.5)
  }

  func finish() {
    window.close()
    Self.settle(0.1)
  }

  /// Runs the main run loop, nested, for `seconds` (as `OutsideTitleBarDragWindowTests`).
  static func settle(_ seconds: TimeInterval) {
    let end = Date(timeIntervalSinceNow: seconds)
    while case let left = end.timeIntervalSinceNow, left > 0 {
      CFRunLoopRunInMode(.defaultMode, left, false)
    }
  }

  // MARK: Driving

  /// Drags from `point` (window coordinates) `by` points to the right, as the user would:
  /// down, dragged in steps, up, through the app's queue, sent from a nested run of the main
  /// run loop (a split view's own tracking loop takes the rest from the queue). With
  /// `midway`, it runs before the button comes up (never for an AppKit split, whose tracking
  /// loop would wait for the up).
  func drag(from point: NSPoint, by dx: CGFloat, midway: (@MainActor () throws -> Void)? = nil) throws {
    var events: [NSEvent] = []
    func event(_ type: NSEvent.EventType, _ x: CGFloat) throws -> NSEvent {
      try #require(NSEvent.mouseEvent(
        with: type, location: NSPoint(x: x, y: point.y), modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
        context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1))
    }
    events.append(try event(.leftMouseDown, point.x))
    for step in 1...5 { events.append(try event(.leftMouseDragged, point.x + dx * CGFloat(step) / 5)) }
    let up = try event(.leftMouseUp, point.x + dx)
    if let midway {
      send(events)
      try midway()
      send([up])
    } else {
      send(events + [up])
    }
  }

  /// Sends `events` through the app's queue, from a nested run of the main run loop.
  func send(_ events: [NSEvent]) {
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
    Self.settle(0.1)
  }

  /// Double-clicks at `point` (window coordinates), as the user would: down and up, then
  /// down and up again with a click count of 2, through the app's queue.
  func doubleClick(at point: NSPoint) throws {
    func event(_ type: NSEvent.EventType, _ count: Int) throws -> NSEvent {
      try #require(NSEvent.mouseEvent(
        with: type, location: point, modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
        context: nil, eventNumber: 0, clickCount: count, pressure: type == .leftMouseUp ? 0 : 1))
    }
    send([
      try event(.leftMouseDown, 1), try event(.leftMouseUp, 1),
      try event(.leftMouseDown, 2), try event(.leftMouseUp, 2),
    ])
  }

  /// What the window's hit test gives at `point` (window coordinates), and whether that view
  /// would move the window.
  func hit(at point: NSPoint) -> String {
    guard let frame = window.contentView?.superview, let view = frame.hitTest(point) else { return "nothing" }
    return "\(type(of: view)) (moves window: \(view.mouseDownCanMoveWindow))"
  }

  /// A divider under test: where its line is now, and how wide the column it resizes is.
  struct Divider {
    let name: String
    let line: @MainActor () throws -> CGFloat
    let width: @MainActor () throws -> CGFloat
    /// A drag to the right widens the column (true), or narrows it.
    let widens: Bool
    /// The width is read before the button comes up, not after it.
    var measuredMidway = false
  }

  /// One probe's result.
  struct Probe {
    let divider: String
    let offset: CGFloat
    let x: CGFloat
    let took: Bool
    let note: String
  }

  /// Drags `divider` from each offset of `offsets`, `distance` to the right, then back from
  /// where it went when it took, so the layout is the same for the next.
  func probe(_ divider: Divider, at offsets: [CGFloat], y: CGFloat) throws -> [Probe] {
    var probes: [Probe] = []
    for offset in offsets {
      let line = try divider.line()
      let before = try divider.width()
      let point = NSPoint(x: line + offset, y: y)
      let hitThere = hit(at: point)
      let drags = window.drags
      var during = before
      if divider.measuredMidway {
        try drag(from: point, by: Self.distance) { during = try divider.width() }
      } else {
        try drag(from: point, by: Self.distance)
        during = try divider.width()
      }
      let change = during - before
      let wanted = divider.widens ? Self.distance : -Self.distance
      let took = abs(change - wanted) <= 4
      probes.append(Probe(
        divider: divider.name, offset: offset, x: point.x, took: took,
        note: "line \(line), width \(before) → \(before + change), hit \(hitThere), window drags \(window.drags - drags)"))
      if abs(change) > 0.5, !divider.measuredMidway {
        try drag(from: NSPoint(x: point.x + Self.distance, y: y), by: -Self.distance)
      }
    }
    return probes
  }

  // MARK: The columns

  /// The content columns drawn (the selected item's row's), left to right, in window
  /// coordinates: each column's click marker spans it.
  func contentColumns() -> [NSRect] {
    var found: [NSRect] = []
    func walk(_ view: NSView) {
      if let marker = view as? ActiveColumnMarkerView, marker.shown, !marker.isHiddenOrHasHiddenAncestor,
        marker.bounds.width > 0
      {
        found.append(marker.convert(marker.bounds, to: nil))
      }
      view.subviews.forEach(walk)
    }
    if let content = window.contentView { walk(content) }
    return found.sorted { $0.minX < $1.minX }
  }

  func column(_ index: Int) throws -> NSRect {
    let columns = contentColumns()
    try #require(columns.indices.contains(index), "content columns: \(columns)")
    return columns[index]
  }

  /// Column `index` of the main split view, in window coordinates.
  func splitColumn(_ index: Int) -> NSRect {
    let view = root.splitView.arrangedSubviews[index]
    return view.convert(view.bounds, to: nil)
  }

  /// A height in the content, clear of the title bar and the columns' headers.
  var midContent: CGFloat { window.contentLayoutRect.midY - 40 }

  // MARK: The tests

  /// D2: the navigation column's divider takes a drag 3 points either side of its line.
  @Test func theNavigationDividerGrabsEvenlyOnBothSides() throws {
    defer { finish() }
    let divider = Divider(
      name: "navigation | content",
      line: { [self] in (splitColumn(1).maxX + splitColumn(2).minX) / 2 },
      width: { [self] in splitColumn(1).width }, widens: true)
    let probes = try probe(divider, at: Self.probed, y: midContent)
    try Self.save(probes, named: "navigation", window: window)
    for probe in probes where Self.required.contains(probe.offset) {
      #expect(probe.took, "offset \(probe.offset): \(probe.note)")
    }
  }

  /// D2: with an agent shown, nothing of the content lies under the list's divider's grab
  /// zone on the content side: a text view or terminal there put its own pointer over the
  /// zone, so the divider seemed to grab on the list's side only (the human, 6 Dec).
  @Test func theContentKeepsClearOfTheNavigationDividersGrabZone() throws {
    defer { finish() }
    model.openTestMacrospace("/fx-agents", microspaces: ["/fx-agents/fx-macroscope"])
    let space = try #require(model.store.microspaces.first)
    _ = try #require(model.newSession(in: space.id))
    Self.settle(0.5)
    let detail = root.splitView.arrangedSubviews[2]
    var decks: [NSView] = []
    func walk(_ view: NSView) {
      if view is PaneDeck { decks.append(view) }
      view.subviews.forEach(walk)
    }
    walk(detail)
    let deck = try #require(decks.first, "the deck is drawn")
    let line = (splitColumn(1).maxX + splitColumn(2).minX) / 2
    /// The content's own hit at `dx` right of the line: the detail's hit test, not the
    /// split view's, which takes the zone for the divider.
    func content(_ dx: CGFloat) -> String {
      let point = NSPoint(x: line + dx, y: midContent)
      guard let superview = detail.superview,
        let hit = detail.hitTest(superview.convert(point, from: nil))
      else { return "nothing" }
      return hit.isDescendant(of: deck) ? "the deck's \(type(of: hit))" : "\(type(of: hit))"
    }
    try Self.save([], named: "navigation-content", window: window)
    let notes = (1...12).map { "+\($0): \(content(CGFloat($0)))" }
    try FileManager.default.createDirectory(at: Self.diagnostics, withIntermediateDirectories: true)
    try notes.joined(separator: "\n").write(
      to: Self.diagnostics.appendingPathComponent("navigation-content.txt"), atomically: true,
      encoding: .utf8)
    #expect(content(20).hasPrefix("the deck's"), "the agent's pane beyond the zone")
    for dx in stride(from: CGFloat(1), through: PanelDivider.grab, by: 1) {
      #expect(!content(dx).hasPrefix("the deck's"), "+\(dx): \(content(dx))")
    }
  }

  /// A selected agent (153923) whose row is its conversation, then a column for each of
  /// `shells`: every column in the content area is the selected item's.
  private func selectAgent(showing shells: [String]) throws {
    model.openMicroSpace(at: URL(fileURLWithPath: "/tmp/divider-grab-\(UUID())"))
    let id = try #require(model.store.selectedSessionID)
    let stamp = "2026-11-01-090000+1100"
    model.store.recordConversation(id, conversation: stamp, stamp: stamp)
    model.select(id)
    let microspace = try #require(model.store.session(id)).microspaceID
    for name in shells {
      model.showInRow(.shell(microspace: microspace, stamp: stamp, name: name))
    }
    Self.settle(0.5)
    try #require(model.selectedRow?.columns.count == shells.count + 1, "the conversation, then the shells")
    try #require(contentColumns().count == shells.count, "columns drawn: \(contentColumns())")
  }

  /// D1: with two columns in the row, the divider between them, and the one between the
  /// side panel and the first, each take a drag 3 points either side of its line.
  @Test func theContentColumnDividersGrabEvenlyOnBothSides() throws {
    defer { finish() }
    try selectAgent(showing: ["2", "3"])
    // No column of the row keeps a width yet, so this divider resizes the conversation's
    // column on its left (`ItemRowLayout.dragged`), and the two row columns share what is
    // left: the first gives only half the drag. The conversation's column is measured: from
    // the content panel's edge (past the list's grab zone) to this divider.
    let left = Divider(
      name: "conversation | row column",
      line: { [self] in try column(0).minX - SideColumnLayout.divider / 2 },
      width: { [self] in
        try column(0).minX - SideColumnLayout.divider - splitColumn(2).minX - PanelDivider.grab
      }, widens: true)
    let between = Divider(
      name: "row column | row column",
      line: { [self] in (try column(0).maxX + column(1).minX) / 2 },
      width: { [self] in try column(1).width }, widens: false)
    // The grab zone is an accessibility element, a splitter. Whether VoiceOver reaches it
    // through SwiftUI is a hand check: SwiftUI builds its tree only for an assistive client.
    let frame = try #require(window.contentView?.superview)
    let grab = try #require(
      frame.hitTest(NSPoint(x: try between.line(), y: midContent)) as? DividerGrabView)
    #expect(grab.isAccessibilityElement())
    #expect(grab.accessibilityRole() == .splitter)
    var probes = try probe(left, at: Self.probed, y: midContent)
    probes += try probe(between, at: Self.probed, y: midContent)
    try Self.save(probes, named: "content-columns", window: window)
    for probe in probes where Self.required.contains(probe.offset) {
      #expect(probe.took, "\(probe.divider), offset \(probe.offset): \(probe.note)")
    }
  }

  /// The divider before a column of the selected agent's row (153923) takes a drag 3
  /// points either side of its line.
  @Test func aRowColumnsDividerGrabsEvenlyOnBothSides() throws {
    defer { finish() }
    try selectAgent(showing: ["2"])
    let divider = Divider(
      name: "conversation | row column",
      line: { [self] in try column(0).minX - SideColumnLayout.divider / 2 },
      width: { [self] in try column(0).width }, widens: false, measuredMidway: true)
    let probes = try probe(divider, at: Self.probed, y: midContent)
    try Self.save(probes, named: "side-slot", window: window)
    for probe in probes where Self.required.contains(probe.offset) {
      #expect(probe.took, "offset \(probe.offset): \(probe.note)")
    }
  }

  /// Item 044341: a double-click on the divider between two row columns gives the
  /// conversation's column and both row columns the same width.
  @Test func aDoubleClickOnAContentDividerSharesEqually() throws {
    defer { finish() }
    try selectAgent(showing: ["2", "3"])
    let columns = contentColumns()
    try doubleClick(at: NSPoint(x: (columns[0].maxX + columns[1].minX) / 2, y: midContent))
    Self.settle(0.3)
    try Self.save([], named: "equal-shares", window: window)
    let after = contentColumns()
    let content = splitColumn(2)
    // The conversation's column: from the content panel's edge (past the list's grab zone)
    // to the first row column's divider.
    let main = after[0].minX - SideColumnLayout.divider - content.minX - PanelDivider.grab
    #expect(abs(after[0].width - after[1].width) <= 1, "\(after)")
    #expect(abs(after[0].width - main) <= 1, "main \(main), columns \(after)")
  }

  /// Item 044341: a double-click on the divider between the navigation list and the
  /// content gives the two the same width, and the row's columns keep their share.
  @Test func aDoubleClickOnTheNavigationDividerSharesItWithTheContent() throws {
    defer { finish() }
    try selectAgent(showing: ["2"])
    // A column's share: its width and divider, of the content panel's.
    let share = { [self] in
      try (column(0).width + SideColumnLayout.divider) / (splitColumn(2).width - PanelDivider.grab)
    }
    let before = try share()
    let line = (splitColumn(1).maxX + splitColumn(2).minX) / 2
    try doubleClick(at: NSPoint(x: line, y: midContent))
    Self.settle(0.3)
    try Self.save([], named: "navigation-equal", window: window)
    #expect(abs(splitColumn(1).width - splitColumn(2).width) <= 1)
    #expect(!root.splitViewItems[1].isCollapsed, "AppKit's own double-click didn't run")
    let after = try share()
    #expect(abs(after - before) < 0.005, "share \(before) → \(after)")
  }

  // MARK: The record

  /// Saves the probes' notes, and the window captured with each probe drawn over it: a
  /// green tick where it took, red where it didn't.
  static func save(_ probes: [Probe], named name: String, window: NSWindow) throws {
    try FileManager.default.createDirectory(at: diagnostics, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: screenshots, withIntermediateDirectories: true)
    let notes = probes.map { "\($0.divider) \($0.offset): \($0.took ? "took" : "missed"); \($0.note)" }
    try notes.joined(separator: "\n").write(
      to: diagnostics.appendingPathComponent("\(name).txt"), atomically: true, encoding: .utf8)
    let frame = try #require(window.contentView?.superview)
    let rep = try #require(frame.bitmapImageRepForCachingDisplay(in: frame.bounds))
    frame.cacheDisplay(in: frame.bounds, to: rep)
    let image = NSImage(size: frame.bounds.size)
    image.addRepresentation(rep)
    let marked = NSImage(size: frame.bounds.size, flipped: false) { rect in
      image.draw(in: rect)
      let y = frame.bounds.midY - 40
      for probe in probes {
        (probe.took ? NSColor.systemGreen : NSColor.systemRed).setFill()
        NSRect(x: probe.x - 0.5, y: y - 60, width: 1, height: 120).fill()
      }
      return true
    }
    let tiff = try #require(marked.tiffRepresentation)
    let png = try #require(NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]))
    try png.write(to: screenshots.appendingPathComponent("\(name).png"))
  }
}
