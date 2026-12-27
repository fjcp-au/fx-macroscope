import AppKit
import MacsShared

/// The Macromail screen's Unread table (fx-agents-arch's
/// `docs/2026-11-30-macroscope-macromail-screen-design.md`): one row per message in an
/// inbox, not yet archived, oldest first, then a grey note when there is something to say
/// (no unread mail, a stopped mover, messages counted but not listed). A click on the
/// Subject opens the message; a double-click on To selects its agent.
@MainActor
final class UnreadTableView: NSStackView, NSTableViewDataSource, NSTableViewDelegate {
  private let scroll = NSScrollView()
  let table = NSTableView()
  private let note = suitePaneLabel(color: .secondaryLabelColor)
  private(set) var rows: [MacromailPresentation.UnreadRow] = []
  /// Opens a message's file: `MacromailPresentation.open`, or the tests' record.
  var onOpen: (String) -> Void = { MacromailPresentation.open($0) }
  /// Selects the agent a row's To names.
  var onSelect: (MacromailPresentation.UnreadRow) -> Void = { _ in }
  private var height: NSLayoutConstraint?
  private var least: NSLayoutConstraint?
  private static let cellID = NSUserInterfaceItemIdentifier("unread-cell")

  /// The columns: the title (also the identifier), then the least and first widths.
  static let columns: [(title: String, least: CGFloat, width: CGFloat)] = [
    ("Waited", 50, 60),
    ("To", 80, 150),
    ("From", 80, 150),
    ("Subject", 120, 320),
  ]

  /// A test's own autosave name; nil for the app's table, which saves per macrospace.
  private let columnsName: String?

