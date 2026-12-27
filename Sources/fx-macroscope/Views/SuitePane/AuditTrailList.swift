import AppKit
import MacroHarness
import MacsModel
import MacsShared

/// The trail's fonts: the body's size, as the Mailer pane's table draws its cells. No bold
/// anywhere (tour finding 67); a new row has a dot instead.
@MainActor
enum AuditLook {
  static var body: NSFont { .systemFont(ofSize: NSFont.systemFontSize) }
  static var headline: NSFont { body }
  /// The detail's long values (a command, a path, a hash): the body's size, monospaced.
  static var monospaced: NSFont {
    .monospacedSystemFont(ofSize: body.pointSize, weight: .regular)
  }
  /// The Time and Seq cells: the body's size, every digit one width.
  static var digits: NSFont {
    .monospacedDigitSystemFont(ofSize: body.pointSize, weight: .regular)
  }

  /// The icon's frame: every symbol is centred in it, so the Time column starts at one
  /// straight edge (tour finding 68).
  static let iconSide: CGFloat = 16
  /// The new-row dot (the Audit trail design's decision on new rows: Mail's unread dot).
  static let newDotWidth: CGFloat = 6
  /// The room before the dot, and between the dot and the icon.
  static let dotInset: CGFloat = 4
  static let dotGap: CGFloat = 4
}

extension AuditRowPresentation.Tone {
  /// The tone as drawn.
  var color: NSColor {
    switch self {
    case .secondary: .secondaryLabelColor
    case .red: .systemRed
    case .orange: .systemOrange
    }
  }
}

/// The trail as a table, newest first (fx-agents-arch
/// `docs/2026-11-30-macroscope-audit-trail-design.md`, "The table"): the new-row dot and the
/// icon, then Time, Agent, Action, Result and Seq under their headers, each cell from
/// `AuditRowPresentation`; then a footer row, the link to load older entries or
/// "No entries". The selection is the window's `selectedAuditSeq` (`MacroWindow`).
@MainActor
final class AuditTrailList: NSScrollView, NSTableViewDataSource, NSTableViewDelegate {
  struct Item: Equatable {
    var row: AuditTrailRow
    var isNew: Bool
  }

  enum Footer: Equatable {
    case none
    case loadMore
    case empty
  }

  /// A column: its identifier, its header, and its least and first widths.
  struct Column: Equatable {
    var id: String
    var title: String
    var least: CGFloat
    var width: CGFloat
  }

  /// The columns, left to right. The icon's is fixed; Action takes the spare width.
  static let columns: [Column] = [
    Column(id: iconColumn, title: "", least: 34, width: 34),
    Column(id: "time", title: "Time", least: 64, width: 96),
    Column(id: "agent", title: "Agent", least: 70, width: 140),
    Column(id: spareColumn, title: "Action", least: 160, width: 240),
    Column(id: "result", title: "Result", least: 70, width: 150),
    Column(id: "seq", title: "Seq", least: 40, width: 56),
  ]
  static let iconColumn = "icon"
  static let spareColumn = "action"

  private let model: AppModel
  /// The window whose selection it shows and sets.
  private let macroWindow: MacroWindow
  let table = NSTableView()
  private var items: [Item] = []
  /// Each row's cells, worked out once per reload.
  private(set) var cells: [AuditRowPresentation] = []
  private var footer: Footer = .none
  private var selectedSeq: Int?
  /// How many times the rows were reloaded, and scrolled to the selection: the tests' view.
  private(set) var reloads = 0
  private(set) var scrolls = 0
  /// Set while the list follows the model, so its selection isn't sent back.
  private var syncing = false
  /// The clock, zone and home folder the cells are worked out with; nil is the Mac's own,
  /// at each reload. The tests set it.
  var context: AuditRowPresentation.Context?

  /// One line of the body font, with room above and below.
  static var rowHeight: CGFloat {
    ceil(NSLayoutManager().defaultLineHeight(for: AuditLook.body)) + 6
  }

  /// A test's own autosave name; nil for the app's list, which saves per macrospace.
  private let columnsName: String?

