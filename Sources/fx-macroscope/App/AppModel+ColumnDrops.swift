import AppKit
import Foundation
import MacsModel
import SwiftUI

// Drops on a window's detail (macs-27, 084224; fx-agents-arch's
// `docs/2026-12-02-windows-and-columns-design.md`, "Columns (084224)"): a navigation row or a
// column's header, dropped on a window's content panel, places its item where it lands
// (`AppModel+Placing.swift` does the placing). Nothing moves on disk.
//
// - **Within the app:** the private type (`ListDragItem`) carries the item and the
//   macrospace; one from another macrospace is refused, with the no-drop cursor.
// - **Any agent's row** drags, working or not; a file agent's row places the agent (its
//   file's viewer), with no detach sheet.
// - **A column's header** carries the private type alone, with its view's id: the view moves,
//   keeping its id.
// - **A Finder file URL** on a row opens a viewer column, when the file is in this
//   macrospace; any other file URL is refused, and a folder's row too.
// - **Where it lands** (153923): the selected item's row, between two of the columns the row
//   view draws (`ItemRowLayout`), by the half of the column under the pointer; the
//   conversation, Tool Calls, shells and viewers count. A window with no row (nothing
//   selected, Location) takes it in its side panel. The selected item itself is refused:
//   its own row can't show it.

/// What a drop on a window's detail places: something already open, or a file opened for
/// its column when it lands.
enum ColumnDrop: Equatable {
  /// A column's view, or an open item.
  case move(MoveSubject)
  /// A file not open yet: its microspace and its path there.
  case open(microspace: MicroSpace.ID, path: String)
}

/// Where on a window's detail a drop lands.
enum DropSpot: Equatable {
  /// The side panel, as a click on the item's row would show it there: a window with no
  /// row.
  case sidePanel
  /// A new column at this index of the selected item's row, its columns all counted.
  case row(at: Int)
  /// A new leaf beside the leaf holding `anchor`, on its `side`, along `axis`: the selected
  /// item's content tree (050702).
  case leafEdge(anchor: RowColumn.Content, axis: ContentTree.Axis, side: ContentTree.Side)
}

extension AppModel {
  // MARK: What a drop carries

  /// What `pasteboardItem` places when dropped at `spot` in the active window; nil when the
  /// drop is refused. Reads only: a file not open yet opens in `performDrop`.
  ///
  /// - **The private type first:** a header's view that still has a place, else the row's
  ///   item; a folder's row (no item) is refused, never taken by its file URL.
  /// - **Else a file URL,** on a row only, for a file a viewer can open here.
  /// - **The selected item itself** is refused on its own row.
  func columnDrop(_ pasteboardItem: NSPasteboardItem, at spot: DropSpot) -> ColumnDrop? {
    let drop: ColumnDrop
    if let carried = ListDragItem(pasteboardItem) {
      guard let carried = columnDrop(carried) else { return nil }
      drop = carried
    } else {
      guard spot != .sidePanel,
        let string = pasteboardItem.string(forType: .fileURL),
        let url = URL(string: string), url.isFileURL, canOpenViewer(of: url),
        let place = viewerPlace(of: url)
      else { return nil }
      drop = .open(microspace: place.microspace, path: place.path)
    }
    if spot != .sidePanel, isSelectedItem(drop) { return nil }
    return drop
  }

  /// Whether `drop` is the active window's selected item, whose row it would join.
  private func isSelectedItem(_ drop: ColumnDrop) -> Bool {
    guard let selected = selectedItemKey else { return false }
    switch drop {
    case .move(let subject): return subject.item == .item(selected)
    case .open(let microspace, let path): return selected == .viewer(microspace: microspace, path: path)
    }
  }

  /// What a row or a header of this app carries places; nil for another macrospace's, a
  /// folder's, or an item a column can't show.
  func columnDrop(_ carried: ListDragItem) -> ColumnDrop? {
    guard let here = dragMacrospace, carried.macrospace == here else {
      return nil
    }
    if let id = carried.showing {
      guard let place = placements.place(ofShowing: id), let showing = placements.showing(at: place) else {
        return nil
      }
      return .move(MoveSubject(item: showing.item, showing: id))
    }
    return carried.item.flatMap(columnDrop(of:))
  }

