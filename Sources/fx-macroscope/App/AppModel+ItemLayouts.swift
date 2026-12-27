import Foundation
import MacsModel

/// Per-item layouts (UX wave 4, macs-4 part 1; backlog 20261123222005): the side slots are
/// the selected item's columns. Selecting another item parks this one's slots in memory
/// (viewers stay open, shells stay placed) and writes its columns to the window's layouts;
/// the next item's come back from memory, else from the layouts, where a column that can't
/// show yet waits (`WindowPanels.pending`).
extension AppModel {
  // MARK: Items

  /// Whose slots the window shows now; nil when nothing is selected, or the item has no
  /// layout (a conversation resuming, the Location item, the MCP Servers item, an orphaned
  /// file conversation): it shows its own pane and no columns (153923, the one swap).
  ///
  /// A selected file's is the key `selectedPanels` reads (coord-macs, 103817): its attached
  /// agent's while that agent shows beside it, else the file's own. So the row, the slots,
  /// the arrangement, the front and Tool Calls are all under one key. The key moves with the
  /// agent's switch, by design: shown, the file's own columns give way to its agent's
  /// (its shells, Tool Calls); hidden, they come back (reviewer, 104002).
  var slotOwner: SlotOwner? {
    let window = macroWindow
    if window.isMacromailSelected { return .macromail }
    if window.isAuditSelected { return .audit }
    if window.isPacerSelected { return .pacer }
    if window.isProvidersSelected { return .providers }
    if window.isResumingSelected || window.isLocationSelected || window.isMcpServersSelected
      || window.isDefaultProviderSelected || window.selectedOrphan != nil
    {
      return nil
    }
    if let id = window.selectedViewerID {
      guard let viewer = viewer(id) else { return nil }
      let first = primaryViewer(of: viewer)
      if isAgentShown(beside: first), let agent = attachedAgent(beside: first) {
        return .agent(agent.session.id)
      }
      return .agent(first.id)
    }
    if let id = store.selectedSessionID { return .agent(id) }
    return nil
  }

  /// The item an owner's layout is saved under; nil for an agent whose conversation isn't
  /// known yet (its first moments), which then lives in memory only.
  func itemKey(of owner: SlotOwner) -> ItemKey? {
    switch owner {
    case .macromail: return .macromail
    case .audit: return .audit
    case .pacer: return .pacer
    case .providers: return .providers
    case .macrospace: return .macrospace
    case .agent(let id):
      if store.session(id) != nil { return layoutKey(of: id)?.item }
      guard let viewer = viewer(id) else { return nil }
      return .viewer(microspace: viewer.microspaceID, path: viewer.path)
    }
  }

  /// An agent's stable key, by its id as the slots know it.
  func agentKey(of owner: UUID) -> AgentLayoutKey? {
    store.session(owner) != nil ? layoutKey(of: owner) : nil
  }

  /// The agent with this key, by its id as the slots know it: its session.
  func agentID(of key: AgentLayoutKey) -> UUID? {
    store.sessions.first(where: { layoutKey(of: $0.id) == key })?.id
  }

  /// What a slot's content is saved as; nil for a shell of an agent with no key yet.
  func columnContent(of content: SlotContent) -> LayoutColumn.Content? {
    switch content {
    case .shell(let place), .waitingShell(let place):
      guard let key = agentKey(of: place.owner) else { return nil }
      return .shell(microspace: key.microspace, stamp: key.stamp, name: place.name)
    case .viewer(let side):
      return .viewer(microspace: side.place.microspaceID, path: side.place.path)
    }
  }

  // MARK: Switching

