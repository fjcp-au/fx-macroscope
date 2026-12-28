import AppKit
import Foundation
import MacsModel
import MacsTestSupport
import SwiftUI
import Testing

@testable import fx_macroscope

/// A click on a favourite agent selects it, on its words as well as beside them, and a
/// double-click opens it in a new window (bug 032702; item 20261205002209). Real clicks
/// through the app's event queue, on the column's own SwiftUI list in a key window.
///
/// - **The rows' old double-click gesture:** linked against the macOS 15 SDK, as the app was
///   then, it swallowed every single click. The app and the test runner both link the macOS
///   27 SDK now (macs-26), where it leaves a single click to the list, but never sees a
///   double-click either (`aRowsDoubleTapGestureLeavesASingleClickToTheList`).
/// - **What they guard:** the list's own selection, and the double-click through
///   `primaryAction`.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideFavouriteClickTests {
  let root = "/tmp/favourite-click-ms"
  let model: AppModel
  let window: NSWindow
  let host: NSView
  let first: Session.ID
  let second: Session.ID
  private let spawned = Spawned()

  init() throws {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.validate = { .success($0) }
    model = manager.makeModel()
    // A harness over a fake connection, so a viewer can start (141211).
    let connection = Connection()
    model.makeHarness = { root in
      WindowHarness(root: root) { _, deliver in
        let made = WindowHarnessTests.FakeConnection(deliver: deliver)
        connection.value = made
        return made
      }
    }
    model.openTestMacrospace(root, microspaces: [root + "/a"], collapsedWrites: CollapsedWrites())
    try model.windowHarness?.start()
    connection.value?.feed(
      #"{"type":"hello","protocol":1,"version":"0.9.0","kinds":["agent","mover","terminal","viewer"],"root":"\#(root)","client":1}"#
    )
    model.favourites = FavouriteFolders(defaults: UserDefaults(suiteName: "favourite-click-\(UUID())")!)
    model.spawnWindow = { [spawned] window in spawned.windows.append(window) }
    model.bringWindowForward = { _ in }
    let space = MicroSpace(url: URL(fileURLWithPath: root + "/a")).id
    first = try #require(model.newSession(in: space))
    second = try #require(model.newSession(in: space))
    for (id, stamp) in [(first, "2026-12-04-110000+0800"), (second, "2026-12-04-110100+0800")] {
      model.store.recordConversation(id, conversation: stamp + "-favourite", stamp: stamp)
      model.favourites.add(try #require(model.agentFavouriteEntry(id)))
    }
    model.select(first)
    let quiet = KeyQuietWindow(
      contentRect: NSRect(origin: QuietWindow.offscreenOrigin, size: NSSize(width: 300, height: 480)),
      styleMask: [.titled, .closable], backing: .buffered, defer: false)
    quiet.actsAsKey = true
    window = quiet
    let column = WindowColumn(model: model, manager: manager, window: model.macroWindow) {
      FavouritesColumnView()
    }
    host = NSHostingView(rootView: column)
    host.frame = NSRect(x: 0, y: 0, width: 300, height: 480)
    window.contentView = host
    window.makeKeyAndOrderFront(nil)
    settle(0.4)
  }

  @MainActor final class Spawned { var windows: [MacroWindow] = [] }

  private final class Connection: @unchecked Sendable {
    var value: WindowHarnessTests.FakeConnection?
  }

  func finish() {
    window.close()
    settle(0.1)
  }

  /// The column's list, as AppKit draws a SwiftUI sidebar list.
  var table: NSTableView? { Self.table(in: host) }

  static func table(in view: NSView) -> NSTableView? {
    if let table = view as? NSTableView { return table }
    return view.subviews.lazy.compactMap(table(in:)).first
  }

  /// `id`'s favourite's row in the table: the favourites are the table's last rows, in
  /// column 0's order, after the section's header.
  func row(_ id: Session.ID) throws -> Int {
    let table = try #require(table, "the column's list is drawn")
    let rows = model.windowFavouriteRows
    let index = try #require(
      rows.firstIndex {
        if case .agent(_, let session) = $0.kind { session == id } else { false }
      }, "the agent is a favourite")
    try #require(table.numberOfRows >= rows.count, "every favourite has a row")
    return table.numberOfRows - rows.count + index
  }

  /// A point in `row`, in window coordinates: on its words (past the icon), or in the
  /// blank part at its trailing end.
  func point(in row: Int, onWords: Bool) throws -> NSPoint {
    let table = try #require(table)
    let rect = table.rect(ofRow: row)
    let x = onWords ? rect.minX + 44 : rect.maxX - 12
    return table.convert(NSPoint(x: x, y: rect.midY), to: nil)
  }

  /// Posts `clicks` presses at `point` as the user would (each release 60 ms after its
  /// press, the presses 120 ms apart), from inside a nested event loop (`settle`'s reason).
  func click(at point: NSPoint, clicks: Int = 1) throws {
    let poster = Poster(point: point, window: window.windowNumber, clicks: clicks)
    let timer = Timer(timeInterval: 0.005, repeats: true) { _ in
      MainActor.assumeIsolated { poster.tick() }
    }
    RunLoop.main.add(timer, forMode: .common)
    defer { timer.invalidate() }
    CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue) {
      MainActor.assumeIsolated {
        // Until the last release has been posted and handled: a slow runner's timer ticks
        // late, and an event posted after the pump ended is never dispatched.
        let end = Date(timeIntervalSinceNow: 5)
        var finished: Date?
        while Date() < end && !(finished.map { Date() > $0 } ?? false) {
          if poster.done && finished == nil { finished = Date(timeIntervalSinceNow: 0.3) }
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
    settle(0.1)
    try #require(poster.done, "every press and release was posted while the events were pumped")
  }

  /// The presses' events, one tick each 5 ms: press n goes down on tick 1 + 24n and up 12
  /// ticks later, its click count n + 1.
  @MainActor final class Poster {
    let point: NSPoint
    let window: Int
    let clicks: Int
    private(set) var done = false
    private var ticks = 0

    init(point: NSPoint, window: Int, clicks: Int) {
      self.point = point
      self.window = window
      self.clicks = clicks
    }

    func event(_ type: NSEvent.EventType, count: Int) -> NSEvent? {
      NSEvent.mouseEvent(
        with: type, location: point, modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window,
        context: nil, eventNumber: 0, clickCount: count, pressure: type == .leftMouseDown ? 1 : 0)
    }

    func tick() {
      ticks += 1
      let at = ticks - 1
      let press = at / 24
      guard press < clicks else { return }
      if at % 24 == 0, let down = event(.leftMouseDown, count: press + 1) {
        NSApp.postEvent(down, atStart: false)
      }
      if at % 24 == 12, let up = event(.leftMouseUp, count: press + 1) {
        NSApp.postEvent(up, atStart: false)
        if press == clicks - 1 { done = true }
      }
    }
  }

  /// A click on the other favourite's words selects it.
  @Test func aClickOnAFavouritesWordsSelectsIt() throws {
    defer { finish() }
    try #require(model.store.selectedSessionID == first)
    try click(at: point(in: row(second), onWords: true))
    #expect(model.store.selectedSessionID == second, "the click selected the other agent")
    #expect(spawned.windows.isEmpty, "a click opens no window")
  }

  /// A click in a row's blank part selects it.
  @Test func aClickBesideAFavouritesWordsSelectsIt() throws {
    defer { finish() }
    try click(at: point(in: row(second), onWords: false))
    #expect(model.store.selectedSessionID == second, "the click selected the other agent")
  }

  /// A double-click on a favourite agent opens it alone in a new window.
  @Test func aDoubleClickOnAFavouriteAgentOpensItInANewWindow() throws {
    defer { finish() }
    try click(at: point(in: row(second), onWords: true), clicks: 2)
    #expect(spawned.windows.count == 1, "the double-click opened one window")
  }

  /// Item 141211: a real click on a favourited SVG's row opens the file and leaves its own
  /// favourite the highlighted one, not its parent folder. The column as drawn is saved in
  /// `docs/screenshots/favourite-file-click/`.
  @Test func aClickOnAFavouritedFileOpensItAndHighlightsIt() throws {
    defer { finish() }
    let folder = URL(fileURLWithPath: root + "/a")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appendingPathComponent("pic.svg")
    try Data("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"10\" height=\"10\"/>".utf8).write(to: file)
    model.offersViewers = true
    model.setAgentFilter(.active)
    model.favourites.add(file)
    settle(0.3)
    let rows = model.windowFavouriteRows
    let index = try #require(
      rows.firstIndex { if case .folder(let f) = $0.kind { f.key == "a/pic.svg" } else { false } },
      "the file is a favourite")
    let table = try #require(table, "the column's list is drawn")
    let target = table.numberOfRows - rows.count + index
    try click(at: point(in: target, onWords: true))
    #expect(model.viewers.contains { $0.path == "pic.svg" }, "the click opened the file")
    #expect(model.macroWindow.selectedViewerID != nil, "the content area shows it")
    #expect(model.sidebarStandIn(in: model.sidebarItems) == nil, "no parent folder drawn selected")
    #expect(FavouritesColumnView.highlighted(model) == FavouritesColumnView.tag(rows[index]))
    host.layoutSubtreeIfNeeded()
    if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
      host.cacheDisplay(in: host.bounds, to: rep)
      if let png = rep.representation(using: .png, properties: [:]) {
        let directory = URL(fileURLWithPath: #filePath)
          .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
          .appendingPathComponent("docs/screenshots/favourite-file-click")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try png.write(to: directory.appendingPathComponent("favourites-after-click.png"))
      }
    }
  }

  /// What a sidebar list's row holds: the list's selection, and its gesture's double taps.
  @MainActor final class Picked {
    var tag: String?
    var doubleTaps = 0
  }

  /// Under the macOS 27 SDK a row's `TapGesture(count: 2)`, as the rows had it (a
  /// `simultaneousGesture`), leaves a single click to the list, which selects the row
  /// (macs-26). Under the macOS 15 SDK the gesture swallowed every single click (item
  /// 20261205002209).
  ///
  /// - **The list keeps the double-click too:** it selects the row, and the gesture never
  ///   fires, so a double-click on a favourite needs the list's `primaryAction`. If the
  ///   gesture ever fires here, recheck that.
  @Test func aRowsDoubleTapGestureLeavesASingleClickToTheList() throws {
    defer { finish() }
    let picked = Picked()
    let list = List(selection: Binding(get: { picked.tag }, set: { picked.tag = $0 })) {
      Section(FavouritesColumnView.heading) {
        ForEach(["one", "two", "three"], id: \.self) { name in
          Label(name, systemImage: "sparkle")
            .simultaneousGesture(TapGesture(count: 2).onEnded { picked.doubleTaps += 1 })
            .tag(name)
        }
      }
    }
    .listStyle(.sidebar)
    let gestured = NSHostingView(rootView: list)
    gestured.frame = host.frame
    window.contentView = gestured
    settle(0.4)
    let table = try #require(Self.table(in: gestured), "the list is drawn")
    func words(_ row: Int) -> NSPoint {
      let rect = table.rect(ofRow: row)
      return table.convert(NSPoint(x: rect.minX + 44, y: rect.midY), to: nil)
    }
    let last = table.numberOfRows - 1
    try click(at: words(last - 1))
    #expect(picked.tag == "two", "the click selected the row")
    #expect(picked.doubleTaps == 0, "a single click is no double tap")
    try click(at: words(last), clicks: 2)
    #expect(picked.tag == "three", "the double-click selected its row")
    #expect(picked.doubleTaps == 0, "the list kept the double-click from the row's gesture")
  }
}