  /// What a row's item places: an agent's own item, or a file's (its viewer open, or to be
  /// opened). Nil for the rows a column doesn't show (Macromail, a microspace, a shell).
  func columnDrop(of key: ItemKey) -> ColumnDrop? {
    switch key {
    case .agent, .newAgent:
      if store.sessions.contains(where: { placed($0.id) == .item(key) }) {
        return .move(MoveSubject(item: .item(key)))
      }
      return nil
    case .viewer(let microspace, let path):
      if let open = viewers.first(where: { $0.microspaceID == microspace && $0.path == path }) {
        return .move(MoveSubject(item: fileItem(of: primaryViewer(of: open))))
      }
      guard offersViewers, store.microspace(microspace) != nil else { return nil }
      return .open(microspace: microspace, path: path)
    default:
      return nil
    }
  }

  // MARK: Placing a drop

  /// Places a drop at `spot` in `window`: its row at the index, or the side panel.
  ///
  /// - **A file's row, or a Finder file, on a row** is the row's own viewer column, as Open
  ///   in Column shows it (`showInRow`): no list session opens for it.
  /// - **Else a file not open yet** opens for its column first.
  /// - **The selected item on its own row** goes nowhere.
  ///
  /// Called outside `within`.
  func performDrop(_ drop: ColumnDrop, at spot: DropSpot, in window: MacroWindow) {
    if spot != .sidePanel, within(window, { isSelectedItem(drop) }) { return }
    if case .leafEdge(let anchor, let axis, let side) = spot {
      dropAtLeafEdge(drop, anchor: anchor, axis: axis, side: side, in: window)
      return
    }
    if case .row(let index) = spot, let content = rowViewer(of: drop),
      within(window, { selectedItemKey }) != nil
    {
      showViewerInRow(content, in: window, at: index)
      return
    }
    let subject: MoveSubject
    switch drop {
    case .move(let moved):
      subject = moved
    case .open(let microspace, let path):
      guard let item = openForColumn(microspace: microspace, path: path) else { return }
      subject = MoveSubject(item: item)
    }
    switch spot {
    case .row(let index): placeInRow(subject, in: window, at: index)
    case .sidePanel: placeInSidePanel(subject, in: window)
    case .leafEdge: break
    }
  }

  /// A drop on a leaf's edge: the file's viewer (opened if need be), or a header's content the
  /// row already has, gets a leaf of its own there (`splitLeaf`). Any other item opens in the
  /// row at its end first, then splits off. Called outside `within`.
  private func dropAtLeafEdge(
    _ drop: ColumnDrop, anchor: RowColumn.Content, axis: ContentTree.Axis,
    side: ContentTree.Side, in window: MacroWindow
  ) {
    let subject: MoveSubject
    switch drop {
    case .move(let moved):
      subject = moved
    case .open(let microspace, let path):
      guard let item = openForColumn(microspace: microspace, path: path) else { return }
      subject = MoveSubject(item: item)
    }
    let count = within(window) { selectedRow?.columns.count ?? 0 }
    let content = RowColumn.Content(placed: subject.item)
    if within(window, { selectedRow?.index(of: content) }) == nil {
      if case .viewer = content {
        within(window) { showInRow(content) }
      } else {
        placeInRow(subject, in: window, at: count)
      }
    }
    within(window) {
      guard selectedRow?.index(of: content) != nil else { return }
      splitLeaf(holding: anchor, along: axis, side: side, showing: content)
    }
    if window !== macroWindow {
      activate(window)
      bringWindowForward(window)
    }
  }

  /// The row's own viewer column a drop shows: a file not open yet, or an open file's row
  /// (its viewer). Nil for a header's view, which moves, and for any other item.
  private func rowViewer(of drop: ColumnDrop) -> RowColumn.Content? {
    switch drop {
    case .open(let microspace, let path):
      return .viewer(microspace: microspace, path: path)
    case .move(let subject):
      let content = RowColumn.Content(placed: subject.item)
      guard subject.showing == nil, case .viewer = content else { return nil }
      return content
    }
  }

  /// Shows a file's viewer column at `index` of `window`'s row: a new column there, or the
  /// row's own moved there, in front. The window comes forward. Called outside `within`.
  private func showViewerInRow(_ content: RowColumn.Content, in window: MacroWindow, at index: Int) {
    within(window) {
      guard let row = selectedRow else { return }
      let at = min(max(index, 0), row.columns.count)
      if let from = row.index(of: content) {
        moveRowColumn(from: from, to: from < at ? at - 1 : at)
        showInRow(content)
      } else {
        showInRow(content, at: at)
      }
    }
    if window !== macroWindow {
      activate(window)
      bringWindowForward(window)
    }
  }

