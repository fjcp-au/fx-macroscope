import AppKit
import FXLog
import MacroHarness
import MacsModel
import MacsShared
import MacsSharedCore
import MacsTerminal
import Observation
import QuartzCore
import os
import SwiftUI
import Symbols

private let listLog = FXLog.Logger(category: "list")

/// Column 1 (macs-3, fx-agents-arch's Finder look design, "Column 1"): the root's tree as
/// Finder's list view draws it, an `NSOutlineView` in plain style with alternating rows.
///
/// - **Rows:** `AppModel.listItems`, nested by `ListNode.tree`; a row's children are listed
///   only while it is open, so every row with children is shown expanded.
/// - **Columns:** Name (Finder's icon or the sidebar's symbol, the name, its marks, then an
///   agent's progress bar by the cell's edge, item 074815), then State, Progress, Working In, Provider, Model, Last Active and Kind (`ListColumn`), all shown. Name stays
///   first; the others can be dragged to a new place (`mayMove`). Widths and order are saved
///   per macrospace (`columnsName(for:)`). The list scrolls sideways when they don't fit, and
///   a gutter after the last column keeps its divider inside the list (item 003908).
/// - **Keys:** type-select, Space included (Quick Look is gone, 153440); ← and → close and
///   open (⌥: every level); Return renames; a double-click opens, as File › Open in
///   Navigation Panel (⌘↓) does for a folder; File › Move to Bin (⌘⌫) moves to the Bin (the menu owns those keys, 073438).
/// - **Drags:** every row carries its item (`ListDragItem`), a file or folder its file URL, a
///   folder agent its package's; outside the app the Finder's operations, none while an
///   agent carried is working, with a popover by its row when the drag ends (macs-10,
///   `AppModel+DragSource`). Folders dropped on the list are handled as before
///   (`WindowManager.handleDrop`). A drag near the list's top or bottom, or over its
///   headings, scrolls it (`ListDragScroll`, item 134109).
@MainActor
final class ListNavigatorController: NSViewController, NSOutlineViewDataSource, NSOutlineViewDelegate,
  NSTextFieldDelegate, NSMenuDelegate
{
  let model: AppModel
  let manager: WindowManager
  /// The window this list belongs to (macs-19): every read of the model and every
  /// callback runs within it (`here`), whichever window is active.
  let macroWindow: MacroWindow
  let outline = ListOutlineView()
  /// What the list and its headings take drags of: the Finder's files, and the list's own
  /// rows (`ListDragItem`), so a drag of a row with no file still scrolls it (item 134109).
  static let dragTypes: [NSPasteboard.PasteboardType] = [.fileURL, ListDragItem.type]
  private(set) var roots: [ListNode] = []
  /// The rows' ids and depths as last drawn: a change is applied as a diff, else only the
  /// Name cells are redrawn.
  private var shape: [String] = []
  /// Whether each row had a chevron when last applied, by id: the outline keeps a row's
  /// expandability until the row is reloaded, so a change that leaves the shape alone (an
  /// agent's first shell, its shells gone at a restart; item 102437) reloads that row.
  private var expandable: [AnyHashable: Bool] = [:]
  /// What the Name, State and Working In cells of each row with a view last showed, by id
  /// (144653): a pass that keeps the shape redraws only the rows whose cells would change.
  private var drawn: [AnyHashable: DrawnRow] = [:]
  /// The rows the last pass redrew (the tests').
  private(set) var redrawnRows = IndexSet()
  /// The passes so far (the tests').
  private(set) var passCount = 0
  /// When `track()` last finished applying the model: the next pass waits for the model's
  /// `sidebarRebuildGap` after it (144653), so a pass longer than the gap still leaves the
  /// main thread the gap free.
  private var lastTrack: ContinuousClock.Instant?
  /// A pass is waiting for the gap's end.
  private var trackPending = false
  /// The outline is being brought in step with the model: its callbacks don't write back.
  private var applying = false
  /// The row standing in for a selection the list doesn't show (`sidebarStandIn`): a
  /// closed Services group for its service, the macrospace row for its closed group.
  private var standIn: AnyHashable?
  /// Escape was pressed in the rename field.
  private var renameCancelled = false
  private let rowMenu = NSMenu()
  /// The clip view's width when the last column last filled it; 0 before the first fill.
  private var clipWidth: CGFloat = 0
  /// The filler's width is being set by `fillWidth`: its resize isn't a person's.
  private var fillingLast = false
  /// The column that filled the list at the last fill (044147), to see a move change it.
  private weak var lastFiller: NSTableColumn?
  /// `settleColumns` is moving columns by code: no refill for it.
  private var settling = false
  /// Keeps a click on another row from taking the keyboard (item 20261130022949).
  private var clickFocus: ListClickFocus?
  /// The kinds of the files the list has shown, read once per path for its life.
  let fileKinds = FileKinds()
  /// The rows of the drag going on now (macs-10); empty between drags.
  private(set) var draggedNodes: [ListNode] = []
  /// The popover saying why a drag out was refused, while it shows.
  private(set) var dragRefusal: NSPopover?
  /// The row a drop on disk is over now, and the folder it goes into (macs-11); nil over
  /// blank space, which the window's own drop handles.
  private var pendingDrop: (node: ListNode, folder: URL)?

  /// Where the outline saves its columns' widths and order: a macrospace's list adds its
  /// key (`columnsName(for:)`).
  static let autosaveName = ColumnAutosave.list
  /// Every row's height (24 since 1 Dec, item 20261201002827; 22 before): the cells centre
  /// their icons and text in it.
  static let rowHeight: CGFloat = 24
  /// A test's own autosave name; nil for the app's lists, which save per macrospace.
  private let columnsName: String?

  /// The autosave name of `model`'s list: each macrospace keeps its own widths and order
  /// (tour finding 89), the "(no macrospace)" window too. Nil for a window with neither
  /// yet (a new window, before it opens one): its columns are the defaults, unsaved.
  static func columnsName(for model: AppModel) -> String? {
    ColumnAutosave.name(autosaveName, for: model)
  }

  init(model: AppModel, manager: WindowManager, window: MacroWindow? = nil, columnsName: String? = nil) {
    self.model = model
    self.manager = manager
    self.macroWindow = window ?? model.macroWindow
    self.columnsName = columnsName
    super.init(nibName: nil, bundle: nil)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  override func loadView() {
    for column in ListColumn.allCases {
      let tableColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(column.rawValue))
      tableColumn.title = column.title
      // Last Active and Kind open wide enough for their words; a saved width still wins.
      tableColumn.width = Self.openingWidth(of: column)
      tableColumn.minWidth = column == .name ? 120 : 24
      tableColumn.resizingMask = .userResizingMask
      outline.addTableColumn(tableColumn)
      if column == .name {
        outline.outlineTableColumn = tableColumn
      }
    }
    outline.style = .plain
    outline.usesAlternatingRowBackgroundColors = true
    outline.rowHeight = Self.rowHeight
    outline.indentationPerLevel = ListOutlineView.indent
    // No squeezing (item 232611): a widened column widens the list, which scrolls sideways;
    // The last column alone follows the list's width (`fillWidth`); Name keeps the human's width (044147).
    outline.columnAutoresizingStyle = .noColumnAutoresizing
    outline.allowsMultipleSelection = true
    outline.allowsTypeSelect = true
    outline.allowsColumnReordering = true
    outline.autoresizesOutlineColumn = false
    outline.dataSource = self
    outline.delegate = self
    outline.target = self
    outline.action = #selector(clicked)
    outline.doubleAction = #selector(doubleClicked)
    outline.keyHandler = { [weak self] event in self?.handleKey(event) ?? false }
    outline.pasteRows = { [weak self] move in self?.pasteRows(move: move) }
    outline.canPasteRows = { [weak self] in self?.canPasteRows ?? false }
    outline.registerForDraggedTypes(Self.dragTypes)
    applyColumnsName()

    var headerFrame = outline.headerView?.frame ?? .zero
    headerFrame.size.height = ListHeaderView.height
    let header = ListHeaderView(frame: headerFrame)
    header.fit = { [weak self] column, all in self?.fit(column, all: all) }
    header.registerForDraggedTypes(Self.dragTypes)
    outline.headerView = header
    rowMenu.delegate = self
    rowMenu.autoenablesItems = false
    outline.menu = rowMenu

    let scroll = NSScrollView()
    scroll.documentView = outline
    scroll.hasVerticalScroller = true
    scroll.hasHorizontalScroller = true
    scroll.autohidesScrollers = true
    scroll.drawsBackground = false
    scroll.contentView.postsFrameChangedNotifications = true
    NotificationCenter.default.addObserver(
      self, selector: #selector(clipResized(_:)), name: NSView.frameDidChangeNotification,
      object: scroll.contentView)
    view = Self.stack(scroll, above: foot)
    clickFocus = ListClickFocus(outline: outline)
    track()
  }

  /// Column 1's foot: the path bar and the status strip (fl-macs-4), always shown. A path
  /// bar name's right-click menu is its row's (finding 100).
  private(set) lazy var foot: ListFootView = {
    let foot = ListFootView(model: model, window: macroWindow)
    foot.pathBar.fillMenu = { [weak self] part, menu in self?.fillPathMenu(menu, part) }
    return foot
  }()

  /// The list over its foot: the list takes the height the foot leaves.
  static func stack(_ list: NSView, above foot: NSView) -> NSView {
    let container = NSView()
    for part in [list, foot] {
      part.translatesAutoresizingMaskIntoConstraints = false
      container.addSubview(part)
    }
    foot.setContentHuggingPriority(.required, for: .vertical)
    foot.setContentCompressionResistancePriority(.required, for: .vertical)
    // The column's width rules: the foot shrinks its path and its bars to fit, never widens it.
    foot.setContentHuggingPriority(.fittingSizeCompression, for: .horizontal)
    foot.setContentCompressionResistancePriority(.fittingSizeCompression, for: .horizontal)
    NSLayoutConstraint.activate([
      list.topAnchor.constraint(equalTo: container.topAnchor),
      list.leadingAnchor.constraint(equalTo: container.leadingAnchor),
      list.trailingAnchor.constraint(equalTo: container.trailingAnchor),
      list.bottomAnchor.constraint(equalTo: foot.topAnchor),
      foot.leadingAnchor.constraint(equalTo: container.leadingAnchor),
      foot.trailingAnchor.constraint(equalTo: container.trailingAnchor),
      foot.bottomAnchor.constraint(equalTo: container.bottomAnchor),
    ])
    return container
  }

  // MARK: Keeping in step with the model

  /// Applies the model's rows, selection and rename, and again whenever what they read
  /// changes.
  func track() {
    // Timed on a clock that stops while the Mac sleeps, so a pass spanning a sleep isn't logged as
    // minutes long (175721).
    let causes = passCauses()
    let start = SuspendingClock.now
    let signpost = Responsiveness.signposter.beginInterval("list pass")
    defer { Responsiveness.signposter.endInterval("list pass", signpost) }
    passCount += 1
    WorkCounts.listPasses += 1
    watchActivity()
    // The pass looks at every row, so it has seen every move to here.
    seenActivity = model.store.activityRevision
    // The rows are read untracked, and `sidebarRevision` is watched in their place (115939):
    // a change to a row field the sidebar doesn't show starts no pass.
    withObservationTracking {
      _ = model.store.sidebarRevision
      model.store.untracked { refresh() }
    } onChange: { [weak self] in
      Task { @MainActor in self?.scheduleTrack() }
    }
    lastTrack = ContinuousClock.now
    lastPassCost = start.duration(to: SuspendingClock.now)
    passes.note(lastPassCost, at: start, causes: causes)
  }

  /// Whether the next change of a session's last output is awaited (`watchActivity`).
  private var watchingActivity = false
  /// The store's `activityRevision` as this list last saw it: each window's list keeps its own.
  private var seenActivity = 0

  /// A line of output moves a row's cog (`kick`), and nothing else of the row. The pass reads
  /// last outputs unwatched, so this watches them apart, and each change redraws the Name
  /// and State cells of the sessions' rows alone (140642), where a pass looked at every row.
  private func watchActivity() {
    guard !watchingActivity else { return }
    watchingActivity = true
    withObservationTracking {
      _ = model.store.activityRevision
    } onChange: { [weak self] in
      Task { @MainActor in self?.activityMoved() }
    }
  }

  private func activityMoved() {
    watchingActivity = false
    // Watched again first, so a change while the rows are redrawn is not missed.
    watchActivity()
    let moved = model.store.activityMoved(since: seenActivity)
    seenActivity = model.store.activityRevision
    guard !moved.isEmpty, outline.currentEditor() == nil else { return }
    here { redrawActivity(of: moved) }
  }

  private func redrawActivity(of moved: Set<Session.ID>) {
    var rows = IndexSet()
    for row in 0..<outline.numberOfRows {
      guard outline.rowView(atRow: row, makeIfNecessary: false) != nil, let node = node(atRow: row) else { continue }
      let session: Session.ID?
      switch node.item.kind {
      case .session(let id): session = id
      case .fileAgent(let place): session = model.liveAgent(of: place)?.id
      default: session = nil
      }
      guard let session, moved.contains(session) else { continue }
      WorkCounts.listRowLooksRead += 1
      let shown = drawnRow(of: node.item)
      if drawn[node.item.id] != shown {
        drawn[node.item.id] = shown
        rows.insert(row)
      }
    }
    WorkCounts.listRowsReloaded += rows.count
    redrawnRows = rows
    let columns = IndexSet(
      [ListColumn.name, .state].map { outline.column(withIdentifier: NSUserInterfaceItemIdentifier($0.rawValue)) }
        .filter { $0 >= 0 })
    guard !rows.isEmpty, !columns.isEmpty else { return }
    applying = true
    defer { applying = false }
    outline.reloadData(forRowIndexes: rows, columnIndexes: columns)
    applySelection(model.selectedRowIDs)
  }

  /// What this pass saw change since the last (175721): Observation's `onChange` doesn't say
  /// which value started it, so the values `track()` watches or `refresh()` reads are compared
  /// with the last pass's (`ListPassSnapshot`). A pass with none changed counts as `none`.
  private var lastSnapshot: ListPassSnapshot?
  private func passCauses() -> [String]? {
    // Worked out only when the log is at debug or below (140642): the snapshot reads every
    // session's mail, reminders and shells, and the minute's line is its only reader. Else
    // the pass names no cause, and the line leaves them out.
    guard let sink = LogCenter.sink, sink.level <= .debug else {
      lastSnapshot = nil
      return nil
    }
    let snapshot = currentSnapshot()
    defer { lastSnapshot = snapshot }
    guard let last = lastSnapshot else { return ["first"] }
    return snapshot.changes(from: last)
  }

  private func currentSnapshot() -> ListPassSnapshot {
    var mail: Set<UUID> = []
    var reminders: Set<UUID> = []
    var shells: Set<UUID> = []
    for session in model.store.sessions {
      if model.mail.isMarked(session.id) { mail.insert(session.id) }
      if session.kind == .microAgent && model.hasReminders(stamp: session.stamp) { reminders.insert(session.id) }
      if model.shells(of: session.id)?.hasRunningShell ?? false { shells.insert(session.id) }
    }
    return ListPassSnapshot(
      sidebarRevision: model.store.sidebarRevision, idleTick: model.store.idleTickForLog,
      selection: model.sidebarSelection, mailMarks: mail, reminders: reminders, runningShells: shells)
  }

  /// How long the last pass took: the next waits longer for a costly one (092456).
  private var lastPassCost: Duration = .zero

  /// The wait between passes: the model's gap, and never less than `passLoad` times the
  /// last pass's cost, so the passes take at most 1 / (1 + passLoad) of the main thread's time
  /// (092456: an 80 ms pass every 100 ms was 45% of a core). No gap (the tests') means none.
  /// While the app is strained (a hang in the last `strainWindow`, or the Mac's thermal state
  /// serious or worse) the gap doubles (042033).
  static func gap(base: Duration, lastPass: Duration, strained: Bool = false) -> Duration {
    guard base > .zero else { return .zero }
    let gap = max(base, lastPass * passLoad)
    return strained ? gap * 2 : gap
  }

  static let strainWindow: Duration = .seconds(5)

  /// Whether the passes should space out now.
  static func isStrained(lastHang: SuspendingClock.Instant?, now: SuspendingClock.Instant, thermal: ProcessInfo.ThermalState) -> Bool {
    if thermal == .serious || thermal == .critical { return true }
    guard let lastHang else { return false }
    return lastHang.duration(to: now) <= strainWindow
  }

  /// Idle time left for each unit of a pass's cost.
  static let passLoad = 3

  /// The passes' count and cost over each minute, logged when busy (144653).
  private var passes = ListPassStats()

  /// The next pass, no sooner than `sidebarRebuildGap` after the last one's end (144653): a burst of
  /// the model's changes (a harness's tree, its agents' states) is applied once, at the gap's
  /// end, as the model then is. With no gap (the tests'), at once.
  private func scheduleTrack() {
    guard !trackPending else { return }
    let strained = Self.isStrained(
      lastHang: MainThreadWatchdog.shared.lastHang, now: .now, thermal: ProcessInfo.processInfo.thermalState)
    let gap = Self.gap(base: model.sidebarRebuildGap, lastPass: lastPassCost, strained: strained)
    let due = (lastTrack ?? .now) + gap
    guard gap > .zero, due > .now else { return track() }
    trackPending = true
    Task { @MainActor [weak self] in
      try? await Task.sleep(until: due, clock: .continuous)
      guard let self else { return }
      trackPending = false
      track()
    }
  }

  /// Brings the outline in step: applies the rows' change of shape as a diff (the scroll,
  /// type-select and selection survive), else redraws the Name cells; then the selection
  /// and the rename.
  func refresh() {
    here { refreshHere() }
  }

  /// Runs `body` within this list's window (leadarch's conditions 1 and 3): the outline's
  /// callbacks come later, outside any other `within`.
  @discardableResult
  private func here<Result>(_ body: () throws -> Result) rethrows -> Result {
    try model.within(macroWindow, body)
  }

  private func refreshHere() {
    applyColumnsName()
    // One build for the rows and the path bar.
    let build = SidebarBuild(model: model)
    let items = model.listItems(build: build)
    foot.showPath(model.listPath(build: build, items: items))
    let selected = model.selectedRowIDs
    let renaming = model.renamingRowID
    // Several rows hold only while the first is still the selection (as the sidebar's).
    // Ended after this pass, not in it: a write here would set off the tracking again.
    if let multi = macroWindow.multiSelection, multi.primary != model.sidebarSelection {
      Task { @MainActor [model, window = macroWindow] in model.within(window) { model.dropStaleMultiSelection() } }
    }
    // A rename in progress keeps its field: the outline catches up when it ends.
    guard outline.currentEditor() == nil else { return }
    applying = true
    defer { applying = false }
    let newShape = items.map { "\($0.id)|\($0.depth)" }
    let sameShape = newShape == shape
    if sameShape {
      for (node, item) in zip(flattened(roots), items) { node.item = item }
    } else {
      shape = newShape
      reshape(items)
    }
    reloadChangedChevrons()
    // Name, State, Progress and Working In follow the rows' states, progress and
    // directories; the slot columns watch the model themselves. A pass that keeps the shape
    // redraws only the rows whose cells would show something else (144653); one that
    // changes it, every row.
    let columns = IndexSet(
      [ListColumn.name, .state, .progress, .workingIn, .provider, .model, .role].map { outline.column(withIdentifier: NSUserInterfaceItemIdentifier($0.rawValue)) }
        .filter { $0 >= 0 })
    let rows = rowsToRedraw(all: !sameShape)
    WorkCounts.listRowsReloaded += rows.count
    redrawnRows = rows
    if !rows.isEmpty, !columns.isEmpty {
      outline.reloadData(forRowIndexes: rows, columnIndexes: columns)
    }
    applySelection(selected)
    applyStandIn(model.sidebarStandIn(in: items))
    if let renaming { startEditing(renaming) }
    scheduleHaloEnd()
  }

  /// The list's passes over a minute, logged for every minute that had any, whatever the
  /// rate, with what they cost (144653, 103735): the log shows a slow trickle of passes
  /// beside the tree messages' counts (`NavTreeTraffic`).
  struct ListPassStats {
    static let span: Duration = .seconds(60)

    /// The three controllers' passes together, for the minute's `list passes (all)` line (213029).
    nonisolated(unsafe) static var appWide = AppWide()

    struct AppWide {
      private var count = 0
      private var total: Duration = .zero
      private var longest: Duration = .zero

      mutating func note(_ took: Duration) {
        count += 1
        total += took
        longest = max(longest, took)
      }

      /// The minute's line, and a fresh minute; nil when there was no pass.
      mutating func takeLine() -> String? {
        defer { self = AppWide() }
        guard count > 0 else { return nil }
        return "list passes (all lists): \(count) in the minute, \(ListPassStats.ms(total / count)) ms each, longest \(ListPassStats.ms(longest)) ms"
      }
    }
    private var since: SuspendingClock.Instant?
    private var count = 0
    private(set) var causes: [String: Int] = [:]
    private var total: Duration = .zero
    private var longest: Duration = .zero

    /// `causes`: what changed since the last pass; none is counted as `none`.
    mutating func note(_ took: Duration, at when: SuspendingClock.Instant, causes names: [String]?) {
      let since = self.since ?? when
      self.since = since
      count += 1
      Self.appWide.note(took)
      if took > .milliseconds(500) {
        let why = names.map { ", " + Self.causesText(Dictionary(uniqueKeysWithValues: ($0.isEmpty ? ["none"] : $0).map { ($0, 1) })) }
        listLog.info("slow list pass: \(Self.ms(took)) ms\(why ?? "")")
      }
      if let names { for name in names.isEmpty ? ["none"] : names { causes[name, default: 0] += 1 } }
      total += took
      longest = max(longest, took)
      guard since.duration(to: when) >= Self.span else { return }
      let seconds = Self.seconds(since.duration(to: when))
      listLog.info(
        "list passes: \(count) in \(Int(seconds)) s, \(Self.ms(total / count)) ms each, longest \(Self.ms(longest)) ms"
          + (causes.isEmpty ? "" : ", \(Self.causesText(causes))"))
      self = ListPassStats()
    }

    /// `by sidebarRevision 120, selection 3`, most first.
    static func causesText(_ causes: [String: Int]) -> String {
      let parts = causes.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map { "\($0.key) \($0.value)" }
      return "by " + parts.joined(separator: ", ")
    }

    private static func seconds(_ duration: Duration) -> Double {
      Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }

    fileprivate static func ms(_ duration: Duration) -> String {
      String(format: "%.1f", seconds(duration) * 1000)
    }
  }

  /// What a row's Name, State, Progress and Working In cells show (`cellView`); the
  /// look's `progress` covers the Progress cell.
  private struct DrawnRow: Equatable {
    let look: ListRowLook
    let state: ListRowState?
    let workingIn: AppModel.WorkingInCell?
    let model: AppModel.ModelCell?
    let provider: AppModel.ModelCell?
    let role: String?
  }

  private func drawnRow(of item: AppModel.SidebarItem) -> DrawnRow {
    DrawnRow(
      look: model.listRowLook(of: item), state: model.listState(of: item.kind),
      workingIn: model.listWorkingIn(of: item.kind), model: model.listModel(of: item.kind),
      provider: model.listProvider(of: item.kind), role: model.listRole(of: item.kind))
  }

  /// The rows to redraw: with `all`, every row; else those with a view (the only ones a
  /// reload reaches) whose cells would show something other than they last did. Notes what
  /// each row with a view now shows.
  private func rowsToRedraw(all: Bool) -> IndexSet {
    var now: [AnyHashable: DrawnRow] = [:]
    var changed = IndexSet()
    for row in 0..<outline.numberOfRows {
      guard outline.rowView(atRow: row, makeIfNecessary: false) != nil, let node = node(atRow: row) else { continue }
      WorkCounts.listRowLooksRead += 1
      let shown = drawnRow(of: node.item)
      now[node.item.id] = shown
      if drawn[node.item.id] != shown { changed.insert(row) }
    }
    drawn = now
    return all ? IndexSet(integersIn: 0..<outline.numberOfRows) : changed
  }

  /// Reloads each row whose chevron came or went since the last pass (item 102437): its
  /// shells or reminders listed, or gone, while its rows' shape stayed the same.
  private func reloadChangedChevrons() {
    var now: [AnyHashable: Bool] = [:]
    for node in flattened(roots) {
      let has = !node.children.isEmpty || model.listDisclosure(of: node.item) != .none
      now[node.item.id] = has
      if let had = expandable[node.item.id], had != has {
        outline.reloadItem(node, reloadChildren: false)
      }
    }
    expandable = now
  }

  /// Outlines the stand-in's row, and no other.
  private func applyStandIn(_ id: AnyHashable?) {
    standIn = id
    for row in 0..<outline.numberOfRows {
      guard let view = outline.rowView(atRow: row, makeIfNecessary: false) as? ListRowView else { continue }
      view.isStandIn = isStandIn(node(atRow: row))
    }
  }

  private func isStandIn(_ node: ListNode?) -> Bool {
    guard let standIn, let node else { return false }
    return node.item.id == standIn
  }

  /// The pending redraw for the end of Macromail's halo, or a reminder's next change.
  private var haloEnd: Task<Void, Never>?

  /// Macromail's tray pulses for a moment after a delivery (its halo, the navigation
  /// states design), and a reminder turns Due near its time and Waiting after it
  /// (`nextReminderChange`); nothing the tracking reads changes at those moments: so a
  /// redraw is due at the earlier.
  private func scheduleHaloEnd(now: Date = .now) {
    haloEnd?.cancel()
    haloEnd = nil
    let haloEnds = model.macromail.monitor.lastDelivery.map {
      $0.addingTimeInterval(NavState.deliveryHaloSpan)
    }
    let ends = [haloEnds, model.nextReminderChange(now: now)].compactMap { $0 }
    guard let next = ends.min() else { return }
    let left = next.timeIntervalSince(now)
    guard left > 0 else { return }
    haloEnd = Task { @MainActor [weak self] in
      try? await Task.sleep(for: .seconds(left + 0.05))
      guard !Task.isCancelled else { return }
      self?.refresh()
    }
  }

  /// Applies a change of shape: the nodes of rows that stay are kept (`ListNode.tree`), and
  /// each kept open row's children are diffed with removes, moves and inserts. A row that
  /// gains or loses children is reloaded. Should the outline's rows not then match the
  /// model's, it is reloaded whole.
  private func reshape(_ items: [AppModel.SidebarItem]) {
    let old = roots
    var oldChildren: [ObjectIdentifier: [AnyHashable]] = [:]
    for node in flattened(old) { oldChildren[ObjectIdentifier(node)] = node.children.map { AnyHashable($0.item.id) } }
    roots = ListNode.tree(items, reusing: old)
    guard !old.isEmpty else {
      outline.reloadData()
      expandOpenRows(roots)
      return
    }
    var reloads: [ListNode] = []
    outline.beginUpdates()
    diff(from: old.map { AnyHashable($0.item.id) }, to: roots, in: nil)
    var pending = roots
    while let node = pending.popLast() {
      // Only a node kept from before: a new one's children come with it.
      guard let before = oldChildren[ObjectIdentifier(node)] else { continue }
      if before.isEmpty != node.children.isEmpty {
        reloads.append(node)
        if before.isEmpty { continue }
      }
      diff(from: before, to: node.children, in: node)
      pending += node.children
    }
    outline.endUpdates()
    for node in reloads {
      outline.reloadItem(node, reloadChildren: true)
      if node.children.isEmpty { outline.collapseItem(node) }
    }
    expandOpenRows(roots)
    if outline.numberOfRows != items.count {
      outline.reloadData()
      expandOpenRows(roots)
    }
  }

  /// Turns `parent`'s drawn children (`before`, by id) into `after`: removes, then moves
  /// and inserts in order. The data source already holds `after`.
  private func diff(from before: [AnyHashable], to after: [ListNode], in parent: ListNode?) {
    let ids = after.map { AnyHashable($0.item.id) }
    let wanted = Set(ids)
    let removed = IndexSet(before.indices.filter { !wanted.contains(before[$0]) })
    if !removed.isEmpty { outline.removeItems(at: removed, inParent: parent, withAnimation: []) }
    var drawn = before.filter { wanted.contains($0) }
    for (index, id) in ids.enumerated() {
      if index < drawn.count, drawn[index] == id { continue }
      if let from = drawn.firstIndex(of: id) {
        outline.moveItem(at: from, inParent: parent, to: index, inParent: parent)
        drawn.remove(at: from)
      } else {
        outline.insertItems(at: [index], inParent: parent, withAnimation: [])
      }
      drawn.insert(id, at: index)
    }
  }

  /// Every row with children is open: the model lists a row's children only then.
  private func expandOpenRows(_ nodes: [ListNode]) {
    for node in nodes where !node.children.isEmpty {
      outline.expandItem(node)
      expandOpenRows(node.children)
    }
  }

  private func flattened(_ nodes: [ListNode]) -> [ListNode] {
    nodes.flatMap { [$0] + flattened($0.children) }
  }

  private func applySelection(_ ids: Set<AnyHashable>) {
    var rows = IndexSet()
    for row in 0..<outline.numberOfRows {
      if let node = outline.item(atRow: row) as? ListNode, ids.contains(node.item.id) { rows.insert(row) }
    }
    guard rows != outline.selectedRowIndexes else { return }
    outline.selectRowIndexes(rows, byExtendingSelection: false)
    if let first = rows.first { outline.scrollRowToVisible(first) }
  }

  private func node(atRow row: Int) -> ListNode? {
    row >= 0 ? outline.item(atRow: row) as? ListNode : nil
  }

  private func row(of id: AnyHashable) -> Int? {
    (0..<outline.numberOfRows).first { node(atRow: $0)?.item.id == id }
  }

  /// The rows a key acts on: the selection (a right-click's are `menuRows`).
  private var selectedNodes: [ListNode] {
    outline.selectedRowIndexes.compactMap { node(atRow: $0) }
  }

  // MARK: Data source

  func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
    (item as? ListNode)?.children.count ?? roots.count
  }

  func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
    (item as? ListNode)?.children[index] ?? roots[index]
  }

  func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
    guard let node = item as? ListNode else { return false }
    return !node.children.isEmpty || here { model.listDisclosure(of: node.item) } != .none
  }

  /// A drag carries the row's item, and its file, folder or package as Finder's would
  /// (`AppModel.dragPasteboardItem`).
  func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> (any NSPasteboardWriting)? {
    guard let node = item as? ListNode else { return nil }
    return here { model.dragPasteboardItem(of: node.item) }
  }

  /// A drag begins: what it offers is settled by the rows it carries now.
  func outlineView(
    _ outlineView: NSOutlineView, draggingSession session: NSDraggingSession, willBeginAt screenPoint: NSPoint,
    forItems draggedItems: [Any]
  ) {
    dragRefusal?.close()
    draggedNodes = draggedItems.compactMap { $0 as? ListNode }
    let items = draggedNodes.map(\.item)
    let (local, outside) = here {
      (model.dragOperations(of: items, outside: false), model.dragOperations(of: items, outside: true))
    }
    outline.setDraggingSourceOperationMask(local, forLocal: true)
    outline.setDraggingSourceOperationMask(outside, forLocal: false)
  }

  /// A drag ends: on the Dock's Bin its rows go to the Bin; refused outside the app, a
  /// popover by the first row that held it back says why.
  func outlineView(
    _ outlineView: NSOutlineView, draggingSession session: NSDraggingSession, endedAt screenPoint: NSPoint,
    operation: NSDragOperation
  ) {
    let nodes = draggedNodes
    draggedNodes = []
    if operation == .delete {
      here { model.performSelection(.moveToBin, on: nodes.map { model.target(of: $0.item) }) }
      return
    }
    guard operation.isEmpty, !Self.isOverAppWindow(screenPoint) else { return }
    for node in nodes {
      if let blocker = here({ model.dragBlockers(of: node.item).first }) {
        showDragRefusal(blocker.text, by: node)
        return
      }
    }
  }

  /// Whether a drag ended over one of the app's windows, whose drop targets say why
  /// themselves.
  private static func isOverAppWindow(_ screenPoint: NSPoint) -> Bool {
    NSApp.windows.contains { $0.isVisible && $0.frame.contains(screenPoint) }
  }

  /// The refusal's popover, beside `node`'s row.
  func showDragRefusal(_ text: String, by node: ListNode) {
    let path = here { model.listFileURL(of: node.item)?.path } ?? "?"
    listLog.info("drop refused: \(path): \(text)")
    let row = outline.row(forItem: node)
    guard row >= 0 else { return }
    outline.scrollRowToVisible(row)
    let popover = NSPopover()
    popover.behavior = .transient
    popover.contentViewController = Self.dragRefusalContent(text)
    popover.show(relativeTo: outline.rect(ofRow: row), of: outline, preferredEdge: .maxX)
    dragRefusal = popover
  }

  /// The refusal popover's content (103108): a view with a real size, so the bubble is not
  /// drawn empty. Sized from the label (260 pt wide at most), with `preferredContentSize`.
  static func dragRefusalContent(_ text: String) -> NSViewController {
    let inset = NSSize(width: 12, height: 10)
    let label = NSTextField(wrappingLabelWithString: text)
    label.preferredMaxLayoutWidth = 260
    let fit = label.sizeThatFits(NSSize(width: 260, height: CGFloat.greatestFiniteMagnitude))
    let size = NSSize(
      width: ceil(fit.width) + 2 * inset.width, height: ceil(fit.height) + 2 * inset.height)
    let view = NSView(frame: NSRect(origin: .zero, size: size))
    label.frame = NSRect(
      x: inset.width, y: inset.height, width: size.width - 2 * inset.width,
      height: size.height - 2 * inset.height)
    label.autoresizingMask = [.width, .height]
    view.addSubview(label)
    let content = NSViewController()
    content.view = view
    content.preferredContentSize = size
    return content
  }

  /// A drop on a row moves or copies into its folder (macs-11, `AppModel.dropVerdict`): the
  /// drop is shown on the folder's row. Blank space takes the Finder's files as the window
  /// does (D11), never the list's own rows.
  func outlineView(
    _ outlineView: NSOutlineView, validateDrop info: any NSDraggingInfo, proposedItem item: Any?,
    proposedChildIndex index: Int
  ) -> NSDragOperation {
    pendingDrop = nil
    let urls = droppedURLs(info)
    guard !urls.isEmpty else { return [] }
    guard let node = item as? ListNode else {
      guard info.draggingSource as? NSOutlineView !== outline else { return [] }
      outlineView.setDropItem(nil, dropChildIndex: NSOutlineViewDropOnItemIndex)
      return .generic
    }
    guard let folder = here({ model.dropFolder(of: node.item) }) else { return [] }
    let flags = NSEvent.modifierFlags
    let macrospaces = draggedMacrospaces(info)
    let verdict = here {
      model.dropVerdict(
        of: urls, into: folder, macrospaces: macrospaces,
        option: flags.contains(.option), command: flags.contains(.command))
    }
    let operation: NSDragOperation
    switch verdict {
    case .refuse: return []
    case .accept(.copy), .blocked(.copy, _): operation = .copy
    case .accept(.move), .blocked(.move, _), .askDetach: operation = .move
    }
    guard info.draggingSourceOperationMask.contains(operation) else { return [] }
    let onItself: Bool
    switch node.item.kind {
    case .root, .folder, .directory, .microspace: onItself = true
    default: onItself = false
    }
    outlineView.setDropItem(
      onItself ? node : outlineView.parent(forItem: node), dropChildIndex: NSOutlineViewDropOnItemIndex)
    pendingDrop = (node, folder)
    return operation
  }

  /// Letting go: a row's drop moves or copies (a drop held back shows its popover by the
  /// row instead); a file agent's package alone asks to detach it, then moves it (macs-12),
  /// and a copy makes each copied package a new agent; blank space's goes to the window.
  func outlineView(
    _ outlineView: NSOutlineView, acceptDrop info: any NSDraggingInfo, item: Any?, childIndex index: Int
  ) -> Bool {
    let urls = droppedURLs(info)
    guard !urls.isEmpty else { return false }
    guard let pending = pendingDrop else {
      here { manager.handleDrop(urls, on: model) }
      return true
    }
    pendingDrop = nil
    let (node, folder) = pending
    let flags = NSEvent.modifierFlags
    let macrospaces = draggedMacrospaces(info)
    let verdict = here {
      model.dropVerdict(
        of: urls, into: folder, macrospaces: macrospaces,
        option: flags.contains(.option), command: flags.contains(.command))
    }
    return apply(verdict, to: urls, into: folder, by: node)
  }

  /// What a drop or a paste does with its `verdict` (item 103850: both take this path, so a
  /// refusal, a detach question, a copy's new agents and Keep Both behave the same): a
  /// held-back one shows its popover by `node`'s row.
  private func apply(_ verdict: ListDropVerdict, to urls: [URL], into folder: URL, by node: ListNode) -> Bool {
    switch verdict {
    case .refuse:
      return false
    case .blocked(_, let text):
      showDragRefusal(text, by: node)
      return false
    case .askDetach(let package):
      // After the drag has ended: the sheet, then the harness, then the move.
      Task { @MainActor [weak self, model, macroWindow] in
        guard let why = await model.detachAndMove(package, into: folder, window: macroWindow) else { return }
        self?.showDragRefusal(why, by: node)
      }
      return true
    case .accept(let operation):
      let done = here { model.performDrop(urls, into: folder, operation: operation) }
      if operation == .copy, !done.isEmpty {
        Task { @MainActor [model, macroWindow] in await model.newAgentsFromCopies(done, window: macroWindow) }
      }
      return !done.isEmpty
    }
  }

  // MARK: Copy and paste (item 103850)

  /// The rows ⌘C copies: those with a file URL (a paste takes URLs only).
  var canCopySelectedRows: Bool {
    here { selectedNodes.contains { model.dragURL(of: $0.item) != nil } }
  }

  /// ⌘C: writes what a drag of the selected rows writes, one pasteboard item per row.
  func copySelectedRows() -> Bool {
    let items = here { selectedNodes.compactMap { model.dragPasteboardItem(of: $0.item) } }
    guard !items.isEmpty else { return false }
    let board = pasteboard
    board.clearContents()
    return board.writeObjects(items)
  }

  private func pasteboardURLs(_ board: NSPasteboard) -> [URL] {
    let read = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
    return (read ?? []).filter { FileManager.default.fileExists(atPath: $0.path) }
  }

  /// The pasteboard ⌘C and ⌘V use (a named one in tests).
  var pasteboard: NSPasteboard = .general

  var canPasteRows: Bool { !pasteboardURLs(pasteboard).isEmpty }

  /// ⌘V (a copy) and ⌘⌥V (a move): the pasteboard's files go into the first selected row's
  /// folder, or the macrospace's root with none selected, through the drop's own verdict.
  func pasteRows(move: Bool) {
    let board = pasteboard
    let urls = pasteboardURLs(board)
    guard !urls.isEmpty else { return }
    let selected = selectedNodes.first
    guard let node = selected ?? roots.first else { return }
    let folder: URL? = here {
      if let selected, let folder = model.dropFolder(of: selected.item) { return folder }
      return selected == nil ? model.macrospaceRootFolder : nil
    }
    guard let folder else { return }
    let macrospaces = (board.pasteboardItems ?? []).compactMap { ListDragItem($0) }.map(\.macrospace)
    let verdict = here {
      model.dropVerdict(
        of: urls, into: folder, macrospaces: macrospaces, option: !move, command: move)
    }
    _ = apply(verdict, to: urls, into: folder, by: node)
  }

  /// The macrospaces of the list's rows a drag carries (`ListDragItem`); none from the
  /// Finder.
  private func draggedMacrospaces(_ info: any NSDraggingInfo) -> [String] {
    (info.draggingPasteboard.pasteboardItems ?? []).compactMap { ListDragItem($0) }.map(\.macrospace)
  }

  /// A test seam (121304): where a drop's file URLs come from, instead of the drag's
  /// pasteboard, which a sandboxed test can't write. Production leaves it nil.
  var droppedURLsProvider: ((any NSDraggingInfo) -> [URL])?

  private func droppedURLs(_ info: any NSDraggingInfo) -> [URL] {
    if let droppedURLsProvider { return droppedURLsProvider(info) }
    let read = info.draggingPasteboard.readObjects(
      forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
    return read ?? []
  }

  // MARK: Delegate

  func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
    let view =
      outlineView.makeView(withIdentifier: ListRowView.identifier, owner: nil) as? ListRowView
      ?? ListRowView()
    view.identifier = ListRowView.identifier
    view.isStandIn = isStandIn(item as? ListNode)
    return view
  }

  func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
    here { cellView(outlineView, tableColumn, item) }
  }

  private func cellView(_ outlineView: NSOutlineView, _ tableColumn: NSTableColumn?, _ item: Any) -> NSView? {
    guard let node = item as? ListNode, let tableColumn,
      let column = ListColumn(rawValue: tableColumn.identifier.rawValue)
    else { return nil }
    if column == .kind {
      let cell =
        outlineView.makeView(withIdentifier: ListKindCell.identifier, owner: nil) as? ListKindCell
        ?? ListKindCell()
      cell.show(model.listKind(of: node.item.kind, fileKinds: fileKinds))
      return cell
    }
    if column == .role {
      let cell =
        outlineView.makeView(withIdentifier: ListRoleCell.identifier, owner: nil) as? ListRoleCell
        ?? ListRoleCell()
      cell.show(model.listRole(of: node.item.kind))
      return cell
    }
    if column == .state {
      let cell =
        outlineView.makeView(withIdentifier: ListStateCell.identifier, owner: nil) as? ListStateCell
        ?? ListStateCell()
      cell.show(model.listState(of: node.item.kind))
      return cell
    }
    if column == .workingIn {
      let cell =
        outlineView.makeView(withIdentifier: ListWorkingInCell.identifier, owner: nil) as? ListWorkingInCell
        ?? ListWorkingInCell()
      cell.show(model.listWorkingIn(of: node.item.kind))
      return cell
    }
    if column == .provider {
      let cell =
        outlineView.makeView(withIdentifier: ListModelCell.identifier, owner: nil) as? ListModelCell
        ?? ListModelCell()
      cell.show(model.listProvider(of: node.item.kind))
      return cell
    }
    if column == .model {
      let cell =
        outlineView.makeView(withIdentifier: ListModelCell.identifier, owner: nil) as? ListModelCell
        ?? ListModelCell()
      cell.show(model.listModel(of: node.item.kind))
      return cell
    }
    if column == .progress {
      let cell =
        outlineView.makeView(withIdentifier: ListProgressCell.identifier, owner: nil) as? ListProgressCell
        ?? ListProgressCell()
      cell.show(model.listProgress(of: node.item.kind))
      return cell
    }
    guard let slot = column.slot else {
      let cell =
        outlineView.makeView(withIdentifier: ListNameCell.identifier, owner: nil) as? ListNameCell
        ?? ListNameCell()
      cell.show(
        model.listRowLook(of: node.item), isFolder: Self.isFolder(node.item.kind), row: node.item.id,
        background: RowIconHost.listStripe(outlineView.row(forItem: item)))
      cell.textField?.delegate = self
      return cell
    }
    let identifier = NSUserInterfaceItemIdentifier("slot." + column.rawValue)
    let cell = outlineView.makeView(withIdentifier: identifier, owner: nil) as? ListSlotHost ?? ListSlotHost()
    cell.identifier = identifier
    let stripe = RowIconHost.listStripe(outlineView.row(forItem: item))
    cell.show(
      WindowColumn(model: model, manager: manager, window: macroWindow) {
        ListSlotCell(kind: node.item.kind, slot: slot, stripe: stripe)
      })
    return cell
  }

  func outlineView(_ outlineView: NSOutlineView, typeSelectStringFor tableColumn: NSTableColumn?, item: Any) -> String? {
    guard tableColumn?.identifier.rawValue == ListColumn.name.rawValue, let node = item as? ListNode else {
      return nil
    }
    return here { model.listRowLook(of: node.item).name }
  }

  /// A row with something in it has a chevron, in every tab (tour finding 58); one with
  /// nothing to open has none, and keeps its icon in line with its siblings'.
  func outlineView(_ outlineView: NSOutlineView, shouldShowOutlineCellForItem item: Any) -> Bool {
    guard let node = item as? ListNode else { return false }
    return here { model.listDisclosure(of: node.item) } != .none
  }

  func outlineView(_ outlineView: NSOutlineView, shouldCollapseItem item: Any) -> Bool {
    guard let node = item as? ListNode else { return false }
    return applying || here { model.listDisclosure(of: node.item) } != .none
  }

  func outlineViewItemDidExpand(_ notification: Notification) {
    disclosed(notification, expanded: true)
  }

  func outlineViewItemDidCollapse(_ notification: Notification) {
    disclosed(notification, expanded: false)
  }

  /// A triangle clicked: the model keeps it, as it keeps the sidebar's; ⌥-click every level.
  private func disclosed(_ notification: Notification, expanded: Bool) {
    guard !applying, let node = notification.userInfo?["NSObject"] as? ListNode else { return }
    let deep = NSApp.currentEvent?.modifierFlags.contains(.option) ?? false
    here { model.setListExpanded(node.item, expanded, deep: deep) }
  }

  func outlineViewSelectionDidChange(_ notification: Notification) {
    guard !applying else { return }
    let ids = Set(selectedNodes.map(\.item.id))
    let byClick = AppModel.isClick(NSApp.currentEvent)
    if byClick { Responsiveness.intervalToNextCommit("sidebar click") }
    here {
      if byClick {
        model.selectByClick { model.setSidebarSelection(ids) }
      } else {
        model.setSidebarSelection(ids)
      }
    }
    // A click on an agent another window shows reveals it there, leaving another window the
    // active one, and changes nothing here (macs-20), so nothing redraws this list: its rows
    // go back to this window's selection. Its own window, even when it wasn't key yet. A
    // click's reveal waits the double-click interval (macs-24): the rows go back at once.
    guard model.macroWindow !== macroWindow || model.revealIsPending else { return }
    let kept = here { model.selectedRowIDs }
    guard kept != ids else { return }
    applying = true
    defer { applying = false }
    applySelection(kept)
  }

  /// A level's "and N more" row is never selected (macs-12): a click or an arrow key onto it
  /// leaves the selection as it was (`AppModel.allowedSelection`).
  func outlineView(
    _ outlineView: NSOutlineView, selectionIndexesForProposedSelection proposed: IndexSet
  ) -> IndexSet {
    AppModel.allowedSelection(proposed, current: outlineView.selectedRowIndexes) { row in
      (outlineView.item(atRow: row) as? ListNode)?.item.kind
    }
  }

  static func isFolder(_ kind: AppModel.SidebarItem.Kind) -> Bool {
    switch kind {
    case .folder, .directory, .microspace: true
    default: false
    }
  }

  // MARK: Keys and clicks

  /// The list's own keys; false lets the outline have the event.
  func handleKey(_ event: NSEvent) -> Bool {
    here { handleKeyHere(event) }
  }

  private func handleKeyHere(_ event: NSEvent) -> Bool {
    let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
    switch (event.keyCode, flags.subtracting([.numericPad, .function])) {
    case (36, []), (76, []):
      return renameSelected()
    case (123, _), (124, _):
      guard let (arrow, deep) = Self.arrowKey(event.keyCode, flags), !model.hasMultiSelection
      else { return false }
      // The list's own rows, whose Services groups are their services' parents.
      return model.sidebarArrow(arrow, deep: deep, in: flattened(roots).map(\.item))
    default:
      return false
    }
  }

  /// ← and → as Finder's list has them: ⌘ as the plain key, ⌥ (or ⌥⌘) every level; nil
  /// for another key, or with ⇧ or ⌃ held.
  static func arrowKey(_ keyCode: UInt16, _ flags: NSEvent.ModifierFlags)
    -> (AppModel.SidebarArrow, deep: Bool)?
  {
    let mods = flags.intersection(.deviceIndependentFlagsMask).subtracting([.numericPad, .function])
    guard mods.isSubset(of: [.option, .command]) else { return nil }
    switch keyCode {
    case 123: return (.left, mods.contains(.option))
    case 124: return (.right, mods.contains(.option))
    default: return nil
    }
  }

  /// A click on a Tool running agent's State cell shows its open call in its transcript
  /// (item 114833); the click selects the row as ever.
  @objc private func clicked() {
    let column = outline.clickedColumn
    guard column >= 0, outline.tableColumns[column].identifier.rawValue == ListColumn.state.rawValue,
      let node = node(atRow: outline.clickedRow)
    else { return }
    model.revealOpenCall(of: node.item.kind)
  }

  @objc private func doubleClicked() {
    guard let node = node(atRow: outline.clickedRow) else { return }
    // A folder becomes the root; an agent or a file opens alone in a new window (macs-24).
    model.doubleClickListRow(node.item, from: macroWindow)
  }

  @discardableResult
  private func renameSelected() -> Bool {
    guard selectedNodes.count == 1, let node = selectedNodes.first else { return false }
    return here { model.beginRename(node.item) }
  }

  // MARK: Rename

  /// Puts the row's Name cell into editing, with the name up to its extension selected.
  private func startEditing(_ id: AnyHashable) {
    guard let row = row(of: id), let node = node(atRow: row),
      let start = model.renameStartName(for: node.item)
    else {
      model.cancelRename()
      return
    }
    let column = outline.column(withIdentifier: NSUserInterfaceItemIdentifier(ListColumn.name.rawValue))
    guard column >= 0,
      let cell = outline.view(atColumn: column, row: row, makeIfNecessary: true) as? ListNameCell,
      let field = cell.textField
    else { return }
    outline.scrollRowToVisible(row)
    renameCancelled = false
    cell.beginEditing()
    field.isEditable = true
    field.stringValue = start
    view.window?.makeFirstResponder(field)
    let stem = (start as NSString).deletingPathExtension
    field.currentEditor()?.selectedRange = NSRange(location: 0, length: (stem.isEmpty ? start : stem).utf16.count)
  }

  func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
    guard selector == #selector(NSResponder.cancelOperation(_:)) else { return false }
    renameCancelled = true
    view.window?.makeFirstResponder(outline)
    return true
  }

  /// Return renames; Escape or a click elsewhere leaves the name as it was.
  func controlTextDidEndEditing(_ notification: Notification) {
    here { endEditing(notification) }
  }

  private func endEditing(_ notification: Notification) {
    guard let field = notification.object as? NSTextField else { return }
    field.isEditable = false
    let movement = notification.userInfo?["NSTextMovement"] as? Int
    let row = outline.row(for: field)
    if !renameCancelled, movement == NSTextMovement.return.rawValue, let node = node(atRow: row) {
      model.commitRename(node.item, to: field.stringValue)
    } else {
      model.cancelRename()
    }
    renameCancelled = false
    view.window?.makeFirstResponder(outline)
    refresh()
  }

  // MARK: Menus

  func menuNeedsUpdate(_ menu: NSMenu) {
    menu.removeAllItems()
    fillTreeMenu(menu, clicked: outline.clickedRow)
  }

  // MARK: Column order (tour finding 89)

  /// Saves and restores the columns under this list's name: a test's, else its macrospace's
  /// (read in `refresh`, so a window that opens a macrospace after it is made takes that
  /// macrospace's columns). Restored after the columns are made, so the saved widths and
  /// order apply to them; AppKit skips a saved column the list no longer has, such as
  /// Close, Started By and Mail (item 135233).
  private func applyColumnsName() {
    let name = columnsName ?? Self.columnsName(for: model)
    guard ColumnAutosave.apply(to: outline, name: name), name != nil else { return }
    settleColumns()
  }

  /// The saved columns as this list wants them: every one shown (there is no choice of
  /// columns for now, so one hidden from the old header menu comes back), and Name first.
  /// State (macs-3) goes just after Name once per saved name, since AppKit puts a column
  /// its saved order lacks last; after that it stays wherever it is dragged.
  private func settleColumns() {
    settling = true
    defer { settling = false }
    for column in outline.tableColumns { column.isHidden = false }
    let name = outline.column(withIdentifier: NSUserInterfaceItemIdentifier(ListColumn.name.rawValue))
    if name > 0 { outline.moveColumn(name, toColumn: 0) }
    guard let saved = outline.autosaveName else { return }
    let key = Self.stateAfterNameKey + saved
    if !UserDefaults.standard.bool(forKey: key) {
      let state = outline.column(withIdentifier: NSUserInterfaceItemIdentifier(ListColumn.state.rawValue))
      if state > 1 { outline.moveColumn(state, toColumn: 1) }
      UserDefaults.standard.set(true, forKey: key)
    }
    // Provider (110823) goes just before Model once per saved name: AppKit puts a column its
    // saved order lacks last.
    let providerKey = Self.providerBeforeModelKey + saved
    guard !UserDefaults.standard.bool(forKey: providerKey) else { return }
    let provider = outline.column(withIdentifier: NSUserInterfaceItemIdentifier(ListColumn.provider.rawValue))
    let modelAt = outline.column(withIdentifier: NSUserInterfaceItemIdentifier(ListColumn.model.rawValue))
    if provider >= 0, modelAt >= 0, provider != modelAt - 1 {
      outline.moveColumn(provider, toColumn: provider < modelAt ? modelAt - 1 : modelAt)
    }
    UserDefaults.standard.set(true, forKey: providerKey)
  }

  /// The defaults key, before the saved name, that says Provider was put before Model.
  static let providerBeforeModelKey = "ListNavigator.providerBeforeModel "

  /// The defaults key, before the saved name, that says State was put after Name.
  static let stateAfterNameKey = "ListNavigator.stateAfterName "

  /// Name stays first: no other column is dragged before it, nor it anywhere.
  func outlineView(_ outlineView: NSOutlineView, shouldReorderColumn columnIndex: Int, toColumn newColumnIndex: Int)
    -> Bool
  {
    let name = outlineView.column(withIdentifier: NSUserInterfaceItemIdentifier(ListColumn.name.rawValue))
    return Self.mayMove(from: columnIndex, to: newColumnIndex, nameAt: name)
  }

  /// A column may move from `from` to `to` unless either is Name's place `nameAt`.
  static func mayMove(from: Int, to: Int, nameAt: Int) -> Bool {
    from != nameAt && to != nameAt
  }

  // MARK: Widths (item 232611)

  @objc private func clipResized(_ notification: Notification) {
    guard let clip = notification.object as? NSView else { return }
    fillWidth(to: clip.frame.width)
  }

  /// The visible columns' widths, with the space between them.
  private var columnsWidth: CGFloat {
    outline.tableColumns.filter { !$0.isHidden }.reduce(0) { $0 + $1.width + outline.intercellSpacing.width }
  }

  /// The room left after the last column while the columns fit (item 003908): its divider
  /// then sits inside the list, where a drag or a double-click reaches it, rather than on
  /// the panel's edge, where the split view's divider takes it.
  static let trailingGutter: CGFloat = 10

  /// The column that takes the slack (044147): the last shown column in display order
  /// other than Name, so Name keeps the width the human sets.
  private var filler: NSTableColumn? {
    let name = ListColumn.name.rawValue
    return outline.tableColumns.last { !$0.isHidden && $0.identifier.rawValue != name }
  }

  /// The filler takes the room the other columns leave in a column `width` wide, less the
  /// gutter, down to its opening width; past that the list scrolls sideways (`fillerWidth`).
  func fillWidth(to width: CGFloat) {
    let old = clipWidth == 0 ? .infinity : clipWidth - Self.trailingGutter
    clipWidth = width
    guard width > 0, let last = filler else { return }
    lastFiller = last
    let floor = ListColumn(rawValue: last.identifier.rawValue).map(Self.openingWidth(of:)) ?? last.minWidth
    let fitted = Self.fillerWidth(
      last.width, minWidth: max(floor, last.minWidth), columns: columnsWidth,
      clip: (old, width - Self.trailingGutter))
    guard abs(fitted - last.width) > 0.5 else { return }
    fillingLast = true
    last.width = fitted
    fillingLast = false
  }

  /// The filler's width when the list's column goes from `clip.old` to `clip.new` wide and
  /// the visible columns take `columns`.
  ///
  /// - **Columns that fitted** keep fitting: the filler grows or shrinks by the change, not
  ///   below `minWidth`.
  /// - **Columns already wider** (a column was widened, so the list scrolls sideways) keep
  ///   their widths; the filler grows only to close a gap at the right.
  static func fillerWidth(
    _ width: CGFloat, minWidth: CGFloat, columns: CGFloat, clip: (old: CGFloat, new: CGFloat)
  ) -> CGFloat {
    let room = clip.new - columns
    if columns > clip.old + 0.5 { return width + max(0, room) }
    return max(minWidth, width + room)
  }

  /// A column was resized, by hand or by a fit: the filler refills. A narrowed column, the
  /// filler too, leaves room it takes back; a widened one widens the list. Name keeps the
  /// width it is given, a fit of it included.
  func outlineViewColumnDidResize(_ notification: Notification) {
    guard !fillingLast else { return }
    fillWidth(to: clipWidth)
  }

  /// A column was dragged to a new place: when that changes the filler, the old one goes
  /// back to its fitted width and the new last column fills. Not for `settleColumns`.
  func outlineViewColumnDidMove(_ notification: Notification) {
    guard !settling, clipWidth > 0, let old = lastFiller, let new = filler, old !== new else { return }
    fillingLast = true
    old.width = fittingWidth(of: old)
    fillingLast = false
    fillWidth(to: clipWidth)
  }

  /// A double-click on a heading's divider fits the column at its left to its widest cell;
  /// with ⌥, every column. The filler then fills again (`outlineViewColumnDidResize`).
  func outlineView(_ outlineView: NSOutlineView, sizeToFitWidthOfColumn column: Int) -> CGFloat {
    let tableColumn = outlineView.tableColumns[column]
    if NSApp?.currentEvent?.modifierFlags.contains(.option) == true {
      for other in outlineView.tableColumns where other !== tableColumn && !other.isHidden {
        other.width = fittingWidth(of: other)
      }
    }
    return fittingWidth(of: tableColumn)
  }

  /// A heading's double-click: fits its column, or with ⌥ every shown column.
  func fit(_ column: NSTableColumn, all: Bool) {
    for each in all ? outline.tableColumns.filter({ !$0.isHidden }) : [column] {
      each.width = fittingWidth(of: each)
    }
  }

  /// The width that shows the column's heading and its widest cell whole: Name's rows as
  /// drawn (their indent included); State's, Progress's, Working In's, Last Active's and
  /// Kind's longest words on screen (item 003908: Last Active's full words, not a fixed room); a slot's
  /// own width.
  func fittingWidth(of tableColumn: NSTableColumn) -> CGFloat {
    here { fittingWidthHere(of: tableColumn) }
  }

  private func fittingWidthHere(of tableColumn: NSTableColumn) -> CGFloat {
    guard let column = ListColumn(rawValue: tableColumn.identifier.rawValue) else { return tableColumn.width }
    var cells: [CGFloat] = []
    let rows = outline.rows(in: outline.visibleRect)
    let onScreen = (rows.location..<(rows.location + rows.length)).compactMap { node(atRow: $0)?.item.kind }
    if column == .time {
      let now = Date()
      cells = onScreen.compactMap { listTimeWords(of: $0, now: now) }.map(Self.timeWidth)
    } else if column == .state {
      let now = Date()
      cells = onScreen.compactMap { model.listState(of: $0)?.text(at: now) }.map(ListStateCell.fittingWidth)
    } else if column == .kind {
      // The longest kind of the rows on screen.
      cells = onScreen.compactMap { model.listKind(of: $0, fileKinds: fileKinds) }.map(ListKindCell.fittingWidth)
    } else if column == .role {
      cells = onScreen.compactMap { model.listRole(of: $0) }.map(ListRoleCell.fittingWidth)
    } else if column == .workingIn {
      cells = onScreen.compactMap { model.listWorkingIn(of: $0)?.words }.map(ListWorkingInCell.fittingWidth)
    } else if column == .provider {
      cells = onScreen.compactMap { model.listProvider(of: $0)?.words }.map(ListModelCell.fittingWidth)
    } else if column == .model {
      cells = onScreen.compactMap { model.listModel(of: $0)?.words }.map(ListModelCell.fittingWidth)
    } else if column == .progress {
      cells = onScreen.compactMap { model.listProgress(of: $0)?.text }.map(ListProgressCell.fittingWidth)
    } else if let slot = column.slot {
      cells = [slot.width + 8]
    } else {
      let index = outline.column(withIdentifier: tableColumn.identifier)
      for row in 0..<outline.numberOfRows {
        guard let node = node(atRow: row) else { continue }
        let offset = outline.frameOfCell(atColumn: index, row: row).minX - outline.rect(ofColumn: index).minX
        cells.append(ListNameCell.fittingWidth(model.listRowLook(of: node.item), offset: offset))
      }
    }
    return Self.fittedWidth(title: tableColumn.headerCell.cellSize.width, cells: cells, minWidth: tableColumn.minWidth)
  }

  /// A row's Last Active words, in full, as its cell shows them when they fit: an agent's
  /// how soon its limit lifts, else its idle time; another row's `listLastActive`. None for
  /// an open file's row, whose cell shows its editor mark.
  private func listTimeWords(of kind: AppModel.SidebarItem.Kind, now: Date) -> String? {
    switch kind {
    case .session(let id):
      guard let session = model.store.session(id) else { return nil }
      if let liftsAt = SessionRowPresentation(session, now: now).limitLiftsAt {
        return SessionRowPresentation.relativeTime(liftsAt, now: now, style: .full, lift: true)
      }
      return SessionRowPresentation.relativeTime(
        model.store.shownLastActivity(of: session), now: now, style: .full)
    case .viewer:
      return nil
    default:
      return model.listLastActive(of: kind).map {
        SessionRowPresentation.relativeTime($0, now: now, style: .full)
      }
    }
  }

  /// A column's width before any is saved: State's fits its longest words, Last Active's
  /// "59 minutes ago", Kind's "Microspace" (the navigation columns design, steps 1 and 2),
  /// Working In's "$/docs/plans/" (item 102545), Progress's "10 of 10 · tests" (item
  /// 074815).
  static func openingWidth(of column: ListColumn) -> CGFloat {
    switch column {
    case .progress: max(column.width, ListProgressCell.fittingWidth(progressOpeningWords))
    case .workingIn: max(column.width, ListWorkingInCell.fittingWidth("$/docs/plans/"))
    case .provider: max(column.width, ListModelCell.fittingWidth("claude-code (anthropic2)"))
    case .model: max(column.width, ListModelCell.fittingWidth("large (opus-5-5)"))
    case .state: max(column.width, ListRowState.allWords.map(ListStateCell.fittingWidth).max() ?? 0)
    case .time: max(column.width, timeWordsWidth)
    case .kind: max(column.width, ListKindCell.fittingWidth("Microspace"))
    case .role: max(column.width, ListRoleCell.fittingWidth("coordinator"))
    default: column.width
    }
  }

  /// The words Progress opens wide enough for: a short count and label.
  static let progressOpeningWords = HarnessAgentProgress(done: 10, total: 10, label: "tests").text

  /// Last Active's room for its full words (the navigation columns design, step 2): "59
  /// minutes ago" in the Mac's language, in the caption font, with the cell's margin.
  static var timeWordsWidth: CGFloat {
    timeWidth(
      SessionRowPresentation.relativeTime(
        Date(timeIntervalSinceReferenceDate: 0), now: Date(timeIntervalSinceReferenceDate: 59 * 60),
        style: .full))
  }

  /// The room for Last Active's `words`: the caption font with its digits monospaced, as the
  /// cell draws them, and the cell's margin.
  static func timeWidth(_ words: String) -> CGFloat {
    let caption = NSFont.preferredFont(forTextStyle: .caption1)
    let font = NSFont.monospacedDigitSystemFont(ofSize: caption.pointSize, weight: .regular)
    return ((words as NSString).size(withAttributes: [.font: font]).width + 8).rounded(.up)
  }

  /// The widest of the heading, the cells and the column's minimum, in whole points.
  static func fittedWidth(title: CGFloat, cells: [CGFloat], minWidth: CGFloat) -> CGFloat {
    max(minWidth, title, cells.max() ?? 0).rounded(.up)
  }

  /// The rows a right-click on row `clicked` acts on (finding 94): the selection when the
  /// row is in it, else the row alone. The selection never changes.
  static func menuRows<Row>(clicked: Int, selected: IndexSet, row: (Int) -> Row?) -> [Row] {
    guard clicked >= 0 else { return [] }
    return (selected.contains(clicked) ? Array(selected) : [clicked]).compactMap(row)
  }

  /// The tree's right-click menu on row `clicked`, for `menuRows`.
  func fillTreeMenu(_ menu: NSMenu, clicked: Int) {
    let rows = Self.menuRows(clicked: clicked, selected: outline.selectedRowIndexes) {
      node(atRow: $0)?.item
    }
    fillRowMenu(menu, rows: rows, canRename: true)
  }

  /// A path bar name's menu (finding 100): its row's, as the tree's for that row alone.
  /// Rename… only on a name the list shows, where the name can be edited.
  func fillPathMenu(_ menu: NSMenu, _ part: ListPathItem) {
    guard let row = pathRow(of: part) else { return }
    fillRowMenu(menu, rows: [row], canRename: part.isListed)
  }

  /// The row a path bar name stands for: the list's, else the root's or the tree node's
  /// above the list.
  private func pathRow(of part: ListPathItem) -> AppModel.SidebarItem? {
    here { pathRowHere(of: part) }
  }

  private func pathRowHere(of part: ListPathItem) -> AppModel.SidebarItem? {
    let build = SidebarBuild(model: model)
    if part.isListed, let row = model.listItems(build: build).first(where: { $0.id == part.key }) {
      return row
    }
    guard let key = part.key as? String else { return nil }
    if key == MacroSpaceTree.rootKey {
      return AppModel.SidebarItem(kind: .root, depth: 0, id: AnyHashable(key))
    }
    guard let node = model.listNode(for: key, build: build) ?? model.skeletonNode(for: key) else { return nil }
    return AppModel.SidebarItem(kind: AppModel.itemKind(node), depth: 0, id: AnyHashable(key))
  }

  /// What draws the rows' menus (the shared builder, 021502); held here, since a menu
  /// item holds its target weakly.
  lazy var rowMenus = RowMenuBuilder(model: model, macroWindow: macroWindow) { [weak self] in self?.view.window }

  /// The rows' menu: `AppModel.rowMenuPlan`'s groups, drawn by `rowMenus`. The tree's and
  /// the path bar's (item 135231).
  func fillRowMenu(_ menu: NSMenu, rows: [AppModel.SidebarItem], canRename: Bool) {
    rowMenus.fillRowMenu(menu, rows: rows, canRename: canRename)
  }
}

