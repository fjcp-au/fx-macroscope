import Foundation
import MacsModel
import MacsTerminal

// One place per item in each of a macrospace's windows (macs-18; fx-agents-arch's
// `docs/2026-12-06-several-windows-design.md`). `placements` records what each window's
// side panel (today's detail column) shows. An agent's transcript, Macromail, the Audit
// trail and a file's editor (macs-22) draw in each window that shows them
// (`drawsInManyWindows`), so each window records its own place for them. What has one host
// (`hasOneHost`) keeps one place across every window: a click on one another window shows
// reveals it there. No session pane has one host since the old terminal renderer went
// (163131); the path stays for a pane that says so, and the tests' fakes do.

extension AppModel {
  /// A session as the registry keys it: an agent, by its microspace and stamp, as the saved
  /// layouts key it (`layoutKey(of:)`); a new agent with no stamp yet, by its session's id
  /// (`newAgent`), re-keyed in place when the stamp arrives (`rekeyNewAgents`). Until that
  /// re-key runs, a new agent the registry still holds keeps its session's key, so a read in
  /// between finds it where it is.
  func placed(_ id: Session.ID) -> Placed? {
    guard store.session(id) != nil else { return nil }
    let fresh = Placed.item(.newAgent(session: id.uuidString))
    if placements.heldItems.contains(fresh) { return fresh }
    return layoutKey(of: id).map { .item($0.item) } ?? fresh
  }

  /// Gives each new agent the registry holds its stamp's key, once the stamp has arrived, so
  /// it stays where it is. Called after the store changes.
  /// The rows are re-keyed too (153923), a row no window shows as well (`newAgentsInRows`),
  /// each before the placements, so a strip's column keeps its place in its row.
  func rekeyNewAgents() {
    var sessions = newAgentsInRows
    for case .item(.newAgent(let session)) in placements.heldItems { sessions.insert(session) }
    for session in sessions.sorted() {
      guard let id = UUID(uuidString: session), let key = layoutKey(of: id) else { continue }
      newAgentsInRows.remove(session)
      let fresh = Placed.item(.newAgent(session: session))
      replaceInRows(fresh, with: .item(key.item)) {
        var next = placements
        next.rekey(fresh, to: .item(key.item))
        if next != placements { placements = next }
      }
    }
  }

  /// What the active window's side panel shows, as the registry keys it; nil when it shows
  /// nothing the registry holds (the Resumer's, the Locator's or the MCP Servers pane, an
  /// orphan's transcript).
  var sidePanelItem: Placed? {
    let window = macroWindow
    if window.isMacromailSelected { return .item(.macromail) }
    if window.isAuditSelected { return .item(.audit) }
    if window.isPacerSelected { return .item(.pacer) }
    if window.isProvidersSelected { return .item(.providers) }
    if window.isResumingSelected || window.isLocationSelected || window.isMcpServersSelected
      || window.isDefaultProviderSelected || window.selectedOrphan != nil
    {
      return nil
    }
    if let viewer = selectedViewer {
      return .item(.viewer(microspace: viewer.microspaceID, path: viewer.path))
    }
    return store.selectedSessionID.flatMap(placed)
  }

  /// The window, other than the active one, that shows `item`, when its view has one host
  /// (`hasOneHost`). Nil for what draws in each window (`drawsInManyWindows`): a click shows
  /// it here, in a view of its own (macs-18).
  func windowShowing(elsewhere item: Placed?) -> MacroWindow? {
    guard let item, hasOneHost(item), let place = placements.place(of: item),
      place.window != macroWindow.id
    else { return nil }
    return macroWindows.first { $0.id == place.window }
  }

  /// Whether `item` has one place across every window, not one in each: an item with one
  /// place whose view can't draw in several windows (a session whose pane says it can't;
  /// no real pane does since 163131). Shells live in slots, not here.
  func hasOneHost(_ item: Placed) -> Bool {
    item.hasOnePlace && !drawsInManyWindows(item)
  }

  /// Whether each window can show `item` at once, each in a view of its own (macs-17,
  /// 140335): Macromail, the Audit trail, and a file's editor (macs-22: a text view per
  /// window on the one document, `EditorPeers`). An agent is shown in one window at a time
  /// (085219, the human 2026-12-09, back to 222005): the others show a placeholder with a button
  /// that brings its window forward. Other kinds don't draw in many.
  func drawsInManyWindows(_ item: Placed) -> Bool {
    switch item {
    case .item(.macromail), .item(.audit), .editor: return true
    default: return false
    }
  }

  /// Whether the session's pane draws in each window that shows it: its pane says
  /// (`SessionPane.drawsInManyWindows`); a session with no pane yet (not started) has one
  /// host, as an agent does (085219).
  func drawsInManyWindows(session id: Session.ID) -> Bool {
    pane(for: id)?.drawsInManyWindows ?? false
  }

  /// The session the registry keys as `item`; nil for none.
  func sessionID(placedAs item: Placed) -> Session.ID? {
    if case .item(.newAgent(let session)) = item, let id = UUID(uuidString: session),
      store.session(id) != nil
    {
      return id
    }
    return store.sessions.first { placed($0.id) == item }?.id
  }

