import Foundation

// Where each item is shown across one macrospace's windows (084223, 084224; fx-agents-arch's
// `docs/2026-12-02-windows-and-columns-design.md`, "The placement model"): one registry per
// macrospace, a pure value. Since macs-18 (fx-agents-arch's
// `docs/2026-12-06-several-windows-design.md`), an item has at most one place in each window,
// and any number of windows may show it.

/// What a place shows.
package enum Placed: Codable, Hashable, Sendable {
  /// A navigation item. An agent, a shell, Macromail and the Audit trail have one place in
  /// each window (`hasOnePlace`); a file's viewer, a microspace, the Pacer and the like may
  /// be shown in any number of places, each place its own view.
  case item(ItemKey)
  /// A file's editor: one per file, never in a side panel. Each window may show it once,
  /// each in a view of its own on the one document (macs-22).
  case editor(microspace: String, path: String)
  /// A folder, by its path: what a side panel shows for a selected folder.
  case folder(path: String)

  /// Whether it has at most one place in each window (macs-18): shown again in that window
  /// it moves, or is revealed; shown in another window it gets a view of its own there.
  package var hasOnePlace: Bool {
    switch self {
    case .item(.agent), .item(.newAgent), .item(.shell), .item(.macromail), .item(.audit), .editor:
      true
    case .item, .folder: false
    }
  }

  /// Whether it is a file's viewer.
  package var isViewer: Bool {
    if case .item(.viewer) = self { true } else { false }
  }
}

extension Placements {
  /// A place in a window: its side panel, or a column of its strip. Nested, so it doesn't
  /// hide scopekit's `Place` (a location) from the rest of the module.
  package struct Place: Codable, Hashable, Sendable {
    package enum Slot: Codable, Hashable, Sendable {
      case sidePanel
      /// A column, by its index in the strip, left to right.
      case column(Int)
    }

    package var window: UUID
    package var slot: Slot

    package init(window: UUID, slot: Slot) {
      self.window = window
      self.slot = slot
    }

    package static func sidePanel(_ window: UUID) -> Place { Place(window: window, slot: .sidePanel) }

    package static func column(_ index: Int, in window: UUID) -> Place {
      Place(window: window, slot: .column(index))
    }
  }
}

/// A file agent's file: the agent's microspace's file it is attached to, and the kind of
/// view its column shows beside its transcript (the agent package's `kind`).
package struct AttachedFile: Codable, Hashable, Sendable {
  package enum Kind: String, Codable, Hashable, Sendable { case editor, viewer }

  /// The file, relative to the agent's microspace.
  package var path: String
  package var kind: Kind

  package init(path: String, kind: Kind) {
    self.path = path
    self.kind = kind
  }
}

/// One view of an item in a place: a column, or what a side panel shows. Its id is stable:
/// it stays the same while the view lives, through its neighbours opening and closing and
/// through a move, so a view is never rebuilt for them, and two viewers of one file differ.
package struct Showing: Codable, Hashable, Sendable, Identifiable {
  package var id: UUID
  package var item: Placed

  package init(id: UUID = UUID(), item: Placed) {
    self.id = id
    self.item = item
  }
}