  init(model: AppModel, window: MacroWindow? = nil, columnsName: String? = nil) {
    self.model = model
    self.columnsName = columnsName
    macroWindow = window ?? model.macroWindow
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false
    for spec in Self.columns {
      let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(spec.id))
      column.title = spec.title
      column.minWidth = spec.least
      column.width = spec.width
      switch spec.id {
      case Self.iconColumn:
        column.maxWidth = spec.width
        column.resizingMask = []
      case Self.spareColumn:
        column.resizingMask = [.autoresizingMask, .userResizingMask]
      default:
        column.resizingMask = .userResizingMask
      }
      if spec.id == "seq" { column.headerCell.alignment = .right }
      table.addTableColumn(column)
    }
    applyColumnsName()
    table.style = .fullWidth
    table.usesAlternatingRowBackgroundColors = true
    table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
    table.allowsColumnReordering = false
    table.rowHeight = Self.rowHeight
    table.floatsGroupRows = false
    table.allowsEmptySelection = true
    table.allowsMultipleSelection = false
    table.dataSource = self
    table.delegate = self
    table.setAccessibilityLabel("Audit entries")
    documentView = table
    hasVerticalScroller = true
    hasHorizontalScroller = true
    autohidesScrollers = true
    // A Time cell says "today" by the clock and zone it was worked out with: a new day, a
    // clock set by hand or a new time zone works the cells out again. Selector observers:
    // the center drops them when the list goes.
    for name in [
      Notification.Name.NSCalendarDayChanged, .NSSystemClockDidChange, .NSSystemTimeZoneDidChange,
    ] {
      NotificationCenter.default.addObserver(
        self, selector: #selector(clockChanged(_:)), name: name, object: nil)
    }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  /// Shows the rows and the footer, reloading only on a change, and selects the row of
  /// `selected`, scrolling to it only when the selection moved.
  func show(_ next: [Item], footer nextFooter: Footer, selected: Int?) {
    syncing = true
    defer { syncing = false }
    if next != items || nextFooter != footer {
      items = next
      footer = nextFooter
      reload()
    }
    let index = selected.flatMap { seq in items.firstIndex { $0.row.id == seq } }
    let wanted = index.map { IndexSet(integer: $0) } ?? IndexSet()
    if table.selectedRowIndexes != wanted {
      table.selectRowIndexes(wanted, byExtendingSelection: false)
    }
    if selected != selectedSeq {
      selectedSeq = selected
      if let index {
        scrolls += 1
        table.scrollRowToVisible(index)
      }
    }
  }

  /// Saves and restores the columns under the test's name, else the macrospace's (reread
  /// at each reload, so a window that opens a macrospace later takes its widths).
  func applyColumnsName() {
    ColumnAutosave.apply(
      to: table, name: columnsName ?? ColumnAutosave.name(ColumnAutosave.auditTrail, for: model))
  }

  /// Works each row's cells out by the clock now, and reloads the table.
  private func reload() {
    applyColumnsName()
    let context = self.context ?? .current
    cells = items.map { AuditRowPresentation(row: $0.row, isNew: $0.isNew, context: context) }
    reloads += 1
    table.reloadData()
  }

  /// The day, the clock or the time zone changed: the same rows, their cells worked out
  /// again (item 160600), so a time from before midnight gains its weekday. The system may
  /// post off the main thread. The Mac's zone is cached until it is reset, so a new zone
  /// resets it before `Context.current` reads `TimeZone.current`.
  @objc nonisolated private func clockChanged(_ note: Notification) {
    if note.name == .NSSystemTimeZoneDidChange { NSTimeZone.resetSystemTimeZone() }
    if Thread.isMainThread {
      MainActor.assumeIsolated { clockChangedOnMain() }
    } else {
      DispatchQueue.main.async { [weak self] in
        MainActor.assumeIsolated { self?.clockChangedOnMain() }
      }
    }
  }

  private func clockChangedOnMain() {
    guard !items.isEmpty else { return }
    syncing = true
    defer { syncing = false }
    let selection = table.selectedRowIndexes
    reload()
    if table.selectedRowIndexes != selection {
      table.selectRowIndexes(selection, byExtendingSelection: false)
    }
  }

  func numberOfRows(in tableView: NSTableView) -> Int {
    items.count + (footer == .none ? 0 : 1)
  }

  /// The footer spans the table, as a group row does.
  func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
    row >= items.count
  }

