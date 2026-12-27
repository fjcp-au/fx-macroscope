import Foundation
import MacsModel

// Placing an item in a window (macs-27, 084224; fx-agents-arch's
// `docs/2026-12-02-windows-and-columns-design.md`, "Columns (084224)"): what a drop on a
// window's strip or side panel does (`AppModel+ColumnDrops.swift`). Nothing moves on disk.
// Move to ▸, which used these first, went in macs-8; Move to New Window's window alone
// went in 102328.
//
// - **A column's view** moves, keeping its id: its old column closes.
// - **An item with one place** (an agent, an editor) leaves its old place, in whichever
//   window: a window whose side panel showed it goes back, as Back would (`putBack`).
// - **Another window** comes forward and becomes the active one.

/// What a drop places: an item, or one column's view of it (`showing`).
struct MoveSubject: Equatable {
  var item: Placed
  /// The column's view, for a column's header; nil for a row.
  var showing: UUID? = nil
}

extension AppModel {
  /// A file's item for a column, its viewer opened unselected first; a file not open before
  /// opens only for columns (`columnOnly`), as Open in Content Panel opens it.
  func openForColumn(microspace: MicroSpace.ID, path: String) -> Placed? {
    let wasOpen = viewers.contains { $0.microspaceID == microspace && $0.path == path }
    guard let opened = openViewer(path: path, in: microspace, selecting: false) else { return nil }
    if !wasOpen { opened.columnOnly = true }
    return fileItem(of: primaryViewer(of: opened))
  }

  // MARK: Placing

  /// Where the subject is now: its column's view, or an item with one place's place in the
  /// active window (macs-18), else its place in another.
  func currentPlace(of subject: MoveSubject) -> Placements.Place? {
    if let id = subject.showing { return placements.place(ofShowing: id) }
    guard subject.item.hasOnePlace else { return nil }
    return placements.place(of: subject.item, in: macroWindow.id) ?? placements.place(of: subject.item)
  }

  /// Puts the subject in a new column of `window`'s strip at `index` (the end, for nil):
  /// a view moves, keeping its id; an item with one place leaves its old place; any other
  /// item gets a new view. One `window` shows already joins that view (macs-22): an
  /// editor's moved view closes, so it saves at once, as its ✕ would. Called outside
  /// `within`.
  func placeInStrip(_ subject: MoveSubject, in window: MacroWindow, at index: Int?, bringing: Bool = true) {
    cancelPendingReveal()
    putBackElsewhere(subject.item, except: window)
    let old = currentPlace(of: subject)
    var next = placements
    let target = Placements.Target.newColumn(window.id, at: index)
    let outcome = old.flatMap { next.move(from: $0, to: target) } ?? next.show(subject.item, at: target)
    placements = next
    if let old, case .revealed(let there) = outcome, there.window != old.window,
      case .editor = subject.item, let editor = viewer(placed: subject.item)
    {
      saveNow(editor)
    }
    settleSidePanels(after: old, in: window)
    if case .column = outcome.place.slot,
      let shown = macroWindows.first(where: { $0.id == outcome.place.window })
    {
      shown.bringColumnForward(placements.showing(at: outcome.place)?.id)
    }
    if bringing { bringForward(window) }
  }

  /// Puts the subject in `window`'s side panel, as a click on its row there would show it:
  /// a column's view moves, keeping its id; an item with one place leaves its old place. An
  /// editor takes a new column at the end instead (a side panel shows a file's viewer).
  /// Called outside `within`.
  func placeInSidePanel(_ subject: MoveSubject, in window: MacroWindow, bringing: Bool = true) {
    if case .editor = subject.item {
      placeInStrip(subject, in: window, at: nil, bringing: bringing)
      return
    }
    cancelPendingReveal()
    putBackElsewhere(subject.item, except: window)
    // The view moves first: a selection would otherwise reveal the item where it is, and
    // the old window's side panel take it back.
    let old = currentPlace(of: subject)
    if let old {
      var next = placements
      next.move(from: old, to: .sidePanel(window.id))
      placements = next
    }
    within(window) {
      if let session = session(placed: subject.item) {
        select(session.id)
      } else if let viewer = viewer(placed: subject.item) {
        selectViewer(primaryViewer(of: viewer).id, keepingTab: true)
      }
    }
    settleSidePanels(after: old, in: window)
    if bringing { bringForward(window) }
  }

  /// An item with one place leaves every side panel but `window`'s, each going back as
  /// Back would; a file's viewer, shown in any number of places, stays.
  private func putBackElsewhere(_ item: Placed, except window: MacroWindow) {
    guard item.hasOnePlace else { return }
    for other in macroWindows where other !== window {
      putBack(item, in: other)
    }
  }

  /// Each window's side panel after a move, as its selection now gives it: the old place's
  /// window (when another), then `window`.
  private func settleSidePanels(after old: Placements.Place?, in window: MacroWindow) {
    if let old, old.window != window.id,
      let oldWindow = macroWindows.first(where: { $0.id == old.window })
    {
      within(oldWindow) { placeSidePanel() }
    }
    within(window) { placeSidePanel() }
  }

  /// `window` comes forward and becomes the active one, when it isn't already.
  private func bringForward(_ window: MacroWindow) {
    guard window !== macroWindow else { return }
    activate(window)
    bringWindowForward(window)
  }
}
