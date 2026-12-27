import Foundation
import MacroHarness
import MacsModel
import MacsTerminal

/// The selected item's one row of columns (153923, scope A): the API the views and tests
/// build against. It reads and writes the item's `ItemRow` in the layout book. Until the
/// slots go, they follow it (`applyRowToSlots`); the strip holds its `.item` columns
/// (`AppModel+RowStrip.swift`).
extension AppModel {
  /// The selected item's key; nil when nothing is selected, or the item has no layout of its
  /// own (Location, MCP Servers, Resuming, an orphaned file conversation): its pane shows
  /// alone, with no columns.
  ///
  /// It is the row's key: for a file with its attached agent shown beside it, the agent's
  /// (`slotOwner`), the key `selectedPanels` reads for the arrangement and Tool Calls; for a
  /// file alone, its own `.viewer` key (103817).
  var selectedItemKey: ItemKey? {
    switch slotOwner {
    case .none, .macrospace?: nil
    case let owner?:
      // A guard (050702): today `clickTreeRow` already deselects for a folder or a
      // reminder; only a row that can hold content ever has a layout stored.
      itemKey(of: owner).flatMap { ContentOwner.contentOwner(of: .row($0)) }
    }
  }

  /// The selected item's row; nil exactly when `selectedItemKey` is.
  var selectedRow: ItemRow? {
    selectedItemKey.map { layouts.row(for: $0) }
  }

  /// What the row view lays out: the selected row (the conversation alone when there is
  /// none) and whether it shows as Tabs, as the shown panels say (a file alone is always
  /// Columns, 103321).
  var selectedRowLayout: (row: ItemRow, tabs: Bool) {
    (selectedRow ?? .conversationOnly, selectedPanels?.arrangement == .tabs)
  }

  /// Shows `content` in the selected item's row: a new column at `index` (the end by
  /// default), or the column it already is, brought to the front.
  func showInRow(_ content: RowColumn.Content, at index: Int? = nil) {
    // The defaults file's own-file stand-in never becomes a column (nor starts a viewer).
    guard content != .ownFile else { return }
    editRow { $0.show(content, at: index) }
    if let item = selectedItemKey, selectedRow?.index(of: content) != nil {
      macroWindow.activeColumn = .row(item, content)
      showInTree(content)
    }
  }

  /// The selected row's index of what slot `index` of `panels` holds, if it is there.
  func rowIndex(ofSlot index: Int, in panels: WindowPanels) -> Int? {
    guard panels.slots.indices.contains(index), let content = panels.slots[index],
      let column = columnContent(of: content)
    else { return nil }
    return selectedRow?.index(of: RowColumn.Content(column))
  }

  /// Closes the selected item's column at `index` (not a pinned one, nor the last). An
  /// item's column closes as the strip's ✕ does (`closeColumn`: an editor saves and closes,
  /// a file open only for it is let go), and leaves the row with it (`stripsChanged`); the
  /// front then goes where the row's own close puts it (the column to its left).
  func closeRowColumn(at index: Int) {
    if let row = selectedRow, row.columns.indices.contains(index), !row.columns[index].pinned,
      case .item(let placed) = row.columns[index].content, let showing = columnShowing(placed)
    {
      var after = row
      _ = after.close(at: index)
      let front = after.front.map { after.columns[$0].content }
      closeColumn(showing)
      guard selectedRow?.index(of: .item(placed)) == nil else { return }
      editRow { $0.front = front.flatMap($0.index(of:)) }
      return
    }
    editRow { _ = $0.close(at: index) }
  }

  /// Moves a column of the selected item's row.
  func moveRowColumn(from: Int, to: Int) {
    editRow { $0.move(from: from, to: to) }
  }

  /// A column's width, from a drag of its divider; nil shares what is left.
  func setRowColumnWidth(_ width: Double?, at index: Int) {
    editRow { $0.setWidth(width, at: index) }
  }

  /// In Tabs, brings the column at `index` to the front; it becomes the window's active
  /// column (Close Column's).
  func selectRowFront(_ index: Int) {
    guard let item = selectedItemKey, let row = selectedRow, row.columns.indices.contains(index)
    else { return }
    macroWindow.activeColumn = .row(item, row.columns[index].content)
    editRow { $0.front = index }
  }