  func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
    row < items.count ? Self.rowHeight : Self.rowHeight + 6
  }

  func tableView(
    _ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int
  ) -> NSView? {
    guard row < items.count else { return tableColumn == nil ? footerView() : nil }
    guard let id = tableColumn?.identifier.rawValue else { return nil }
    if id == Self.iconColumn {
      let view =
        tableView.makeView(withIdentifier: AuditIconCell.id, owner: nil) as? AuditIconCell
        ?? AuditIconCell()
      view.show(cells[row])
      return view
    }
    let view =
      tableView.makeView(withIdentifier: AuditTextCell.id, owner: nil) as? AuditTextCell
      ?? AuditTextCell()
    view.show(Self.text(of: cells[row], column: id))
    return view
  }

  /// A row speaks its cells in order, "New" first when its dot shows.
  func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
    let view = NSTableRowView()
    if cells.indices.contains(row) { view.setAccessibilityLabel(cells[row].accessibilityLabel) }
    return view
  }

  func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
    row < items.count
  }

  func tableViewSelectionDidChange(_ notification: Notification) {
    guard !syncing else { return }
    let index = table.selectedRow
    let seq = items.indices.contains(index) ? items[index].row.id : nil
    selectedSeq = seq
    macroWindow.selectedAuditSeq = seq
  }

  // MARK: The cells' text

  /// A text cell: its words, its tooltip, where it's cut short, and its alignment.
  struct Text: Equatable {
    var words: NSAttributedString
    var tip: String?
    var cut: NSLineBreakMode = .byTruncatingTail
    var alignment: NSTextAlignment = .natural
  }

  /// The text of `column`'s cell: the body font, Time and Seq in digits of one width; the
  /// Agent cut in its middle, so its code and the end of its name both show.
  static func text(of cells: AuditRowPresentation, column: String) -> Text {
    switch column {
    case "time":
      Text(words: plain(cells.time, font: AuditLook.digits), tip: cells.timeTip)
    case "agent":
      Text(
        words: plain(cells.agent, color: .secondaryLabelColor), tip: cells.agentTip,
        cut: .byTruncatingMiddle)
    case spareColumn:
      Text(words: plain(cells.action), tip: cells.actionTip)
    case "result":
      Text(words: result(cells.result), tip: cells.resultTip)
    case "seq":
      Text(
        words: plain(cells.seq, font: AuditLook.digits, color: .tertiaryLabelColor),
        tip: "Seq \(cells.seq)", cut: .byTruncatingHead, alignment: .right)
    default:
      Text(words: NSAttributedString(), tip: nil)
    }
  }

  private static func plain(
    _ words: String, font: NSFont = AuditLook.body, color: NSColor = .labelColor
  ) -> NSAttributedString {
    NSAttributedString(string: words, attributes: [.font: font, .foregroundColor: color])
  }

  /// The Result's parts, each in its tone, joined by ` · `; a part's mark before its text.
  private static func result(_ parts: [AuditRowPresentation.Part]) -> NSAttributedString {
    let text = NSMutableAttributedString()
    for (index, part) in parts.enumerated() {
      if index > 0 { text.append(plain(" · ", color: .secondaryLabelColor)) }
      if let mark = part.mark.flatMap(markText) { text.append(mark) }
      text.append(plain(part.text, color: part.tone.color))
    }
    return text
  }

  /// A part's symbol inline, in the caution yellow whatever the part's tone (`StatusTone.caution`'s
  /// `.systemYellow`, dynamic so it follows the appearance), then a space.
  private static func markText(_ symbol: String) -> NSAttributedString? {
    let config = NSImage.SymbolConfiguration(pointSize: AuditLook.body.pointSize, weight: .regular)
      .applying(.init(paletteColors: [.systemYellow]))
    guard
      let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
        .withSymbolConfiguration(config)
    else { return nil }
    let attachment = NSTextAttachment()
    attachment.image = image
    let text = NSMutableAttributedString(attachment: attachment)
    text.append(plain(" "))
    return text
  }

  // MARK: The footer

  /// The footer: a link to load older entries, or "No entries".
  private func footerView() -> NSView {
    let cell = NSTableCellView()
    let content: NSView
    switch footer {
    case .loadMore:
      let button = SuitePaneButton("Load Older Entries", small: false) { [weak self] in
        self?.model.loadMoreAudit()
      }
      // A link, as the SwiftUI list's was: no bezel, the standard blue.
      button.isBordered = false
      button.attributedTitle = NSAttributedString(
        string: "Load Older Entries",
        attributes: [.foregroundColor: StandardBlue.nsColor, .font: AuditLook.body])
      content = button
    case .empty, .none:
      content = suitePaneLabel("No entries", color: .secondaryLabelColor)
    }
    content.translatesAutoresizingMaskIntoConstraints = false
    cell.addSubview(content)
    NSLayoutConstraint.activate([
      content.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
      content.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -4),
      content.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
    ])
    return cell
  }
}

/// The first cell of a row: the new-row dot, in the accent colour, then the kind's icon in
/// its row's tone, centred in a fixed frame. On a seen row the dot is hidden, its room kept,
/// so every icon sits at one place.
@MainActor
final class AuditIconCell: NSTableCellView {
  static let id = NSUserInterfaceItemIdentifier("AuditIconCell")
  let dot = NSImageView()
  let icon = NSImageView()

