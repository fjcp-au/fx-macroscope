import AppKit
import Foundation
import MacroHarness
import MacsModel
import MacsSharedCore
import MacsTerminal

/// The side slots (macs-9, "shells out of the panes"; the old right column before it):
/// columns 3 and 4, each empty or holding a viewer of one file or a shell of any agent.
/// The selected item's (macs-4 part 1): selecting another item shows its own
/// (`AppModel+ItemLayouts.swift`). A slot's viewer is a bare harness viewer: no row, no file agent, and never the window's
/// selection (`SideViewer`). A shell is in one place at a time in each window: a slot, or the
/// main column while its row is selected (`WindowPanels.selectedShell`); every window can
/// show it at once, each with a terminal view of its own (macs-21). The functions here act on the
/// active window's panels unless given another's (`in:`).
extension AppModel {
  // MARK: Wiring

  /// Routes an agent's shells to the window: a transcript row's reveal places its shell
  /// (`revealShell`), and a shell that ends leaves its slot, and the main column (L4); a
  /// tool line's call goes to the agent's Tool Calls tab (`showToolCalls(of:entry:)`).
  /// `owner` is the agent's id as the slots know it: a folder agent's session id, a file
  /// agent's first viewer's.
  func wireShells(of pane: ProtocolPane, owner: UUID) {
    wirePanels()
    pane.panelFront.layouts = layouts
    pane.shells.onReveal = { [weak self] name in
      self?.revealShell(ShellPlace(owner: owner, name: name))
    }
    pane.shells.onGone = { [weak self] name in
      self?.shellsGone(of: owner, named: name)
    }
    pane.showCallDetails = { [weak self] entry in
      self?.showToolCalls(of: owner, entry: entry)
    }
    pane.showModelOutput = { [weak self] in
      self?.showModelOutput(of: owner)
    }
    pane.shells.onListed = { [weak self] in
      guard let self else { return }
      self.placePending(viewers: false)
      self.settlePendingShell()
      // Every main window's shells and placeholders too (macs-33), each as the active one;
      // inside a `within`, only the window it runs for.
      if self.withinWindow == nil {
        for window in self.macroWindows where window !== self.macroWindow {
          self.within(window) {
            self.placePending(viewers: false)
            self.settlePendingShell()
          }
        }
      }
    }
  }

  /// Puts back the shell a restored selection named (042429) once its agent lists it.
  /// Dropped when something else is selected.
  func settlePendingShell() {
    guard let place = macroWindow.pendingShell else { return }
    guard store.selectedSessionID == place.owner, macroWindow.panels.selectedShell == nil else {
      macroWindow.pendingShell = nil
      return
    }
    guard shells(of: place.owner)?.shell(place.name) != nil else { return }
    macroWindow.pendingShell = nil
    selectShell(place)
  }

  /// The window's panels' closures, set once (idempotent).
  func wirePanels() {
    let panels = macroWindow.panels
    guard panels.onClose == nil else { return }
    panels.onClose = { [weak self, weak panels] index in
      guard let self, let panels else { return }
      self.closeSlot(index, in: panels)
    }
    panels.onShowInSide = { [weak self, weak panels] place in
      guard let self, let panels else { return }
      self.showInSideColumn(place, in: panels)
    }
    panels.agentName = { [weak self] id in self?.agentName(of: id) ?? "" }
    panels.shells = { [weak self] id in self?.shells(of: id) }
    panels.agentPane = { [weak self] id in self?.agentPane(of: id) }
    panels.layouts = layouts
    panels.onSlotsChanged = { [weak self] in self?.saveItemColumns() }
    let window = macroWindow
    panels.onPopOutShell = { [weak self, weak window] _ in
      guard let self, let window else { return }
      self.openPanelInNewWindow(from: window)
    }
    panels.onMoveShell = { [weak self, weak window] place in
      guard let self, let window, self.shells(of: place.owner)?.shell(place.name) != nil else {
        return
      }
      self.moveShellToNewWindow(place, from: window)
    }
    wireColumnTabs(of: macroWindow)
  }

