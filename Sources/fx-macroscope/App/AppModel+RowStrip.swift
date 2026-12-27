import Foundation
import MacsModel

// The strip folded into the rows (153923; the human, 8 Dec: the strip goes, and every column is
// the selected item's). An item's row keeps the items shown beside it as `.item` columns: an
// agent, an editor. The window's placements still hold them while they show, so an item's
// one place in each window, an attached agent's file and an editor's place work as before;
// but they are the selected item's only: swapped in on a change of selection (`loadStrip`),
// and written back to its row on each change (`writeStripToRow`). The row is the truth.

extension AppModel {
  /// The items a row shows beside its own, left to right: its `.item` columns.
  static func stripItems(of row: ItemRow) -> [Placed] {
    row.columns.compactMap { column in
      if case .item(let placed) = column.content { placed } else { nil }
    }
  }

  /// Whether a row's `.item` column shows what is gone, so it leaves the row: an agent its
  /// listed microspace no longer lists, a fresh agent whose folder has gone. One whose
  /// microspace isn't listed (yet, at launch) stays.
  func isGoneFromRows(_ placed: Placed) -> Bool {
    switch placed {
    case .item(.agent(let microspace, _)):
      return store.microspace(microspace) != nil && session(placed: placed) == nil
    case .item(.freshAgent(let microspace, let folder)):
      guard let space = store.microspace(microspace) else { return false }
      return !(Self.freshAgentDirectory(folder, under: space.url).map(Self.isDirectory) ?? true)
    default:
      return false
    }
  }

  /// Every row showing `old` shows `new` in its place (a new agent's stamp, a fresh agent
  /// started), whichever item is selected. Then `placements` changes the same way, so the
  /// strip's write finds `new` in its place and each column keeps its view; a window whose
  /// strip still differs from its row after that loads it again.
  func replaceInRows(_ old: Placed, with new: Placed, then change: () -> Void) {
    let changed = layouts.replaceInRows(.item(old), with: .item(new))
    if !changed.isEmpty, case .item(.newAgent(let session)) = new { newAgentsInRows.insert(session) }
    change()
    for window in everyWindow {
      guard let item = window.stripItem, changed.contains(item),
        placements.window(window.id).columns.map(\.item) != Self.stripItems(of: layouts.row(for: item))
      else { continue }
      loadStrip(of: item, in: window)
    }
  }

  /// Whether `placed` has one host (`hasOneHost`) and a window other than `window` shows it
  /// (144003): two windows share a row, but such an item draws in one of them only. `window`
  /// leaves it out of its strip (`loadStrip`), and its row keeps it (`writeStripToRow`).
  func isHostedElsewhere(_ placed: Placed, besides window: MacroWindow) -> Bool {
    hasOneHost(placed) && placements.places(of: placed).contains { $0.window != window.id }
  }

  /// Whether a window other than `window` that holds the same item `item` (so shares its
  /// row) shows `placed`: the column is that window's, and the shared row keeps it. A
  /// window on another item showing it took it by a drop, and the row lets it go (050658).
  func isHostedBySharer(_ placed: Placed, of item: ItemKey, besides window: MacroWindow) -> Bool {
    hasOneHost(placed)
      && placements.places(of: placed).contains { place in
        place.window != window.id
          && everyWindow.contains { $0.id == place.window && $0.stripItem == item }
      }
  }

  /// Every window, the active one too (a test's model may hold only that one).
  var everyWindow: [MacroWindow] {
    macroWindows.contains { $0 === macroWindow } ? macroWindows : [macroWindow] + macroWindows
  }