  init() {
    super.init(frame: .zero)
    identifier = Self.id
    dot.image = NSImage(systemSymbolName: "circle.fill", accessibilityDescription: nil)
    dot.symbolConfiguration = .init(pointSize: AuditLook.newDotWidth, weight: .regular)
    dot.contentTintColor = StandardBlue.nsColor
    dot.setAccessibilityElement(false)
    icon.imageAlignment = .alignCenter
    icon.imageScaling = .scaleProportionallyDown
    icon.symbolConfiguration = .init(textStyle: .body, scale: .medium)
    icon.setAccessibilityElement(false)
    for view in [dot, icon] {
      view.translatesAutoresizingMaskIntoConstraints = false
      addSubview(view)
    }
    NSLayoutConstraint.activate([
      dot.leadingAnchor.constraint(equalTo: leadingAnchor, constant: AuditLook.dotInset),
      dot.widthAnchor.constraint(equalToConstant: AuditLook.newDotWidth),
      dot.heightAnchor.constraint(equalToConstant: AuditLook.newDotWidth),
      dot.centerYAnchor.constraint(equalTo: centerYAnchor),
      icon.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: AuditLook.dotGap),
      icon.widthAnchor.constraint(equalToConstant: AuditLook.iconSide),
      icon.heightAnchor.constraint(equalToConstant: AuditLook.iconSide),
      icon.centerYAnchor.constraint(equalTo: centerYAnchor),
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  func show(_ cells: AuditRowPresentation) {
    dot.isHidden = !cells.isNew
    icon.image = NSImage(systemSymbolName: cells.symbol, accessibilityDescription: nil)
    icon.contentTintColor = cells.iconTone.color
  }
}

/// A text cell of a row: one line, cut short as its column says, its full text the tooltip.
@MainActor
final class AuditTextCell: NSTableCellView {
  static let id = NSUserInterfaceItemIdentifier("AuditTextCell")
  let label = NSTextField(labelWithString: "")

  init() {
    super.init(frame: .zero)
    identifier = Self.id
    label.translatesAutoresizingMaskIntoConstraints = false
    label.maximumNumberOfLines = 1
    label.setContentCompressionResistancePriority(.init(1), for: .horizontal)
    addSubview(label)
    textField = label
    NSLayoutConstraint.activate([
      label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
      label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
      label.centerYAnchor.constraint(equalTo: centerYAnchor),
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  /// The words, with the cut and alignment in their paragraph style (a label's own are
  /// overridden by an attributed value's).
  func show(_ text: AuditTrailList.Text) {
    let styled = NSMutableAttributedString(attributedString: text.words)
    let paragraph = NSMutableParagraphStyle()
    paragraph.lineBreakMode = text.cut
    paragraph.alignment = text.alignment
    styled.addAttribute(
      .paragraphStyle, value: paragraph, range: NSRange(location: 0, length: styled.length))
    label.lineBreakMode = text.cut
    label.alignment = text.alignment
    label.attributedStringValue = styled
    label.toolTip = text.tip
  }
}

/// The lines the detail shows under a row's headline, beside its fields.
enum AuditRowNotes {
  /// The resume queue's held, skipped and failed items, one line each.
  static func problems(_ queue: AuditResumeQueue) -> [String] {
    func lines(_ label: String, _ items: [AuditResumeQueue.Item]) -> [String] {
      items.map { item in
        var text = "\(label): \(item.agent)"
        if !item.reason.isEmpty { text += " (\(item.reason))" }
        if !item.detail.isEmpty { text += ": \(item.detail)" }
        return text
      }
    }
    return lines("Held", queue.held) + lines("Skipped", queue.skipped) + lines("Failed", queue.failed)
  }

  /// The lines under a nanoagent answer's headline: its status, what it changed, how long it
  /// took and whether it notified, on one line; each push question and what became of it; and
  /// when the phone reported it late.
  static func nanoNotes(_ answer: AuditNanoAnswer) -> [String] {
    var facts = [answer.status, answer.summary, answer.duration].compactMap { $0 }
    if answer.wasNotified { facts.append("Notified") }
    var lines = facts.isEmpty ? [] : [facts.joined(separator: " · ")]
    lines += answer.pushes.map { "\($0.headline) \($0.outcomeText)" }
    if let late = answer.reportedNote { lines.append(late) }
    return lines
  }
}