  /// A strip column brought forward (`MacroWindow.bringColumnForward`): the row's front
  /// and active column (153923), in its own window, whichever is active. The panels moving
  /// the row's front (a tab, Show Next Panel): an editor left behind saves there.
  private func wireColumnTabs(of window: MacroWindow) {
    window.panels.onBringColumnForward = { [weak self, weak window] id in
      guard let self, let window else { return }
      self.stripColumnForward(id, in: window)
    }
    window.panels.onRowFrontChanged = { [weak self, weak window] in
      guard let self, let window else { return }
      self.within(window) { self.leaveRowFrontEditor() }
    }
  }

  /// The selected item changed: an editor in front of the old item's row saves at once
  /// (macs-11, `leaveRowFrontEditor`). `syncFocus` runs it, after every selection; the old
  /// item's panels are the window's `shownPanels`.
  func leaveColumnTabOnItemSwitch() {
    leaveRowFrontEditor()
    macroWindow.shownPanels = selectedPanels
  }

  /// An agent's shells, by its id as the slots know it; nil when it has no pane.
  func shells(of owner: UUID) -> FolderShells? {
    agentPane(of: owner)?.shells
  }

  /// An agent's pane, by its id as the slots know it (a shell composer sends through it);
  /// nil when it has none.
  func agentPane(of owner: UUID) -> ProtocolPane? {
    pane(for: owner) as? ProtocolPane
  }

  /// The agent row's badge (macs-10, S7): its shells' background commands; 0 for none, and
  /// for an agent with no pane.
  func backgroundCommandCount(of owner: UUID) -> Int {
    shells(of: owner)?.backgroundCommandCount ?? 0
  }

  /// An agent's name as its row shows it, for a shell's header and tab.
  func agentName(of owner: UUID) -> String {
    if let session = store.session(owner) { return SessionRowPresentation(session).title }
    return viewer(owner)?.name ?? ""
  }

  /// A shell ended (or all of an agent's, `name` nil, when it ended): its slot is left
  /// empty, and the main column goes back to the conversation. An ended agent's columns
  /// wait in the item's layout (`WindowPanels.pending`), so an agent stopped, or the app
  /// quitting, doesn't lose them: they show again once the shells run again. A shell its
  /// running agent closed leaves every row instead (153923).
  private func shellsGone(of owner: UUID, named name: String?) {
    let closed = name.flatMap { columnContent(of: .shell(ShellPlace(owner: owner, name: $0))) }
    var all: [WindowPanels] = [macroWindow.panels]
    for window in macroWindows where !all.contains(where: { $0 === window.panels }) {
      all.append(window.panels)
    }
    for panels in all { shellsGone(of: owner, named: name, closed: closed, in: panels) }
    if let closed { dropFromRows(closed) }
  }

  /// `shellsGone` in one window's panels.
  private func shellsGone(
    of owner: UUID, named name: String?, closed: LayoutColumn.Content?, in panels: WindowPanels
  ) {
    for (key, var parked) in panels.parked {
      let kept = SlotRules.removingShells(of: owner, named: name, from: parked.slots)
      if let closed { parked.pending.removeAll { $0 == closed } }
      if closed == nil { parked.pending.wait(waiting(parked.slots, leaving: kept)) }
      parked.slots = kept
      panels.parked[key] = parked
    }
    let before = panels.slots
    let after = SlotRules.removingShells(of: owner, named: name, from: before)
    if let closed { panels.pending.removeAll { $0 == closed } }
    if closed == nil { panels.pending.wait(waiting(before, leaving: after)) }
    panels.slots = after
    for index in before.indices where before[index] != nil && panels.slots[index] == nil {
      slotTabClosed(index, in: panels)
    }
    if let shown = panels.selectedShell, shown.owner == owner, name == nil || shown.name == name {
      panels.selectedShell = nil
    }
  }

