import AppKit
import MacroHarness
import MacsModel
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// The Audit view fits a narrow panel: a row and its detail with long values (a path, a
/// command line, a hash, a call id, an agent's address, a redacted field), the filter bar
/// and the red banner are laid out at a narrow width, and nothing in them runs past it
/// (feedback, 23 Nov: content ran off the panel's edges). The AppKit views since macs-6
/// (item 113360). Outside the sandbox, like the other window tests.
@MainActor
@Suite(
  .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideAuditLayoutTests {
  nonisolated static let narrow: CGFloat = 240

  static let longPath =
    "/Users/me/Development/fx-agents/scopes/fx-macroscope/Sources/fx-macroscope/Views/AuditViews.swift"
  static let longHash = String(repeating: "9f8e7d6c5b4a3210", count: 4)

  static var call: AuditEntry {
    AuditEntry(
      seq: 123_456, at: "2026-11-23 09:41:07+11:00", kind: "tool-call",
      agent: "macs/an-agent-with-a-very-long-name-indeed",
      conversation: "2026-11-07-212940+1100-a-long-conversation-name", microspace: longPath,
      prev: longHash, hash: longHash,
      fields: [
        "tool": .string("run-shell-unsandboxed"),
        "call_id": .string("toolu_01ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"),
        "args": .object([
          "command": .string(
            "git push origin --delete fix/a-branch-with-a-long-name && " + longPath),
          "path": .string(longPath),
          "content": .object(["redacted": .bool(true), "len": .int(42_424_242)]),
        ]),
        "outcome": .string("ok"), "duration_ms": .int(5000),
        "sandboxed": .bool(false),
      ])
  }

  static var approval: AuditEntry {
    AuditEntry(
      seq: 123_455, at: "2026-11-23 09:41:05+11:00", kind: "approval",
      conversation: "2026-11-07-212940+1100-a-long-conversation-name",
      fields: [
        "subject": .string("run-shell-unsandboxed"), "answer": .string("approved"),
        "via": .string("a-phone-with-a-long-name"),
      ])
  }

  func model() -> AppModel {
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    return manager.makeModel()
  }

  /// A chain the harness says is broken at many seqs, high ones.
  static let brokenChain =
    #"{"type":"audit","chain":{"ok":false,"head":{"seq":8000000,"hash":"ab","at":"2026-11-23 09:00:00+11:00"},"first_kept":{"seq":1,"prev":"","day":""},"breaks":["#
    + (7_999_990...7_999_999).map { #"{"seq":\#($0),"kind":"mismatch"}"# }.joined(separator: ",")
    + "]}}"

  /// A model with everything the pane can show above its list: the red banner with its
  /// alarms (the log seen at a higher seq, then restarted and broken at many seqs) and its
  /// Accept button, the deleted-anchor strip, and a long notice.
  func troubled(_ scratch: ScratchDir) throws -> AppModel {
    let url = scratch.url.appending(path: "audit-anchor.json")
    let record = AuditAnchorKeeper.Record.memory()
    let first = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    first.useAuditAnchor(at: url, record: record)
    let window = first.makeModel()  // held: its anchor is saved through it
    _ = window.audit.receive(payload: AuditViewTests.frame(1))
    try FileManager.default.removeItem(at: url)
    let next = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    next.useAuditAnchor(at: url, record: record)
    let model = next.makeModel()
    _ = model.audit.receive(payload: Self.snapshot(head: 9_000_000))
    _ = model.audit.receive(payload: Self.brokenChain)
    model.auditProblem =
      "The audit log couldn't be opened: " + Self.longPath + " isn't readable " + Self.longHash
    return model
  }

  static func snapshot(head seq: Int) -> String {
    #"{"type":"audit","chain":{"ok":true,"head":{"seq":\#(seq),"hash":"ab\#(seq)","at":"2026-11-23 09:00:00+11:00"},"first_kept":{"seq":1,"prev":"","day":""},"breaks":[]}}"#
  }

  @Test func theTroubledModelShowsEverything() throws {
    let scratch = try ScratchDir()
    let model = try troubled(scratch)
    #expect(model.isAuditAltered)
    #expect(model.auditAlarms.count >= 2, "several alarms, with the Accept button")
    #expect(model.auditAlteredSeqs.count >= 10)
    #expect(model.isAuditAnchorMissing)
    #expect(!model.auditNotices.isEmpty)
  }

  /// How far `view`'s content reaches, laid out in a panel `width` wide: its smallest
  /// width held to the panel, and the right edge of every view shown within it; the larger.
  /// The panel's width is held, as a window or a table column holds it: a view with no
  /// window or superview has no width in layout, and a label resisting compression above
  /// its weak hold widened it (a row's time, at 240).
  func reach(_ view: NSView, at width: CGFloat) -> CGFloat {
    reachNamed(view, at: width).reach
  }

  /// `reach`, with what set it named, for a failure's message: the smallest width, or the
  /// furthest view shown and its right edge.
  func reachNamed(_ view: NSView, at width: CGFloat) -> (reach: CGFloat, what: String) {
    let panel = NSView(frame: NSRect(x: 0, y: 0, width: width, height: 1000))
    view.translatesAutoresizingMaskIntoConstraints = false
    panel.addSubview(view)
    NSLayoutConstraint.activate([
      panel.widthAnchor.constraint(equalToConstant: width),
      view.leadingAnchor.constraint(equalTo: panel.leadingAnchor),
      view.trailingAnchor.constraint(equalTo: panel.trailingAnchor),
      view.topAnchor.constraint(equalTo: panel.topAnchor),
      view.bottomAnchor.constraint(equalTo: panel.bottomAnchor),
    ])
    panel.layoutSubtreeIfNeeded()
    let held = view.widthAnchor.constraint(lessThanOrEqualToConstant: width)
    held.isActive = true
    defer { held.isActive = false }
    let smallest = view.fittingSize.width
    let (edge, furthest) = rightmost(in: view, of: panel)
    return (
      max(smallest, edge),
      "smallest width \(smallest); furthest \(furthest), its right edge at \(edge)"
    )
  }

  /// The right edge, in `panel`, of the furthest view shown under `view`, and that view.
  /// The document of a view that scrolls sideways isn't counted: it is cut to its clip view
  /// (the list's table is its columns' width, and scrolls in a narrow panel). One that
  /// doesn't scroll sideways, as the detail, is counted: its content must fit.
  func rightmost(in view: NSView, of panel: NSView) -> (edge: CGFloat, view: String) {
    var found = (edge: view.convert(view.bounds, to: panel).maxX, view: Self.name(view))
    if view is NSClipView, (view.superview as? NSScrollView)?.hasHorizontalScroller == true {
      return found
    }
    for sub in view.subviews where !sub.isHidden && sub.frame.width > 0 {
      let under = rightmost(in: sub, of: panel)
      if under.edge > found.edge { found = under }
    }
    return found
  }

  /// A view's class, and its text or identifier when it has one.
  static func name(_ view: NSView) -> String {
    let type = String(describing: Swift.type(of: view))
    if let field = view as? NSTextField { return "\(type) \"\(field.stringValue.prefix(40))\"" }
    if let id = view.identifier?.rawValue { return "\(type) \(id)" }
    return type
  }

  /// Each of a long row's cells, at its column's least width and at its first, stays inside
  /// its column: the text is cut short, never pushed past the edge.
  @Test func aRowWithLongValuesFitsItsColumns() throws {
    let row = try #require(AuditTrailRows.rows([Self.call, Self.approval]).first)
    #expect(!row.approvals.isEmpty)
    let list = AuditTrailList(model: model())
    list.show([.init(row: row, isNew: true)], footer: .none, selected: nil)
    for column in list.table.tableColumns {
      for width in [column.minWidth, column.width] {
        let cell = try #require(list.tableView(list.table, viewFor: column, row: 0))
        #expect(reach(cell, at: width) <= width + 0.5, "\(column.identifier.rawValue) at \(width)")
      }
    }
  }

  @Test(arguments: [narrow, 600])
  func itsDetailFits(_ panel: CGFloat) throws {
    let row = try #require(AuditTrailRows.rows([Self.call, Self.approval]).first)
    let detail = AuditEntryDetail(model: model())
    detail.show(row)
    #expect(reach(detail, at: panel) <= panel + 0.5)
  }

  /// The detail's quiet sections drawn in a window, light and dark, saved as
  /// `docs/screenshots/audit-detail/` for the look check by eye (macs-14).
  @Test(arguments: [("light.png", NSAppearance.Name.aqua), ("dark.png", .darkAqua)])
  func itsDetailIsDrawnForReview(name: String, appearance: NSAppearance.Name) async throws {
    let row = try #require(AuditTrailRows.rows([Self.call, Self.approval]).first)
    let detail = AuditEntryDetail(model: model())
    detail.show(row)
    #expect(detail.sections.map(\.title) == ["What", "Who and where", "Folded entries", "Chain"])
    let size = NSSize(width: 480, height: 640)
    let window = NSWindow(
      contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered,
      defer: false)
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: appearance)
    let back = SuitePaneFill(fill: .windowBackgroundColor)
    suitePanePin(detail, in: back)
    window.contentView = back
    window.orderFront(nil)
    defer { window.close() }
    try await Task.sleep(for: .milliseconds(300))
    back.layoutSubtreeIfNeeded()
    let rep = try #require(back.bitmapImageRepForCachingDisplay(in: back.bounds))
    back.cacheDisplay(in: back.bounds, to: rep)
    let directory = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent("docs/screenshots/audit-detail")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let png = try #require(rep.representation(using: .png, properties: [:]))
    try png.write(to: directory.appendingPathComponent(name))
    #expect(png.count > 1000)
  }

  @Test(arguments: [narrow, 600])
  func theFilterBarFits(_ panel: CGFloat) {
    let held = self.model()
    _ = held.audit.receive(payload: AuditViewTests.frame(1))
    #expect(reach(AuditFilterBar(model: held), at: panel) <= panel + 0.5)
  }

  @Test(arguments: [narrow, 600])
  func theBannerFits(_ panel: CGFloat) throws {
    let scratch = try ScratchDir()
    let banner = AuditAlteredBanner(model: try troubled(scratch))
    #expect(!banner.isHidden, "the troubled model raises the banner")
    #expect(reach(banner, at: panel) <= panel + 0.5)
  }

  /// The header, the banner, the deleted-anchor strip, the notice, the filter bar, the
  /// list and the detail together.
  @Test(arguments: [narrow, 600])
  func theWholePaneFits(_ panel: CGFloat) throws {
    let scratch = try ScratchDir()
    let pane = AuditPane(model: try troubled(scratch))
    defer { pane.tearDown() }
    let (reached, what) = reachNamed(pane, at: panel)
    #expect(reached <= panel + 0.5, "\(what)")
  }
}
