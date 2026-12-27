import Foundation
import MacroHarness
import MacsModel
import MacsTerminal
import Observation

/// One shell of an agent, as the window places it (macs-9, "shells out of the panes"): the
/// agent by its id (a folder agent's `Session.ID`, a file agent's first `ViewerSession.ID`)
/// and the shell by its name (`1`, `2`, `!`). A sidebar row's id, a slot's shell, and the
/// main column's.
struct ShellPlace: Hashable, Sendable {
  let owner: UUID
  let name: String
}

/// What a side slot holds: a viewer of a file (the old fourth column), a shell, or a
/// shell's placeholder. An agent's Tool Calls is a tab of its own pane (design 133730).
enum SlotContent {
  case viewer(SideViewer)
  case shell(ShellPlace)
  /// A saved shell whose agent is stopped (macs-33): a placeholder until the agent runs
  /// and opens a shell of that name, which then takes the slot (`AppModel.placePending`);
  /// if the agent runs without it, it waits unseen in `pending` again; its ✕ drops it.
  case waitingShell(ShellPlace)

  var shell: ShellPlace? {
    if case .shell(let place) = self { place } else { nil }
  }

  /// The shell this placeholder waits for.
  var waitingShell: ShellPlace? {
    if case .waitingShell(let place) = self { place } else { nil }
  }

  var viewer: SideViewer? {
    if case .viewer(let side) = self { side } else { nil }
  }

  /// The same thing: the same shell, the same placeholder, or the same viewer (by
  /// identity).
  func same(_ other: SlotContent?) -> Bool {
    switch (self, other) {
    case (.shell(let a), .shell(let b)?): a == b
    case (.waitingShell(let a), .waitingShell(let b)?): a == b
    case (.viewer(let a), .viewer(let b)?): a === b
    default: false
    }
  }
}

/// Whose side slots the window shows (UX wave 4, macs-4 part 1): the selected item's. Each
/// item keeps its own, so selecting another item swaps them.
enum SlotOwner: Hashable, Sendable {
  /// A folder agent (its session's id) or a file agent (its first viewer's).
  case agent(UUID)
  case macromail
  /// The Pacer row (macs-5).
  case pacer
  case audit
  /// The Providers row (item 092509).
  case providers
  /// Nothing selected, or the macrospace's own row.
  case macrospace
}

/// An item's slots while another item is selected, kept in memory as they were (a viewer
/// stays open, a shell stays placed), with its columns that could not show yet.
struct ParkedSlots {
  var slots: [SlotContent?]
  var pending: [LayoutColumn.Content]
  var focusedSlot: Int?
}

/// A window's own panels as its agents' bars see them (macs-9; S9 part B before it): the
/// two side slots (columns 3 and 4) of the selected item and the shell the main column
/// shows, one set a window, owned by `AppModel`. The deck's panes are hosting views of their own, so no environment
/// reaches them from `ContentView`: `PaneDeck.show` hands each pane's view in its window
/// that window's panels (`ProtocolPane.setWindowPanels`).
@MainActor
@Observable
final class WindowPanels {
  /// How many side slots a window starts with; a slot is added for each column placed
  /// beyond them (153923: an item's row has as many columns as it holds).
  nonisolated static let slotCount = 2

  /// The window's key for what it draws of its own (macs-21): each shell's terminal view in
  /// it (`ShellTerminal.hostView(in:)`), dropped when it closes.
  let id = UUID()

  /// The side slots, left to right: each empty (nil) or holding one thing. The selected
  /// item's (macs-4 part 1, replacing L1's "the window's"): selecting another item swaps
  /// them for its own (`AppModel.syncItemLayout`).
  var slots: [SlotContent?] = Array(repeating: nil, count: WindowPanels.slotCount) {
    didSet { onSlotsChanged?() }
  }
  /// The item whose slots these are; nil until the first selection is synced.
  @ObservationIgnored var owner: SlotOwner?
  /// The other items' slots, as they were when each was last selected.
  @ObservationIgnored var parked: [SlotOwner: ParkedSlots] = [:]
  /// The selected item's saved columns that can't show yet (a shell not running, a
  /// harness not offering viewers): kept, so a save doesn't lose them, and placed in a
  /// free slot once they can show.
  @ObservationIgnored var pending: [LayoutColumn.Content] = []
  /// The window's layouts, where the items' columns and arrangements are kept; set by the
  /// app.
  @ObservationIgnored var layouts: LayoutBook?
  /// The shell row selected: the main column shows that shell while its agent is the
  /// selection and it isn't in a slot (`AppModel.mainShell`).
  var selectedShell: ShellPlace?
  /// The slot last placed into, revealed in or brought to the front: what Close Side
  /// Column closes (else slot 2).
  var focusedSlot: Int?
  /// The selected agent is a file agent, whose file is slot 1's in its place: slot 1's
  /// contents are kept, hidden, and nothing is placed there (`SlotRules`).
  var fileHoldsFirst = false

