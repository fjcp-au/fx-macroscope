import FXLog
import Foundation
import MacsModel
import Observation


// MARK: Each window's record in the layout file (macs-22)
//
// The windows design's "Saving and restoring": the layout file keeps each of the
// macrospace's windows, front to back (`LayoutFile.windows`), and launch opens them
// all again (`WindowManager.restoreMacroWindows`).

extension AppModel {
  /// The active window as its record keeps it: the macrospace's open and closed rows
  /// (what is open inside a microspace stays against the microspace, macs-7), the root,
  /// the filter, hidden files, Show Services, the selection (the focused row and those
  /// selected with it), the frame, the columns' widths and hiding, its monitor, whether
  /// it is in full screen (macs-23). No columns: since the strip folded into the rows
  /// (153923) they are the items' own; a held record keeps the columns it holds.
  var windowRecord: WindowRecord {
    let window = macroWindow
    let outside = splitInsideState().outside
    let sidebar = MacroSpaceFolder.SidebarState(
      collapsed: outside.collapsed, expanded: outside.expanded,
      agentFilter: window.agentFilter, showsHiddenFiles: window.showsHiddenFiles,
      showsServices: window.showsServices, showsIdleAgents: window.showsIdleAgents,
      root: window.listRoot)
    var record = WindowRecord(
      id: window.id.uuidString, frame: window.frame, sidebar: sidebar, selection: selectionToSave,
      selectedRows: selectedRowsToSave, favouritesHidden: window.favouritesHidden,
      navigationHidden: window.navigationHidden,
      navigationWidth: window.navigationWidth, favouritesWidth: window.favouritesWidth,
      display: window.display, displayName: window.displayName,
      relativeFrame: window.relativeFrame, fullScreen: window.fullScreen,
      columns: [])
    // A window still holding its record keeps the held columns, selection and rows, and the
    // rest (a frame moved or resized, a width dragged, the folders) as the window has it now:
    // nothing the human changed is lost, and nothing waiting is overwritten.
    if let held = window.heldRecord {
      record.columns = held.columns
      record.selection = held.selection
      record.selectedRows = held.selectedRows
    }
    return record
  }

  /// Puts a saved window back into the active window, in this order:
  ///
  /// - its rows, root, filter, hidden files, Show Services, widths, frame and monitor
  ///   (macs-23)
  /// - what is open inside each microspace
  /// - its selection: the focused row, then the rows selected with it that are still there
  ///
  /// Not full screen: the window manager enters it once the window shows (`placeWindow`).
  /// A root that has gone shows its nearest folder (`listRootNode`).
  func apply(_ record: WindowRecord) {
    let window = macroWindow
    let sidebar = record.sidebar
    dropAgentFilterChange()
    window.collapsedFolders = sidebar.collapsed
    window.expandedFolders = sidebar.expanded
    window.agentFilter = sidebar.agentFilter
    window.showsHiddenFiles = sidebar.showsHiddenFiles
    window.showsServices = sidebar.showsServices
    window.showsIdleAgents = sidebar.showsIdleAgents
    window.listRoot = sidebar.root
    window.favouritesHidden = record.favouritesHidden
    window.navigationHidden = record.navigationHidden
    window.navigationWidth = record.navigationWidth
    window.favouritesWidth = record.favouritesWidth
    window.frame = record.frame
    window.display = record.display
    window.displayName = record.displayName
    window.relativeFrame = record.relativeFrame
    applyInsideState(of: store.microspaces.map(\.id))
    // The agents are the harness's to list, and it lists after its hello: the columns and
    // the selection wait for the listing of each microspace the record names an agent of,
    // held as saved (macs-3, 142505).
    let waiting = microspacesAwaitingListing(for: record)
    if waiting.isEmpty, !awaitsHello(for: record) {
      window.heldRecord = nil
      finishRestore(record)
    } else {
      window.heldRecord = record
      windowLog.debug(
        "window \(window.id.uuidString.prefix(8)) restore held: \(record.columns.count) columns, selection \(WindowManager.describe(record.selection)); waits for \(waiting.count) microspace listing(s): \(waiting.compactMap { store.microspace($0)?.url?.lastPathComponent }.sorted().joined(separator: ", "))\(awaitsHello(for: record) ? "; and the harness's hello (a file or the audit trail)" : "")"
      )
    }
  }

  /// The part of a restore that needs the agents listed: the selection, and the rows
  /// selected with it. A record's columns are not put back: the migration moved them into
  /// the rows (`LayoutBook.foldStrips`), and a window with no selection had no row for them
  /// (the backup keeps them).
  private func finishRestore(_ record: WindowRecord) {
    if let selection = record.selection { restoreSelection(selection) }
    restoreSelectedRows(record.selectedRows ?? [])
  }