  /// A closed shell's column leaves every row in the book that holds it: a shell can sit in
  /// any item's row, and a name like "2" comes back, which a dead column would take unasked.
  private func dropFromRows(_ closed: LayoutColumn.Content) {
    let column = RowColumn.Content(closed)
    let items = layouts.file.items.map(\.item).filter { layouts.row(for: $0).index(of: column) != nil }
    for item in items {
      var row = layouts.row(for: item)
      guard let index = row.index(of: column), row.close(at: index) else { continue }
      layouts.setRow(row, for: item)
    }
  }

  /// The columns of what `before` held and `after` doesn't, to wait in the layout.
  private func waiting(_ before: [SlotContent?], leaving after: [SlotContent?])
    -> [LayoutColumn.Content]
  {
    before.indices.compactMap { index in
      guard after[index] == nil, let content = before[index] else { return nil }
      return columnContent(of: content)
    }
  }

  // MARK: Selection

  /// Clears the shell row selection: the selectors call it, since only `selectShell` selects
  /// a shell. A selected file agent's file holds slot 1 in its place.
  func leaveShell() {
    macroWindow.panels.selectedShell = nil
    macroWindow.panels.fileHoldsFirst = macroWindow.selectedViewerID != nil
  }

  /// A shell's row selected: its agent is selected, and the shell is a column of the agent's
  /// row, brought to the front (153923). A slot hidden behind a file agent's file gives the
  /// shell up (one place per window). With no row (an agent with no key yet), the shell
  /// shows in the main column as before, unless it is in a shown slot.
  func selectShell(_ place: ShellPlace) {
    if store.session(place.owner) != nil {
      select(place.owner)
    } else if viewer(place.owner) != nil {
      selectViewer(place.owner, keepingTab: true)
    } else {
      return
    }
    let panels = macroWindow.panels
    for index in panels.hiddenSlots(of: place) { panels.slots[index] = nil }
    // The fold (153923): a column of the selected row, brought to the front. Its row stays
    // the sidebar's selection, and the menus' target.
    if showShellInRow(place, in: panels) {
      panels.selectedShell = place
      return
    }
    panels.selectedShell = place
    shells(of: place.owner)?.shown(place.name)
    if let index = panels.slot(of: place) { focus(slot: index, in: panels) }
  }

  /// Shows `place` as a column of the selected item's row (153923): a new column at the
  /// end, or the one it is, brought to the front; its slot is focused. False, and nothing
  /// done, when `panels` isn't the active window's or no item with a row is selected.
  private func showShellInRow(_ place: ShellPlace, in panels: WindowPanels) -> Bool {
    guard panels === macroWindow.panels, selectedItemKey != nil,
      let column = columnContent(of: .shell(place))
    else { return false }
    wirePanels()
    if panels.selectedShell == place { panels.selectedShell = nil }
    showInRow(RowColumn.Content(column))
    // A column the row had already, with no slot (one hidden behind a file): place it.
    if panels.slot(of: place) == nil, !panels.slots.contains(where: { $0?.waitingShell == place }) {
      panels.pending.wait([column])
      placePending(viewers: false, in: panels)
    }
    shells(of: place.owner)?.shown(place.name)
    if let index = panels.slot(of: place) { focus(slot: index, in: panels) }
    return true
  }

  // MARK: Placing

  /// Show in Side Column, for a shell: a column of the selected row (153923), else the
  /// first free slot of `target` (the active window's unless given). That window's main
  /// column leaves the shell for its agent's conversation; another window showing it keeps
  /// it (macs-21).
  func showInSideColumn(_ place: ShellPlace, in target: WindowPanels? = nil) {
    guard shells(of: place.owner)?.shell(place.name) != nil else { return }
    let panels = target ?? macroWindow.panels
    if showShellInRow(place, in: panels) { return }
    if panels.selectedShell == place { panels.selectedShell = nil }
    let index = SlotRules.placeIndex(in: panels.slots, fileHoldsFirst: panels.fileHoldsFirst)
    put(.shell(place), at: index, in: panels)
  }

