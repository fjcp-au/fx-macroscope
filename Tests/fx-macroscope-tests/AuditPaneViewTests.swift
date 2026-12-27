import AppKit
import Foundation
import MacroHarness
import MacsSharedCore
import MacsTestSupport
import Testing

@testable import fx_macroscope
import MacsModel

/// The audit trail's AppKit views (item 113360), without a window: the table's columns, its
/// cells, its footer, its selection and its scroll; the detail's guard and the lines it took
/// over from the rows; the filter bar's menu, its following of the model and its times; and
/// what VoiceOver says for a row.
@MainActor
struct AuditPaneViewTests {
  private let base = AuditViewTests()
  private let manager = WindowManager(
    notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))

  /// A window with no harness: enough for the views that only read it.
  private func bareModel() -> AppModel { manager.makeModel() }

  private static func entry(_ seq: Int) -> AuditEntry {
    AuditEntry(
      seq: seq, at: "2026-11-29 20:00:0\(seq)+11:00", kind: "tool-call",
      fields: ["tool": .string("read-file")])
  }

  private static func items(_ seqs: [Int]) -> [AuditTrailList.Item] {
    seqs.map { AuditTrailList.Item(row: AuditTrailRow(entry: entry($0)), isNew: false) }
  }

  // MARK: The list

  @Test func theFooterIsALinkToOlderEntriesOrSaysThereAreNone() throws {
    let list = AuditTrailList(model: bareModel())
    let items = Self.items([2, 1])
    list.show(items, footer: .loadMore, selected: nil)
    #expect(list.numberOfRows(in: list.table) == 3)
    #expect(!list.tableView(list.table, shouldSelectRow: 2), "the footer is not a row to pick")
    let more = try #require(list.tableView(list.table, viewFor: nil, row: 2))
    let button = try #require(more.subviews.compactMap { $0 as? NSButton }.first)
    #expect(button.title == "Load Older Entries")
    #expect(!button.isBordered, "a link, not a push button")

    list.show(items, footer: .empty, selected: nil)
    let none = try #require(list.tableView(list.table, viewFor: nil, row: 2))
    #expect(none.subviews.compactMap { ($0 as? NSTextField)?.stringValue } == ["No entries"])

    list.show(items, footer: .none, selected: nil)
    #expect(list.numberOfRows(in: list.table) == 2)
  }

  @Test func theSelectionFollowsItsEntryAndScrollsOnlyWhenItMoves() {
    let list = AuditTrailList(model: bareModel())
    list.show(Self.items([2, 1]), footer: .none, selected: 1)
    #expect(list.table.selectedRow == 1)
    #expect(list.scrolls == 1)
    #expect(list.reloads == 1)

    list.show(Self.items([2, 1]), footer: .none, selected: 1)
    #expect(list.reloads == 1, "the same rows reload nothing")
    #expect(list.scrolls == 1, "the selection didn't move")

    list.show(Self.items([3, 2, 1]), footer: .none, selected: 1)
    #expect(list.reloads == 2)
    #expect(list.table.selectedRow == 2, "the selection stays on its entry across the reload")
    #expect(list.scrolls == 1, "nor did it move now")

    list.show(Self.items([3, 2, 1]), footer: .none, selected: 3)
    #expect(list.table.selectedRow == 0)
    #expect(list.scrolls == 2)
  }

  @Test func pickingARowSelectsItsEntryInTheModelAndFollowingTheModelDoesNot() {
    let model = bareModel()
    let list = AuditTrailList(model: model)
    list.show(Self.items([2, 1]), footer: .none, selected: nil)
    list.table.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
    #expect(model.macroWindow.selectedAuditSeq == 1)
    model.macroWindow.selectedAuditSeq = nil
    list.show(Self.items([2, 1]), footer: .none, selected: 2)
    #expect(list.table.selectedRow == 0)
    #expect(model.macroWindow.selectedAuditSeq == nil, "the list's own following isn't sent back")
  }

  // MARK: The detail

  @Test func theDetailBuildsOnceForTheSameRowAndGoesToTheTopForANewOne() {
    let detail = AuditEntryDetail(model: bareModel())
    let one = AuditTrailRow(entry: Self.entry(1))
    detail.show(one)
    detail.show(one)
    #expect(detail.builds == 1)
    #expect(detail.scrollsToTop == 1)
    detail.show(AuditTrailRow(entry: Self.entry(2)))
    #expect(detail.builds == 2)
    #expect(detail.scrollsToTop == 2)
  }

  /// Every text field under `view`, hidden ones too.
  private static func fields(in view: NSView) -> [NSTextField] {
    (view as? NSTextField).map { [$0] } ?? view.subviews.flatMap(fields)
  }

  private static let command = AuditEntry(
    seq: 3, at: "2026-11-29 20:00:03+11:00", kind: "tool-call", agent: "macs/engineer",
    hash: "9f8e7d6c",
    fields: [
      "tool": .string("run-shell"), "args": .object(["command": .string("git status --short")]),
      "outcome": .string("ok"),
    ])

  @Test func theDetailIsQuietSectionsWithTheChainClosed() throws {
    let detail = AuditEntryDetail(model: bareModel())
    detail.show(AuditTrailRow(entry: Self.command))
    #expect(detail.sections.map(\.title) == ["What", "Who and where", "Chain"])
    #expect(detail.sections.map(\.isOpen) == [true, true, false], "the Chain is closed")
    let chain = try #require(detail.sections.last)
    #expect(chain.content?.isHidden == true)
    chain.toggle()
    #expect(chain.content?.isHidden == false, "its disclosure opens it")
    for section in detail.sections {
      #expect(section.titleFont == QuietSectionLook.titleNSFont, "\(section.title)")
      #expect(section.titleColor == QuietSectionLook.titleNSColor, "\(section.title)")
    }
  }

  @Test func theDetailsTopLineIsTheActionAndNothingElseIsBold() throws {
    let detail = AuditEntryDetail(model: bareModel())
    let row = AuditTrailRow(entry: Self.command)
    detail.show(row)
    let action = try #require(detail.actionLabel)
    #expect(action.stringValue == AuditRowPresentation.action(of: row, context: .current))
    #expect(action.font == AuditLook.headline)
    let titles = Set(detail.sections.map(\.title))
    for field in Self.fields(in: detail) where !titles.contains(field.stringValue) {
      let traits = field.font?.fontDescriptor.symbolicTraits ?? []
      #expect(!traits.contains(.bold), "\(field.stringValue) is bold")
    }
  }

  @Test func theDetailsLongValuesAreMonospaced() throws {
    let detail = AuditEntryDetail(model: bareModel())
    detail.show(AuditTrailRow(entry: Self.command))
    // The top line's action is the command too: skip it, for the grid's value.
    let fields = Self.fields(in: detail).filter { $0 !== detail.actionLabel }
    let command = try #require(fields.first { $0.stringValue == "git status --short" })
    // The system's monospaced font doesn't report `isFixedPitch`: compare the fonts.
    #expect(command.font == AuditLook.monospaced)
    let outcome = try #require(fields.first { $0.stringValue == "ok" })
    #expect(outcome.font == AuditLook.body)
  }

  @Test func aFoldedEntryIsAGridUnderItsKind() throws {
    var row = AuditTrailRow(entry: Self.command)
    row.approvals = [
      AuditEntry(
        seq: 2, at: "2026-11-29 20:00:02+11:00", kind: "approval",
        fields: ["subject": .string("run-shell"), "answer": .string("approved")])
    ]
    let detail = AuditEntryDetail(model: bareModel())
    detail.show(row)
    #expect(detail.sections.map(\.title) == ["What", "Who and where", "Folded entries", "Chain"])
    let folded = try #require(detail.sections.first { $0.title == "Folded entries" })
    let words = Self.fields(in: folded).map(\.stringValue)
    #expect(words.contains("Approval"))
    #expect(words.contains("approved"))
  }

  // MARK: The filter bar

  @Test func theFilterMenuAppliesAChoiceAndTheBarFollowsTheModel() async throws {
    let (model, c, scratch) = try await base.rig()
    _ = scratch
    try await base.open(model, c)
    let bar = AuditFilterBar(model: model)
    #expect(bar.filterButtonTitle == "Filter")

    let menu = bar.menu()
    let unsandboxed = menu.indexOfItem(withTitle: "Unsandboxed")
    try #require(unsandboxed >= 0, "the filter menu has an Unsandboxed item")
    menu.performActionForItem(at: unsandboxed)
    #expect(model.audit.filter.sandboxed == false)
    #expect(bar.filterButtonTitle == "Filter (1)")
    let follow = try #require(base.inputs(c).last { $0["type"] as? String == "audit-follow" })
    #expect((follow["filter"] as? [String: Any])?["sandboxed"] as? Bool == false)

    var filter = AuditFilter(kinds: ["approval", "script-run"])
    filter.since = "2026-11-22 00:00:00+11:00"
    model.showAudit(filter)
    bar.refresh()
    #expect(bar.filterButtonTitle == "Filter (2)", "a filter set elsewhere replaces the draft")
    #expect(bar.since.stringValue == "2026-11-22 00:00:00+11:00")
  }

  @Test func theTimesApplyWhenThePopoverCloses() async throws {
    let (model, c, scratch) = try await base.rig()
    _ = scratch
    try await base.open(model, c)
    let bar = AuditFilterBar(model: model)
    let size = try #require(bar.popover.contentViewController?.preferredContentSize)
    #expect(size.width >= 220 && size.height > 0, "the popover is as big as its fields")

    bar.until.stringValue = " 2026-11-23 00:00:00+11:00 "
    bar.popoverDidClose(Notification(name: NSPopover.didCloseNotification))
    #expect(model.audit.filter.until == "2026-11-23 00:00:00+11:00")
    let sent = base.inputs(c).count
    bar.popoverDidClose(Notification(name: NSPopover.didCloseNotification))
    #expect(base.inputs(c).count == sent, "nothing changed: nothing is sent")
  }

  // MARK: The table (the Audit trail design's "The table")

  /// The cells' clock: the evening of the entries' day, in Sydney.
  private static let evening = AuditRowPresentation.Context(
    now: AuditEntry(seq: 0, at: "2026-11-29 21:00:00+11:00", kind: "mail").date!,
    timeZone: TimeZone(identifier: "Australia/Sydney")!, home: "/Users/me")

  /// A list showing `items`, its cells worked out at `evening`.
  private func list(_ items: [AuditTrailList.Item]) -> AuditTrailList {
    let list = AuditTrailList(model: bareModel())
    list.context = Self.evening
    list.show(items, footer: .none, selected: nil)
    return list
  }

  private static func cell(_ list: AuditTrailList, _ column: String, row: Int = 0) throws -> NSView {
    let tableColumn = try #require(
      list.table.tableColumns.first { $0.identifier.rawValue == column }, "no \(column) column")
    return try #require(list.tableView(list.table, viewFor: tableColumn, row: row))
  }

  private static func words(_ list: AuditTrailList, _ column: String, row: Int = 0) throws -> String {
    let cell = try #require(try cell(list, column, row: row) as? AuditTextCell)
    return cell.label.stringValue
  }

  /// The colour of `column`'s words, at `word` or at their start.
  private static func color(
    _ list: AuditTrailList, _ column: String, row: Int = 0, at word: String? = nil
  ) throws -> NSColor? {
    let cell = try #require(try cell(list, column, row: row) as? AuditTextCell)
    let words = cell.label.attributedStringValue
    let start = word.map { (words.string as NSString).range(of: $0).location } ?? 0
    try #require(start != NSNotFound && start < words.length, "no \(word ?? "words") in \(column)")
    return words.attribute(.foregroundColor, at: start, effectiveRange: nil) as? NSColor
  }

  private static func icon(_ list: AuditTrailList, row: Int = 0) throws -> AuditIconCell {
    try #require(try cell(list, AuditTrailList.iconColumn, row: row) as? AuditIconCell)
  }

  @Test func theColumnsHaveHeadersAndTheirWidths() {
    let table = AuditTrailList(model: bareModel()).table
    let columns = table.tableColumns
    #expect(columns.map(\.title) == ["", "Time", "Agent", "Action", "Result", "Seq"])
    #expect(columns.map(\.minWidth) == [34, 64, 70, 160, 70, 40])
    #expect(columns.map(\.width) == [34, 96, 140, 240, 150, 56])
    #expect(columns[0].maxWidth == 34, "the icon's column is fixed")
    #expect(
      columns.filter { $0.resizingMask.contains(.autoresizingMask) }.map(\.title) == ["Action"],
      "only Action takes the spare width")
    #expect(table.headerView != nil)
    #expect(table.style == .fullWidth)
    #expect(table.usesAlternatingRowBackgroundColors)
  }

  @Test func aRowsCellsSayWhenWhoWhatHowAndWhichSeq() throws {
    let call = AuditEntry(
      seq: 125_902, at: "2026-11-29 20:04:51+11:00", kind: "tool-call", agent: "macs/engineer",
      fields: [
        "tool": .string("run-shell"), "outcome": .string("error"), "sandboxed": .bool(false),
        "args": .object(["command": .string("swift test --filter AuditView\nmore")]),
      ])
    let list = list([.init(row: AuditTrailRow(entry: call), isNew: false)])
    #expect(try Self.words(list, "time") == "20:04:51")
    #expect(try Self.words(list, "agent") == "macs/engineer")
    #expect(try Self.words(list, "action") == "swift test --filter AuditView")
    // The unsandboxed flag (item 091434): the shell's triangle, an attachment, before the word.
    #expect(try Self.words(list, "result") == "error · \u{FFFC} unsandboxed")
    #expect(try Self.words(list, "seq") == "125902")

    let time = try #require(try Self.cell(list, "time") as? AuditTextCell)
    #expect(time.label.toolTip == "2026-11-29 20:04:51+11:00", "the time as written")
    let agent = try #require(try Self.cell(list, "agent") as? AuditTextCell)
    #expect(agent.label.lineBreakMode == .byTruncatingMiddle)
    let seq = try #require(try Self.cell(list, "seq") as? AuditTextCell)
    #expect(seq.label.alignment == .right)
    let result = try #require(try Self.cell(list, "result") as? AuditTextCell)
    let error = result.label.attributedStringValue.attribute(
      .foregroundColor, at: 0, effectiveRange: nil) as? NSColor
    #expect(error == .systemRed, "an error is red")
    // The word itself in the quiet tone; the triangle carries the caution yellow.
    #expect(try Self.color(list, "result", at: "unsandboxed") == .secondaryLabelColor)
    let words = result.label.attributedStringValue
    let mark = (words.string as NSString).range(of: "\u{FFFC}").location
    try #require(mark != NSNotFound)
    #expect(words.attribute(.attachment, at: mark, effectiveRange: nil) is NSTextAttachment)
  }

  @Test func aRowSpeaksItsCellsInOrderNewFirst() {
    let list = list([.init(row: AuditTrailRow(entry: Self.entry(1)), isNew: true)])
    let label = list.tableView(list.table, rowViewForRow: 0)?.accessibilityLabel()
    #expect(label == "New, 20:00:01, read-file, seq 1")
  }

  // MARK: How a row looks (tour findings 67 and 68)

  @Test func noCellIsBold() throws {
    let list = list([.init(row: AuditTrailRow(entry: Self.entry(1)), isNew: true)])
    for column in ["time", "agent", "action", "result", "seq"] {
      let cell = try #require(try Self.cell(list, column) as? AuditTextCell)
      let words = cell.label.attributedStringValue
      guard words.length > 0 else { continue }
      let font = try #require(words.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
      #expect(!NSFontManager.shared.traits(of: font).contains(.boldFontMask), "\(column) is bold")
    }
  }

  @Test func theDotShowsOnlyOnANewRow() throws {
    let list = list([
      .init(row: AuditTrailRow(entry: Self.entry(2)), isNew: true),
      .init(row: AuditTrailRow(entry: Self.entry(1)), isNew: false),
    ])
    let new = try #require(try Self.cell(list, "icon", row: 0) as? AuditIconCell)
    let seen = try #require(try Self.cell(list, "icon", row: 1) as? AuditIconCell)
    #expect(!new.dot.isHidden)
    #expect(seen.dot.isHidden)
  }

  @Test func everyIconSitsInOneFrameWhateverTheSymbol() throws {
    let dropped = AuditEntry(
      seq: 7, at: "", kind: AuditKind.nano,
      fields: ["event": .string("dropped"), "count": .int(3)])
    let triangle = try #require(AuditTrailRows.rows([dropped]).first)
    let list = list([
      .init(row: triangle, isNew: false), .init(row: AuditTrailRow(entry: Self.entry(1)), isNew: true),
    ])
    var frames: [NSRect] = []
    for row in 0..<2 {
      let cell = try #require(try Self.cell(list, "icon", row: row) as? AuditIconCell)
      cell.frame = NSRect(x: 0, y: 0, width: 34, height: AuditTrailList.rowHeight)
      cell.layoutSubtreeIfNeeded()
      // The constraints set the alignment rect: AppKit grows the frame around it by the
      // symbol's own alignment insets, which differ from symbol to symbol.
      frames.append(cell.icon.alignmentRect(forFrame: cell.icon.frame))
    }
    #expect(frames[0].width == AuditLook.iconSide)
    #expect(frames[0].height == AuditLook.iconSide)
    #expect(frames[0] == frames[1], "the dot and the symbol move nothing")
    #expect(frames[0].maxX <= 34)
  }

  // MARK: The Time cells at midnight (item 160600)

  /// Half a minute past the evening's midnight, in Sydney: the entries' day is yesterday.
  private static let pastMidnight = AuditRowPresentation.Context(
    now: AuditEntry(seq: 0, at: "2026-11-30 00:00:30+11:00", kind: "mail").date!,
    timeZone: TimeZone(identifier: "Australia/Sydney")!, home: "/Users/me")

  /// A list loaded before midnight, then the day changes (or the clock is set by hand, or
  /// the time zone changes): a time-only cell gains its weekday, and the rows and the
  /// selection stay.
  @Test(arguments: ["day", "clock", "zone"])
  func aNewDayWorksTheTimeCellsOutAgain(change: String) throws {
    let items = Self.items([4, 1])
    let list = list(items)
    list.show(items, footer: .none, selected: 1)
    #expect(try Self.words(list, "time") == "20:00:04")
    #expect(list.reloads == 1)

    list.context = Self.pastMidnight
    let name: Notification.Name =
      switch change {
      case "clock": .NSSystemClockDidChange
      case "zone": .NSSystemTimeZoneDidChange
      default: .NSCalendarDayChanged
      }
    NotificationCenter.default.post(name: name, object: nil)
    #expect(try Self.words(list, "time") == "Sun 20:00", "a time from yesterday gains its weekday")
    #expect(try Self.words(list, "time", row: 1) == "Sun 20:00")
    #expect(list.reloads == 2)
    #expect(list.numberOfRows(in: list.table) == 2, "the same rows")
    #expect(list.table.selectedRow == 1, "the selection stays")
  }

  // MARK: The other rows, in the same columns

  /// A mail's Action, as the table shows it: to whom, then its subject when it has one.
  @Test func aMailRowsActionIsWhereItWentThenItsSubject() throws {
    func mail(_ seq: Int, subject: String?) -> AuditTrailList.Item {
      var fields: [String: AuditValue] = [
        "from": .string("macs/engineer-2"), "to": .string("arch"),
        "id": .string("2026112909000\(seq)"),
      ]
      if let subject { fields["subject"] = .string(subject) }
      let entry = AuditEntry(
        seq: seq, at: "2026-11-29 20:00:0\(seq)+11:00", kind: AuditKind.mail, fields: fields)
      return .init(row: AuditTrailRow(entry: entry), isNew: false)
    }
    let list = list([mail(3, subject: "review please"), mail(2, subject: nil), mail(1, subject: "")])
    #expect(try Self.words(list, "action", row: 0) == "To arch: review please")
    #expect(try Self.words(list, "action", row: 1) == "To arch")
    #expect(try Self.words(list, "action", row: 2) == "To arch", "an empty subject is none")
    #expect(try Self.words(list, "agent", row: 0) == "macs/engineer-2", "the sender")
    #expect(try Self.icon(list).icon.image != nil)
  }

  /// A notification row and a nano answer, as the table shows them: their words and tones.
  @Test func aNotificationAndANanoAnswerShowTheirCellsInTheTable() throws {
    let asked = AuditEntry(
      seq: 12, at: "2026-11-29 20:00:12+11:00", kind: AuditKind.notification,
      agent: "macs/engineer",
      fields: [
        "event": .string("asked"), "ask": .int(4), "ask_kind": .string("approval"),
        "subject": .string("run-shell"),
      ])
    let notification = try #require(AuditTrailRows.rows([asked]).first)
    try #require(notification.notification != nil, "a notification row")
    func nano(_ seq: Int, _ event: String, _ extra: [String: AuditValue]) -> AuditEntry {
      var fields: [String: AuditValue] = [
        "event": .string(event), "nano": .string("n1"), "answer": .int(1), "client_seq": .int(seq),
      ]
      fields.merge(extra) { _, new in new }
      return AuditEntry(seq: seq, at: "2026-11-29 20:00:20+11:00", kind: AuditKind.nano, fields: fields)
    }
    let answer = try #require(
      AuditTrailRows.rows([
        nano(20, "prompt", ["title": .string("Trip planning")]),
        nano(21, "answer", ["outcome": .string("failed"), "why": .string("timed out")]),
      ]).first)
    try #require(answer.nanoAnswer != nil, "a nano answer row")
    let list = list([.init(row: answer, isNew: false), .init(row: notification, isNew: false)])

    // The nano answer: what was asked, and how it failed, in red.
    #expect(try Self.words(list, "time", row: 0) == "20:00:20")
    #expect(try Self.words(list, "agent", row: 0) == AuditRowPresentation.noAgent)
    #expect(try Self.words(list, "action", row: 0) == "Nanoagent · Trip planning answered")
    #expect(try Self.words(list, "result", row: 0) == "Failed: timed out")
    #expect(try Self.color(list, "result", row: 0) == .systemRed)
    #expect(try Self.icon(list, row: 0).icon.contentTintColor == .systemRed)

    // The notification: what it was about, and still waiting, in orange.
    #expect(try Self.words(list, "time", row: 1) == "20:00:12")
    #expect(try Self.words(list, "agent", row: 1) == "macs/engineer")
    #expect(try Self.words(list, "action", row: 1) == "Notified: run-shell")
    #expect(try Self.words(list, "result", row: 1) == "Waiting")
    #expect(try Self.color(list, "result", row: 1) == .systemOrange)
    #expect(try Self.icon(list, row: 1).icon.contentTintColor == .systemOrange)
    #expect(try Self.words(list, "seq", row: 1) == "12")
  }

  @Test func aDroppedNanoRowTakesTheActionColumn() throws {
    let dropped = AuditEntry(
      seq: 7, at: "", kind: AuditKind.nano,
      fields: ["event": .string("dropped"), "count": .int(3)])
    let row = try #require(AuditTrailRows.rows([dropped]).first)
    let list = list([.init(row: row, isNew: false)])
    #expect(try Self.words(list, "action") == "3 nanoagent entries lost before this Mac got them")
    #expect(try Self.words(list, "agent") == AuditRowPresentation.noAgent)
    #expect(try Self.words(list, "seq") == "7")
  }

  @Test func aResumeQueuesLinesMoveIntoTheDetail() throws {
    let queue = AuditEntry(
      seq: 9, at: "2026-11-29 20:00:09+11:00", kind: AuditKind.harness,
      fields: [
        "event": .string("resume-queue"),
        "resumed": .array([.string("macs/engineer")]),
        "held": .array([.object(["agent": .string("arch/comms"), "reason": .string("busy")])]),
      ])
    let row = try #require(AuditTrailRows.rows([queue]).first)
    try #require(row.resumeQueue != nil, "a resume-queue row")
    let detail = AuditEntryDetail(model: bareModel())
    detail.show(row)
    #expect(detail.shownText.contains("Resumed: macs/engineer"))
    #expect(detail.shownText.contains { $0.hasPrefix("Held: arch/comms") })
  }
}