  /// Whether the active window's deck hosts the session's pane: placed in this window's side
  /// panel, or placed nowhere and this is the first window, so each pane has a host. A
  /// column holds its agent's pane itself (macs-25), so no deck does. A transcript not yet
  /// placed here is held too while this window selects it: the deck draws its own view of
  /// it (macs-17).
  func deckHolds(_ id: Session.ID) -> Bool {
    let selectedHere = store.selectedSessionID == id && drawsInManyWindows(session: id)
    let item = placed(id)
    if let place = item.flatMap({ placements.place(of: $0, in: macroWindow.id) }) {
      if case .column = place.slot { return false }
      return true
    }
    guard item.flatMap(placements.place(of:)) != nil else {
      return (macroWindows.first ?? macroWindow) === macroWindow || selectedHere
    }
    return selectedHere
  }

  /// The selected session's pane, when this window's deck holds it.
  var selectedDeckPane: SessionPane? {
    store.selectedSession.flatMap { deckHolds($0.id) ? pane(for: $0.id) : nil }
  }

  /// The pane the window's deck shows: none while this window's deck doesn't hold it
  /// (macs-20), its pane being in another's; none while the shown file's column holds the
  /// selected agent's transcript (an attached agent, 084222), so it has one composer; and
  /// none while a column shows the selection (macs-25): the side panel points to it.
  var deckSelection: SessionPane? {
    if sidePanelColumn != nil { return nil }
    guard let pane = selectedDeckPane else { return nil }
    if let id = macroWindow.selectedViewerID, isRowViewerShown(id), let viewer = viewer(id),
      let beside = filePane(of: viewer), (pane as AnyObject) === beside
    {
      return nil
    }
    return pane
  }

  /// Whether a row's viewer is the one drawn in the window: selected, and not in a column of
  /// the strip (macs-25).
  func isRowViewerShown(_ id: ViewerSession.ID) -> Bool {
    macroWindow.selectedViewerID == id && sidePanelColumn == nil
  }

  /// The window that shows this window's selected session instead (the store moved the
  /// selection onto it): this window shows a placeholder that reveals it there.
  var selectionShownElsewhere: MacroWindow? {
    store.selectedSessionID.flatMap { windowShowing(elsewhere: placed($0)) }
  }

  /// Whether the active window's panel is the "open in another window" placeholder: its
  /// selected agent is shown elsewhere and the window shows that agent itself, no screen,
  /// viewer, reminder, folder or file row, or services group over it (085219).
  var showsAgentPlaceholder: Bool {
    selectionShownElsewhere != nil && macroWindow.showsSession
      && macroWindow.pendingPlace == nil && selectedReminderKey == nil
      && selectedPlaceholder == nil && macroWindow.selectedServicesGroup == nil
  }

  /// Reveals the selected session in the window that shows it (the placeholder's button).
  func revealSelection() {
    _ = revealElsewhere(store.selectedSessionID.flatMap(placed))
  }

  /// A window whose selected agent no window shows takes it (085219): the window that showed
  /// it closed or went to another item, so the placeholder gives way to the agent. Run from
  /// a window's action, it waits for that to end.
  func reseatFreedSelections() {
    guard !reseating else { return }
    if withinWindow != nil {
      DispatchQueue.main.async { [weak self] in
        MainActor.assumeIsolated { self?.reseatFreedSelections() }
      }
      return
    }
    reseating = true
    defer { reseating = false }
    for window in macroWindows {
      // A column the strip left out, its agent shown elsewhere, comes back once that lets go.
      if let item = window.stripItem, !window.stripLeftOut.isEmpty { loadStrip(of: item, in: window) }
      within(window) {
        guard let id = store.selectedSessionID, let key = placed(id),
          hasOneHost(key), placements.place(of: key) == nil
        else { return }
        placeSidePanel()
      }
    }
  }

  /// Reveals `item` where another window shows it: that window comes forward and becomes
  /// the active one. True when it did; the caller then changes nothing in this window.
  ///
  /// - **A single click's** reveal waits the double-click interval, so that a double-click
  ///   can cancel it (macs-24, `revealAfterClick`).
  func revealElsewhere(_ item: Placed?) -> Bool {
    guard let window = windowShowing(elsewhere: item) else { return false }
    if selectingByClick {
      revealAfterClick(window)
      return true
    }
    cancelPendingReveal()
    activate(window)
    bringWindowForward(window)
    return true
  }

  /// Records what the active window's side panel shows. An item another window shows gets
  /// a place of its own here (macs-18), unless its view has one host (`windowShowing`):
  /// that leaves this side panel empty in the registry. Nor does it take an item from a
  /// column of its own (macs-25): the side panel then points to the column. A
  /// file's viewer is shown here beside its columns, each a view of its own (macs-28).
  func placeSidePanel() {
    let id = macroWindow.id
    var next = placements
    let item = sidePanelItem
    let column = item.flatMap(columnInsteadOfSidePanel)
    if let item, column == nil, windowShowing(elsewhere: item) == nil {
      next.show(item, at: .sidePanel(id), oneHost: hasOneHost(item))
    } else {
      // A side panel closed goes back to what it showed before: a second close empties it.
      while next.shown(at: .sidePanel(id)) != nil { next.close(at: .sidePanel(id)) }
    }
    if next != placements { placements = next }
  }
}
