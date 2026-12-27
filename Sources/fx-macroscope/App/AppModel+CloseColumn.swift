import Foundation
import MacroHarness
import MacsModel

// File › Close Column / Close Tab (macs-8; fx-agents-arch's
// `docs/2026-12-06-menus-redesign-design.md`, "The File menu"), and a column header's
// Close Column and Close Other Columns.
//
// - **What it closes** (`columnToClose`): in tab view, the front tab, a slot's or a strip
//   column's (macs-24); else the window's active column of the strip, else the active side
//   slot. Never the navigation's selection.
// - **Active** (`MacroWindow.activeColumn`): the column last clicked in
//   (`ActiveColumnMarker`), opened or brought forward. A click in the navigation or the side
//   panel makes none active.
// - **Every column or slot closes,** however it got there; the side panel's own view (the
//   selected row's), the conversation tab and a file's View and Edit tabs never do.
// - **A shell's slot** closes the shell, asking first while a command runs; the agent's first
//   shell only leaves the slot.
// - **Its title** follows the content panel's mode: Close Tab in tab view, else Close Column.
// - **Close Other Columns** closes every other strip column and slot, the side panel left;
//   editors save as they close; a shell with a running command stays, with no asking.

/// A window's active column, for Close Column and View › Viewer and Editor.
enum ActiveColumn: Hashable, Sendable {
  /// A column of the strip, by its `Showing` id.
  case strip(UUID)
  /// The side slot in focus (`WindowPanels.focusedSlot`); goes with the slots (153923).
  case sideSlot
  /// A column of an item's row, by the item and what the column shows (153923): a close or
  /// a move to its left leaves it naming the same column, and with another item selected
  /// it names nothing (`activeRowColumn`).
  case row(ItemKey, RowColumn.Content)
}

/// A column Close Column can close: a strip column, a side slot by its index, or a column
/// of the selected item's row by its index now (153923; `.slot` goes with the slots).
enum ClosableColumn: Equatable {
  case strip(Showing)
  case slot(Int)
  case row(Int)
}

extension AppModel {
  nonisolated static let closeColumnTitle = "Close Column"
  nonisolated static let closeTabTitle = "Close Tab"
  nonisolated static let closeOtherColumnsTitle = "Close Other Columns"
  /// Why Close Column is greyed.
  nonisolated static let closeColumnNote = "Click in a column of the content panel to close it"

  /// The active window's active strip column, while it is still in the strip.
  var activeStripColumn: Showing? {
    guard case .strip(let id) = macroWindow.activeColumn else { return nil }
    return stripColumns.first { $0.id == id }
  }

  /// The active window's active side slot: the focused slot, shown and holding something,
  /// while a slot is the active column.
  var activeSideSlot: Int? {
    guard macroWindow.activeColumn == .sideSlot, let index = macroWindow.panels.focusedSlot else { return nil }
    return closableSlot(index) ? index : nil
  }

  /// Whether the active window's slot `index` is shown and holds something.
  private func closableSlot(_ index: Int) -> Bool {
    let panels = macroWindow.panels
    return panels.shownSlots.contains(index) && panels.slots.indices.contains(index) && panels.slots[index] != nil
  }

  /// Whether the selected item's panels are in tab view.
  private var inTabView: Bool { selectedPanels?.arrangement == .tabs }

  /// What Close Column closes now: in tab view, the front tab when it is a row column's,
  /// else nothing; otherwise the active strip column, else the active side slot.
  var columnToClose: ClosableColumn? {
    if inTabView {
      // The row's front tab, when it isn't the conversation.
      if let row = selectedRow, row.front != nil, row.columns[row.frontIndex].content != .conversation,
        !row.columns[row.frontIndex].pinned
      {
        return .row(row.frontIndex)
      }
      return nil
    }
    if let column = activeStripColumn { return .strip(column) }
    if let index = activeRowColumn, selectedRow?.columns[index].pinned == false { return .row(index) }
    return activeSideSlot.map(ClosableColumn.slot)
  }

  /// Whether Close Column has a column to close.
  var canCloseActiveColumn: Bool { columnToClose != nil }

  /// Close Tab in tab view, else Close Column.
  var closeActiveColumnTitle: String { inTabView ? Self.closeTabTitle : Self.closeColumnTitle }