  /// View › Viewer or Editor on a file's column of the selected row: the column flips in
  /// place, at the same index, keeping its width, pin and front (153923).
  ///
  /// - **To the editor:** `.viewer` becomes `.item(.editor)`. The file's editor opens,
  ///   unselected (a file open only for columns stays so), and the viewer's slot closes.
  /// - **To the viewer:** `.item(.editor)` becomes `.viewer`. The editor saves first; shown
  ///   nowhere now, it is hidden while it holds its file's row or agent (`keepsEditor`),
  ///   else closed. A writer with a merge waiting stays open, hidden, as `closeHiddenEditors`
  ///   leaves it: the merge needs its closing question (reviewer-3, 114142).
  ///
  /// The flipped column is the window's active column.
  func flipRowColumn(at index: Int, to kind: ViewerSession.Kind) {
    guard let item = selectedItemKey, let row = selectedRow, row.columns.indices.contains(index) else { return }
    defer {
      if let now = selectedRow, now.columns.indices.contains(index), now.columns[index].content != row.columns[index].content {
        macroWindow.activeColumn = .row(item, now.columns[index].content)
      }
    }
    switch (row.columns[index].content, kind) {
    case (.viewer(let microspace, let path), .editor):
      guard offersEditors else { return }
      let placed = Placed.editor(microspace: microspace, path: path)
      let columnOnly = viewers.filter { $0.microspaceID == microspace && $0.path == path }
        .allSatisfy(\.columnOnly)
      guard let editor = openEditor(path: path, in: microspace, selecting: false) else { return }
      if columnOnly { editor.columnOnly = true }
      editRow { $0.columns[index].content = .item(placed) }
      editorTookColumn(placed)
    case (.item(.editor(let microspace, let path)), .viewer):
      let editor = viewer(placed: .editor(microspace: microspace, path: path))
      if let editor { saveLeftEditor(editor) }
      editRow { $0.columns[index].content = .viewer(microspace: microspace, path: path) }
      guard let editor, isHidden(editor) else { return }
      if keepsEditor(editor) {
        showFileTab(.viewer, of: editor)
      } else if !(editor.editor?.merge != nil && editor.editor?.isWriter == true) {
        editor.handle.onEnded = nil
        editor.handle.close()
        removeViewer(editor.id)
      }
    default: return
    }
  }

  /// The selected item's row as it is, in its strip: an `.item` column the row gained,
  /// lost or moved, and its width and front (the swap's `loadStrip`, for the same item). In
  /// every window holding it: another window's stale strip would write the old row back
  /// (engineer-2's 12, a flip in place).
  private func syncStripToRow(of item: ItemKey) {
    for window in everyWindow where window.stripItem == item {
      loadStrip(of: item, in: window)
    }
  }

  /// Columns or Tabs for the selected item: the one path the toolbar's button and the View
  /// menu both take (101616). Written where `selectedPanels` reads it: the shown agent's key
  /// (a file's attached agent's too), else kept unsaved until the key arrives. Nothing with
  /// no conversation to tab to (103321).
  func setArrangement(_ view: ItemLayout.View) {
    guard let panels = selectedPanels, panels.hasConversation else { return }
    panels.setArrangement(PanelArrangement(view))
    if let tree = selectedTree {
      setSelectedTree(view == .tabs ? tree.gatheredAsTabs : tree.spreadAsColumns)
    }
  }

  /// What a shell or viewer column of the selected row shows now: its viewer, its shell, or
  /// its shell's placeholder (its agent stopped); nil for the conversation and Tool Calls
  /// (the agent's pane draws them), and for a column not open yet.
  func liveContent(of column: RowColumn.Content) -> SlotContent? {
    let panels = macroWindow.panels
    return panels.slots.lazy.compactMap { $0 }.first { content in
      switch (column, content) {
      case (.viewer(let microspace, let path), .viewer(let side)):
        side.place.microspaceID == microspace && side.place.path == path
      case (.shell(let microspace, let stamp, let name), .shell(let place)),
        (.shell(let microspace, let stamp, let name), .waitingShell(let place)):
        place.name == name
          && agentKey(of: place.owner) == AgentLayoutKey(microspace: microspace, stamp: stamp)
      default: false
      }
    }
  }

  /// The live viewer behind a `.viewer` column of the selected row; nil until it starts.
  func sideViewer(for column: RowColumn.Content) -> SideViewer? {
    liveContent(of: column)?.viewer
  }

  /// A `.viewer` column's session (engineer-5's name).
  func rowViewer(_ column: RowColumn.Content) -> ViewerSession? {
    sideViewer(for: column)?.session
  }

  /// The shell behind a `.shell` column of the selected row: live, or its placeholder
  /// while its agent is stopped; nil when neither.
  func rowShell(_ column: RowColumn.Content) -> ShellPlace? {
    switch liveContent(of: column) {
    case .shell(let place)?, .waitingShell(let place)?: place
    default: nil
    }
  }

  /// The live terminal behind a `.shell` column of the selected row; nil while its agent
  /// is stopped (the column waits as a placeholder) or the shell isn't open.
  func shellTerminal(for column: RowColumn.Content) -> ShellTerminal? {
    guard case .shell(let place)? = liveContent(of: column) else { return nil }
    return macroWindow.panels.terminal(place)
  }

  /// The selected row's active column, for Close Column: the one last clicked or brought
  /// to the front, while it is in the row; never the conversation.
  var activeRowColumn: Int? {
    guard case .row(let item, let content) = macroWindow.activeColumn, item == selectedItemKey,
      content != .conversation
    else { return nil }
    return selectedRow?.index(of: content)
  }