  /// Puts the subject in `window`'s row (its selected item's) at `index`, the conversation,
  /// Tool Calls, shells and viewers counted. It goes into the strip where its row's other
  /// items' columns put it (`placeInStrip`), which writes it to the row (a header's viewer
  /// as the row's own column, `writeStripToRow`); then its column moves to `index`. A
  /// window with no row takes it in its side panel; the selected item itself goes nowhere.
  /// Called outside `within`.
  func placeInRow(_ subject: MoveSubject, in window: MacroWindow, at index: Int) {
    let selected = within(window) { () -> ItemKey? in
      guard let item = selectedItemKey else { return nil }
      // A selection whose swap hasn't run yet swaps now, so the strip is this item's.
      if window.panels.owner != slotOwner || window.stripItem != item { syncItemLayout() }
      return item
    }
    guard let item = selected else {
      placeInSidePanel(subject, in: window)
      return
    }
    guard subject.item != .item(item) else { return }
    let before = layouts.row(for: item)
    let at = min(max(index, 0), before.columns.count)
    let anchor = at < before.columns.count ? before.columns[at].content : nil
    let items = before.columns[..<at].filter { if case .item = $0.content { true } else { false } }.count
    placeInStrip(subject, in: window, at: items)
    let content = RowColumn.Content(placed: subject.item)
    within(window) {
      guard selectedItemKey == item, let row = selectedRow, let from = row.index(of: content), content != anchor
      else { return }
      let to = anchor.flatMap(row.index(of:)).map { from < $0 ? $0 - 1 : $0 } ?? row.columns.count - 1
      if from != to { moveRowColumn(from: from, to: to) }
    }
  }

  /// Where a drop at `x` on the active window's content panel, `width` wide, lands: its
  /// index in the selected item's row as the row view lays the row out (`ItemRowView`);
  /// the side panel with no row.
  func dropSpot(atX x: CGFloat, width: CGFloat) -> DropSpot {
    guard selectedItemKey != nil else { return .sidePanel }
    return .row(at: ItemRowLayout.dropIndex(atX: x, in: selectedRowFrames(width: width).frames))
  }

  /// An item with a content tree of its own takes `point` (from the panel's top left, in a
  /// panel of `size`) as the edge of a leaf (`ContentTreeLayout.dropEdge`); nil in the middle
  /// of a leaf, where nothing lands. Other items drop by `dropSpot(atX:width:)`.
  func dropSpot(at point: CGPoint, size: CGSize) -> DropSpot? {
    guard let tree = selectedTree else { return dropSpot(atX: point.x, width: size.width) }
    let result = ContentTreeLayout.layout(
      tree, size: size, divider: SideColumnLayout.divider, bar: ItemRowView<EmptyView>.bar,
      least: { CGSize(width: ItemRowView<EmptyView>.least(of: $0), height: ItemRowView<EmptyView>.leastHeight) })
    guard let edge = ContentTreeLayout.dropEdge(at: point, in: result.leaves) else { return nil }
    return .leafEdge(anchor: edge.anchor, axis: edge.axis, side: edge.side)
  }
}

extension ItemRowLayout {
  /// The row index a drop at `x` lands at, the row laid out as `frames`:
  ///
  /// - **On a column:** before it, on its left half, which takes in the divider gap on its
  ///   left; after it, on its right half. Each is as wide as the row draws it.
  /// - **On the tabs** (spilled, or Tabs): before the first tab, on the left half of their
  ///   place; after the last, on its right half.
  /// - **Left of every column:** the first place; right of every one, the end.
  static func dropIndex(atX x: CGFloat, in frames: Frames) -> Int {
    let host = frames.tabs.first
    let places = frames.columns.indices.filter { index in
      index == host || (!frames.tabs.contains(index) && frames.columns[index].shown)
    }
    guard let first = places.first else { return frames.columns.count }
    let place = places.last { (frames.columns[$0].divider ?? frames.columns[$0].rect.minX) <= x } ?? first
    let rect = frames.columns[place].rect
    let rightHalf = x - rect.minX >= rect.width / 2
    if place == host, let last = frames.tabs.last {
      return rightHalf ? last + 1 : place
    }
    return rightHalf ? place + 1 : place
  }
}