  /// Makes a slot its window's active column (macs-8): set by its `MacroWindow`.
  @ObservationIgnored var onActivate: (() -> Void)?

  /// A click in slot `index`, or its tab brought forward: the slot Close Column closes.
  func activate(slot index: Int) {
    focusedSlot = index
    onActivate?()
  }

  /// Empties slot `index` (`AppModel.closeSlot`): a slot's ×.
  @ObservationIgnored var onClose: ((Int) -> Void)?
  /// An agent's name as its row shows it, by its id, for a shell's header and tab; set
  /// by the app.
  @ObservationIgnored var agentName: ((UUID) -> String)?
  /// An agent's shells, by its id; nil when the agent is gone. Set by the app.
  @ObservationIgnored var shells: ((UUID) -> FolderShells?)?
  /// An agent's pane, by its id, for a slot's shell composer; nil when the agent is gone.
  /// Set by the app.
  @ObservationIgnored var agentPane: ((UUID) -> ProtocolPane?)?
  /// Show in Side Column, from the main column's shell header; set by the app.
  @ObservationIgnored var onShowInSide: ((ShellPlace) -> Void)?
  /// The slots changed: the app saves the item's columns. Set by the app.
  @ObservationIgnored var onSlotsChanged: (() -> Void)?
  /// A shell header's ↗, from the main column: Open Panel in New Window (102328), the
  /// whole panel of the window these are. Set by the app.
  @ObservationIgnored var onPopOutShell: ((ShellPlace) -> Void)?
  /// A shell header's right-click Open in New Window: the shell with its agent, alone in a
  /// new window (`moveShellToNewWindow`). Set by the app.
  @ObservationIgnored var onMoveShell: ((ShellPlace) -> Void)?

  /// A strip column was opened or brought forward (`MacroWindow.bringColumnForward`): its
  /// column of the row comes to the front. Set by the app.
  @ObservationIgnored var onBringColumnForward: ((UUID) -> Void)?

  /// The panels moved their row's front (`AgentPanels.select`: a tab, Show Next Panel): an
  /// editor whose tab left the front saves (macs-11, `leaveRowFrontEditor`). Set by the app.
  @ObservationIgnored var onRowFrontChanged: (() -> Void)?

  init(slots: [SlotContent?] = []) {
    for (index, content) in slots.enumerated() { set(slot: index, to: content) }
  }

  /// Puts `content` in slot `index`, adding empty slots up to it when the window has fewer.
  func set(slot index: Int, to content: SlotContent?) {
    slots = SlotRules.growing(slots, to: index)
    slots[index] = content
  }

  func close(_ index: Int) { onClose?(index) }

  /// The slots shown now: slot 1 hidden behind a file agent's file.
  var shownSlots: [Int] { SlotRules.shown(fileHoldsFirst: fileHoldsFirst, count: slots.count) }

  /// The slot holding `place` among those shown (not behind a file agent's file); nil when
  /// it is in none.
  func slot(of place: ShellPlace) -> Int? {
    shownSlots.first { slots[$0]?.shell == place }
  }

  /// The slots holding `place` that a file agent's file hides: emptied when its row is
  /// selected, so the shell shows in the main column with one host.
  func hiddenSlots(of place: ShellPlace) -> [Int] {
    slots.indices.filter { !shownSlots.contains($0) && slots[$0]?.shell == place }
  }

