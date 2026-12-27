import AppKit
import MacroHarness
import MacsModel
import MacsShared
import MacsSharedCore
import MamaProtocol

/// The detail column while the Mailer row is selected, in AppKit (item 113360), as
/// fx-agents-arch's `docs/2026-11-30-macroscope-macromail-screen-design.md` lays it out:
/// the header; Needs attention, only when something is wrong; the Unread mail, oldest
/// first; every microbox, folded away; and under them the Recent mail log, newest last.
/// `MacromailPaneView` is its SwiftUI wrapper.
@MainActor
final class MacromailPane: SuitePaneFill {
  private let model: AppModel
  /// The window whose agent a double-click selects.
  private let macroWindow: MacroWindow?
  private var isTornDown = false

  private let header = SuitePaneHeaderView(symbol: MacromailRow.symbol, title: MacromailRow.title)
  private let stateLabel = suitePaneLabel()
  private let moverLabel = suitePaneLabel(color: .tertiaryLabelColor)
  private let deliverNow = SuitePaneButton("Deliver Now", help: "Scan the outboxes now")
  private let restart = SuitePaneButton(
    "Restart",
    help:
      "Stop fx-macromail and start it again: it re-reads its settings and configs, looks for "
      + "microboxes again, and runs the fx-macromail installed now")
  private let attention = SuitePaneStrip(
    fill: NSColor.systemOrange.withAlphaComponent(0.08),
    inset: NSEdgeInsets(
      top: 6, left: MacromailPaneView.inset, bottom: 6, right: MacromailPaneView.inset))
  /// Needs attention's lines as last drawn: the tests' view, and the redraw guard.
  private(set) var attentionShown: [MacromailPresentation.AttentionLine]?
  let unread = UnreadTableView(inset: MacromailPaneView.inset)
  private(set) lazy var unreadSection = SuitePaneSection(
    title: "Unread", isFirst: true, content: unread, inset: MacromailPaneView.inset, top: 8)
  let table = MicroboxTableView()
  private(set) lazy var microspaces = SuitePaneSection(
    title: "All microspaces", content: table, disclosure: true,
    isOpen: model.isAllMicroboxesOpen, inset: MacromailPaneView.inset)
  let log = MacromailLogText()
  private(set) lazy var logSection = SuitePaneSection(
    title: "Recent mail", isFirst: true, inset: MacromailPaneView.inset, top: 6)
  /// The clock Unread's ages are read from: the tests set it.
  var now: () -> Date = Date.init
  private var minute: Timer?
  private let content = SuitePaneSlot()
  private let unsaved = SuitePaneNotice(
    title: "No Macromail in an unsaved macrospace", symbol: "envelope",
    text: "Save this macrospace: Macromail moves messages between the microboxes in and "
      + "under the folder that holds the file.")
  private lazy var split: SuitePaneSplit = {
    // The sections keep their own heights (a table as high as its rows, the pane
    // permitting); what is left over sits under them.
    let rest = NSView()
    let top = suitePaneColumn(
      [self.attention, self.unreadSection, self.microspaces, rest], fill: rest)
    top.setCustomSpacing(QuietSectionLook.sectionSpacing, after: self.unreadSection)
    let bottom = suitePaneColumn([self.logSection, self.log], fill: self.log)
    return SuitePaneSplit(top: top, bottom: bottom, idealTop: 260)
  }()

  init(model: AppModel, window: MacroWindow? = nil) {
    self.model = model
    macroWindow = window
    super.init(fill: ColumnsBackground.color)
    build()
    paneObserve({ [weak self] in self?.isTornDown ?? true }) { [weak self] in self?.apply() }
  }