/// A click on a row that isn't selected selects it without the list taking the keyboard
/// (item 20261130022949), as `SidebarClickFocus` did for the old sidebar, whose check (a
/// source list) this plain list never passed.
///
/// - **Why:** a focused list draws its selection emphasised, its sparkles white; the shown
///   agent's composer then took the keyboard back, so the sparkles flashed white, then blue.
/// - **The list keeps the keyboard** when it already has it, and takes it on a click on the
///   row already selected.
@MainActor final class ListClickFocus {
  private weak var outline: ListOutlineView?
  nonisolated(unsafe) private var monitor: Any?

  init(outline: ListOutlineView) {
    self.outline = outline
    monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
      self?.mouseDown(event)
      return event
    }
  }

  deinit {
    if let monitor { NSEvent.removeMonitor(monitor) }
  }

  private func mouseDown(_ event: NSEvent) {
    // A refusal the outline's own mouse-down never ended (the click went elsewhere).
    outline?.refusesFirstResponder = false
    guard let outline, let window = outline.window, event.window === window,
      let hit = window.contentView?.superview?.hitTest(event.locationInWindow),
      hit.isDescendant(of: outline)
    else { return }
    let point = outline.convert(event.locationInWindow, from: nil)
    let focused = SidebarClickFocus.hasFocus(outline, in: window)
    guard SidebarClickFocus.shouldRefuseFocus(outline, at: point, listFocused: focused)
    else { return }
    // The click's focus step runs as the event is dispatched, straight after this monitor;
    // the outline's `mouseDown` gives the list its focus back once the click is done.
    outline.refusesFirstResponder = true
  }
}