  /// The title of what slot `index` holds, for its header and its tab.
  func title(ofSlot index: Int) -> String? {
    switch slots[index] {
    case .viewer(let side): side.session.name
    case .shell(let place):
      ShellLabelView.title(
        agent: agentName?(place.owner) ?? "",
        name: place.name, label: shells?(place.owner)?.shell(place.name)?.label)
    case .waitingShell(let place):
      ShellLabelView.title(agent: agentName?(place.owner) ?? "", name: place.name, label: nil)
    case nil: nil
    }
  }

  /// A placed shell's terminal: nil when its agent or the shell has gone.
  func terminal(_ place: ShellPlace) -> ShellTerminal? {
    guard let shells = shells?(place.owner), shells.shell(place.name) != nil else { return nil }
    return shells.terminal(place.name)
  }
}

/// The slots' rules as pure functions, for `AppModel` and the tests alike (macs-9).
enum SlotRules {
  /// The slots that can show: all `count`, or all but slot 1 while a file agent's file
  /// holds slot 1.
  static func shown(fileHoldsFirst: Bool, count: Int = WindowPanels.slotCount) -> [Int] {
    let first = fileHoldsFirst ? 1 : 0
    return first < count ? Array(first..<count) : []
  }

  /// `slots` with empty slots added so that `index` is one of them.
  static func growing(_ slots: [SlotContent?], to index: Int) -> [SlotContent?] {
    guard index >= slots.count else { return slots }
    return slots + Array(repeating: nil, count: index - slots.count + 1)
  }

  /// The slot holding the viewer whose session is `id`, if one does now.
  static func index(ofViewer id: ViewerSession.ID, in slots: [SlotContent?]) -> Int? {
    slots.firstIndex { $0?.viewer?.session.id == id }
  }

  /// Where Show in Side Column puts something: the first free slot shown, else a new slot
  /// after the last (153923: a column is added, nothing is replaced).
  static func placeIndex(in slots: [SlotContent?], fileHoldsFirst: Bool) -> Int {
    let usable = shown(fileHoldsFirst: fileHoldsFirst, count: slots.count)
    return usable.first { slots[$0] == nil } ?? max(slots.count, fileHoldsFirst ? 1 : 0)
  }

  /// Where a transcript row shows the shell its command ran in: the slot it is in already,
  /// else a free slot, else slot 2; never the main column.
  static func revealIndex(of place: ShellPlace, in slots: [SlotContent?], fileHoldsFirst: Bool)
    -> Int
  {
    let usable = shown(fileHoldsFirst: fileHoldsFirst, count: slots.count)
    if let index = usable.first(where: { slots[$0]?.shell == place }) { return index }
    return placeIndex(in: slots, fileHoldsFirst: fileHoldsFirst)
  }

  /// `slots` with `content` in slot `index`: one place at a time, so the same shell (or
  /// viewer) leaves any other slot. Returns what `index` held before, when it was replaced
  /// by something else (a viewer's session then closes).
  static func placing(_ content: SlotContent, at index: Int, in slots: [SlotContent?])
    -> (slots: [SlotContent?], replaced: SlotContent?)
  {
    var slots = growing(slots, to: index)
    let old = slots[index]
    for other in slots.indices where other != index && content.same(slots[other]) {
      slots[other] = nil
    }
    slots[index] = content
    return (slots, content.same(old) ? nil : old)
  }

  /// `slots` without the shells of the agent `owner` (it ended: L4), or without the one
  /// shell `name` of it (closed); their slots are left empty.
  static func removingShells(of owner: UUID, named name: String? = nil, from slots: [SlotContent?])
    -> [SlotContent?]
  {
    slots.map { content in
      guard let place = content?.shell, place.owner == owner, name == nil || place.name == name
      else { return content }
      return nil
    }
  }

  /// The slot Close Side Column closes: the focused one if it holds something, else the
  /// last that does (slot 2 first); nil when every shown slot is empty.
  static func closeIndex(focused: Int?, in slots: [SlotContent?], fileHoldsFirst: Bool) -> Int? {
    let usable = shown(fileHoldsFirst: fileHoldsFirst, count: slots.count)
    if let focused, usable.contains(focused), slots[focused] != nil { return focused }
    return usable.reversed().first { slots[$0] != nil }
  }
}