  private func build() {
    stateLabel.setContentCompressionResistancePriority(.init(240), for: .horizontal)
    header.info.addArrangedSubview(stateLabel)
    // A placeholder until the mover reports its version, not a gap (v1.46.0, the human's
    // "grey out, don't hide").
    moverLabel.setContentCompressionResistancePriority(.init(220), for: .horizontal)
    deliverNow.onPress = { [weak self] in self?.model.macromail.deliverNow() }
    restart.onPress = { [weak self] in self?.model.macromail.restart() }
    microspaces.onToggle = { [weak self] open in self?.model.isAllMicroboxesOpen = open }
    unread.onSelect = { [weak self] row in self?.select(row) }
    for view in [moverLabel, deliverNow, restart] { header.actions.addArrangedSubview(view) }
    let column = suitePaneColumn([header, PaneSeparator(), content], fill: content)
    suitePanePin(column, in: self)
    setAccessibilityElement(true)
    setAccessibilityRole(.group)
    setAccessibilityLabel(MacromailRow.title)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  /// Whether the column is a tab's (D5): the tab names it, so the header keeps its
  /// actions only.
  func place(inTab: Bool) {
    header.place(inTab: inTab)
  }

  /// Stops following the model, and the minute's timer: the SwiftUI wrapper calls it as
  /// it goes.
  func tearDown() {
    isTornDown = true
    scheduleMinute()
  }

  /// Unread's ages are re-read once a minute, while the pane is in a window.
  private func scheduleMinute() {
    let wanted = window != nil && !isTornDown
    if !wanted {
      minute?.invalidate()
      minute = nil
    } else if minute == nil {
      minute = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
        MainActor.assumeIsolated { self?.tick() }
      }
    }
  }

  /// The minute's tick: Unread's ages read again at `now()`.
  func tick() { showUnread() }

  /// Whether the minute's timer runs: the tests' view.
  var isTicking: Bool { minute != nil }

  /// The header's state, and its tooltip with the macrospace's path: the tests' view.
  var stateText: String { stateLabel.stringValue }
  var stateHelp: String? { stateLabel.toolTip }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    scheduleMinute()
  }

  /// Shows the mover's state, read through Observation, so it runs again on a change.
  private func apply() {
    unread.useColumns(of: model)
    table.useColumns(of: model)
    let macromail = model.macromail
    let monitor = macromail.monitor
    let presentation = MacromailPresentation(monitor.phase)
    stateLabel.stringValue = presentation.label
    stateLabel.textColor = presentation.nsColour
    // The window's title names the macrospace: its path is in the tooltip.
    stateLabel.toolTip = macromail.root.map { "\($0.path)\nfx-macromail run -r \($0.path)" }
    moverLabel.stringValue = MacromailPaneView.moverLabel(monitor.moverVersion)
    deliverNow.isEnabled = macromail.isRunning
    restart.isEnabled = macromail.root != nil

    guard let root = macromail.root else {
      content.show(unsaved)
      return
    }
    content.show(split)
    let boxes = monitor.microboxes
    showAttention(
      MacromailPresentation.attention(
        phase: monitor.phase, held: monitor.held, boxes: boxes,
        uncovered: macromail.uncovered(model.store.microspaces), root: root))
    let conversations = model.mailConversations()
    showUnread()
    table.show(MacromailPresentation.tableRows(boxes, conversations: conversations), root: root)
    microspaces.title = "All microspaces (\(boxes.count))"
    logSection.title = MacromailPresentation.logTitle(monitor.log)
    log.show(monitor.log, conversations: conversations, boxes: boxes, root: root)
  }

  /// Unread: its rows at this minute, and its title with the sidebar row's count.
  private func showUnread() {
    let macromail = model.macromail
    let monitor = macromail.monitor
    let boxes = monitor.microboxes
    let running = macromail.isRunning
    let rows =
      running
      ? MacromailPresentation.unread(
        boxes: boxes, conversations: model.mailConversations(), now: now())
      : []
    unread.show(
      rows,
      note: MacromailPresentation.unreadNote(
        running: running, rows: rows.count, unlisted: MacromailPresentation.unlisted(boxes)))
    unreadSection.title = MacromailPresentation.unreadTitle(
      MacromailPresentation.inboxTotal(monitor.phase, boxes: boxes))
  }

  /// A double-click on To: that agent's row, when the window has one.
  private func select(_ row: MacromailPresentation.UnreadRow) {
    model.within(macroWindow) {
      guard let stamp = row.toStamp,
        let id = model.mailAgentSession(stamp: stamp, microspace: row.box)
      else {
        NSSound.beep()
        return
      }
      model.select(id)
    }
  }

  /// Needs attention: a stopped mover, held messages, broken microboxes and the
  /// microspaces the mover can't see, said plainly rather than left to fail silently.
  private func showAttention(_ lines: [MacromailPresentation.AttentionLine]) {
    guard lines != attentionShown else { return }
    attentionShown = lines
    attention.show(lines.map(Self.view))
  }

  /// One line of Needs attention, drawn.
  static func view(_ line: MacromailPresentation.AttentionLine) -> NSView {
    let font = PaneChrome.font
    switch line.kind {
    case .stopped:
      let text = NSAttributedString.suiteLine(
        line.lead, symbol: "exclamationmark.triangle", color: .systemRed, font: font)
      if let detail = line.detail {
        text.append(.suiteLine(": \(detail)", color: .secondaryLabelColor, font: font))
      }
      return SuitePaneStrip.line(text)
    case .held:
      let text = NSAttributedString.suiteLine(line.lead + ": ", color: .labelColor, font: font)
      if let subject = line.subject {
        let words = NSMutableAttributedString(
          string: subject, attributes: [.font: font, .foregroundColor: StandardBlue.nsColor])
        if let path = line.path {
          words.addAttributes(
            [.link: URL(fileURLWithPath: path)],
            range: NSRange(0..<words.length))
        }
        text.append(words)
      }
      if let detail = line.detail {
        text.append(.suiteLine("  \(detail)", color: .secondaryLabelColor, font: font))
      }
      return AttentionLineView(text)
    case .mailbox:
      let text = NSAttributedString.suiteLine(line.lead, color: .labelColor, font: font)
      if let detail = line.detail {
        text.append(.suiteLine("  \(detail)", color: .systemOrange, font: font))
      }
      return SuitePaneStrip.line(text)
    case .uncoveredHeading:
      return SuitePaneStrip.line(
        .suiteLine(line.lead, symbol: "exclamationmark.triangle", color: .systemOrange))
    case .uncovered:
      let label = suitePaneLabel(line.lead, color: .secondaryLabelColor, cut: .byTruncatingMiddle)
      label.toolTip = line.lead
      return label
    }
  }
}

