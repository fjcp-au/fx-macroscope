import AppKit
import MacroHarness
import MacsModel

/// The selected row's detail (fx-agents-arch's Audit trail design, "The detail"): a top line
/// with the kind's icon, the Action words and the link to the agent's conversation; the notes
/// the table's rows once carried beneath them (a resume queue's problems, a nanoagent's notes,
/// a mismatch); then `AuditDetail.sections(of:)` as `SuitePaneSection`s, the Chain closed.
@MainActor
final class AuditEntryDetail: NSScrollView {
  private let model: AppModel
  /// The window its transcript link opens in.
  private let macroWindow: MacroWindow?
  private let stack = NSStackView()
  private var shown: Key?
  /// How many times the detail was built, and sent back to the top: the tests' view.
  private(set) var builds = 0
  private(set) var scrollsToTop = 0
  /// The sections as drawn, top to bottom, and the top line's Action words: the tests' view.
  private(set) var sections: [SuitePaneSection] = []
  private(set) var actionLabel: NSTextField?

  private struct Key: Equatable {
    var row: AuditTrailRow
    var isListed: Bool
  }

  /// The width of the names' column: a longer name truncates in the middle (its whole is
  /// its tooltip). A fixed column never takes a value's ideal width.
  static let nameWidth: CGFloat = 104

