import Foundation
import MacsModel

/// Two windows on one item (153923, step 4b; design "Two windows showing one agent"): both
/// show its columns, but a file's viewer is one session, and its view sits in one window at a
/// time. The window in front holds it. Another window keeps the column in its row (waiting,
/// in `pending`) and draws the file's name only, until it comes to the front and takes it.
extension AppModel {
  /// The window in front: the one last made key (`activate`), else the first.
  var frontMacroWindow: MacroWindow? {
    frontWindow.flatMap { front in macroWindows.first { $0 === front } } ?? macroWindows.first
  }

  /// Whether `panels` are the front window's.
  func isFront(_ panels: WindowPanels) -> Bool {
    frontMacroWindow?.panels === panels
  }

  /// Another window's slot showing a live viewer of `file`, besides `panels`; nil when none
  /// does. A slot of an item that window parked (it selected something else) counts too, with
  /// `parked` its owner: the viewer stays open there, and the window that shows the item
  /// takes it from there (132831).
  func viewerHeldElsewhere(_ file: FilePlace, besides panels: WindowPanels)
    -> (panels: WindowPanels, slot: Int, parked: SlotOwner?)?
  {
    func isLive(_ content: SlotContent?) -> Bool {
      content?.viewer.map { $0.place == file && !$0.handle.isClosed } ?? false
    }
    for window in macroWindows where window.panels !== panels {
      let other = window.panels
      if let index = other.slots.firstIndex(where: isLive) { return (other, index, nil) }
    }
    for window in macroWindows where window.panels !== panels {
      let other = window.panels
      for (owner, parked) in other.parked {
        if let index = parked.slots.firstIndex(where: isLive) { return (other, index, owner) }
      }
    }
    return nil
  }

  /// Moves the viewer in slot `index` of `source` (or of its parked item `parked`) into slot
  /// `at` of `target`: the same session, so nothing starts again. `source` keeps the column,
  /// waiting, so its row (and its save) still has it.
  func moveViewer(
    from source: WindowPanels, slot index: Int, parked: SlotOwner? = nil, to target: WindowPanels,
    at: Int
  ) {
    if let parked {
      guard var held = source.parked[parked], held.slots.indices.contains(index),
        let side = held.slots[index]?.viewer
      else { return }
      held.pending.wait([.viewer(microspace: side.place.microspaceID, path: side.place.path)])
      held.slots[index] = nil
      if held.focusedSlot == index { held.focusedSlot = nil }
      source.parked[parked] = held
      target.set(slot: at, to: .viewer(side))
      return
    }
    guard source.slots.indices.contains(index), let side = source.slots[index]?.viewer else {
      return
    }
    source.pending.wait([.viewer(microspace: side.place.microspaceID, path: side.place.path)])
    source.slots[index] = nil
    if source.focusedSlot == index { source.focusedSlot = nil }
    target.set(slot: at, to: .viewer(side))
  }

  /// `window` came to the front: each viewer column of its item that waits while another
  /// window shows that file's viewer comes here.
  func takeViewers(into window: MacroWindow) {
    let panels = window.panels
    guard panels.owner != nil, !panels.pending.isEmpty else { return }
    var waiting: [LayoutColumn.Content] = []
    for content in panels.pending {
      guard case .viewer(let microspace, let path) = content,
        let held = viewerHeldElsewhere(
          FilePlace(microspaceID: microspace, path: path), besides: panels)
      else {
        waiting.append(content)
        continue
      }
      let free = SlotRules.placeIndex(in: panels.slots, fileHoldsFirst: panels.fileHoldsFirst)
      moveViewer(from: held.panels, slot: held.slot, parked: held.parked, to: panels, at: free)
    }
    panels.pending = waiting
  }

  /// A closing window's viewers go to a window whose item waits for them: the front one
  /// first.
  func handOffViewers(of closing: MacroWindow) {
    let source = closing.panels
    let others = macroWindows.filter { $0 !== closing }
    let front = frontMacroWindow.map { [$0] } ?? []
    let order = front + others.filter { window in !front.contains { $0 === window } }
    for index in source.slots.indices {
      guard let side = source.slots[index]?.viewer else { continue }
      let column = LayoutColumn.Content.viewer(
        microspace: side.place.microspaceID, path: side.place.path)
      guard let target = order.first(where: { $0.panels.pending.contains(column) })?.panels
      else { continue }
      target.pending.removeAll { $0 == column }
      let free = SlotRules.placeIndex(in: target.slots, fileHoldsFirst: target.fileHoldsFirst)
      moveViewer(from: source, slot: index, to: target, at: free)
    }
  }

  /// Whether a `.viewer` column of the selected row shows in another window, not this one:
  /// this window draws the file's name only.
  func isViewerInAnotherWindow(_ column: RowColumn.Content) -> Bool {
    guard case .viewer(let microspace, let path) = column, liveContent(of: column) == nil else {
      return false
    }
    return viewerHeldElsewhere(
      FilePlace(microspaceID: microspace, path: path), besides: macroWindow.panels) != nil
  }
}