/// A held message's line in Needs attention: its subject links to the outbox copy, opened
/// through `MacromailPresentation.open` (the archived copy when it has gone).
@MainActor
final class AttentionLineView: LinkPressTextView, NSTextViewDelegate {
  /// Opens a file, as the click says (`LinkClick`, 045514): the tests replace it.
  var onOpen: (String, LinkClick) -> Void = { MacromailPresentation.open($0, click: $1) }

  /// The root of its own text system: a text view holds its container, not the storage.
  private let storage: NSTextStorage

  /// Built on a container of its own: with none (`textContainer: nil`) a text view has no
  /// text system, no storage, and draws nothing.
  init(_ text: NSAttributedString) {
    let storage = NSTextStorage()
    let manager = NSLayoutManager()
    storage.addLayoutManager(manager)
    let container = NSTextContainer(
      size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
    manager.addTextContainer(container)
    self.storage = storage
    super.init(frame: .zero, textContainer: container)
    isEditable = false
    isSelectable = true
    drawsBackground = false
    textContainerInset = .zero
    textContainer?.lineFragmentPadding = 0
    textContainer?.widthTracksTextView = true
    isVerticallyResizable = false
    linkTextAttributes = [.foregroundColor: StandardBlue.nsColor, .cursor: NSCursor.pointingHand]
    textStorage?.setAttributedString(text)
    delegate = self
    hoverContent = { MacromailPresentation.hover($0) }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  /// The pill goes in the pane's first ancestor tall enough to hold it: this strip is a
  /// line or two high, and has no scroll view of its own (085434).
  override var hoverHost: NSView {
    sequence(first: superview) { $0?.superview }
      .compactMap { $0 }.first { $0.bounds.height >= 120 } ?? self
  }

  /// As high as its lines at its width, so the strip's stack gives it room.
  override var intrinsicContentSize: NSSize {
    guard let container = textContainer, let manager = layoutManager else {
      return super.intrinsicContentSize
    }
    manager.ensureLayout(for: container)
    return NSSize(
      width: NSView.noIntrinsicMetric, height: ceil(manager.usedRect(for: container).height))
  }

  /// The width the height was last asked at: only a new width changes it.
  private var laidOutWidth: CGFloat?

  override func layout() {
    super.layout()
    guard bounds.width != laidOutWidth else { return }
    laidOutWidth = bounds.width
    invalidateIntrinsicContentSize()
  }

  func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
    guard let url = link as? URL, url.isFileURL else { return false }
    onOpen(url.path, LinkClick.current)
    return true
  }
}

/// Every microbox, each followed by its agents' rows (indented, `arch/comms` and the
/// receiver's envelope, their own unread counts in Unread; an inactive agent's greyed). A
/// microbox's Unread is its total. The address leads: it is how agents name each other.
@MainActor
final class MicroboxTableView: NSScrollView, NSTableViewDataSource, NSTableViewDelegate {
  let table = NSTableView()
  private(set) var rows: [MacromailPresentation.TableRow] = []
  private var root: URL?
  private var height: NSLayoutConstraint?
  private var least: NSLayoutConstraint?
  private static let cellID = NSUserInterfaceItemIdentifier("microbox-cell")

