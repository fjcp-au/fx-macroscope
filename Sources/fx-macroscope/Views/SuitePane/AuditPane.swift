import AppKit
import MacroHarness
import MacsModel
import MacsShared

/// The Audit trail in AppKit (item 113360; the audit log's view since step F): the
/// header with where history starts, the spinner and the presets; the red banner when the
/// log looks altered; the deleted-anchor strip; the notices; the filter bar; then the rows
/// newest first (scopekit's `AuditTrailRows`) over the selected row's detail. The rows above
/// the seen mark the trail opened with carry an accent dot for this visit, and no text in
/// the trail is bold (tour finding 67). `AuditPaneView` is its
/// SwiftUI wrapper.
@MainActor
final class AuditPane: SuitePaneFill {
  private let model: AppModel
  /// The window it shows in: its reads and actions run within it (`AppModel.within`).
  private let macroWindow: MacroWindow
  private var isTornDown = false

  private let header = SuitePaneHeaderView(
    symbol: SidebarSymbols.audit, title: AuditSidebarRow.title)
  private let history = suitePaneLabel(color: .secondaryLabelColor)
  private let spinner = NSProgressIndicator()
  private let presets = AuditPresetBar()
  let banner: AuditAlteredBanner
  private let anchor = SuitePaneStrip(
    fill: .systemOrange, inset: NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 12))
  private let startAnchor = SuitePaneButton(
    "Start a New Anchor", help: "Saves the anchor held now, and checks the log from here on",
    small: false)
  private var anchorShown: Bool?
  private let notices = SuitePaneStrip(
    fill: .clear, inset: NSEdgeInsets(top: 6, left: 12, bottom: 6, right: 12))
  private var noticesShown: [String]?
  let filterBar: AuditFilterBar
  private let list: AuditTrailList
  private let detail: AuditEntryDetail
  private let detailSlot = SuitePaneSlot()
  private let noSelection = SuitePaneNotice(
    title: "No entry selected", symbol: SidebarSymbols.audit,
    text: "Select an entry to see its detail.")
  private lazy var split = SuitePaneSplit(top: self.list, bottom: self.detailSlot, idealTop: 300)

  init(model: AppModel, window: MacroWindow? = nil) {
    self.model = model
    let window = window ?? model.macroWindow
    macroWindow = window
    banner = AuditAlteredBanner(model: model, window: window)
    filterBar = AuditFilterBar(model: model, window: window)
    list = AuditTrailList(model: model, window: window)
    detail = AuditEntryDetail(model: model, window: window)
    super.init(fill: ColumnsBackground.color)
    build()
    paneObserve({ [weak self] in self?.isTornDown ?? true }) { [weak self] in self?.apply() }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  private func build() {
    // A hint only: whoever deletes the log can write this too.
    history.setContentCompressionResistancePriority(.init(200), for: .horizontal)
    header.info.addArrangedSubview(history)
    spinner.style = .spinning
    spinner.controlSize = .mini
    spinner.isDisplayedWhenStopped = false
    spinner.setContentHuggingPriority(.required, for: .horizontal)
    header.actions.addArrangedSubview(spinner)
    presets.onPick = { [weak self] preset in
      guard let self else { return }
      here { model.showAuditPreset(preset) }
    }
    header.actions.addArrangedSubview(presets)
    startAnchor.onPress = { [weak self] in self?.model.startAuditAnchorAgain() }
    let column = suitePaneColumn(
      [header, PaneSeparator(), banner, anchor, notices, filterBar, PaneSeparator(), split],
      fill: split)
    suitePanePin(column, in: self)
    setAccessibilityElement(true)
    setAccessibilityRole(.group)
    setAccessibilityLabel(AuditSidebarRow.title)
  }

  /// Whether the column is a tab's (D5): the tab names it, so the header keeps its
  /// actions only.
  func place(inTab: Bool) {
    header.place(inTab: inTab)
  }

  /// Stops following the model: the SwiftUI wrapper calls it as it goes.
  func tearDown() {
    isTornDown = true
  }

  /// Runs `body` within this pane's window.
  @discardableResult
  private func here<Result>(_ body: () throws -> Result) rethrows -> Result {
    try model.within(macroWindow, body)
  }

  /// Shows the trail, read through Observation, so it runs again on a change.
  private func apply() { here { applyHere() } }

  private func applyHere() {
    let audit = model.audit
    let day = audit.chain?.firstKept?.day ?? ""
    history.isHidden = day.isEmpty
    history.stringValue = day.isEmpty ? "" : "History starts after \(day)"
    if audit.isLoading { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
    presets.show(model.shownAuditPreset)
    banner.refresh()
    showAnchor(model.isAuditAnchorMissing)
    showNotices(model.auditNotices)
    filterBar.refresh()

    let rows = model.auditRows
    let footer: AuditTrailList.Footer =
      audit.canLoadMore
      ? .loadMore : (audit.hasSnapshot && rows.isEmpty && !audit.isLoading) ? .empty : .none
    list.show(
      rows.map { AuditTrailList.Item(row: $0, isNew: model.isAuditRowNew($0)) },
      footer: footer, selected: macroWindow.selectedAuditSeq)
    if let row = model.auditRow(macroWindow.selectedAuditSeq) {
      detail.show(row)
      detailSlot.show(detail)
    } else {
      detailSlot.show(noSelection)
    }
  }

  /// The anchor's file was deleted after a save: said until the human starts it again. The
  /// button sits under the words, so a narrow panel wraps them rather than clipping either.
  private func showAnchor(_ missing: Bool) {
    guard missing != anchorShown else { return }
    anchorShown = missing
    guard missing else {
      anchor.show([])
      return
    }
    let words = SuitePaneStrip.line(
      NSAttributedString.suiteLine(
        AuditPaneView.anchorMissingText, symbol: "exclamationmark.triangle.fill",
        color: .white, font: AuditLook.body))
    anchor.show([words, startAnchor])
  }

  /// The log left unchecked, the refusal of the latest request, and any trouble with the
  /// session or the anchor, as they are (`AppModel.auditNotices`).
  private func showNotices(_ lines: [String]) {
    guard lines != noticesShown else { return }
    noticesShown = lines
    notices.show(
      lines.map {
        SuitePaneStrip.line(
          NSAttributedString.suiteLine(
            $0, symbol: "exclamationmark.circle", color: .systemOrange, font: AuditLook.body))
      })
  }
}

/// The presets, a small menu in the header (scopekit's `AuditPreset`): each shows the trail
/// through `AuditSession.show(_:)`; the one whose filter is shown is marked. A menu, not
/// segments: five segments can't fit a narrow panel.
@MainActor
final class AuditPresetBar: NSPopUpButton {
  var onPick: ((AuditPreset) -> Void)?

  init() {
    super.init(frame: .zero, pullsDown: false)
    translatesAutoresizingMaskIntoConstraints = false
    isBordered = false
    controlSize = .small
    font = .systemFont(ofSize: NSFont.systemFontSize(for: .small))
    addItems(withTitles: AuditPreset.allCases.map(\.title))
    target = self
    action = #selector(picked)
    toolTip = "Show a preset set of entries"
    setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
    setContentHuggingPriority(.required, for: .horizontal)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  /// Marks the preset shown; none when the filter is no preset's.
  func show(_ preset: AuditPreset?) {
    let index = preset.flatMap { AuditPreset.allCases.firstIndex(of: $0) } ?? -1
    if indexOfSelectedItem != index { selectItem(at: index) }
  }

  @objc private func picked() {
    let index = indexOfSelectedItem
    guard AuditPreset.allCases.indices.contains(index) else { return }
    onPick?(AuditPreset.allCases[index])
  }
}

/// The red banner: the anchor raised an alarm, or the harness's own chain check failed. It
/// names the seqs, and each alarm's words; accepting the log as it is now starts the anchor
/// again (a chain the harness itself says is broken keeps the banner up). Every line wraps,
/// and the button sits on its own row, so a narrow panel clips nothing. Hidden while the
/// log looks whole.
@MainActor
final class AuditAlteredBanner: NSView {
  private let model: AppModel
  private let macroWindow: MacroWindow?
  private let strip = SuitePaneStrip(
    fill: .systemRed, inset: NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 12))
  private let accept = SuitePaneButton(
    "Accept the log as it is now",
    help: "Clears the alarms and starts the anchor again from the latest chain", small: false)
  private var shown: Key?

  private struct Key: Equatable {
    var altered: Bool
    var seqs: [Int]
    var messages: [String]
    var chainFailed: Bool
  }

  init(model: AppModel, window: MacroWindow? = nil) {
    self.model = model
    macroWindow = window
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false
    suitePanePin(strip, in: self)
    accept.onPress = { [weak self] in
      guard let self else { return }
      model.within(macroWindow) { model.acceptAuditLog() }
    }
    isHidden = true
    refresh()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  /// Shows the alarms held now; rebuilt only when they change.
  func refresh() {
    let key = Key(
      altered: model.isAuditAltered, seqs: model.auditAlteredSeqs,
      messages: model.auditAlarms.map(\.message), chainFailed: model.audit.chain?.ok == false)
    guard key != shown else { return }
    shown = key
    isHidden = !key.altered
    guard key.altered else {
      strip.show([])
      return
    }
    let body = AuditLook.body
    let at = key.seqs.isEmpty ? "" : " at seq " + key.seqs.map(String.init).joined(separator: ", ")
    let title = NSMutableAttributedString(
      attributedString: NSAttributedString.suiteSymbol(
        "exclamationmark.octagon.fill", color: .white, font: body))
    title.append(NSAttributedString(string: " ", attributes: [.font: body]))
    title.append(
      NSAttributedString.suiteLine(AuditPaneView.alteredTitle, color: .white, font: body))
    title.append(NSAttributedString.suiteLine(at, color: .white, font: body))
    var lines: [NSView] = [SuitePaneStrip.line(title)]
    lines += key.messages.map {
      // The callout the SwiftUI banner's messages had.
      SuitePaneStrip.line(NSAttributedString.suiteLine($0, color: .white, font: PaneChrome.font))
    }
    if key.chainFailed {
      lines.append(
        SuitePaneStrip.line(
          NSAttributedString.suiteLine(
            "The harness's own check of the chain failed.", color: .white,
            font: PaneChrome.font)))
    }
    if !key.messages.isEmpty { lines.append(accept) }
    strip.show(lines)
  }
}

/// The filter bar, one slim row (backlog 20261124114728, fewer drop-downs): one Filter menu
/// holding a submenu of toggles for each list field and the sandboxed choice, applied as
/// each is picked; a clock button whose popover holds the time range; the search field; and
/// Clear. The search and the times apply on Return, and the times when the popover closes;
/// each apply sends the new filter (the follow and the newest page are asked for again).
@MainActor
final class AuditFilterBar: NSView, NSSearchFieldDelegate, NSPopoverDelegate {
  private let model: AppModel
  private let macroWindow: MacroWindow?
  private var draft = AuditFilter()
  private var shown: AuditFilter?
  private let filterButton = NSButton()
  private let clock = SuitePaneButton(symbol: "clock", help: "Since and until")
  private let search = NSSearchField()
  private let clear = SuitePaneButton(symbol: "xmark.circle", help: "Clear the filter: show everything")
  let since = NSTextField()
  let until = NSTextField()
  private(set) lazy var popover = self.makePopover()

  init(model: AppModel, window: MacroWindow? = nil) {
    self.model = model
    macroWindow = window
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false
    build()
    refresh()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  private func build() {
    let small = NSFont.systemFont(ofSize: NSFont.systemFontSize(for: .small))
    filterButton.isBordered = false
    filterButton.controlSize = .small
    filterButton.font = small
    filterButton.image = NSImage(
      systemSymbolName: "line.3.horizontal.decrease.circle", accessibilityDescription: nil)
    filterButton.imagePosition = .imageLeading
    filterButton.target = self
    filterButton.action = #selector(showMenu)
    filterButton.toolTip =
      "Show only the entries with these agents, microspaces, kinds, categories, outcomes or sandboxing"
    filterButton.setContentCompressionResistancePriority(.required, for: .horizontal)
    filterButton.setContentHuggingPriority(.required, for: .horizontal)

    clock.setAccessibilityLabel("Since and until")
    clock.onPress = { [weak self] in self?.toggleTimes() }
    clear.setAccessibilityLabel("Clear")
    clear.onPress = { [weak self] in self?.clearAll() }

    search.placeholderString = "Search"
    search.controlSize = .small
    search.font = small
    search.sendsWholeSearchString = true
    search.sendsSearchStringImmediately = false
    search.target = self
    search.action = #selector(apply)
    search.delegate = self
    search.setContentHuggingPriority(.init(1), for: .horizontal)
    search.setContentCompressionResistancePriority(.init(200), for: .horizontal)
    search.widthAnchor.constraint(greaterThanOrEqualToConstant: 60).isActive = true

    for (field, title, example) in [
      (since, "Since", "2026-11-22 00:00:00+11:00"), (until, "Until", "2026-11-23 00:00:00+11:00"),
    ] {
      field.placeholderString = title
      field.toolTip = "An offset date-time, e.g. \(example)"
      field.bezelStyle = .roundedBezel
      field.controlSize = .small
      field.font = small
      field.target = self
      field.action = #selector(apply)
      field.delegate = self
    }

    let row = NSStackView(views: [filterButton, clock, search, clear])
    row.orientation = .horizontal
    row.spacing = 6
    row.edgeInsets = NSEdgeInsets(top: 4, left: 8, bottom: 4, right: 8)
    suitePanePin(row, in: self)
  }

  /// "Filter", with how many choices are made in its menu.
  static func filterTitle(_ filter: AuditFilter) -> String {
    let count =
      filter.agents.count + filter.microspaces.count + filter.kinds.count
      + filter.categories.count + filter.outcomes.count + (filter.sandboxed == nil ? 0 : 1)
    return count == 0 ? "Filter" : "Filter (\(count))"
  }

  /// The Filter button's title, for the tests.
  var filterButtonTitle: String { filterButton.title }

  /// Follows the filter shown (a preset changed it: the draft follows), and redraws.
  func refresh() {
    let filter = model.audit.filter
    if filter != shown {
      shown = filter
      draft = filter
      since.stringValue = filter.since ?? ""
      until.stringValue = filter.until ?? ""
      search.stringValue = filter.text ?? ""
    }
    updateLooks()
  }

  private func updateLooks() {
    filterButton.title = Self.filterTitle(draft)
    clock.contentTintColor =
      since.stringValue.isEmpty && until.stringValue.isEmpty
      ? .secondaryLabelColor : StandardBlue.nsColor
    clear.isEnabled = !(model.audit.filter.isEmpty && built.isEmpty)
  }

  func controlTextDidChange(_ obj: Notification) { updateLooks() }

  /// Changes the draft and applies it at once (a choice in the Filter menu).
  private func change(_ edit: (inout AuditFilter) -> Void) {
    var next = draft
    edit(&next)
    draft = next
    let filter = withFields(next)
    model.within(macroWindow) { model.showAudit(filter) }
    updateLooks()
  }

  /// The draft with the text fields in.
  private var built: AuditFilter { withFields(draft) }

  /// A filter with the text fields in.
  private func withFields(_ choices: AuditFilter) -> AuditFilter {
    var filter = choices
    filter.since = since.stringValue.trimmed
    filter.until = until.stringValue.trimmed
    filter.text = search.stringValue.trimmed
    return filter
  }

  @objc private func apply() {
    let filter = built
    model.within(macroWindow) { model.showAudit(filter) }
    updateLooks()
  }

  private func clearAll() {
    draft = AuditFilter()
    since.stringValue = ""
    until.stringValue = ""
    search.stringValue = ""
    apply()
  }

  // MARK: The time range, in the clock's popover

  private func makePopover() -> NSPopover {
    let stack = NSStackView(views: [since, until])
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 6
    stack.edgeInsets = NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
    for field in [since, until] { field.widthAnchor.constraint(equalToConstant: 220).isActive = true }
    let controller = NSViewController()
    controller.view = stack
    // The stack starts with no frame: the popover takes the size its fields need.
    controller.preferredContentSize = stack.fittingSize
    let popover = NSPopover()
    popover.behavior = .transient
    popover.contentViewController = controller
    popover.delegate = self
    return popover
  }

  private func toggleTimes() {
    if popover.isShown {
      popover.performClose(nil)
    } else {
      popover.show(
        relativeTo: clock.bounds, of: clock, preferredEdge: clock.isFlipped ? .maxY : .minY)
    }
  }

  /// The popover closed: its times apply, if they changed anything.
  func popoverDidClose(_ notification: Notification) {
    if built != model.audit.filter { apply() }
  }

  // MARK: The Filter menu

  @objc private func showMenu() {
    let y = filterButton.isFlipped ? filterButton.bounds.maxY + 2 : -2
    _ = menu().popUp(positioning: nil, at: NSPoint(x: 0, y: y), in: filterButton)
  }

  /// The menu, built as it opens from the entries held and the draft.
  func menu() -> NSMenu {
    let options = AuditFilterOptions(entries: model.audit.entries, filter: model.audit.filter)
    let menu = NSMenu()
    menu.addItem(choices("Agents", options.agents, \.agents))
    menu.addItem(
      choices("Microspaces", options.microspaces, \.microspaces) {
        URL(fileURLWithPath: $0).lastPathComponent
      })
    menu.addItem(choices("Kinds", options.kinds, \.kinds))
    menu.addItem(choices("Categories", options.categories, \.categories))
    menu.addItem(choices("Outcomes", options.outcomes, \.outcomes))
    menu.addItem(.separator())
    let heading = NSMenuItem(title: "Sandboxed", action: nil, keyEquivalent: "")
    heading.isEnabled = false
    menu.addItem(heading)
    let sandboxing: [(String, Bool?)] = [("Any", nil), ("Sandboxed", true), ("Unsandboxed", false)]
    for (title, value) in sandboxing {
      let item = AuditMenuItem(title) { [weak self] in self?.change { $0.sandboxed = value } }
      item.state = draft.sandboxed == value ? .on : .off
      item.indentationLevel = 1
      menu.addItem(item)
    }
    return menu
  }

  /// A submenu of toggles for one list field; its title counts what is chosen.
  private func choices(
    _ title: String, _ values: [String], _ field: WritableKeyPath<AuditFilter, [String]>,
    label: (String) -> String = { $0 }
  ) -> NSMenuItem {
    let chosen = draft[keyPath: field]
    let item = NSMenuItem(
      title: chosen.isEmpty ? title : "\(title) (\(chosen.count))", action: nil,
      keyEquivalent: "")
    let submenu = NSMenu()
    if values.isEmpty {
      let none = NSMenuItem(title: "None yet", action: nil, keyEquivalent: "")
      none.isEnabled = false
      submenu.addItem(none)
    }
    for value in values {
      let on = chosen.contains(value)
      let toggle = AuditMenuItem(label(value)) { [weak self] in
        self?.change { filter in
          filter[keyPath: field].removeAll { $0 == value }
          if !on { filter[keyPath: field].append(value) }
        }
      }
      toggle.state = on ? .on : .off
      submenu.addItem(toggle)
    }
    item.submenu = submenu
    return item
  }
}

/// A menu item that runs a closure when picked.
@MainActor
final class AuditMenuItem: NSMenuItem {
  private let onPick: () -> Void

  init(_ title: String, onPick: @escaping () -> Void) {
    self.onPick = onPick
    super.init(title: title, action: #selector(AuditMenuItem.pick), keyEquivalent: "")
    target = self
  }

  @available(*, unavailable)
  required init(coder: NSCoder) { fatalError("init(coder:) is not used") }

  @objc private func pick() { onPick() }
}

extension String {
  /// The text without surrounding white space; nil when nothing is left.
  fileprivate var trimmed: String? {
    let text = trimmingCharacters(in: .whitespacesAndNewlines)
    return text.isEmpty ? nil : text
  }
}