  /// Show Tool Calls (design 133730: the agent's menu, its header's button): the agent is
  /// selected, and its Tool Calls tab shows, beside the conversation in Columns, in front
  /// of the bar in Tabs.
  func showToolCalls(of owner: UUID) {
    if store.session(owner) != nil {
      select(owner)
    } else if viewer(owner) != nil {
      selectViewer(owner, keepingTab: true)
    } else {
      return
    }
    selectedPanels?.showToolCalls()
    // Once in the row, and in front (153923).
    showInRow(.toolCalls)
  }

  /// A tool line's click, or its Show Call Details (macs-2): the call (its tool row's entry
  /// id) is picked in the agent's pane, and its Tool Calls tab shows it
  /// (`showToolCalls(of:)`). The tab keeps it until its Follow button.
  func showToolCalls(of owner: UUID, entry: Int) {
    guard let pane = agentPane(of: owner) else { return }
    pane.toolCallsPick.entry = entry
    showToolCalls(of: owner)
  }

  /// The working row's click, or its Show Model Output (094509): the agent's detail panel
  /// shows the model's output so far, until Follow or another pick.
  func showModelOutput(of owner: UUID) {
    guard let pane = agentPane(of: owner) else { return }
    pane.toolCallsPick.showModelOutput(watching: pane.transcript)
    showToolCalls(of: owner)
  }

  /// Open in Content Panel, for a shell (finding 95): its column of the selected row comes
  /// to the front, or joins it (153923); else as before, a slot already showing it, else
  /// as Show in Side Column.
  func openInNewColumn(_ place: ShellPlace) {
    guard shells(of: place.owner)?.shell(place.name) != nil else { return }
    let target = macroWindow.panels
    if showShellInRow(place, in: target) { return }
    if let index = target.slot(of: place) {
      focus(slot: index, in: target)
      return
    }
    showInSideColumn(place, in: target)
  }

  /// A transcript row's reveal: the shell shows where it is (its slot, or the main column),
  /// else as a column of the selected row (153923), else in a free slot of the window;
  /// never in the main column.
  func revealShell(_ place: ShellPlace) {
    let target = macroWindow.panels
    if selectedPanels?.pane?.agentID == place.owner,
      selectedPanels?.mainShell == place.name
    {
      return
    }
    if showShellInRow(place, in: target) { return }
    let index = SlotRules.revealIndex(
      of: place, in: target.slots, fileHoldsFirst: target.fileHoldsFirst)
    put(.shell(place), at: index, in: target)
  }

  /// Puts `content` in slot `index` of `target`: it leaves any other slot of `target`, and
  /// what the slot held before goes (a viewer's session closes; a shell runs on,
  /// unplaced). Another window showing the shell keeps it, in a view of its own (macs-21).
  /// `focusing` false leaves the window's focus and front tab where they are.
  private func put(_ content: SlotContent, at index: Int, focusing: Bool = true, in target: WindowPanels) {
    wirePanels()
    let (slots, replaced) = SlotRules.placing(content, at: index, in: target.slots)
    target.slots = slots
    if let place = content.shell { shells(of: place.owner)?.shown(place.name) }
    if let side = replaced?.viewer { end(side) }
    if focusing { focus(slot: index, in: target) }
  }

  /// Slot `index` of `target` is the one in focus: Close Side Column's, and in Tabs the tab
  /// in front. It becomes its window's active column (macs-8).
  private func focus(slot index: Int, in target: WindowPanels) {
    target.focusedSlot = index
    // The row's column for what the slot holds, when it is the selected item's (153923).
    let inRow = target === macroWindow.panels ? rowIndex(ofSlot: index, in: target) : nil
    let content = inRow.flatMap { selectedRow?.columns[$0].content }
    let column: ActiveColumn? =
      if let item = selectedItemKey, let content { .row(item, content) } else { nil }
    macroWindows.first { $0.panels === target }?.activeColumn = column ?? .sideSlot
    guard let inRow, let shown = selectedPanels, shown.arrangement == .tabs else { return }
    shown.select(.row(inRow))
  }

  // MARK: Viewers in a slot