  /// The columns: the title (also the identifier), then the least and first widths.
  static let columns: [(title: String, least: CGFloat, width: CGFloat)] = [
    ("Address", 60, 90),
    ("Microspace", 120, 220),
    ("State", 60, 160),
    ("Outbox", 50, 60),
    ("Held", 40, 50),
    ("Unread", 50, 60),
  ]

  /// A test's own autosave name; nil for the app's table, which saves per macrospace.
  private let columnsName: String?

  init(columnsName: String? = nil) {
    self.columnsName = columnsName
    super.init(frame: .zero)
    for spec in Self.columns {
      let column = NSTableColumn(identifier: .init(spec.title))
      column.title = spec.title
      column.minWidth = spec.least
      column.width = spec.width
      // Microspace takes the width the pane gives or takes; the rest keep theirs.
      column.resizingMask =
        spec.title == "Microspace" ? [.autoresizingMask, .userResizingMask] : .userResizingMask
      table.addTableColumn(column)
    }
    ColumnAutosave.apply(to: table, name: columnsName)
    table.style = .fullWidth
    table.usesAlternatingRowBackgroundColors = true
    table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
    table.allowsEmptySelection = true
    // A read-out, not a list to pick from: no row takes the selection.
    table.selectionHighlightStyle = .none
    table.dataSource = self
    table.delegate = self
    table.setAccessibilityLabel("Microboxes")
    documentView = table
    hasVerticalScroller = true
    hasHorizontalScroller = true
    autohidesScrollers = true
    // As high as its rows, the pane permitting, and three rows at least; it gives way
    // before Unread does.
    let height = heightAnchor.constraint(equalToConstant: 0)
    height.priority = .init(740)
    let least = heightAnchor.constraint(greaterThanOrEqualToConstant: 0)
    least.priority = .init(739)
    NSLayoutConstraint.activate([height, least])
    self.height = height
    self.least = least
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  /// Saves and restores the columns under the test's name, else `model`'s macrospace's.
  func useColumns(of model: AppModel) {
    ColumnAutosave.apply(
      to: table, name: columnsName ?? ColumnAutosave.name(ColumnAutosave.microboxes, for: model))
  }

  /// The table's rows; reloads only when they change.
  func show(_ rows: [MacromailPresentation.TableRow], root: URL) {
    guard rows != self.rows || root != self.root else { return }
    self.rows = rows
    self.root = root
    table.reloadData()
    let full = UnreadTableView.height(of: table, rows: rows.count)
    height?.constant = full
    least?.constant = min(full, UnreadTableView.height(of: table, rows: 3))
  }

  /// The height the table asks for: the tests' view.
  var wantedHeight: CGFloat { height?.constant ?? 0 }

  func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

  func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }

  func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
    guard let column, rows.indices.contains(row) else { return nil }
    let cell =
      tableView.makeView(withIdentifier: Self.cellID, owner: nil) as? NSTableCellView
      ?? Self.makeCell()
    let content = Self.content(rows[row], column: column.identifier.rawValue, root: root)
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

  // The body text style, as the SwiftUI table had: `PaneChrome.font` is the smaller
  // callout, for the panes' chrome.
  static var font: NSFont { NSFont.preferredFont(forTextStyle: .body) }
  private static var mono: NSFont {
    .monospacedSystemFont(ofSize: font.pointSize, weight: .regular)
  }
  private static var digits: NSFont {
    .monospacedDigitSystemFont(ofSize: font.pointSize, weight: .regular)
  }