  /// Swaps `item`'s `.item` columns into `window`'s strip, with their widths and front; no
  /// columns for no item. By no rule: a column that leaves keeps its item open (an agent
  /// runs on, an editor is hidden, a file open only for columns stays open until its row's
  /// ✕). A column shown before keeps its view (its `Showing` id). Nothing is written back
  /// meanwhile; the outgoing item's row was written as it changed.
  ///
  /// An item that is gone leaves the row first (`isGoneFromRows`), as a restore left it out.
  /// One with one host that another window shows stays out of this window's strip
  /// (`isHostedElsewhere`, 144003): the window showing it keeps it.
  func loadStrip(of item: ItemKey?, in window: MacroWindow) {
    var row = item.map { layouts.row(for: $0) }
    if let item, let current = row {
      let kept = current.removing { content in
        if case .item(let placed) = content { isGoneFromRows(placed) } else { false }
      }
      if kept.columns.count != current.columns.count {
        layouts.setRow(kept, for: item)
        row = kept
      }
    }
    var unused = placements.window(window.id).columns
    let old = unused
    let items = (row.map(Self.stripItems(of:)) ?? []).filter { placed in
      unused.contains { $0.item == placed } || !isHostedElsewhere(placed, besides: window)
    }
    window.stripLeftOut = Set((row.map(Self.stripItems(of:)) ?? []).filter { !items.contains($0) })
    let columns = items.map { placed in
      if let at = unused.firstIndex(where: { $0.item == placed }) { return unused.remove(at: at) }
      return Showing(item: placed)
    }
    window.stripItem = nil
    if columns != old {
      var next = placements
      next.setColumns(columns, in: window.id)
      placements = next
    }
    var widths: [UUID: CGFloat] = [:]
    var front: UUID?
    for showing in columns {
      let content = RowColumn.Content.item(showing.item)
      guard let row, let index = row.index(of: content) else { continue }
      if let width = row.columns[index].width { widths[showing.id] = CGFloat(width) }
      if row.front == index { front = showing.id }
    }
    if window.stripWidths != widths { window.stripWidths = widths }
    if window.stripFront != front { window.stripFront = front }
    window.stripItem = item
    if !columns.isEmpty, columns != old { openColumnFiles() }
  }

  /// Writes `window`'s strip into the row of the item it holds: the `.item` columns the
  /// strip still shows keep their places in the row, in the strip's order; one new to the
  /// row goes at its end; one the strip closed leaves it. Widths and the front come from
  /// the strip's (`stripWidths`, `stripFront`). Another window holding the same item takes
  /// the row too: two windows on one item share its row. A column the strip left out when
  /// it loaded, since another window showed its item (`stripLeftOut`, 144003), stays in the
  /// row, as does one a window sharing the row took (`isHostedBySharer`); one the strip
  /// showed and then lost to a window on another item (a header dropped there, 050658)
  /// leaves it.
  ///
  /// A viewer the strip gained (an attached agent's file view left beside it by a detach,
  /// `Placements.detach`) is the row's own `.viewer` column: it joins the row after the
  /// strip's, and leaves the strip.
  func writeStripToRow(of window: MacroWindow) {
    guard let item = window.stripItem else { return }
    let all = placements.window(window.id).columns
    let showings = all.filter {
      if case .item = RowColumn.Content(placed: $0.item) { true } else { false }
    }
    let moved = all.filter { !showings.contains($0) }
    let shown = showings.map { RowColumn.Content(placed: $0.item) }
    var old = layouts.row(for: item)
    for showing in moved { old.show(RowColumn.Content(placed: showing.item)) }
    let oldFront = old.front.flatMap { old.columns.indices.contains($0) ? old.columns[$0].content : nil }
    var kept = shown.filter { old.index(of: $0) != nil }[...]
    var columns: [RowColumn] = []
    for column in old.columns {
      guard case .item(let placed) = column.content else {
        columns.append(column)
        continue
      }
      if !shown.contains(column.content),
        window.stripLeftOut.contains(placed) || isHostedBySharer(placed, of: item, besides: window)
      {
        columns.append(column)
        continue
      }
      guard shown.contains(column.content), let content = kept.popFirst(),
        let at = old.index(of: content)
      else { continue }
      columns.append(old.columns[at])
    }
    for content in shown where old.index(of: content) == nil { columns.append(RowColumn(content)) }
    for showing in showings {
      let content = RowColumn.Content(placed: showing.item)
      guard let index = columns.firstIndex(where: { $0.content == content }) else { continue }
      columns[index].width = window.stripWidths[showing.id].map(Double.init)
    }
    var frontContent = oldFront
    if let id = window.stripFront, let showing = showings.first(where: { $0.id == id }) {
      frontContent = RowColumn.Content(placed: showing.item)
    } else if case .item? = oldFront {
      frontContent = Self.leftNeighbor(of: oldFront, in: old, keeping: columns)
    }
    let row = ItemRow(
      columns: columns, front: frontContent.flatMap { content in columns.firstIndex { $0.content == content } }
    ).normalized
    if !moved.isEmpty {
      var next = placements
      next.setColumns(showings, in: window.id)
      placements = next
    }
    guard row != layouts.row(for: item) else { return }
    layouts.setRow(row, for: item)
    for case .item(.item(.newAgent(let session))) in shown { newAgentsInRows.insert(session) }
    if !moved.isEmpty, window === macroWindow, window.panels.owner == slotOwner { applyRowToSlots(of: item) }
    for other in everyWindow where other !== window && other.stripItem == item {
      loadStrip(of: item, in: other)
    }
  }