  /// The one swap (153923): as the selection changes (`syncFocus`), the old item's slots
  /// are saved and parked, and the new item's shown: from memory, else from its layout.
  /// With nothing selected (or an item with no layout) the slots are empty. With the same
  /// item, places its waiting shells that have started since.
  func syncItemLayout() {
    syncStrip()
    let owner = slotOwner
    let panels = macroWindow.panels
    guard owner != panels.owner else {
      if owner != nil { placePending(viewers: false) }
      return
    }
    wirePanels()
    if let old = panels.owner {
      saveColumns(of: old, slots: panels.slots, pending: panels.pending)
      panels.parked[old] = ParkedSlots(
        slots: panels.slots, pending: panels.pending, focusedSlot: panels.focusedSlot)
    } else {
      // Shown with no item, nothing keeps them: a viewer's session ends.
      for case .viewer(let side)? in panels.slots { end(side) }
    }
    // A file this window just parked, which another window's item waits for, goes there now
    // (132831): that window may not come to the front to take it.
    if panels.owner != nil {
      for other in macroWindows where other !== macroWindow { takeViewers(into: other) }
    }
    panels.owner = nil  // No saving while the slots are swapped.
    // The old item's active column is no column of the new one's (153923).
    if case .row? = macroWindow.activeColumn { macroWindow.activeColumn = nil }
    let next = owner.flatMap { panels.parked.removeValue(forKey: $0) }
    panels.pending =
      next?.pending
      ?? owner.flatMap(itemKey(of:)).map { layouts.layout(for: $0).columns.map(\.content) } ?? []
    panels.slots = next?.slots ?? Array(repeating: nil, count: WindowPanels.slotCount)
    panels.focusedSlot = next?.focusedSlot
    panels.owner = owner
    guard owner != nil else { return }
    placePending(viewers: true)
    saveItemColumns()
  }

  /// The layouts were read from disk after the first selection was shown (the window's
  /// macrospace attached): the item shown takes its saved columns, if it has placed nothing
  /// of its own meanwhile.
  func reloadItemLayout() {
    // The strip takes the row as read, its columns as the strip migrated them; nothing of
    // the row kept before the read is written over it.
    loadStrip(of: selectedItemKey, in: macroWindow)
    let panels = macroWindow.panels
    guard panels.slots.allSatisfy({ $0 == nil }), panels.pending.isEmpty else { return }
    panels.owner = nil
    syncItemLayout()
  }

  /// Saves the selected item's columns: its slots, then its columns still waiting; with
  /// `target`, that panels' item's.
  func saveItemColumns(in target: WindowPanels? = nil) {
    let panels = target ?? macroWindow.panels
    guard let owner = panels.owner else { return }
    saveColumns(of: owner, slots: panels.slots, pending: panels.pending)
  }

  /// Writes every item's columns into the layouts (the parked ones too), and with `now`
  /// writes the file at once (the window closing, the app quitting).
  func flushLayouts(now: Bool = false) {
    for (owner, parked) in macroWindow.panels.parked {
      saveColumns(of: owner, slots: parked.slots, pending: parked.pending)
    }
    saveItemColumns()
    if now { layouts.saveNow() }
  }

  func saveColumns(of owner: SlotOwner, slots: [SlotContent?], pending: [LayoutColumn.Content]) {
    guard let item = itemKey(of: owner) else { return }
    let old = layouts.layout(for: item).columns
    var contents: [LayoutColumn.Content] = slots.compactMap { $0.flatMap(columnContent(of:)) }
    for content in pending where !contents.contains(content) { contents.append(content) }
    let columns = contents.map { content in
      // A column's width and pin outlive its being shown again.
      old.first { $0.content == content } ?? LayoutColumn(content)
    }
    layouts.setColumns(Array(columns), for: item)
  }

  // MARK: Widths

  /// Slot `index`'s width, as the selected item's layout keeps it (macs-4 part 2: each
  /// column its own `LayoutColumn.width`); nil when it has none yet, or the slot is empty.
  func slotWidth(_ index: Int, in target: WindowPanels? = nil) -> CGFloat? {
    guard let (item, content) = slotColumn(index, in: target ?? macroWindow.panels) else {
      return nil
    }
    return layouts.layout(for: item).columns.first { $0.content == content }?.width
      .map { CGFloat($0) }
  }

  /// Keeps slot `index`'s width in the selected item's layout (a drag of its divider).
  func setSlotWidth(_ index: Int, _ width: CGFloat, in target: WindowPanels? = nil) {
    guard let (item, content) = slotColumn(index, in: target ?? macroWindow.panels) else {
      return
    }
    saveItemColumns(in: target)
    var columns = layouts.layout(for: item).columns
    guard let at = columns.firstIndex(where: { $0.content == content }) else { return }
    columns[at].width = Double(width)
    layouts.setColumns(columns, for: item)
  }

  /// The selected item, and what slot `index` holds as its layout saves it.
  private func slotColumn(_ index: Int, in panels: WindowPanels) -> (ItemKey, LayoutColumn.Content)? {
    guard let owner = panels.owner, let item = itemKey(of: owner),
      panels.slots.indices.contains(index),
      let content = panels.slots[index].flatMap(columnContent(of:))
    else { return nil }
    return (item, content)
  }