  /// Whether `file` can show in a side slot: a file of one of this window's local
  /// microspaces, with a harness that starts viewers.
  func canOpenInSideColumn(_ file: FilePlace) -> Bool {
    guard offersViewers, let harness = windowHarness,
      let url = store.microspace(file.microspaceID)?.url
    else { return false }
    return harness.location(of: url) != nil
  }

  /// As `canOpenInSideColumn(_:)`, for a file on this Mac.
  func canOpenInSideColumn(url: URL) -> Bool {
    guard let place = viewerPlace(of: url) else { return false }
    return canOpenInSideColumn(FilePlace(microspaceID: place.microspace, path: place.path))
  }

  /// The slot of `target` (the main window's unless given) showing `file`, if one does.
  func slot(showing file: FilePlace, in target: WindowPanels? = nil) -> Int? {
    let panels = target ?? macroWindow.panels
    return panels.slots.firstIndex {
      $0?.viewer.map { $0.place == file && !$0.handle.isClosed } ?? false
    }
  }

  /// An agent's live `file-view` (044225): the file shows in a side slot beside the agent's
  /// transcript, in each window where that agent is selected and shown; a window showing
  /// another item is left alone (the tree row is there for later).
  /// The path goes through `filePlace(path:in:)`, as every open by path does. While
  /// The human's keyboard is in the agent's pane there (its composer), the slot isn't focused:
  /// in Tabs that would bring the file's tab forward and take the keyboard.
  func showAgentViewer(path: String, of id: Session.ID) {
    guard let session = store.session(id),
      let place = filePlace(path: path, in: session.microspaceID)
    else { return }
    for window in macroWindows where window.selectedSessionID == id && window.showsSession {
      let typing = keyboardIsInPane(of: id, in: window)
      within(window) { showBesideTranscript(place, focusing: !typing) }
    }
  }

  /// Whether the keyboard is in the pane of session `id` in `window`: the human typing in its
  /// composer, say.
  private func keyboardIsInPane(of id: Session.ID, in window: MacroWindow) -> Bool {
    guard let view = pane(for: id)?.view(in: window.id),
      let responder = view.window?.firstResponder as? NSView
    else { return false }
    return responder.isDescendant(of: view)
  }

  /// `place` in a side slot of the active window, in front: the slot already showing it,
  /// else a new viewer in the first free slot, else slot 2 (`SlotRules.placeIndex`). The
  /// transcript's "Opened a viewer" line and an agent's `file-view` both come here
  /// (044225), so neither takes the selection from the conversation. `focusing` false
  /// places it without focusing the slot or bringing its tab forward.
  func showBesideTranscript(_ place: FilePlace, focusing: Bool = true) {
    guard canOpenInSideColumn(place) else { return }
    let panels = macroWindow.panels
    if let index = slot(showing: place, in: panels) {
      if focusing { focus(slot: index, in: panels) }
      return
    }
    let index = SlotRules.placeIndex(in: panels.slots, fileHoldsFirst: panels.fileHoldsFirst)
    openSideViewer(place, at: index, focusing: focusing, placing: true, in: panels)
  }

  /// Starts a viewer of `place` in slot `index` of `target` (an item's saved column coming
  /// back); nothing when the window's harness can't start one. `focusing` places it as a
  /// slot's own (`put`), focused; `placing` alone places it so, unfocused.
  func openSideViewer(
    _ place: FilePlace, at index: Int, focusing: Bool = false, placing: Bool = false,
    in target: WindowPanels? = nil
  ) {
    let panels = target ?? macroWindow.panels
    guard let harness = windowHarness, let microspace = store.microspace(place.microspaceID),
      let url = microspace.url, let location = harness.location(of: url)
    else { return }
    let handle = harness.viewer(location: location, path: place.path)
    let session = ViewerSession(
      microspaceID: place.microspaceID, path: place.path, rootURL: microspace.url, handle: handle)
    handle.onMoved = { [weak session] path in session?.moved(to: path) }
    handle.onDiagnostic = { [weak session] text in session?.show(diagnostic: text) }
    let side = SideViewer(place: place, session: session)
    handle.onEnded = { [weak self, weak side, weak handle] in
      guard let self, let side else { return }
      // A start the harness refused never showed anything: say why, and forget it.
      let why = handle?.startFailure
      if let why {
        self.alert = AppAlert(title: "Couldn’t open “\(side.session.name)”", message: why)
      }
      self.sideViewerEnded(side, keepingColumn: why == nil)
    }
    if focusing || placing {
      put(.viewer(side), at: index, focusing: focusing, in: panels)
    } else {
      wirePanels()
      panels.set(slot: index, to: .viewer(side))
    }
    do {
      try handle.open()
    } catch {
      handle.failed(error.localizedDescription)
      handle.onEnded?()
    }
  }