  /// The microspaces a record names an agent of (a column, the selection or a row selected
  /// with it) that the harness has not yet listed, while a harness that lists packages is
  /// expected: once its hello says it offers none, nothing waits (the old store is read
  /// from disk). Empty with no harness.
  func microspacesAwaitingListing(for record: WindowRecord) -> [MicroSpace.ID] {
    guard let harness = windowHarness, !(harness.hasSaidHello && !harness.offersPackages) else {
      return []
    }
    var named = Set<MicroSpace.ID>()
    for column in record.columns {
      if case .item(.agent(let microspace, _)) = column.item { named.insert(microspace) }
    }
    for saved in [record.selection] + (record.selectedRows ?? []).map(\.selection) {
      guard let saved, saved.conversation != nil, let path = saved.microspace else { continue }
      named.insert(MicroSpace(url: URL(fileURLWithPath: path)).id)
    }
    return named.filter { store.microspace($0) != nil && packageListingApplied[$0] == nil }
  }

  /// Whether a record's selection is a file or the audit trail while the harness has not
  /// said hello: a viewer or the log can't be asked for before it, so the record waits for
  /// the hello rather than keeping a place of its own (`pendingPlace`, macs-3). Once the
  /// hello is in, `restoreSelection` shows it, or keeps its own wait if it offers none.
  func awaitsHello(for record: WindowRecord) -> Bool {
    guard let harness = windowHarness, !harness.hasSaidHello else { return false }
    let saved = [record.selection] + (record.selectedRows ?? []).map(\.selection)
    return saved.contains { $0?.place == .file || $0?.place == .audit }
  }

  /// Names the windows still holding a record, for the log: a refused listing or a failed
  /// link leaves them empty until a click or a relaunch (macs-3).
  func logHeldWindows(because why: String) {
    for window in macroWindows {
      guard let record = window.heldRecord else { continue }
      let waiting = microspacesAwaitingListing(for: record).compactMap {
        store.microspace($0)?.url?.lastPathComponent
      }
      windowLog.info(
        "window \(window.id.uuidString.prefix(8)) still holds its record (\(why)): waits for \(waiting.sorted().joined(separator: ", ")) listing(s)"
      )
    }
  }

  /// Restores each window whose held record now has every microspace it waited for listed,
  /// then saves it (its first save since the restore). Called as a listing lands and as a
  /// hello arrives.
  func settleHeldRecords() {
    for window in macroWindows {
      guard let record = window.heldRecord, microspacesAwaitingListing(for: record).isEmpty,
        !awaitsHello(for: record)
      else { continue }
      window.heldRecord = nil
      within(window) { finishRestore(record) }
      windowLog.debug(
        "window \(window.id.uuidString.prefix(8)) restored from its held record: \(placements.window(window.id).columns.count) of \(record.columns.count) columns kept"
      )
      saveWindowRecord(window)
    }
  }

  /// A click in a waiting window drops the record it held: the click's selection stands, and
  /// the window saves from then on.
  func dropHeldRecord(of window: MacroWindow) {
    guard window.heldRecord != nil else { return }
    window.heldRecord = nil
    windowLog.debug("window \(window.id.uuidString.prefix(8)) held record dropped: the human chose first (a click, or a package he opened)")
  }

  /// The rows selected with the focused one, as the record keeps them: each tree row by
  /// its key, an agent's by its conversation, a viewer's by its file, a place by its name.
  /// Nil with one row selected; a row with no lasting name (a shell, an orphan) is left out.
  var selectedRowsToSave: [WindowRecord.Row]? {
    guard let multi = macroWindow.multiSelection, multi.primary == sidebarSelection else {
      return nil
    }
    // In the sidebar's order, so the record reads the same each time it is saved.
    let order = selectableItems.map(\.id)
    let listed = order.filter { $0 != multi.primary && multi.ids.contains($0) }
    let unlisted = multi.ids.subtracting(listed).subtracting([multi.primary])
      .sorted { "\($0)" < "\($1)" }
    let rows = (listed + unlisted).compactMap(savedRow(for:))
    return rows.isEmpty ? nil : rows
  }