/// The outline, passing its keys to the controller first, with Finder's indents and
/// chevrons (tour finding 58, measured from Finder's list view): a level is 15 points; at
/// each level the chevron's centre is 8 points in, the icon's 16 points after it, and the
/// name 13 after that (`ListNameCell`'s icon and gap). The chevron is Finder's: a thin
/// `chevron.right` (`chevron.down` open), in the secondary label colour.
final class ListOutlineView: NSOutlineView {
  var keyHandler: ((NSEvent) -> Bool)?

  /// Edit ▸ Paste and Move Item Here, when the list is the first responder (item 103850):
  /// the controller pastes the pasteboard's files. Copy is the controller's own
  /// (`ListNavigatorController+Copy`).
  var pasteRows: ((_ move: Bool) -> Void)?
  var canPasteRows: (() -> Bool)?

  @objc func paste(_ sender: Any?) { pasteRows?(false) }
  @objc func moveItemHere(_ sender: Any?) { pasteRows?(true) }

  override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
    switch item.action {
    case #selector(paste(_:)), #selector(moveItemHere(_:)): return canPasteRows?() ?? false
    default: return super.validateUserInterfaceItem(item)
    }
  }

  /// One level's indent.
  static let indent: CGFloat = 15
  /// The chevron's centre, from the Name column's left edge, at level 0.
  static let chevronInset: CGFloat = 8
  /// The Name cell's left edge, at level 0: its icon's centre (10 points into the cell)
  /// lands 16 points after the chevron's.
  static let cellInset: CGFloat = 14
  /// The chevron's box.
  static let chevronSize: CGFloat = 12

  /// Where the chevron's centre sits at `level`, from the column's left edge.
  static func chevronCentre(level: Int, indent: CGFloat = ListOutlineView.indent) -> CGFloat {
    chevronInset + CGFloat(max(0, level)) * indent
  }

  /// Where the Name cell starts at `level`, from the column's left edge.
  static func cellStart(level: Int, indent: CGFloat = ListOutlineView.indent) -> CGFloat {
    cellInset + CGFloat(max(0, level)) * indent
  }

  /// Finder's chevron: thin, small, in the secondary label colour.
  static func chevron(expanded: Bool) -> NSImage? {
    NSImage(systemSymbolName: expanded ? "chevron.down" : "chevron.right", accessibilityDescription: nil)?
      .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 10, weight: .medium))
  }

  override func frameOfOutlineCell(atRow row: Int) -> NSRect {
    let frame = super.frameOfOutlineCell(atRow: row)
    guard !frame.isEmpty, let column = outlineColumnIndex else { return frame }
    let centre = rect(ofColumn: column).minX + Self.chevronCentre(level: level(forRow: row), indent: indentationPerLevel)
    let size = Self.chevronSize
    return NSRect(x: centre - size / 2, y: frame.midY - size / 2, width: size, height: size)
  }

  override func frameOfCell(atColumn column: Int, row: Int) -> NSRect {
    let frame = super.frameOfCell(atColumn: column, row: row)
    guard column == outlineColumnIndex, row >= 0 else { return frame }
    let columnRect = rect(ofColumn: column)
    let x = columnRect.minX + Self.cellStart(level: level(forRow: row), indent: indentationPerLevel)
    return NSRect(x: x, y: frame.minY, width: max(0, columnRect.maxX - x), height: frame.height)
  }

  /// The Name column's index now (the columns can be reordered); nil without one.
  private var outlineColumnIndex: Int? {
    guard let outlineTableColumn else { return nil }
    let index = column(withIdentifier: outlineTableColumn.identifier)
    return index >= 0 ? index : nil
  }

  /// AppKit's disclosure button, with Finder's chevron for its two states.
  override func makeView(withIdentifier identifier: NSUserInterfaceItemIdentifier, owner: Any?) -> NSView? {
    let view = super.makeView(withIdentifier: identifier, owner: owner)
    if identifier == NSOutlineView.disclosureButtonIdentifier, let button = view as? NSButton {
      button.setButtonType(.toggle)
      button.isBordered = false
      button.imagePosition = .imageOnly
      button.imageScaling = .scaleNone
      button.image = Self.chevron(expanded: false)
      button.alternateImage = Self.chevron(expanded: true)
      button.contentTintColor = .secondaryLabelColor
    }
    return view
  }

  /// The controller's keys first; the rest, Space included, go on to the outline's
  /// type-select.
  override func keyDown(with event: NSEvent) {
    if keyHandler?(event) == true { return }
    super.keyDown(with: event)
  }

  /// The click is done (AppKit's tracking loop has returned): a refusal of the keyboard
  /// for it (`ListClickFocus`) ends, so the next click or Tab can focus the list.
  override func mouseDown(with event: NSEvent) {
    super.mouseDown(with: event)
    refusesFirstResponder = false
  }

  // MARK: Autoscroll while a drag is over the list (item 134109)

  /// When the drag's autoscroll last ran (`systemUptime`, monotonic); nil outside the bands
  /// and between drags, so the first update in a band only starts the clock.
  private var lastAutoscroll: TimeInterval?

  /// AppKit's own handling, then the scroll for where the pointer is (`ListDragScroll`);
  /// AppKit sends updates while the pointer rests, so a still pointer keeps scrolling.
  override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
    let operation = super.draggingUpdated(sender)
    let pointerY = convert(sender.draggingLocation, from: nil).y
    autoscroll(speed: ListDragScroll.speed(pointerY: pointerY, visible: unobscuredRect))
    return operation
  }

  override func draggingExited(_ sender: NSDraggingInfo?) {
    if NSOutlineView.instancesRespond(to: #selector(NSView.draggingExited(_:))) {
      super.draggingExited(sender)
    }
    resetAutoscroll()
  }

  override func draggingEnded(_ sender: NSDraggingInfo) {
    if NSOutlineView.instancesRespond(to: #selector(NSView.draggingEnded(_:))) {
      super.draggingEnded(sender)
    }
    resetAutoscroll()
  }

  /// The part of the list the headings don't cover: the clip view's bounds less its
  /// `contentInsets`, in the outline's coordinates.
  var unobscuredRect: NSRect {
    guard let clip = enclosingScrollView?.contentView else { return visibleRect }
    return convert(ListDragScroll.unobscured(bounds: clip.bounds, insets: clip.contentInsets), from: clip)
  }

  /// Moves the list by `speed` (points per second, negative for up) for the time since the
  /// last call, clamped to the content (`constrainBoundsRect` honours `contentInsets`, so
  /// the top is `-contentInsets.top`); a speed of 0 stops the clock. `now` is for tests.
  func autoscroll(speed: CGFloat, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
    let last = lastAutoscroll
    lastAutoscroll = speed == 0 ? nil : now
    guard speed != 0, let last, let scroll = enclosingScrollView else { return }
    let clip = scroll.contentView
    var bounds = clip.bounds
    bounds.origin.y += ListDragScroll.step(speed: speed, elapsed: now - last)
    let origin = clip.constrainBoundsRect(bounds).origin
    guard origin != clip.bounds.origin else { return }
    clip.scroll(to: origin)
    scroll.reflectScrolledClipView(clip)
  }

  /// The drag left the list or ended: the next update in a band starts the clock afresh.
  func resetAutoscroll() {
    lastAutoscroll = nil
  }
}