  /// The front after its `.item` column left the row (a strip ✕, `closeColumn`): the
  /// nearest column to its left in `old` that `columns` keeps, as the row's own close puts
  /// it (`ItemRow.close(at:)`); nil, the conversation, when none is left of it. A front
  /// still kept stays.
  static func leftNeighbor(
    of front: RowColumn.Content?, in old: ItemRow, keeping columns: [RowColumn]
  ) -> RowColumn.Content? {
    guard let front, let at = old.index(of: front) else { return nil }
    let kept = Set(columns.map(\.content))
    if kept.contains(front) { return front }
    return old.columns[..<at].last { kept.contains($0.content) }?.content
  }

  /// A strip column came forward (`MacroWindow.bringColumnForward`) or its tab was clicked:
  /// it is its row's front and the window's active column, as a row column shown is
  /// (`showInRow`).
  func stripColumnForward(_ id: UUID, in window: MacroWindow) {
    guard let item = window.stripItem,
      let showing = placements.window(window.id).columns.first(where: { $0.id == id }),
      case .item = RowColumn.Content(placed: showing.item)
    else { return }
    window.activeColumn = .row(item, .item(showing.item))
    if window.stripFront != id { window.stripFront = id }
    writeStripToRow(of: window)
    if window === macroWindow { leaveRowFrontEditor() }
  }

  /// `placements` changed: each window whose strip changed writes it to its item's row.
  ///
  /// It runs again from inside itself: `writeStripToRow` and `loadStrip` set `placements`
  /// too. It ends after one more pass, since:
  /// - **`loadStrip`** clears the window's `stripItem` before it sets `placements`, so that
  ///   window is skipped here.
  /// - **`writeStripToRow`** sets `placements` only to drop the viewers it moved into the
  ///   row. The next pass finds none to move, and a row already equal, so it sets nothing.
  func stripsChanged(from old: Placements) {
    for window in everyWindow where window.stripItem != nil {
      guard old.window(window.id).columns != placements.window(window.id).columns else { continue }
      writeStripToRow(of: window)
    }
  }

  /// The swap's part for the strip (`syncItemLayout`): the outgoing item's widths and front
  /// are written, then the selected item's columns come in.
  func syncStrip() {
    let window = macroWindow
    let item = selectedItemKey
    guard window.stripItem != item || (item == nil && !stripColumns.isEmpty) else { return }
    writeStripToRow(of: window)
    loadStrip(of: item, in: window)
  }
}