  /// A selected row's lasting name, or nil for a row with none.
  private func savedRow(for id: AnyHashable) -> WindowRecord.Row? {
    if let key = id.base as? String { return .init(tree: key) }
    guard let uuid = id.base as? UUID else { return nil }
    if let place = Self.savedPlaces.first(where: { $0.value == uuid })?.key {
      return .init(selection: .init(place: place))
    }
    if let viewer = viewer(uuid), let path = store.microspace(viewer.microspaceID)?.url?.path {
      return .init(selection: .init(microspace: path, place: .file, file: viewer.path))
    }
    guard let session = store.session(uuid), session.kind == .microAgent,
      let conversation = session.conversationID,
      let path = store.microspace(session.microspaceID)?.url?.path
    else { return nil }
    return .init(selection: .init(microspace: path, conversation: conversation))
  }

  /// The places a row of the window's own stands for, by the row's id.
  private static var savedPlaces: [MacroSpaceSettings.Selection.Place: UUID] {
    [
      .macromail: macromailRowID, .audit: auditRowID, .resuming: resumingRowID,
      .pacer: pacerRowID, .providers: providersRowID, .mcpServers: mcpServersRowID,
      .location: locationRowID, .defaultProvider: defaultProviderRowID,
    ]
  }

  /// Selects `rows` with the focused row again, those still there; nothing is opened or
  /// started for them. Nothing without a focused row.
  func restoreSelectedRows(_ rows: [WindowRecord.Row]) {
    guard let primary = sidebarSelection, !rows.isEmpty else { return }
    let ids = Set(rows.compactMap(rowID(for:)).filter { $0 != primary })
    guard !ids.isEmpty else { return }
    macroWindow.multiSelection = MultiSelection(ids: ids.union([primary]), primary: primary)
  }

  /// The row a saved row names now, if it is still there.
  private func rowID(for row: WindowRecord.Row) -> AnyHashable? {
    if let key = row.tree {
      return selectableItems.contains { $0.id == AnyHashable(key) } ? AnyHashable(key) : nil
    }
    guard let saved = row.selection else { return nil }
    if let place = saved.place, place != .file {
      return Self.savedPlaces[place].map { AnyHashable($0) }
    }
    guard let microspace = saved.microspace else { return nil }
    let id = MicroSpace(url: URL(fileURLWithPath: microspace)).id
    if saved.place == .file, let file = saved.file {
      return viewers.first { $0.microspaceID == id && $0.path == file }.map { AnyHashable($0.id) }
    }
    guard let conversation = saved.conversation else { return nil }
    return conversationRow(named: conversation, in: id).map { AnyHashable($0.id) }
  }

  /// Saves `window`'s record, unless the manager says not to (quitting, or the window
  /// closed: `recordsWindows`).
  func saveWindowRecord(_ window: MacroWindow) {
    guard recordsWindows(), macroWindows.contains(where: { $0 === window }) else { return }
    let record = within(window) { windowRecord }
    // A save that loses columns is how a restore that dropped them showed up (142505).
    if let before = layouts.windows.first(where: { $0.id == record.id }),
      record.columns.count < before.columns.count
    {
      windowLog.debug(
        "window \(window.id.uuidString.prefix(8)) record saved with fewer columns than it had: \(before.columns.count) -> \(record.columns.count)"
      )
    }
    layouts.setWindow(record)
  }

  /// Saves every window's record, in place: the order is kept (`setWindow`).
  func saveWindowRecords() {
    for window in macroWindows { saveWindowRecord(window) }
  }

  /// Saves `window`'s record on each change to what it keeps of the window's own (its
  /// rows, root, filter, columns, frame, monitor and the rows selected together); the
  /// focused row saves through `onSelectionChanged`. Once a window, from `init` and
  /// `addWindow`, until it is removed. The window's fields are read directly: no `within`,
  /// so no other state is watched. A strip column's width or front, dragged or clicked, is
  /// written to its item's row here (`writeStripToRow`); its columns are written as they
  /// change (`stripsChanged`).
  func observeWindowRecord(_ window: MacroWindow) {
    withObservationTracking {
      _ = (window.collapsedFolders, window.expandedFolders, window.listRoot)
      _ = (window.agentFilter, window.showsHiddenFiles, window.showsServices, window.showsIdleAgents, window.frame)
      _ = (window.favouritesHidden, window.navigationHidden)
      _ = (window.navigationWidth, window.favouritesWidth, window.multiSelection)
      _ = (window.display, window.relativeFrame, window.fullScreen)
      _ = (window.stripFront, window.stripWidths)
    } onChange: { [weak self, weak window] in
      DispatchQueue.main.async {
        MainActor.assumeIsolated {
          guard let self, let window, self.macroWindows.contains(where: { $0 === window })
          else { return }
          // A strip column's width or front is its item's (153923).
          self.writeStripToRow(of: window)
          self.saveWindowRecord(window)
          self.observeWindowRecord(window)
        }
      }
    }
  }
}