/// A row of column 1. The stand-in's (`sidebarStandIn`) gets the sidebar's solid accent
/// outline: the row above a selection the list doesn't show.
final class ListRowView: NSTableRowView {
  static let identifier = NSUserInterfaceItemIdentifier("ListRowView")

  var isStandIn = false {
    didSet { if isStandIn != oldValue { needsDisplay = true } }
  }

  override func drawBackground(in dirtyRect: NSRect) {
    super.drawBackground(in: dirtyRect)
    guard isStandIn else { return }
    // As the old sidebar drew it: 2 points, corner radius 6, inside the row, in the standard blue.
    let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 6, yRadius: 6)
    path.lineWidth = 2
    StandardBlue.nsColor.setStroke()
    path.stroke()
  }
}

/// The list's headings: a double-click away from a divider fits that column to its widest
/// cell, ⌥ every column (item 232611); one on a divider is AppKit's, which asks the
/// delegate's `sizeToFitWidthOfColumn`. A single click and a drag (reordering) are AppKit's.
final class ListHeaderView: NSTableHeaderView {
  var fit: ((NSTableColumn, _ all: Bool) -> Void)?
  /// The headings' height, their line included (item 112531): a column's header and the
  /// 1 pt divider under it, so the line under the headings meets the one under the content
  /// panel's title. AppKit's own is 28, its line inside, a point above the content's. AppKit
  /// draws the line half a point above the headings' bottom (`lineLift`, by the pixels at 2x,
  /// `OutsideHeaderLinesSnapshotTests`), so the headings are that much taller again.
  static let height: CGFloat = ColumnHeaderLook.height + 1 + lineLift
  /// How far above the headings' bottom AppKit draws their line.
  static let lineLift: CGFloat = 0.5
  /// How near a divider a click counts as on it.
  static let dividerSlop: CGFloat = 4

