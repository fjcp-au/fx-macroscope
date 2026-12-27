import AppKit
import Foundation
import MacsModel
import MacsTerminal
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// Item 044915: a row's column of another item has one header, the content's, at the
/// column's top; the column draws none of its own, and its close and title drag are the
/// content's header's (153923: the row's item columns, once the strip's).
///
/// - **The rig:** a key window built as `spawnWindow` builds one, over a harness that starts
///   editors, and agents drawn as the app draws them (`FolderPaneView`); a selected agent
///   whose row holds a file's editor and another running agent, side by side.
/// - **One header:** each column holds one AppKit header (`FileColumnHeaderView`,
///   `PaneHeaderView`), whose top is the column's top, and the window's hit test at the
///   column's top lands in it, not in a SwiftUI header drawn over it.
/// - **The chrome:** each header has the column's close and a drag handle over its name.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideOneHeaderTests {
  typealias FakeConnection = WindowHarnessTests.FakeConnection

  private final class Made { var value: [FakeConnection] = [] }

  /// Agents' panes drawn by a `FolderPaneView`, as the app's `PaneFactory` draws them.
  private final class FolderPaneFactory: SessionPaneFactory {
    func makePane() -> SessionPane {
      ProtocolPane(activityInterval: 3600) { FolderPaneView(pane: $0) }
    }
  }

  let manager: WindowManager
  let model: AppModel
  let window: DragRecordingWindow
  let root: MainSplitViewController
  let scratch: ScratchDir
  private let made = Made()

  init() throws {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    scratch = try ScratchDir()
    try scratch.dir("ms/a")
    try scratch.file("ms/a/notes.md")
    manager = WindowManager(
      notifier: nil, factory: FolderPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.validate = { .success($0) }
    manager.settings = MacroSpaceSettings(
      defaults: UserDefaults(suiteName: "one-header-\(UUID())")!)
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
    Self.settle(0.3)
  }

  func finish() {
    window.close()
    Self.settle(0.1)
  }

  /// Runs the main run loop, nested, for `seconds`.
  static func settle(_ seconds: TimeInterval) {
    let end = Date(timeIntervalSinceNow: seconds)
    while case let left = end.timeIntervalSinceNow, left > 0 {
      CFRunLoopRunInMode(.defaultMode, left, false)
    }
  }

  /// Lays out for `seconds`, and lets the main queue's hops run (021402): the harness's
  /// lines land through one (`MainBatch`), and the model's main-actor tasks need them too.
  /// A nested run of the run loop alone never drains the main queue under the test's own
  /// main-queue job, so the hello never landed and `openViewer` found no viewers offered.
  static func settleAll(_ seconds: TimeInterval) async {
    for _ in 0..<2 {
      settle(seconds / 2)
      await settleMainQueue()
    }
  }

  /// Answers the latest `start` of `kind` the harness was sent, if there is one: an
  /// unanswered mover's blocks every attach (084757), and an editor waits for its own.
  private func answerStart(kind: String, session: String) async {
    guard let connection = made.value.last,
      let start = connection.requests.last(where: {
        $0["type"] as? String == "start" && $0["kind"] as? String == kind
      }),
      let req = start["req"] as? String
    else { return }
    connection.feed(
      #"{"type":"started","req":"\#(req)","session":"\#(session)","kind":"\#(kind)","location":"."}"#)
    await Self.settleAll(0.1)
  }

  /// The harness started and said hello; the microspace `ms/a`.
  private func startHarness() async throws -> MicroSpace.ID {
    let msRoot = scratch.url.appendingPathComponent("ms").standardizedFileURL
    let made = self.made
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
    await Self.settleAll(0.2)
    // The hello landed: without it `openEditor` opens nothing.
    try #require(model.offersViewers, "the harness's hello hasn't landed")
    await answerStart(kind: "mover", session: "m1")
    return try #require(model.store.microspaces.first?.id)
  }

  /// The row's columns drawn other than the conversation, left to right, in window
  /// coordinates: each one's header band, as its right-click menu (`RowColumnMenuView`)
  /// spans it. A column's header lies in its band, and its top is the column's.
  func columns() -> [NSRect] {
    var found: [NSRect] = []
    func walk(_ view: NSView) {
      if view is RowColumnMenuView, !view.isHiddenOrHasHiddenAncestor, view.bounds.width > 0 {
        found.append(view.convert(view.bounds, to: nil))
      }
      view.subviews.forEach(walk)
    }
    if let content = window.contentView { walk(content) }
    return found.sorted { $0.minX < $1.minX }
  }

  /// The AppKit column headers shown whose middle lies in `column` (window coordinates).
  func headers(in column: NSRect) -> [NSView] {
    var found: [NSView] = []
    func walk(_ view: NSView) {
      if view is FileColumnHeaderView || view is PaneHeaderView, !view.isHiddenOrHasHiddenAncestor {
        let frame = view.convert(view.bounds, to: nil)
        if column.contains(NSPoint(x: frame.midX, y: frame.midY)) { found.append(view) }
      }
      view.subviews.forEach(walk)
    }
    if let content = window.contentView { walk(content) }
    return found
  }

  /// The view the window's hit test gives at `point` (window coordinates).
  func hit(at point: NSPoint) -> NSView? {
    window.contentView?.superview?.hitTest(point)
  }

  /// A selected agent's row: its conversation, then the file's editor, then another
  /// running agent, drawn. Both are the row's `.item` columns, held by the strip.
  private func openBoth() async throws {
    let ms = try await startHarness()
    let host = try #require(model.newSession(in: ms, conversation: "2026-12-06-115900+1100"))
    let agent = try #require(model.newSession(in: ms, conversation: "2026-12-06-120000+1100"))
    model.select(host)
    await Self.settleAll(0.2)
    _ = try #require(model.openEditor(path: "notes.md", in: ms))
    await answerStart(kind: "editor", session: "e1")
    model.openInColumn(.editor(microspace: ms, path: "notes.md"))
    model.openInColumn(try #require(model.placed(agent)))
    await Self.settleAll(0.6)
    let row = try #require(model.selectedRow?.columns.map(\.content))
    try #require(
      row == [.conversation, .item(.editor(microspace: ms, path: "notes.md")), .item(try #require(model.placed(agent)))],
      "the host's row: \(row)")
  }

  @Test func eachColumnHasOneHeaderAtItsTop() async throws {
    defer { finish() }
    try await openBoth()
    let drawn = columns()
    try #require(drawn.count == 2, "a file's column and an agent's: \(drawn)")
    for column in drawn {
      let found = headers(in: column)
      #expect(found.count == 1, "one header in \(column): \(found.map { type(of: $0) })")
      guard let header = found.first else { continue }
      let frame = header.convert(header.bounds, to: nil)
      #expect(abs(frame.maxY - column.maxY) <= 1, "the header's top \(frame.maxY), the column's \(column.maxY)")
      let top = NSPoint(x: column.midX, y: column.maxY - ColumnHeaderLook.height / 2)
      let landed = hit(at: top)
      #expect(landed?.isDescendant(of: header) == true, "the column's top hits \(landed.map { type(of: $0) } as Any)")
    }
  }

  @Test func theHeadersTakeTheColumnsCloseAndDrag() async throws {
    defer { finish() }
    try await openBoth()
    let ids = model.stripColumns.map(\.id)
    try #require(ids.count == 2)
    let drawn = columns()
    try #require(drawn.count == 2, "\(drawn)")
    let file = try #require(headers(in: drawn[0]).first as? FileColumnHeaderView)
    let pane = try #require(headers(in: drawn[1]).first as? PaneHeaderView)
    #expect(file.dragHandle?.showing?.id == ids[0])
    #expect(pane.dragHandle?.showing?.id == ids[1])
    // The agent's ✕ closes its column, and the file's column stays.
    pane.dragHandle?.closeColumn()
    await Self.settleAll(0.3)
    #expect(model.stripColumns.map(\.id) == [ids[0]])
    #expect(model.selectedRow?.columns.count == 2, "the row keeps its conversation and the file's")
  }
}