  /// What a cell shows: its words, its help, and what VoiceOver says when the words
  /// alone don't (the receiver's envelope).
  struct Cell {
    let text: NSAttributedString
    var help: String? = nil
    var label: String? = nil
  }

  /// A cell's words, cut short at the tail, `indent` in from the left.
  private static func text(
    _ string: String, color: NSColor = .labelColor, font: NSFont = MicroboxTableView.font,
    indent: CGFloat = 0
  ) -> NSMutableAttributedString {
    let style = NSMutableParagraphStyle()
    style.lineBreakMode = .byTruncatingTail
    style.firstLineHeadIndent = indent
    style.headIndent = indent
    return NSMutableAttributedString(
      string: string,
      attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
  }

  /// What a row shows in a column, and its help; the agent rows fill the Microspace and
  /// Unread columns only.
  static func content(
    _ row: MacromailPresentation.TableRow, column: String, root: URL?
  ) -> Cell {
    let box = row.box
    switch column {
    case "Microspace":
      guard let words = row.agentText, let agent = row.agent else {
        return Cell(text: text(MacromailPresentation.displayPath(box.path, root: root)), help: box.path)
      }
      let color: NSColor = agent.live ? .labelColor : .secondaryLabelColor
      let line = text(words, color: color, indent: 16)
      // The navigation column's envelope for the recipient (backlog 20261124083335).
      if row.isReceiver {
        line.append(NSAttributedString(string: " "))
        line.append(
          .suiteSymbol(
            MacromailPresentation.receiverSymbol, color: color,
            font: .systemFont(ofSize: NSFont.smallSystemFontSize), label: receiverLabel))
      }
      let help =
        (row.isReceiver ? "The receiver: mail naming no conversation goes here" : words)
        + (agent.live ? "" : " (not running; mail waits for it)")
      return Cell(text: line, help: help, label: row.isReceiver ? "\(words), \(receiverLabel)" : nil)
    case "Address":
      return Cell(text: text(row.agent == nil ? box.address ?? "—" : "", font: mono))
    case "State":
      guard row.agent == nil else { return Cell(text: text("")) }
      let state = MacromailPresentation.stateText(box)
      return Cell(
        text: text(state, color: box.state == .ok ? .labelColor : .systemOrange), help: state)
    case "Outbox":
      return Cell(
        text: text(row.agent == nil ? "\(box.waiting)" : "", font: digits),
        help: row.agent == nil ? "Messages waiting in its outbox to be moved" : nil)
    case "Held":
      guard row.agent == nil else { return Cell(text: text("")) }
      return Cell(
        text: text("\(box.held)", color: box.held > 0 ? .systemOrange : .labelColor, font: digits))
    default:
      let count = row.agent?.unread ?? box.inbox
      let color: NSColor =
        count > 0 ? StandardBlue.nsColor : (row.agent == nil ? .labelColor : .secondaryLabelColor)
      return Cell(text: text("\(count)", color: color, font: digits))
    }
  }

  /// What VoiceOver says for the receiver's envelope, as the SwiftUI table said it.
  static let receiverLabel = "Receiver"
}

/// What the mover did, newest last, following the bottom as entries arrive: one
/// selectable text, each entry's time, then its line and the reply under it, so the reply
/// starts where the line does at any font size. A delivery's subject is a link to its
/// file (its id in the tooltip), as is a held message's, after its sender.
@MainActor
final class MacromailLogText: NSScrollView, NSTextViewDelegate {
  /// The log's text view (the tests read its link look).
  let text = LinkPressTextView()
  private var entries: [MacromailMonitor.Entry]?
  private var conversations: [HarnessConversation] = []
  /// The microboxes and root a hold's sender is named from.
  private var boxes: [Microbox] = []
  private var root: URL?
  private var shownText = ""
  /// The end waits to be scrolled to: until the view is in a window, when shown in one,
  /// and once laid out.
  private(set) var isScrollPending = false
  /// How many times the text was rebuilt: the tests' view of the guard.
  private(set) var builds = 0