  override func mouseDown(with event: NSEvent) {
    let point = convert(event.locationInWindow, from: nil)
    if event.clickCount == 2, let tableView {
      let index = column(at: point)
      if index >= 0, Self.fitsColumn(at: point.x, in: headerRect(ofColumn: index)) {
        fit?(tableView.tableColumns[index], event.modifierFlags.contains(.option))
        return
      }
    }
    super.mouseDown(with: event)
  }

  /// A double-click at `x` fits the heading's column unless it is on a divider.
  static func fitsColumn(at x: CGFloat, in rect: NSRect) -> Bool {
    x - rect.minX > dividerSlop && rect.maxX - x > dividerSlop
  }

  // MARK: A drag over the headings scrolls the list up (item 134109)

  /// A drag over the headings scrolls the list up at full speed, as the Finder's list view
  /// does, on the outline's clock; the headings take no drop.
  override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    scrollUp()
    return []
  }

  override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
    scrollUp()
    return []
  }

  override func draggingExited(_ sender: NSDraggingInfo?) {
    (tableView as? ListOutlineView)?.resetAutoscroll()
  }

  private func scrollUp() {
    (tableView as? ListOutlineView)?.autoscroll(speed: -ListDragScroll.maxSpeed)
  }
}

/// The Name cell: Finder's icon (or the sidebar's symbol), the joined names quieter, then
/// the name, which Rename… edits in place. Right after the name come its marks
/// (`ListNameMarks`, item 135233): a starred agent's yellow star (230508), the recipient's
/// envelope and the waiting-mail envelope, or the unsandboxed shell's yellow triangle
/// (101631), at a jagged position. A file's agent
/// is a row of its own under the file (084222).
final class ListNameCell: NSTableCellView {
  static let identifier = NSUserInterfaceItemIdentifier("name")
  /// Holds every row icon still, as under Reduce Motion: for the screenshot tests.
  static var iconsStill = false