  /// A slot's viewer ended on the harness's side (its harness stopped, the app quitting):
  /// its slot empties, in whichever window and item holds it (it may have moved to a
  /// window not active, 153923 4b); its column waits in that item's layout unless its start
  /// failed.
  private func sideViewerEnded(_ side: SideViewer, keepingColumn: Bool) {
    let column = LayoutColumn.Content.viewer(
      microspace: side.place.microspaceID, path: side.place.path)
    for panels in macroWindows.map(\.panels) {
      if let index = panels.slots.firstIndex(where: { $0?.viewer === side }) {
        if keepingColumn { panels.pending.wait([column]) }
        panels.slots[index] = nil
        slotTabClosed(index, in: panels)
        return
      }
      for (key, var parked) in panels.parked {
        guard let index = parked.slots.firstIndex(where: { $0?.viewer === side }) else {
          continue
        }
        if keepingColumn { parked.pending.wait([column]) }
        parked.slots[index] = nil
        panels.parked[key] = parked
        return
      }
    }
  }

  func end(_ side: SideViewer) {
    side.handle.onEnded = nil
    AppModel.log.info(
      "side viewer \(side.place.path): close requested (session \(side.handle.session ?? "none"))")
    side.handle.close()
  }

  // MARK: A shell in a new window (the shell header's right-click Open in New Window)

  /// A shell header's right-click Open in New Window (`onMoveShell`): the shell leaves every
  /// slot of `source` showing it, and its agent opens alone in a new window (or the window
  /// already showing it alone comes forward), the shell selected there. Run within a
  /// window, it waits for that to end.
  func moveShellToNewWindow(_ place: ShellPlace, from source: MacroWindow) {
    if withinWindow != nil {
      DispatchQueue.main.async { [weak self] in
        MainActor.assumeIsolated { self?.moveShellToNewWindow(place, from: source) }
      }
      return
    }
    let owner: NewWindowItem
    if store.session(place.owner) != nil {
      owner = .session(place.owner)
    } else if viewer(place.owner) != nil {
      owner = .viewer(place.owner)
    } else {
      return
    }
    within(source) {
      let panels = macroWindow.panels
      for index in panels.slots.indices where panels.slots[index]?.shell == place {
        panels.slots[index] = nil
        slotTabClosed(index, in: panels)
      }
    }
    guard let window = openInNewMacroWindow(owner, from: source, leavingOpener: true) else { return }
    within(window) { selectShell(place) }
  }

  // MARK: Closing

  /// Empties slot `index` of `target` (its ×): a viewer's session closes; a shell runs on,
  /// unplaced.
  func closeSlot(_ index: Int, in target: WindowPanels? = nil) {
    let panels = target ?? macroWindow.panels
    guard panels.slots.indices.contains(index), let content = panels.slots[index] else { return }
    panels.slots[index] = nil
    slotTabClosed(index, in: panels)
    if let side = content.viewer { end(side) }
  }

  /// Closes the focused slot, else the last that holds something, of the active window.
  /// View › Close Content Column's until the tour's finding 35; kept for the composer's
  /// `/view-side-close`, should it act from there.
  func closeSideColumn() {
    guard let index = closableSlot else { return }
    closeSlot(index, in: macroWindow.panels)
  }