  init() {
    super.init(frame: .zero)
    text.isEditable = false
    text.isSelectable = true
    text.isRichText = true
    text.drawsBackground = false
    text.textContainerInset = NSSize(width: MacromailPaneView.inset, height: 6)
    text.textContainer?.lineFragmentPadding = 0
    text.textContainer?.widthTracksTextView = true
    text.minSize = .zero
    text.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
    text.isVerticallyResizable = true
    text.isHorizontallyResizable = false
    text.autoresizingMask = [.width]
    text.linkTextAttributes = [.foregroundColor: StandardBlue.nsColor, .cursor: NSCursor.pointingHand]
    text.delegate = self
    text.hoverContent = { MacromailPresentation.hover($0) }
    text.setAccessibilityLabel("Macromail log")
    documentView = text
    hasVerticalScroller = true
    autohidesScrollers = true
    drawsBackground = false
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  /// The log's entries. Nothing is built while the entries and the conversations are
  /// the ones shown; a change of conversations alone that leaves the words as they were
  /// keeps the text, so a selection survives the mover's reports. Scrolled to the end
  /// when a new entry arrives.
  func show(
    _ entries: [MacromailMonitor.Entry], conversations: [HarnessConversation],
    boxes: [Microbox] = [], root: URL? = nil
  ) {
    guard
      entries != self.entries || conversations != self.conversations || boxes != self.boxes
        || root != self.root
    else { return }
    let changed = entries != self.entries
    let grew = entries.last?.id != self.entries?.last?.id
    self.conversations = conversations
    self.boxes = boxes
    self.root = root
    let log = Self.log(entries, conversations: conversations, boxes: boxes, root: root)
    guard changed || log.string != shownText else { return }
    self.entries = entries
    shownText = log.string
    builds += 1
    text.textStorage?.setAttributedString(log)
    if grew { scrollToEnd() }
  }

  /// The log's text, for the tests.
  var shown: NSAttributedString { text.attributedString() }

  /// Scrolls to the newest entry, or waits for a window to scroll in.
  private func scrollToEnd() {
    guard window != nil else {
      isScrollPending = true
      return
    }
    isScrollPending = false
    text.scrollToEndOfDocument(nil)
  }

  /// Shown afresh, it opens on the newest entry, as the SwiftUI log did on appearing;
  /// the scroll waits for the layout, when the text has its width.
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    guard window != nil else { return }
    isScrollPending = true
    needsLayout = true
  }

  override func layout() {
    super.layout()
    guard isScrollPending, window != nil else { return }
    isScrollPending = false
    text.scrollToEndOfDocument(nil)
  }

  func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
    guard let url = link as? URL, url.isFileURL else { return false }
    MacromailPresentation.open(url.path, click: LinkClick.current)
    return true
  }

  // The table's font, the body text style.
  private static var font: NSFont { MicroboxTableView.font }
  private static var mono: NSFont {
    .monospacedSystemFont(ofSize: font.pointSize, weight: .regular)
  }
  private static var digits: NSFont {
    .monospacedDigitSystemFont(ofSize: font.pointSize, weight: .regular)
  }

  /// The whole log as text.
  static func log(
    _ entries: [MacromailMonitor.Entry], conversations: [HarnessConversation],
    boxes: [Microbox] = [], root: URL? = nil
  ) -> NSAttributedString {
    let log = NSMutableAttributedString()
    guard !entries.isEmpty else {
      log.append(
        NSAttributedString.suiteLine(
          "Nothing yet: deliveries, held messages and errors show here.",
          color: .secondaryLabelColor, font: font))
      return log
    }
    let paths = MacromailPresentation.messagePaths(entries)
    let subjects = MacromailPresentation.messageSubjects(entries)
    let style = paragraph()
    for (index, entry) in entries.enumerated() {
      let line = NSMutableAttributedString()
      line.append(
        word(entry.time.formatted(date: .omitted, time: .standard), .secondaryLabelColor, digits))
      line.append(word("\t"))
      line.append(content(entry, conversations: conversations, boxes: boxes, root: root))
      if let original = inReplyTo(entry) {
        // A line break within the paragraph: the reply starts under the line, past the time.
        line.append(word("\u{2028}"))
        line.append(word("↳ re ", .secondaryLabelColor))
        // The answered message by its subject when the log has it, else its id.
        let subject = subjects[original]
        if let path = paths[original] {
          line.append(
            link(
              subject ?? original, path: path, help: original,
              font: subject == nil ? mono : font))
        } else if let subject {
          line.append(word(subject, .secondaryLabelColor))
        } else {
          line.append(word(original, .secondaryLabelColor, mono))
        }
      }
      if index < entries.count - 1 { line.append(word("\n")) }
      line.addAttribute(.paragraphStyle, value: style, range: NSRange(0..<line.length))
      log.append(line)
    }
    return log
  }