  /// An agent's sparkle or a shell's cog, in the image's place (item 232958).
  let rowIcon = RowIconView(size: 16)
  /// The agent's own colour, a thin bar at the leading edge (item 073538).
  let swatch = NSView()
  /// The row the icon shows, and its last kick: another row's look starts it afresh.
  private var iconRow: AnyHashable?
  private var iconKick: Double?
  /// The marks after the name, in order: the stay-awake cup (013528), the recipient's
  /// envelope, the waiting-mail envelope (item 135233), the unsandboxed shell's triangle
  /// (101631), then last a starred agent's star (230508; last since item 104831).
  let starMark = NSImageView()
  let staysAwakeMark = NSImageView()
  let recipientMark = NSImageView()
  let mailMark = NSImageView()
  let unsandboxedMark = NSImageView()
  private let marks = NSStackView()
  /// The agent's progress bar, the last thing in the cell (item 074815): by the cell's edge
  /// while there is room, so the bars line up down the list; short of room, the name gives
  /// way first, and the bar never.
  let progressBar = PaneProgressBar(width: RowSlot.progress.width)
  /// The progress the bar shows, re-read each minute so it turns stale on its own.
  private var progress: HarnessAgentProgress?
  private let tick = ListMinuteTick()
  /// The marks follow the name and end by the cell's edge. While a rename is under way the
  /// name runs to the edge instead.
  private var marksToName: NSLayoutConstraint?
  private var marksToEdge: NSLayoutConstraint?
  private var fieldToEdge: NSLayoutConstraint?
  /// The bar after the marks, by the edge; active only while it shows.
  private var barPlace: [NSLayoutConstraint] = []