  /// The slot `closeSideColumn()` would close; nil when no shown slot holds anything.
  var closableSlot: Int? {
    let panels = macroWindow.panels
    return SlotRules.closeIndex(
      focused: panels.focusedSlot, in: panels.slots, fileHoldsFirst: panels.fileHoldsFirst)
  }

  /// A slot left every bar: it is focused no more. (Its tab was a row column's, whose
  /// close moves the row's front itself: 153923.)
  private func slotTabClosed(_ index: Int, in target: WindowPanels) {
    if target.focusedSlot == index { target.focusedSlot = nil }
  }

  // MARK: The window

  /// The panels of the agent the window shows (its folder agent's or file agent's), with
  /// the window's slots; nil while Macromail, Reports or nothing is shown.
  var selectedPanels: AgentPanels? {
    let window = macroWindow
    if let pane = shownAgentPane { return .folder(pane, window: window.panels) }
    guard !window.isMacromailSelected, !window.isAuditSelected, !window.isResumingSelected,
      !window.isPacerSelected, !window.isProvidersSelected, !window.isMcpServersSelected,
      !window.isLocationSelected, !window.isDefaultProviderSelected, window.selectedOrphan == nil,
      let id = window.selectedViewerID, let viewer = viewer(id)
    else { return nil }
    let first = primaryViewer(of: viewer)
    // The attached agent's pane is part of the panels only while it is shown (103321), as
    // `FileSessionPaneView` builds them: else the file is alone, with nothing to arrange.
    let agent = isAgentShown(beside: first) ? attachedAgent(beside: first)?.pane : nil
    return .file(first, files: fileGroup(of: first), window: window.panels, pane: agent)
  }

  /// Whether a session the harness lists is a slot's viewer: it gets no row. While a
  /// slot's viewer starts, its id isn't known yet, so a viewer of the same file with no
  /// watcher is taken to be it.
  func isSideColumnSession(
    _ place: FilePlace, kind: ViewerSession.Kind, session: HarnessSessionID
  ) -> Bool {
    guard kind == .viewer else { return false }
    // Every window's: a viewer may sit in a window not active (153923 4b).
    let all = macroWindows.flatMap { $0.panels.slots + $0.panels.parked.values.flatMap(\.slots) }
    return all.contains { content in
      guard let side = content?.viewer, side.place == place else { return false }
      return side.handle.isAwaitingStart || side.handle.session == session
    }
  }

  /// A side or parked slot of `place` whose session is gone is emptied (092143), its column
  /// kept pending, so the running session the caller is about to adopt takes its place.
  func emptyStaleSideSlots(for place: FilePlace, in harness: WindowHarness) {
    let all = macroWindows.flatMap { $0.panels.slots + $0.panels.parked.values.flatMap(\.slots) }
    for side in all.compactMap({ $0?.viewer }) where side.place == place && harness.isStale(side.handle) {
      AppModel.log.info(
        "side viewer \(place.path) is stale (session \(side.handle.session ?? "none")): emptied")
      side.handle.onEnded = nil
      sideViewerEnded(side, keepingColumn: true)
    }
  }

  /// The window's harness was replaced: the slots' viewers went with it, every item's;
  /// their columns wait for the item to come back.
  func forgetSideViewers() {
    let panels = macroWindow.panels
    for (key, var parked) in panels.parked {
      for index in parked.slots.indices {
        guard let side = parked.slots[index]?.viewer else { continue }
        side.handle.onEnded = nil
        parked.pending.wait([.viewer(microspace: side.place.microspaceID, path: side.place.path)])
        parked.slots[index] = nil
      }
      panels.parked[key] = parked
    }
    for index in panels.slots.indices {
      guard let side = panels.slots[index]?.viewer else { continue }
      side.handle.onEnded = nil
      panels.pending.wait([.viewer(microspace: side.place.microspaceID, path: side.place.path)])
      panels.slots[index] = nil
      slotTabClosed(index, in: panels)
    }
  }
}