  /// The paragraph every entry is: a tab past the time, its later lines from there.
  private static func paragraph() -> NSParagraphStyle {
    let sample = Date(timeIntervalSinceReferenceDate: 0).formatted(date: .omitted, time: .standard)
    let width = ceil((sample as NSString).size(withAttributes: [.font: digits]).width) + 8
    let style = NSMutableParagraphStyle()
    style.tabStops = [NSTextTab(textAlignment: .left, location: width)]
    style.defaultTabInterval = width
    style.headIndent = width
    style.paragraphSpacing = 4
    return style
  }

  /// The message this line's message answers, for deliveries and holds.
  private static func inReplyTo(_ entry: MacromailMonitor.Entry) -> String? {
    switch entry.kind {
    case .delivered(let delivery): delivery.inReplyTo
    case .held(let hold): hold.inReplyTo
    case .withdrawn, .error, .note: nil
    }
  }

  private static func content(
    _ entry: MacromailMonitor.Entry, conversations: [HarnessConversation],
    boxes: [Microbox], root: URL?
  ) -> NSAttributedString {
    let line = NSMutableAttributedString()
    let gap = word("  ")
    switch entry.kind {
    case .delivered(let delivery):
      // Who to whom, then what: a delivery is the log's usual line, so it has no word.
      if MacromailPresentation.isUrgent(entry.kind) {
        line.append(
          NSAttributedString.suiteLine(
            MacromailPresentation.urgentWord, symbol: MacromailPresentation.urgentSymbol,
            color: .systemRed, font: font))
        line.append(gap)
      }
      line.append(
        word(
          MacromailPresentation.deliveryEnds(delivery, conversations: conversations) + ": ",
          .secondaryLabelColor))
      line.append(
        link(
          MacromailPresentation.subjectText(delivery.subject), path: delivery.toPath,
          help: delivery.id, font: font))
    case .held(let hold):
      // As a delivery: who sent it, then its subject opening the outbox copy, its id in
      // the tooltip; then why it's held.
      line.append(word("Held", .systemOrange))
      line.append(gap)
      line.append(
        word(
          MacromailPresentation.sender(of: hold, boxes: boxes, root: root) + ": ",
          .secondaryLabelColor))
      line.append(
        link(
          MacromailPresentation.subjectText(hold.subject), path: hold.path, help: hold.id,
          font: font))
      line.append(gap)
      line.append(word(hold.explanation, .secondaryLabelColor))
    case .withdrawn(let id, _):
      line.append(word("Withdrawn", .secondaryLabelColor))
      line.append(gap)
      line.append(word(id, .labelColor, mono))
    case .error(let message):
      line.append(word("Error", .systemRed))
      line.append(gap)
      line.append(word(message, .systemRed, mono))
    case .note(let text):
      line.append(word(text, .secondaryLabelColor))
    }
    return line
  }

  private static func word(
    _ string: String, _ color: NSColor = .labelColor, _ font: NSFont = MacromailLogText.font
  ) -> NSAttributedString {
    NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color])
  }

  /// Words opening a message's file: the recipient's copy for a delivery, the outbox
  /// copy for a hold. `help` is the tooltip (the path when nil); an id is in `mono`.
  private static func link(
    _ words: String, path: String, help: String? = nil, font: NSFont = MacromailLogText.mono
  ) -> NSAttributedString {
    NSAttributedString(
      string: words,
      attributes: [
        .font: font, .link: URL(fileURLWithPath: path), .toolTip: help ?? path,
        .foregroundColor: StandardBlue.nsColor,
      ])
  }
}