  /// The gap between the name and its first mark, and between the marks.
  static let markGap: CGFloat = 3
  /// The least gap before the progress bar.
  static let barGap: CGFloat = 6
  /// An envelope's width (the sidebar's mail slot).
  static let envelopeWidth: CGFloat = 16

  init() {
    super.init(frame: .zero)
    identifier = Self.identifier
    rowIcon.translatesAutoresizingMaskIntoConstraints = false
    rowIcon.isHidden = true
    let image = NSImageView()
    image.translatesAutoresizingMaskIntoConstraints = false
    image.imageScaling = .scaleProportionallyDown
    let field = NSTextField(labelWithString: "")
    field.translatesAutoresizingMaskIntoConstraints = false
    field.lineBreakMode = .byTruncatingMiddle
    // One line, cut in the middle, however narrow the column (item 232540: it wrapped).
    field.maximumNumberOfLines = 1
    field.usesSingleLineMode = true
    field.cell?.wraps = false
    field.cell?.isScrollable = false
    field.isEditable = false
    field.isSelectable = false
    // The name keeps its own width while there is room, so the marks sit right after it;
    // short of room, it gives way and truncates in the middle, the marks never.
    field.setContentHuggingPriority(.defaultHigh, for: .horizontal)
    field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    setUpMarks()
    swatch.translatesAutoresizingMaskIntoConstraints = false
    swatch.wantsLayer = true
    swatch.layer?.cornerRadius = 1.5
    swatch.isHidden = true
    addSubview(swatch)
    addSubview(image)
    addSubview(rowIcon)
    addSubview(field)
    addSubview(marks)
    progressBar.translatesAutoresizingMaskIntoConstraints = false
    addSubview(progressBar)
    imageView = image
    textField = field
    let toName = marks.leadingAnchor.constraint(equalTo: field.trailingAnchor)
    let toEdge = marks.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -2)
    marksToName = toName
    marksToEdge = toEdge
    fieldToEdge = field.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2)
    let barAtEdge = progressBar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2)
    // Just under the name's hugging: the bar waits by the edge, never stretching the name.
    barAtEdge.priority = NSLayoutConstraint.Priority(NSLayoutConstraint.Priority.defaultHigh.rawValue - 1)
    barPlace = [
      progressBar.leadingAnchor.constraint(greaterThanOrEqualTo: marks.trailingAnchor, constant: Self.barGap),
      progressBar.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -2),
      barAtEdge,
    ]
    NSLayoutConstraint.activate([
      swatch.leadingAnchor.constraint(equalTo: leadingAnchor),
      swatch.topAnchor.constraint(equalTo: topAnchor, constant: 2),
      swatch.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
      swatch.widthAnchor.constraint(equalToConstant: 3),
      toName,
      toEdge,
      marks.centerYAnchor.constraint(equalTo: centerYAnchor),
      progressBar.centerYAnchor.constraint(equalTo: centerYAnchor),
      image.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
      image.centerYAnchor.constraint(equalTo: centerYAnchor),
      image.widthAnchor.constraint(equalToConstant: 16),
      image.heightAnchor.constraint(equalToConstant: 16),
      rowIcon.centerXAnchor.constraint(equalTo: image.centerXAnchor),
      rowIcon.centerYAnchor.constraint(equalTo: image.centerYAnchor),
      rowIcon.widthAnchor.constraint(equalToConstant: 16),
      rowIcon.heightAnchor.constraint(equalToConstant: 16),
      field.leadingAnchor.constraint(equalTo: image.trailingAnchor, constant: 5),
      field.centerYAnchor.constraint(equalTo: centerYAnchor),
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  /// The marks' views, each hidden until a look shows it.
  private func setUpMarks() {
    marks.translatesAutoresizingMaskIntoConstraints = false
    marks.orientation = .horizontal
    marks.spacing = Self.markGap
    marks.detachesHiddenViews = true
    marks.setHuggingPriority(.required, for: .horizontal)
    marks.setContentCompressionResistancePriority(.required, for: .horizontal)
    let envelope = NSImage.SymbolConfiguration(pointSize: 11, weight: .regular)
    // Small, as the old sidebar's `StarMark` was beside the title.
    starMark.image = NSImage(
      systemSymbolName: ListNameMarks.starSymbol, accessibilityDescription: "Starred")?
      .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 9, weight: .regular))
    // As small as the star.
    staysAwakeMark.image = NSImage(
      systemSymbolName: ListNameMarks.staysAwakeSymbol,
      accessibilityDescription: ListNameMarks.staysAwakeHelp)?
      .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 9, weight: .regular))
    recipientMark.image = NSImage(
      systemSymbolName: ListNameMarks.recipientSymbol, accessibilityDescription: nil)?
      .withSymbolConfiguration(envelope)
    mailMark.image = NSImage(
      systemSymbolName: ListNameMarks.mailWaitingSymbol, accessibilityDescription: "Has mail")?
      .withSymbolConfiguration(envelope)
    unsandboxedMark.image = NSImage(
      systemSymbolName: ListNameMarks.unsandboxedSymbol, accessibilityDescription: "Unsandboxed")?
      .withSymbolConfiguration(envelope)
    for view in [staysAwakeMark, recipientMark, mailMark, unsandboxedMark, starMark] {
      view.translatesAutoresizingMaskIntoConstraints = false
      view.isHidden = true
      marks.addArrangedSubview(view)
      NSLayoutConstraint.activate([
        view.widthAnchor.constraint(equalToConstant: Self.envelopeWidth),
        view.heightAnchor.constraint(equalToConstant: 16),
      ])
    }
    tintMarks()
  }

  /// The marks' colours: the star yellow, the cup and the recipient's envelope quiet, waiting mail orange
  /// (as the sidebar draws it), the triangle always the caution yellow; white on a selected
  /// row, but for the orange and the yellows.
  private func tintMarks() {
    starMark.contentTintColor = .systemYellow
    staysAwakeMark.contentTintColor = emphasized ? nil : .secondaryLabelColor
    recipientMark.contentTintColor = emphasized ? nil : .secondaryLabelColor
    mailMark.contentTintColor = .systemOrange
    // `StatusTone.caution`'s, as the tabs draw it (`PanelTabStrip`).
    unsandboxedMark.contentTintColor = UnsandboxedMark.color
  }

  /// Shows `marks` after the name: each mark with its tooltip, or hidden.
  private func showMarks(_ look: ListNameMarks) {
    starMark.isHidden = look.starred == nil
    starMark.toolTip = look.starred
    staysAwakeMark.isHidden = look.staysAwake == nil
    staysAwakeMark.toolTip = look.staysAwake
    recipientMark.isHidden = look.recipient == nil
    recipientMark.toolTip = look.recipient?.help
    recipientMark.setAccessibilityLabel(look.recipient?.accessibilityLabel)
    mailMark.isHidden = look.mailWaiting == nil
    mailMark.toolTip = look.mailWaiting
    unsandboxedMark.isHidden = look.unsandboxed == nil
    unsandboxedMark.toolTip = look.unsandboxed
    marks.isHidden = false
  }

  /// Lays the name out for showing: the marks right after it (a gap only when there are
  /// any), ending by the edge.
  private func layOutForShowing(_ look: ListRowLook) {
    fieldToEdge?.isActive = false
    marksToName?.constant = look.marks.isEmpty ? 0 : Self.markGap
    marksToName?.isActive = true
    marksToEdge?.isActive = true
    if Self.showsBar(look) { NSLayoutConstraint.activate(barPlace) } else { NSLayoutConstraint.deactivate(barPlace) }
  }

  /// Shows the look's progress as a bar, hidden without a fraction, and keeps its minute's
  /// tick while it shows.
  private func showProgress(_ look: ListRowLook) {
    progress = Self.showsBar(look) ? look.progress : nil
    progressBar.show(progress)
    runTick()
  }

  private func runTick() {
    tick.run(window != nil && progress != nil) { [weak self] in
      guard let self else { return }
      progressBar.show(progress)
    }
  }

  /// Whether the row draws a bar: a progress with a fraction.
  static func showsBar(_ look: ListRowLook) -> Bool { look.progress?.fraction != nil }

  /// A rename starts: the name runs to the cell's edge, the marks and the bar hidden until
  /// it ends (the next `show`).
  func beginEditing() {
    marks.isHidden = true
    progressBar.isHidden = true
    NSLayoutConstraint.deactivate(barPlace)
    for constraint in [marksToName, marksToEdge] { constraint?.isActive = false }
    fieldToEdge?.isActive = true
  }

  /// Shows `row`'s look. The same row again keeps its icon's motion, and spins it on a
  /// newer kick; another row's starts afresh (`RowIconView.reset`). `background` is the
  /// row's stripe, which the icons' colours are flattened over.
  func show(
    _ look: ListRowLook, isFolder: Bool, row: AnyHashable? = nil, background: NSColor? = nil
  ) {
    let alpha: CGFloat = look.fadesIcon ? 0.5 : 1
    if rowIcon.background != background { rowIcon.background = background }
    if let icon = look.rowIcon {
      showMotion(.still, icon: nil)
      imageView?.image = nil
      imageView?.isHidden = true
      rowIcon.alphaValue = alpha
      Self.showIcon(icon, kick: look.kick, in: rowIcon, fresh: row == nil || row != iconRow, after: iconKick)
      iconRow = row
      iconKick = look.kick
    } else {
      rowIcon.isHidden = true
      iconRow = nil
      iconKick = nil
      imageView?.isHidden = false
      let motion = Self.iconsStill ? .still : look.motion
      // A moving symbol keeps its image while the look stays: a new one restarts the motion.
      if motion == .still || motion != shownMotion || look.icon != shownIcon {
        showMotion(.still, icon: nil)
        imageView?.image = Self.icon(look, isFolder: isFolder)
        showMotion(motion, icon: look.icon)
      }
      tint = look.tint
      tintImage()
      imageView?.alphaValue = alpha
    }
    showAgentColor(look.agentColor)
    guard let field = textField, field.currentEditor() == nil else {
      // A rename under way keeps its field to the edge.
      return
    }
    showMarks(look.marks)
    showProgress(look)
    layOutForShowing(look)
    field.isEditable = false
    field.attributedStringValue = Self.title(look)
    toolTip = look.help
  }

  /// Shows the agent's own colour (item 073538) as a thin bar at the cell's leading edge;
  /// none for a row without one.
  private func showAgentColor(_ name: WindowColor.Name?) {
    swatch.isHidden = name == nil
    guard let name else { return }
    swatch.layer?.backgroundColor = AgentColorLook.swatch(name).cgColor
  }

  /// The row's icon: Finder's for its file or folder, else its symbol or the macrospace's
  /// icon (`side` points square). The path bar's names draw it too (backlog
  /// 20261129235545), so the two always agree; an agent's or a shell's row draws its
  /// `rowIcon` instead, so the bar has its kind's symbol.
  static func icon(_ look: ListRowLook, isFolder: Bool, side: CGFloat = 16) -> NSImage? {
    if let link = look.linkIcon { return FileIcons.icon(for: link) }
    return look.iconURL.map { FileIcons.icon(for: $0, isFolder: isFolder) } ?? look.icon.image(side: side)
  }

  /// Shows `look` in `view`: afresh (`RowIconView.reset`) for another row, else the same
  /// row's icon keeps its motion and spins on a kick newer than `last`.
  private static func showIcon(
    _ look: RowIconLook, kick: Double?, in view: RowIconView, fresh: Bool, after last: Double?
  ) {
    view.isHidden = false
    view.still = iconsStill
    view.icon.topSpeed = look.topSpeed
    if fresh {
      view.reset(look: look, lastKick: kick)
    } else {
      view.look = look
      if let kick, kick > last ?? -.infinity { view.kick(at: kick) }
    }
  }

  /// The symbol's colour, unless the row is selected in a focused window, where it is
  /// white as AppKit draws a template image.
  private var tint = ListIconTint.plain

  /// The symbol's motion as shown, and the icon it moves: the tests read it, since AppKit
  /// doesn't say which effects an image view runs.
  private(set) var shownMotion = ListIconMotion.still
  private var shownIcon: ListIcon?

  private var emphasized: Bool { backgroundStyle == .emphasized }

  private func tintImage() {
    imageView?.contentTintColor = emphasized ? nil : Self.color(tint, over: rowIcon.background)
  }

  /// A tint's colour; nil for the sidebar's own. A state's tone is the agents' palette,
  /// flattened over the row's `background` (off's grey has alpha), in the appearance it's
  /// drawn in.
  static func color(_ tint: ListIconTint, over background: NSColor? = nil) -> NSColor? {
    switch tint {
    case .plain: nil
    case .blue: RowIconPalette.folderBlue
    case .green: .systemGreen
    case .red: .systemRed
    case .tone(let tone):
      NSColor(name: nil) { appearance in
        var color = NSColor.labelColor
        appearance.performAsCurrentDrawingAppearance {
          color = NSColor(cgColor: RowIconPalette.current(over: background).color(tone)) ?? .labelColor
        }
        return color
      }
    }
  }

  /// Starts `motion` on the symbol, stopping any other. The macrospace's drawn icon can't
  /// take a symbol effect, so it pulses by a fade of its layer instead (074105); the Pacer's
  /// disc keeps still, as before.
  private func showMotion(_ motion: ListIconMotion, icon: ListIcon?) {
    guard let image = imageView else { return }
    if shownMotion != .still {
      image.removeAllSymbolEffects(animated: false)
      image.layer?.removeAnimation(forKey: Self.fadeKey)
      effectRunning = false
    }
    shownMotion = motion
    shownIcon = motion == .still ? nil : icon
    motionInWindow = motion != .still && window != nil
    guard windowShowsIt else { return }
    startEffect(motion, icon: icon, on: image)
  }

  /// Whether a motion effect runs on the icon now; the tests read it, as they read `shownMotion`.
  private(set) var effectRunning = false

  private func startEffect(_ motion: ListIconMotion, icon: ListIcon?, on image: NSImageView) {
    effectRunning = motion != .still
    switch motion {
    case .still: break
    // Indefinite effects: each runs until removed.
    case .spin: image.addSymbolEffect(.rotate)
    case .pulse:
      if case .macrospace? = icon { Self.fade(image) } else { image.addSymbolEffect(.pulse) }
    }
  }

  /// Whether the window can be seen at all: hidden or fully covered, a navigation row's
  /// spin, pulse or fade is stilled, as nothing shows it (103735); it starts again when the
  /// window shows. (An agent's working cog is scopekit's `RowIconView`, which does the same.)
  private var windowShowsIt: Bool { window.map(Self.windowShows) ?? true }

  /// How a window is judged to show: a seam, so a test can say it without WindowServer.
  static var windowShows: (NSWindow) -> Bool = { $0.occlusionState.contains(.visible) }

  private var occlusionWatch: NSObjectProtocol?

  isolated deinit {
    if let occlusionWatch { NotificationCenter.default.removeObserver(occlusionWatch) }
  }

  private func watchOcclusion() {
    if let occlusionWatch { NotificationCenter.default.removeObserver(occlusionWatch) }
    occlusionWatch = nil
    guard let window else { return }
    occlusionWatch = NotificationCenter.default.addObserver(
      forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated { self?.occlusionChanged() }
    }
  }

  private func occlusionChanged() {
    guard let image = imageView, shownMotion != .still else { return }
    image.removeAllSymbolEffects(animated: false)
    image.layer?.removeAnimation(forKey: Self.fadeKey)
    effectRunning = false
    if windowShowsIt { startEffect(shownMotion, icon: shownIcon, on: image) }
  }

  /// Whether the motion shown was started while the cell was in a window: AppKit drops a
  /// symbol effect added before then (074105), so `viewDidMoveToWindow` starts it again.
  private(set) var motionInWindow = false

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    watchOcclusion()
    runTick()
    // Out of the window, the effect may be dropped too: start it again on the way back.
    guard window != nil else { motionInWindow = false; return }
    guard shownMotion != .still, !motionInWindow else { return }
    showMotion(shownMotion, icon: shownIcon)
  }

  /// The drawn icon's pulse animation's key on its layer.
  static let fadeKey = "navPulse"

  /// A drawn icon's pulse: its layer fades from 1 to `NavMotion.pulse`'s low point and back,
  /// repeating, as `MacrospaceIconView` does on the phone; none under Reduce Motion.
  private static func fade(_ view: NSImageView) {
    guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
    view.wantsLayer = true
    let fade = CABasicAnimation(keyPath: "opacity")
    fade.fromValue = 1.0
    fade.toValue = NavMotion.pulse.lowOpacity
    fade.duration = NavMotion.pulse.period / 2
    fade.autoreverses = true
    fade.repeatCount = .infinity
    fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
    fade.isRemovedOnCompletion = false
    view.layer?.add(fade, forKey: fadeKey)
  }

  override var backgroundStyle: NSView.BackgroundStyle {
    didSet {
      rowIcon.selected = emphasized
      tintImage()
      tintMarks()
    }
  }

  /// The width that shows the row's whole name, `offset` in from the column's edge: the
  /// icon, the gaps and the field's own inset around the title, the marks and the bar.
  static func fittingWidth(_ look: ListRowLook, offset: CGFloat) -> CGFloat {
    offset + 2 + 16 + 5 + (title(look).size().width + 4).rounded(.up) + marksWidth(look.marks)
      + (showsBar(look) ? barGap + RowSlot.progress.width : 0) + 2
  }

  /// The marks' width, with the gap before each; 0 for none. Every mark is an envelope's
  /// width.
  static func marksWidth(_ marks: ListNameMarks) -> CGFloat {
    CGFloat(marks.count) * (markGap + envelopeWidth)
  }

  /// The name: secondary when quiet. It truncates in the middle: an
  /// attributed string's own paragraph style wins over the field's `lineBreakMode`, and its
  /// default wraps (item 232540).
  static func title(_ look: ListRowLook) -> NSAttributedString {
    let font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
    let paragraph = NSMutableParagraphStyle()
    paragraph.lineBreakMode = .byTruncatingMiddle
    return NSAttributedString(
      string: look.name,
      attributes: [
        .font: font, .foregroundColor: look.isQuiet ? NSColor.secondaryLabelColor : NSColor.labelColor,
        .paragraphStyle: paragraph,
      ])
  }
}

/// A slot column's cell: `ListSlotCell` hosted, reused as the outline reuses its cells.
final class ListSlotHost: NSTableCellView {
  private var host: NSHostingView<WindowColumn<ListSlotCell>>?

  func show(_ content: WindowColumn<ListSlotCell>) {
    if let host {
      host.rootView = content
      return
    }
    let made = NSHostingView(rootView: content)
    made.sizingOptions = []
    made.frame = bounds
    made.autoresizingMask = [.width, .height]
    addSubview(made)
    host = made
  }
}