  init(model: AppModel, window: MacroWindow? = nil) {
    self.model = model
    macroWindow = window
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false
    hasVerticalScroller = true
    hasHorizontalScroller = false
    autohidesScrollers = true
    drawsBackground = false
    let document = AuditDetailDocument()
    document.translatesAutoresizingMaskIntoConstraints = false
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 8
    stack.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
    suitePanePin(stack, in: document)
    documentView = document
    NSLayoutConstraint.activate([
      document.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
      document.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
      document.topAnchor.constraint(equalTo: contentView.topAnchor),
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  /// Shows `row`'s detail; rebuilt only when the row, or whether its conversation is
  /// listed, changed; back at the top when the row changed.
  func show(_ row: AuditTrailRow) {
    let entry = row.entry
    let key = Key(
      row: row, isListed: entry.conversation != nil && model.auditConversationRow(entry) != nil)
    guard key != shown else { return }
    let moved = shown?.row.id != row.id
    shown = key
    builds += 1
    build(row, isListed: key.isListed)
    if moved {
      scrollsToTop += 1
      contentView.scroll(to: .zero)
      reflectScrolledClipView(contentView)
    }
  }

  /// The words the detail shows, top to bottom, as the tests read them.
  var shownText: [String] {
    func texts(_ view: NSView) -> [String] {
      if let field = view as? NSTextField { return [field.stringValue] }
      if let button = view as? NSButton { return [button.title] }
      return view.subviews.flatMap(texts)
    }
    return stack.arrangedSubviews.flatMap(texts)
  }

  private func build(_ row: AuditTrailRow, isListed: Bool) {
    var views: [NSView] = [topLine(row, isListed: isListed)]
    if row.entry.conversation != nil && !isListed {
      views.append(text("The conversation isn't listed in this window.", color: .secondaryLabelColor))
    }
    views += notes(row)
    let notesEnd = views.last
    sections = AuditDetail.sections(of: row).enumerated().map { index, section in
      SuitePaneSection(
        title: section.title, isFirst: index == 0, content: groups(section.groups),
        disclosure: section.isCollapsed, isOpen: !section.isCollapsed)
    }
    views += sections
    for view in stack.arrangedSubviews { view.removeFromSuperview() }
    let inset = stack.edgeInsets.left + stack.edgeInsets.right
    for view in views {
      stack.addArrangedSubview(view)
      view.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -inset).isActive = true
      if view is SuitePaneSection {
        stack.setCustomSpacing(QuietSectionLook.sectionSpacing, after: view)
      }
    }
    if let notesEnd { stack.setCustomSpacing(QuietSectionLook.sectionSpacing, after: notesEnd) }
  }

  /// The kind's icon and the Action words, at the headline size and regular weight, with the
  /// conversation's link at the right when the conversation is listed.
  private func topLine(_ row: AuditTrailRow, isListed: Bool) -> NSView {
    let icon = NSImageView()
    icon.image = NSImage(
      systemSymbolName: AuditRowPresentation.symbol(of: row), accessibilityDescription: nil)
    icon.symbolConfiguration = .init(pointSize: AuditLook.headline.pointSize, weight: .regular)
    icon.contentTintColor = AuditRowPresentation.iconTone(of: row).color
    icon.translatesAutoresizingMaskIntoConstraints = false
    icon.widthAnchor.constraint(equalToConstant: AuditLook.iconSide).isActive = true
    icon.setContentHuggingPriority(.required, for: .horizontal)
    let action = AuditRowPresentation.action(of: row, context: .current)
    let label = text(action, font: AuditLook.headline)
    label.toolTip = AuditRowPresentation.actionTip(of: row, action: action)
    actionLabel = label
    let line = NSStackView(views: [icon, label])
    line.orientation = .horizontal
    line.alignment = .centerY
    line.spacing = 6
    let entry = row.entry
    if entry.conversation != nil, isListed {
      let link = SuitePaneButton(Self.linkTitle(entry), help: Self.linkHelp(entry), small: false) {
        [weak self] in
        guard let self else { return }
        model.within(macroWindow) { _ = model.openAuditTranscript(entry) }
      }
      link.setContentHuggingPriority(.required, for: .horizontal)
      link.setContentCompressionResistancePriority(.required, for: .horizontal)
      line.addArrangedSubview(link)
      if let title = Self.toolCallsLinkTitle(entry) {
        let calls = SuitePaneButton(title, help: Self.toolCallsLinkHelp(entry), small: false) {
          [weak self] in
          guard let self else { return }
          model.within(macroWindow) { _ = model.openAuditToolCalls(entry) }
        }
        calls.setContentHuggingPriority(.required, for: .horizontal)
        calls.setContentCompressionResistancePriority(.required, for: .horizontal)
        line.addArrangedSubview(calls)
      }
    }
    return line
  }

  /// The lines the table's rows once carried beneath them: a notification's text and outcome,
  /// a resume queue's resumed agents and problems, a nanoagent's notes, and a mismatch. The
  /// headlines are the top line's Action words, and a notification's deliveries are in What.
  private func notes(_ row: AuditTrailRow) -> [NSView] {
    var views: [NSView] = []
    if let notification = row.notification {
      if let detail = notification.detail { views.append(text(detail)) }
      let outcome = notification.outcome.text
      if !outcome.isEmpty { views.append(text(outcome, color: .secondaryLabelColor)) }
    }
    if let queue = row.resumeQueue {
      if !queue.resumed.isEmpty {
        views.append(
          text("Resumed: " + queue.resumed.joined(separator: ", "), color: .secondaryLabelColor))
      }
      views += AuditRowNotes.problems(queue).map { text($0, color: .systemOrange) }
    }
    if let answer = row.nanoAnswer {
      views += AuditRowNotes.nanoNotes(answer).map { text($0, color: .secondaryLabelColor) }
    }
    if let mismatch = row.mismatch {
      views.append(
        SuitePaneStrip.line(
          NSAttributedString.suiteLine(
            mismatch, symbol: "flag.fill", color: .systemRed, font: AuditLook.body)))
    }
    return views
  }

  /// A section's content: its grids top down, each under its heading when it has one (a
  /// folded entry's kind).
  private func groups(_ groups: [AuditDetail.Group]) -> NSView {
    let column = NSStackView()
    column.orientation = .vertical
    column.alignment = .leading
    column.spacing = 6
    for (index, group) in groups.enumerated() {
      var views: [NSView] = []
      if let heading = group.heading { views.append(text(heading)) }
      if let grid = fields(group.fields) { views.append(grid) }
      for view in views {
        column.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
      }
      if let last = views.last, index < groups.count - 1 { column.setCustomSpacing(12, after: last) }
    }
    return column
  }

  /// One row a field: the name, right-aligned and secondary, then the value, which wraps (a
  /// long token, such as a path or a hash, breaks within itself) to the panel's width, in a
  /// monospaced font when it is long. Nil when there are none.
  private func fields(_ fields: [AuditDetail.Field]) -> NSView? {
    let rows: [[NSView]] = fields.map { field in
      let name = suitePaneLabel(field.label, color: .secondaryLabelColor, cut: .byTruncatingMiddle)
      name.font = AuditLook.body
      name.alignment = .right
      name.toolTip = field.label
      name.setContentCompressionResistancePriority(.init(1), for: .horizontal)
      let value = SuitePaneWrappingLabel(field.value, selectable: true)
      value.font = field.isMonospaced ? AuditLook.monospaced : AuditLook.body
      return [name, value]
    }
    guard !rows.isEmpty else { return nil }
    let grid = NSGridView(views: rows)
    grid.translatesAutoresizingMaskIntoConstraints = false
    grid.columnSpacing = 12
    grid.rowSpacing = 6
    grid.rowAlignment = .firstBaseline
    let names = grid.column(at: 0)
    names.width = Self.nameWidth
    names.xPlacement = .trailing
    grid.column(at: 1).xPlacement = .fill
    for index in 0..<grid.numberOfRows {
      grid.cell(atColumnIndex: 0, rowIndex: index).contentView?.widthAnchor
        .constraint(lessThanOrEqualToConstant: Self.nameWidth).isActive = true
    }
    return grid
  }

  /// A wrapping, selectable line of the detail.
  private func text(
    _ words: String, font: NSFont = AuditLook.body, color: NSColor = .labelColor
  ) -> NSTextField {
    let label = SuitePaneWrappingLabel(words, selectable: true)
    label.font = font
    label.textColor = color
    return label
  }
}

/// The detail's document: flipped, so it starts at the top.
@MainActor
private final class AuditDetailDocument: NSView {
  override var isFlipped: Bool { true }
}