  /// File › Close Column: closes `columnToClose` (`closeColumn`, `closeSideSlot`). It stays
  /// the active one until another is clicked or opened, so the item greys.
  func closeActiveColumn(confirm: @MainActor (ShellCloseQuestion) -> Bool = { confirmModal($0) }) {
    switch columnToClose {
    case .strip(let column)?: closeColumn(column)
    case .slot(let index)?: closeSideSlot(index, confirm: confirm)
    case .row(let index)?: closeRowColumn(at: index, confirm: confirm)
    case nil: break
    }
  }

  /// A side slot's Close Column: a shell closes, asking first while a command runs in it,
  /// and leaves the slot; an agent's first shell, a viewer or a placeholder only leaves it.
  func closeSideSlot(
    _ index: Int, in target: WindowPanels? = nil,
    confirm: @MainActor (ShellCloseQuestion) -> Bool = { confirmModal($0) }
  ) {
    let panels = target ?? macroWindow.panels
    guard panels.slots.indices.contains(index), let content = panels.slots[index] else { return }
    if let place = content.shell, place.name != HarnessShell.firstName, let shells = shells(of: place.owner) {
      if shells.closeNeedsAsking(place.name), !confirm(.shell(place.name)) { return }
      shells.close(place.name)
    }
    closeSlot(index, in: panels)
  }

  /// Whether Close Other Columns has another strip column or a slot of `window`'s to close.
  func canCloseOtherColumns(than kept: ClosableColumn, in window: MacroWindow) -> Bool {
    let others = otherColumns(than: kept, in: window)
    return !others.strip.isEmpty || !others.slots.isEmpty
      || (window === macroWindow && !otherRowColumns(than: kept).isEmpty)
  }

  // Until the swap removes the slots, a row column may be in a slot too: a row column kept
  // closes the others by the row, else by the slots (one way, so the kept one stays).

  /// Close Other Columns: every other column of `window`'s strip and every other slot
  /// closes, as its ✕ would; the side panel stays. A shell with a running command stays
  /// too, with no asking.
  func closeOtherColumns(than kept: ClosableColumn, in window: MacroWindow) {
    let (strip, slots) = otherColumns(than: kept, in: window)
    within(window) {
      for column in strip { closeColumn(column) }
      for index in slots where !isRow(kept) {
        closeSideSlot(index, in: window.panels, confirm: { _ in false })
      }
      // From the right, so each index still names its column.
      for index in otherRowColumns(than: kept).reversed() {
        closeRowColumn(at: index, confirm: { _ in false })
      }
    }
  }

  /// The selected row's columns other than `kept`, that Close Other Columns closes: not the
  /// conversation, not a pinned one, not a shell with a command running.
  private func otherRowColumns(than kept: ClosableColumn) -> [Int] {
    guard isRow(kept), let row = selectedRow else { return [] }
    return row.columns.indices.filter { index in
      kept != .row(index) && row.columns[index].content != .conversation && !row.columns[index].pinned
        && !rowColumnRunsACommand(index)
    }
  }

  private func isRow(_ column: ClosableColumn) -> Bool {
    if case .row = column { true } else { false }
  }

  /// `window`'s strip columns and shown, filled slots other than `kept`. With a row column
  /// kept, none: the strip is the row's `.item` columns, which `otherRowColumns` closes by
  /// row index, so the kept one is never among them (153923).
  private func otherColumns(than kept: ClosableColumn, in window: MacroWindow) -> (strip: [Showing], slots: [Int]) {
    let strip = isRow(kept) ? [] : placements.window(window.id).columns.filter { kept != .strip($0) }
    let panels = window.panels
    let slots = panels.slots.indices.filter { index in
      !isRow(kept) && panels.shownSlots.contains(index) && panels.slots[index] != nil && kept != .slot(index)
        && !runsACommand(panels.slots[index])
    }
    return (strip, slots)
  }

  /// Whether a slot's shell (not the agent's first) has a command running, so Close Other
  /// Columns leaves it.
  private func runsACommand(_ content: SlotContent?) -> Bool {
    guard let place = content?.shell, place.name != HarnessShell.firstName else { return false }
    return shells(of: place.owner)?.closeNeedsAsking(place.name) == true
  }
}