  // MARK: Waiting columns

  /// Places the selected item's waiting columns that can show now in its free slots, in
  /// order: a shell once its agent runs it, and a placeholder for it while its agent is
  /// stopped (macs-33; with no slot free, the shell waits on); with `viewers`, a viewer once
  /// the window's harness offers them (only as the item comes back, so a viewer that ends
  /// at once isn't started again and again). A viewer whose file has gone is dropped. With
  /// no slot free, a slot is added (153923: the row holds as many columns as it has).
  func placePending(viewers: Bool, in target: WindowPanels? = nil) {
    let panels = target ?? macroWindow.panels
    var changed = startWaitingShells(in: panels)
    guard !panels.pending.isEmpty else {
      if changed { saveItemColumns(in: panels) }
      return
    }
    var waiting: [LayoutColumn.Content] = []
    for content in panels.pending {
      let free = SlotRules.placeIndex(in: panels.slots, fileHoldsFirst: panels.fileHoldsFirst)
      switch content {
      case .shell(let microspace, let stamp, let name):
        guard let owner = agentID(of: AgentLayoutKey(microspace: microspace, stamp: stamp))
        else {
          waiting.append(content)
          continue
        }
        let place = ShellPlace(owner: owner, name: name)
        let held = panels.slots.contains { $0?.shell == place || $0?.waitingShell == place }
        guard let shells = self.shells(of: owner), shells.isRunning else {
          // Its agent is stopped: a placeholder holds its slot until it runs.
          if held { continue }
          changed = true
          panels.set(slot: free, to: .waitingShell(place))
          continue
        }
        guard shells.shell(name) != nil else {
          // Its agent runs but hasn't opened it (or closed it): it waits unseen.
          waiting.append(content)
          continue
        }
        changed = true
        if held { continue }
        if panels.selectedShell == place { panels.selectedShell = nil }
        panels.set(slot: free, to: .shell(place))
        shells.shown(name)
      case .viewer(let microspace, let path):
        guard viewers else {
          waiting.append(content)
          continue
        }
        let file = FilePlace(microspaceID: microspace, path: path)
        // One that can't start yet (no harness offering viewers) stays in the row, waiting:
        // whether its file has gone is judged once it could start (153923).
        guard canOpenInSideColumn(file) else {
          waiting.append(content)
          continue
        }
        if let root = store.microspace(microspace)?.url,
          !FileManager.default.fileExists(atPath: root.appendingPathComponent(path).path)
        {
          changed = true
          continue
        }
        changed = true
        if slot(showing: file, in: panels) != nil { continue }
        // One viewer, in one window at a time (153923 4b): shown in another window, the
        // front window takes it, and any other waits, drawing the file's name only.
        if let held = viewerHeldElsewhere(file, besides: panels) {
          if isFront(panels) {
            moveViewer(from: held.panels, slot: held.slot, to: panels, at: free)
          } else {
            waiting.append(content)
          }
          continue
        }
        openSideViewer(file, at: free, in: panels)
      }
    }
    panels.pending = waiting
    if changed { saveItemColumns(in: panels) }
  }

  /// Turns each shell placeholder whose agent now runs its shell into the shell; drops one
  /// whose shell another slot already shows. One whose agent runs without that shell goes
  /// back to wait unseen, as a shell its running agent closed does. True when a slot
  /// changed.
  private func startWaitingShells(in panels: WindowPanels) -> Bool {
    var changed = false
    for index in panels.slots.indices {
      guard let place = panels.slots[index]?.waitingShell,
        let shells = shells(of: place.owner), shells.isRunning
      else { continue }
      changed = true
      guard shells.shell(place.name) != nil else {
        if let column = columnContent(of: .waitingShell(place)) { panels.pending.wait([column]) }
        panels.slots[index] = nil
        continue
      }
      if panels.slots.contains(where: { $0?.shell == place }) {
        panels.slots[index] = nil
        continue
      }
      if panels.selectedShell == place { panels.selectedShell = nil }
      panels.slots[index] = .shell(place)
      shells.shown(place.name)
    }
    return changed
  }
}

extension Array where Element == LayoutColumn.Content {
  /// Adds columns to wait, each once.
  mutating func wait(_ columns: [LayoutColumn.Content]) {
    for column in columns where !contains(column) { append(column) }
  }
}