/// Every window's side panel and columns, for one macrospace. Its rules:
/// - an item with one place shown somewhere new in the same window leaves its old place
///   there: an old column closes, an old side panel goes back to what it showed before
///   (`goBack`); shown in another window, it gets a view of its own there (macs-18)
/// - an item whose view has one host (`oneHost`, the app's call: a pane that can't draw in
///   several windows) has one place across every window, as before macs-18
/// - a file's editor shown again in a window is revealed where it is there, never placed
///   twice in one window; each window may have its own view of it (macs-22)
/// - an editor never goes in a side panel: it takes a new column instead
/// - an agent replaced in a side panel is unplaced (it keeps running), a viewer closes
/// - closing a window drops its places (`closeWindow`)
/// - a file agent's place shows one view of its file beside its transcript, and that view
///   counts as the file's (`fileView(at:)`): the editor, if the agent's kind is editor and
///   the editor has no other place in that window (its own column, or an earlier file
///   agent's), else a viewer (design, "A file agent's column")
/// The window's columns are views of this registry (`window(_:)`).
package struct Placements: Equatable, Sendable {
  /// One window's places.
  package struct Window: Equatable, Sendable {
    /// What the side panel shows; nil for nothing.
    package var sidePanel: Showing?
    /// The one item the side panel showed before the current one, for going back. It may
    /// have a place now: `goBack` checks that when it goes back.
    package var sidePanelBefore: Placed?
    /// The columns, left to right.
    package var columns: [Showing]

    package init(sidePanel: Showing? = nil, sidePanelBefore: Placed? = nil, columns: [Showing] = []) {
      self.sidePanel = sidePanel
      self.sidePanelBefore = sidePanelBefore
      self.columns = columns
    }

    /// The columns' items, left to right.
    package var columnItems: [Placed] { columns.map(\.item) }
  }

  /// Where `show` puts an item.
  package enum Target: Equatable, Sendable {
    /// The window's side panel, replacing what it shows.
    case sidePanel(UUID)
    /// A new column in the window, at `index` of its strip as it is before the show; nil,
    /// or past the end, puts it at the end.
    case newColumn(UUID, at: Int?)

    /// The window it is in.
    package var window: UUID {
      switch self {
      case .sidePanel(let id), .newColumn(let id, _): id
      }
    }
  }

  /// Where an item ended up: placed there now, or already there and to be revealed.
  package enum Outcome: Equatable, Sendable {
    case placed(Place)
    case revealed(Place)

    package var place: Place {
      switch self {
      case .placed(let place), .revealed(let place): place
      }
    }
  }

  package private(set) var windows: [UUID: Window] = [:]
  /// Each file agent's file, by the agent's key. Not saved: the app sets it from the agents'
  /// packages (`attach`), and a detach clears it (`detach`).
  package private(set) var attached: [ItemKey: AttachedFile] = [:]

  package init() {}

  // MARK: Reading

  /// The window's places; empty for a window with none.
  package func window(_ id: UUID) -> Window { windows[id] ?? Window() }

  /// The view at the place; nil for an empty side panel or a column past the end.
  package func showing(at place: Place) -> Showing? {
    let window = window(place.window)
    switch place.slot {
    case .sidePanel: return window.sidePanel
    case .column(let index): return window.columns.indices.contains(index) ? window.columns[index] : nil
    }
  }

  /// What the place shows; nil for an empty side panel or a column past the end.
  package func shown(at place: Place) -> Placed? { showing(at: place)?.item }

  /// Every place showing the item, window by window (by id), each side panel before its
  /// columns. A file agent's place counts for its file's view (`fileView(at:)`), so a place
  /// may be the agent's: `close(at:)` or `move(from:)` on it acts on the agent, not the file's
  /// view. Callers tell them apart by `shown(at:) != item`.
  package func places(of item: Placed) -> [Place] {
    places { place, showing in showing.item == item || fileView(of: showing, at: place) == item }
  }

  /// The view of its file a file agent's place shows beside its transcript: the editor when
  /// the agent's kind is editor, the place is a column, and the editor has no other place in
  /// its window (`editorHolder`); else a viewer. Nil when the place shows no file agent. It is worked
  /// out, not kept, so it becomes the editor once the editor's own column closes.
  package func fileView(at place: Place) -> Placed? {
    showing(at: place).flatMap { fileView(of: $0, at: place) }
  }

  /// The item's first place, window by window (by id).
  package func place(of item: Placed) -> Place? { places(of: item).first }

  /// The item's first place in the window: for an item with one place, its only one there.
  package func place(of item: Placed, in window: UUID) -> Place? {
    places(of: item).first { $0.window == window }
  }

  /// Where the view with this id is now; nil once it has closed.
  package func place(ofShowing id: UUID) -> Place? { places { $1.id == id }.first }

  // MARK: Changing

  /// Records a window with nothing placed yet.
  package mutating func addWindow(_ id: UUID) {
    if windows[id] == nil { windows[id] = Window() }
  }

  /// Shows the item at the target, by the rules above: an item with one place that has one
  /// in the target's window moves there (`move`), keeping its view; otherwise a new view,
  /// with `id`. With `oneHost`, an item with one place moves from any window, and leaves
  /// every other window's side panel past, so Back there can't show it twice. An editor
  /// placed in the target's window already is revealed there.
  @discardableResult
  package mutating func show(
    _ item: Placed, at target: Target, id: UUID = UUID(), oneHost: Bool = false
  ) -> Outcome {
    if oneHost, item.hasOnePlace {
      for other in windows.keys where other != target.window && windows[other]?.sidePanelBefore == item {
        windows[other]?.sidePanelBefore = nil
      }
    }
    if let old = placeBefore(item, in: target.window, oneHost: oneHost) {
      if case .editor = item { return .revealed(old) }
      return move(from: old, to: target) ?? .revealed(old)
    }
    if case .sidePanel(let window) = target, shown(at: .sidePanel(window)) == item {
      return .revealed(.sidePanel(window))
    }
    return .placed(insert(Showing(id: id, item: item), at: target))
  }

  /// Moves the view at `from` to the target (Move to, a column's header dropped), keeping its
  /// id: its old column closes, an old side panel goes back. A new column's index is the
  /// strip's before the move. An editor bound for a side panel takes a new column instead.
  /// An item with one place that another window's place shows already goes there: the view
  /// at `from` closes, and that place is revealed. Nil when `from` shows nothing.
  @discardableResult
  package mutating func move(from: Place, to target: Target) -> Outcome? {
    guard let showing = showing(at: from) else { return nil }
    var target = target
    if case .sidePanel(let id) = target, from == .sidePanel(id) { return .revealed(from) }
    if target.window != from.window, showing.item.hasOnePlace,
      let there = place(of: showing.item, in: target.window), shown(at: there) == showing.item
    {
      unplace(at: from)
      return .revealed(there)
    }
    unplace(at: from)
    if case .newColumn(let id, let index?) = target, from.window == id,
      case .column(let oldIndex) = from.slot, oldIndex < index
    {
      target = .newColumn(id, at: index - 1)
    }
    return .placed(insert(showing, at: target))
  }

  /// Closes the place (a column's ✕): a column goes, a side panel goes back to what it
  /// showed before. Returns the view it closed.
  @discardableResult
  package mutating func close(at place: Place) -> Showing? {
    guard let showing = showing(at: place) else { return nil }
    unplace(at: place)
    return showing
  }

  /// The side panel shows the item it showed before, as a new view, if that item is placed
  /// nowhere else in this window now (for an item with one place); otherwise it goes empty. Either way it has no past left.
  package mutating func goBack(in id: UUID) {
    guard windows[id] != nil else { return }
    let before = windows[id]?.sidePanelBefore
    windows[id]?.sidePanel = nil
    windows[id]?.sidePanelBefore = nil
    guard let before, placeBefore(before, in: id, oneHost: false) == nil else { return }
    windows[id]?.sidePanel = Showing(item: before)
  }

  /// Records that the agent is attached to the file: its place shows the file's view from
  /// now on (`fileView(at:)`).
  package mutating func attach(_ file: AttachedFile, to agent: ItemKey) {
    attached[agent] = file
  }

  /// Detaches the agent from its file: in each window, the file's view it showed becomes a
  /// column of its own, right of the agent's (the first column, for an agent in the side
  /// panel), with a new id. The first window's outcome; nil when the agent had no file, or
  /// no place.
  @discardableResult
  package mutating func detach(_ agent: ItemKey) -> Outcome? {
    let views = places(of: .item(agent)).compactMap { place in
      fileView(at: place).map { (place, $0) }
    }
    attached[agent] = nil
    var first: Outcome?
    for (place, view) in views {
      let index =
        switch place.slot {
        case .sidePanel: 0
        case .column(let column): column + 1
        }
      let outcome = Outcome.placed(insert(Showing(item: view), at: .newColumn(place.window, at: index)))
      if first == nil { first = outcome }
    }
    return first
  }

  /// Drops the window and its places, and returns its views, side panel first: its agents
  /// keep running, its viewers and editors close.
  @discardableResult
  package mutating func closeWindow(_ id: UUID) -> [Showing] {
    guard let window = windows.removeValue(forKey: id) else { return [] }
    return (window.sidePanel.map { [$0] } ?? []) + window.columns
  }

  /// Puts `columns` in the window's strip as they are, by no rule (153923, the strip folded
  /// into the rows): the selected item's columns, swapped in as the selection changes. A
  /// column that leaves keeps its item open; the caller has checked them.
  package mutating func setColumns(_ columns: [Showing], in id: UUID) {
    var window = window(id)
    window.columns = columns
    windows[id] = window
  }

  /// Gives a placed item its lasting key (a new agent's stamp has arrived), in place: each
  /// view keeps its id and place, and a side panel's past follows. In a window where an item
  /// with one place `new` already has one, `old` gives way: its entries there go instead.
  package mutating func rekey(_ old: Placed, to new: Placed) {
    guard old != new else { return }
    for id in windows.keys {
      if new.hasOnePlace, place(of: new, in: id) != nil {
        remove(old, in: id)
        continue
      }
      guard var window = windows[id] else { continue }
      if window.sidePanel?.item == old { window.sidePanel?.item = new }
      if window.sidePanelBefore == old { window.sidePanelBefore = new }
      for index in window.columns.indices where window.columns[index].item == old {
        window.columns[index].item = new
      }
      windows[id] = window
    }
  }

  /// Puts `new` in the one column whose view is `showing`, keeping its place (a fresh
  /// agent's placeholder becomes the agent its Start began, macs-33), and its id unless
  /// `id` gives a new one (a file's column flipped between its viewer and its editor,
  /// macs-10: a new view). False when no column has that view, or `new` has one place and
  /// holds it already in that window.
  @discardableResult
  package mutating func replace(showing: UUID, with new: Placed, id newID: UUID? = nil) -> Bool {
    for id in windows.keys {
      guard let index = windows[id]?.columns.firstIndex(where: { $0.id == showing }) else {
        continue
      }
      if placeBefore(new, in: id, oneHost: false) != nil { return false }
      windows[id]?.columns[index].item = new
      if let newID { windows[id]?.columns[index].id = newID }
      return true
    }
    return false
  }

  /// Every item the registry holds: placed in a side panel or a column, or a side panel's past.
  package var heldItems: Set<Placed> {
    Set(
      windows.values.flatMap { window in
        [window.sidePanel?.item, window.sidePanelBefore].compactMap { $0 } + window.columnItems
      })
  }

  /// Drops an item that has gone (an archived agent, a deleted file) from every place and
  /// every side panel's past; a gone agent loses its file too. A file agent whose file has
  /// gone keeps it here: the app shows it lost (the one kind of agent design, D1).
  package mutating func remove(_ item: Placed) {
    if case .item(let key) = item { attached[key] = nil }
    for id in windows.keys { remove(item, in: id) }
  }

  /// Drops the item from the window's places and its side panel's past.
  private mutating func remove(_ item: Placed, in id: UUID) {
    if windows[id]?.sidePanelBefore == item { windows[id]?.sidePanelBefore = nil }
    windows[id]?.columns.removeAll { $0.item == item }
    if windows[id]?.sidePanel?.item == item { goBack(in: id) }
  }

  /// Closes every column showing the item, in every window; side panels keep it.
  package mutating func closeColumns(of item: Placed) {
    for id in windows.keys { windows[id]?.columns.removeAll { $0.item == item } }
  }

  // MARK: Helpers

  /// Where an item with one place already is, for a show in `window`: its place there; for
  /// one whose view has one host (`oneHost`), its place anywhere. Nil for an item with any
  /// number of places.
  private func placeBefore(_ item: Placed, in window: UUID, oneHost: Bool) -> Place? {
    guard item.hasOnePlace else { return nil }
    if oneHost { return place(of: item) }
    return place(of: item, in: window)
  }

  /// Every place whose view matches, window by window (by id), each side panel before its
  /// columns.
  private func places(where matches: (Place, Showing) -> Bool) -> [Place] {
    windows.keys.sorted { $0.uuidString < $1.uuidString }.flatMap { id -> [Place] in
      let window = windows[id] ?? Window()
      var found: [Place] = []
      if let side = window.sidePanel, matches(.sidePanel(id), side) { found.append(.sidePanel(id)) }
      for (index, column) in window.columns.enumerated() where matches(.column(index, in: id), column) {
        found.append(.column(index, in: id))
      }
      return found
    }
  }

  /// The file view a file agent's view shows at the place (`fileView(at:)`).
  private func fileView(of showing: Showing, at place: Place) -> Placed? {
    guard case .item(let key) = showing.item, case .agent(let microspace, _) = key,
      let file = attached[key]
    else { return nil }
    if file.kind == .editor,
      editorHolder(microspace: microspace, path: file.path, in: place.window) == place
    {
      return .editor(microspace: microspace, path: file.path)
    }
    return .item(.viewer(microspace: microspace, path: file.path))
  }

  /// The file agent's place in `window` that shows the file's editor: its first column, in
  /// `places` order, of an agent attached to the file as an editor. Nil when the editor has
  /// a column of its own in that window, or no such agent has a column there. One editor
  /// view per file in each window (macs-22), so other agents of the file there show viewers.
  private func editorHolder(microspace: String, path: String, in window: UUID) -> Place? {
    let editor = Placed.editor(microspace: microspace, path: path)
    guard !self.window(window).columns.contains(where: { $0.item == editor }) else { return nil }
    return places { place, showing in
      guard place.window == window else { return false }
      guard case .column = place.slot, case .item(let key) = showing.item,
        case .agent(let agentMicrospace, _) = key, agentMicrospace == microspace,
        let file = attached[key]
      else { return false }
      return file.path == path && file.kind == .editor
    }.first
  }

  /// Puts the view at the target: in a side panel, the one it replaces becomes its past;
  /// an editor bound for a side panel takes a new column at the end instead.
  private mutating func insert(_ showing: Showing, at target: Target) -> Place {
    var target = target
    if case .editor = showing.item, case .sidePanel(let id) = target { target = .newColumn(id, at: nil) }
    switch target {
    case .sidePanel(let id):
      var window = window(id)
      if let replaced = window.sidePanel { window.sidePanelBefore = replaced.item }
      window.sidePanel = showing
      windows[id] = window
      return .sidePanel(id)
    case .newColumn(let id, let index):
      var window = window(id)
      let at = min(max(index ?? window.columns.count, 0), window.columns.count)
      window.columns.insert(showing, at: at)
      windows[id] = window
      return .column(at, in: id)
    }
  }

  /// Empties the place: a column goes, a side panel goes back.
  private mutating func unplace(at place: Place) {
    switch place.slot {
    case .sidePanel: goBack(in: place.window)
    case .column(let index):
      guard windows[place.window]?.columns.indices.contains(index) == true else { return }
      windows[place.window]?.columns.remove(at: index)
    }
  }
}