  init(inset: CGFloat, columnsName: String? = nil) {
    self.columnsName = columnsName
    super.init(frame: .zero)
    orientation = .vertical
    alignment = .leading
    spacing = 4
    for spec in Self.columns {
      let column = NSTableColumn(identifier: .init(spec.title))
      column.title = spec.title
      column.minWidth = spec.least
      column.width = spec.width
      table.addTableColumn(column)
    }
    ColumnAutosave.apply(to: table, name: columnsName)
    table.style = .fullWidth
    table.usesAlternatingRowBackgroundColors = true
    table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
    table.allowsEmptySelection = true
    // A read-out, as the microbox table is: no row takes the selection.
    table.selectionHighlightStyle = .none
    table.dataSource = self
    table.delegate = self
    table.target = self
    table.action = #selector(clicked)
    table.doubleAction = #selector(doubleClicked)
    table.setAccessibilityLabel("Unread mail")
    scroll.documentView = table
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    addArrangedSubview(scroll)
    scroll.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
    addArrangedSubview(note)
    setCustomSpacing(4, after: scroll)
    edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 4, right: 0)
    note.translatesAutoresizingMaskIntoConstraints = false
    note.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset).isActive = true
    // The table is as high as its rows, the pane permitting, and three rows at least: a
    // long list scrolls within it.
    let height = scroll.heightAnchor.constraint(equalToConstant: 0)
    height.priority = .init(750)
    let least = scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 0)
    least.priority = .init(749)
    NSLayoutConstraint.activate([height, least])
    self.height = height
    self.least = least
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  /// The rows, and the note under them (nil for none); reloads only on a change.
  func show(_ rows: [MacromailPresentation.UnreadRow], note text: String?) {
    note.stringValue = text ?? ""
    note.isHidden = text == nil
    scroll.isHidden = rows.isEmpty
    guard rows != self.rows else { return }
    self.rows = rows
    table.reloadData()
    let full = Self.height(of: table, rows: rows.count)
    height?.constant = full
    least?.constant = min(full, Self.height(of: table, rows: 3))
  }

  /// The note shown under the rows, for the tests; nil when hidden.
  var noteText: String? { note.isHidden ? nil : note.stringValue }

  /// Saves and restores the columns under the test's name, else `model`'s macrospace's.
  func useColumns(of model: AppModel) {
    ColumnAutosave.apply(
      to: table, name: columnsName ?? ColumnAutosave.name(ColumnAutosave.unread, for: model))
  }

  /// A table's height for `rows` rows under its header.
  static func height(of table: NSTableView, rows: Int) -> CGFloat {
    let header = table.headerView?.frame.height ?? 0
    return header + CGFloat(rows) * (table.rowHeight + table.intercellSpacing.height) + 2
  }

  func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

  func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }

  func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
    guard let column, rows.indices.contains(row) else { return nil }
    let cell =
      tableView.makeView(withIdentifier: Self.cellID, owner: nil) as? NSTableCellView
      ?? Self.makeCell()
    let content = Self.content(rows[row], column: column.identifier.rawValue)
    cell.textField?.attributedStringValue = content.text
    cell.textField?.toolTip = content.help
    cell.textField?.setAccessibilityLabel(content.label)
    return cell
  }

  private static func makeCell() -> NSTableCellView {
    let cell = NSTableCellView()
    cell.identifier = cellID
    let label = NSTextField(labelWithString: "")
    label.lineBreakMode = .byTruncatingTail
    label.translatesAutoresizingMaskIntoConstraints = false
    cell.addSubview(label)
    cell.textField = label
    NSLayoutConstraint.activate([
      label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
      label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
      label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
    ])
    return cell
  }

  /// A click: the Subject opens the message.
  @objc private func clicked() { click(row: table.clickedRow, column: table.clickedColumn) }

  /// A double-click: To selects the agent.
  @objc private func doubleClicked() {
    doubleClick(row: table.clickedRow, column: table.clickedColumn)
  }

  /// What a click on a cell does; the tests' way in.
  func click(row: Int, column: Int) {
    guard rows.indices.contains(row), Self.title(column) == "Subject" else { return }
    onOpen(rows[row].path)
  }

  /// What a double-click on a cell does; the tests' way in.
  func doubleClick(row: Int, column: Int) {
    guard rows.indices.contains(row), Self.title(column) == "To", rows[row].toStamp != nil
    else { return }
    onSelect(rows[row])
  }

  private static func title(_ column: Int) -> String? {
    columns.indices.contains(column) ? columns[column].title : nil
  }

  private static var font: NSFont { MicroboxTableView.font }
  private static var digits: NSFont {
    .monospacedDigitSystemFont(ofSize: font.pointSize, weight: .regular)
  }

  private static func text(
    _ string: String, color: NSColor = .labelColor, font: NSFont = UnreadTableView.font
  ) -> NSMutableAttributedString {
    let style = NSMutableParagraphStyle()
    style.lineBreakMode = .byTruncatingTail
    return NSMutableAttributedString(
      string: string,
      attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
  }

  /// What a row shows in a column, and its help.
  static func content(_ row: MacromailPresentation.UnreadRow, column: String) -> MicroboxTableView.Cell {
    switch column {
    case "Waited":
      let color: NSColor = row.stale ? .systemOrange : .secondaryLabelColor
      let help = row.stale ? "Waiting over an hour: \(row.message)" : row.message
      return MicroboxTableView.Cell(text: text(row.waited, color: color, font: digits), help: help)
    case "To":
      let stopped = row.toRunning == false
      let help =
        stopped
        ? "\(row.to) (not running; mail waits for it)"
        : row.toStamp == nil ? row.to : "\(row.to): double-click to select it"
      return MicroboxTableView.Cell(
        text: text(row.to, color: stopped ? .secondaryLabelColor : .labelColor), help: help)
    case "From":
      return MicroboxTableView.Cell(
        text: text(row.from ?? "—", color: row.from == nil ? .secondaryLabelColor : .labelColor),
        help: row.from)
    default:
      let line = NSMutableAttributedString()
      if row.urgent {
        line.append(
          NSAttributedString.suiteLine(
            MacromailPresentation.urgentWord, symbol: MacromailPresentation.urgentSymbol,
            color: .systemRed, font: font))
        line.append(text("  "))
      }
      let subject = MacromailPresentation.subjectText(row.subject)
      let none = (row.subject ?? "").isEmpty
      line.append(text(subject, color: none ? .secondaryLabelColor : StandardBlue.nsColor))
      let style = NSMutableParagraphStyle()
      style.lineBreakMode = .byTruncatingTail
      line.addAttribute(.paragraphStyle, value: style, range: NSRange(0..<line.length))
      return MicroboxTableView.Cell(text: line, help: "Open \(row.path)")
    }
  }
}