  /// A click in the selected row's column showing `content` (its `ActiveColumnMarker`):
  /// it becomes the window's active column, the one Close Column closes. A click in the
  /// conversation, which draws no marker, makes none active.
  func activateRowColumn(_ content: RowColumn.Content) {
    guard let item = selectedItemKey, selectedRow?.index(of: content) != nil else { return }
    macroWindow.activeColumn = .row(item, content)
  }

  /// Close Column on the selected row's column `index`: a shell (not the agent's first)
  /// closes, asking first while a command runs; then the column leaves the row. The
  /// conversation and a pinned column never close.
  func closeRowColumn(
    at index: Int, confirm: @MainActor (ShellCloseQuestion) -> Bool
  ) {
    guard let row = selectedRow, row.columns.indices.contains(index) else { return }
    let column = row.columns[index]
    guard column.content != .conversation, !column.pinned else { return }
    if let place = rowShell(column.content), place.name != HarnessShell.firstName,
      let shells = shells(of: place.owner), shells.shell(place.name) != nil
    {
      if shells.closeNeedsAsking(place.name), !confirm(.shell(place.name)) { return }
      shells.close(place.name)
    }
    closeRowColumn(at: index)
  }

  /// Whether the selected row's column `index` is a shell with a command running (not the
  /// agent's first), which Close Other Columns leaves.
  func rowColumnRunsACommand(_ index: Int) -> Bool {
    guard let row = selectedRow, row.columns.indices.contains(index),
      let place = rowShell(row.columns[index].content), place.name != HarnessShell.firstName
    else { return false }
    return shells(of: place.owner)?.closeNeedsAsking(place.name) == true
  }

  private func editRow(_ change: (inout ItemRow) -> Void) {
    guard let item = selectedItemKey else { return }
    // A selection whose swap hasn't run yet (`syncFocus` comes later) swaps now, so the
    // slots below are this item's.
    if macroWindow.panels.owner != slotOwner { syncItemLayout() }
    var row = layouts.row(for: item)
    change(&row)
    guard row.normalized != layouts.row(for: item) else { return }
    layouts.setRow(row, for: item)
    applyRowToSlots(of: item)
    syncStripToRow(of: item)
    leaveRowFrontEditor()
  }

  /// The editor in front of the selected row, as an `.item(.editor)` column; nil for any
  /// other front.
  var rowFrontEditor: Placed? {
    guard let row = selectedRow, let front = row.front, row.columns.indices.contains(front),
      case .item(let placed) = row.columns[front].content, case .editor = placed
    else { return nil }
    return placed
  }

  /// An editor whose row tab leaves the front saves at once (macs-11, 153923), as the old
  /// strip column's did: by a row tab or a column forward (each row edit), a tab of the
  /// agent's panels or Show Next Panel (`AgentPanels.select`, `onRowFrontChanged`), an item
  /// switch (`leaveColumnTabOnItemSwitch`) or the agent-shown switch (`setAgentShown`). One that
  /// stays in front, the same editor in the new row's front too, saves nothing.
  func leaveRowFrontEditor() {
    let window = macroWindow
    let now = rowFrontEditor
    defer { window.rowFrontEditor = now }
    guard let left = window.rowFrontEditor, left != now, let editor = viewer(placed: left) else { return }
    saveNow(editor)
  }

  /// An editor a flip to its viewer leaves saves here, once. The windows showing the flipped
  /// row (the active one, and any whose strip is that row: the ones `syncStripToRow` reloads)
  /// forget it in front, so the row edit after the flip (`leaveRowFrontEditor`) doesn't save
  /// it again. A window showing another item's row, the editor in front there too, keeps it:
  /// leaving it there saves (reviewer, 113809).
  func saveLeftEditor(_ editor: ViewerSession) {
    saveNow(editor)
    let placed = Placed.editor(microspace: editor.microspaceID, path: editor.path)
    let item = selectedItemKey
    let active = macroWindow
    for window in everyWindow
    where window.rowFrontEditor == placed && (window === active || (item != nil && window.stripItem == item)) {
      window.rowFrontEditor = nil
    }
  }

  /// Until the swap replaces them, the side slots follow the row: a slot whose column left
  /// the row closes, and a shell or viewer column the slots lack waits to be placed.
  func applyRowToSlots(of item: ItemKey) {
    let panels = macroWindow.panels
    let wanted = layouts.layout(for: item).columns.map(\.content)
    // Pending first, so a slot's close, which saves slots and pending, saves no column
    // the row has dropped.
    panels.pending = panels.pending.filter { wanted.contains($0) }
    for index in panels.slots.indices {
      guard let content = panels.slots[index], let column = columnContent(of: content),
        !wanted.contains(column)
      else { continue }
      closeSlot(index, in: panels)
    }
    let held = panels.slots.compactMap { $0.flatMap(columnContent(of:)) }
    panels.pending = wanted.filter { !held.contains($0) }
    placePending(viewers: true, in: panels)
  }
}
