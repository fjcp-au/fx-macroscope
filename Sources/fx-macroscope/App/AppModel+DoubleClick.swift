import AppKit
import Foundation
import MacsModel

// Click and double-click (macs-24; fx-agents-arch's `docs/2026-12-02-windows-and-columns-design.md`,
// "Click and double-click (084225)"), in the navigation and in Favourites alike.
//
// - **A single click** shows the row in the side panel. A reveal in another window waits the
//   double-click interval (`revealAfterClick`), so a double-click can cancel it.
// - **A double-click on a folder** makes it the root, as before.
// - **A double-click on an agent or a file**, or the row menu's Open in New Window: a new
//   window shows just the item, its navigation and favourites hidden. It opens another view
//   (macs-19): every window that showed the item keeps showing it.
//   - **A double-click** puts the window it came from back to what it showed before, when
//     its first click showed the item there (`firstClickShowed`, `putBack`). A window that
//     already showed the item keeps it. Open in New Window leaves it as it is.
//   - **An item with one host** (a terminal session) leaves its
//     old place, in whichever window that is (`leavePlace`).
//   - **A shell header's Open in New Window** moves its agent: it puts the window it came
//     from back, as a double-click does (`moveShellToNewWindow`).
// - **Open Panel in New Window** (102328; every ↗, File's item): the window's whole panel
//   in a new window, the first keeping its own (`openPanelInNewWindow`).
// - **Open in New Window on a folder:** a new window rooted there, its navigation shown.
// - **An item already alone in a window:** that window comes forward instead.

/// What Open in New Window opens: a folder, as the new window's root, or an agent or a file,
/// alone in it.
enum NewWindowItem: Equatable {
  /// A folder, by its tree key: the new window's root.
  case folder(String)
  case session(Session.ID)
  case viewer(ViewerSession.ID)
  case fileAgent(AppModel.FileAgentPlace)
  /// A file that opens, not open yet in this window's list.
  case file(AppModel.SidebarFile)

  /// A row's item; nil for a row with nothing to open in a window of its own.
  init?(_ kind: AppModel.SidebarItem.Kind) {
    switch kind {
    case .folder(let node), .directory(let node), .microspace(_, let node): self = .folder(node.path)
    case .session(let id): self = .session(id)
    case .viewer(let id): self = .viewer(id)
    case .fileAgent(let place): self = .fileAgent(place)
    case .file(let file):
      guard file.opens else { return nil }
      self = .file(file)
    default: return nil
    }
  }

  var isFolder: Bool {
    if case .folder = self { true } else { false }
  }
}

extension AppModel {
  /// Whether `event` is a mouse click: a selection it makes is a click's (`selectByClick`).
  static func isClick(_ event: NSEvent?) -> Bool {
    guard let event else { return false }
    return [.leftMouseDown, .leftMouseUp, .leftMouseDragged].contains(event.type)
  }

  /// Runs a click's selection: a reveal in another window it makes waits (`revealAfterClick`).
  /// It records what the click put in this window's side panel (`lastClick`).
  func selectByClick(_ body: () -> Void) {
    selectingByClick = true
    defer { selectingByClick = false }
    let before = sidePanelItem
    body()
    let after = sidePanelItem
    lastClick = (macroWindow.id, after == before ? nil : after, Date())
  }

  /// Whether a double-click's first click, just now in `opener`, showed `item` in its side
  /// panel: only then does the opener go back (macs-19). A click older than the double-click
  /// interval isn't the first click: the row was clicked when it was already shown.
  func firstClickShowed(_ item: NewWindowItem, in opener: MacroWindow) -> Bool {
    guard let click = lastClick, click.window == opener.id,
      Date().timeIntervalSince(click.at) <= revealDelay,
      let key = placedKey(of: item)
    else { return false }
    return click.showed == key
  }

  /// Whether a click's reveal is waiting: the list puts its rows back meanwhile.
  var revealIsPending: Bool { pendingReveal != nil }

  /// Reveals `window` after the double-click interval, unless a double-click (or another
  /// reveal) cancels it first.
  func revealAfterClick(_ window: MacroWindow) {
    cancelPendingReveal()
    let delay = revealDelay
    pendingReveal = Task { @MainActor [weak self, weak window] in
      try? await Task.sleep(for: .seconds(delay))
      guard !Task.isCancelled, let self else { return }
      self.pendingReveal = nil
      guard let window, self.macroWindows.contains(where: { $0 === window }) else { return }
      self.activate(window)
      self.bringWindowForward(window)
    }
  }

  func cancelPendingReveal() {
    pendingReveal?.cancel()
    pendingReveal = nil
  }

  /// A list row double-clicked in `opener`: a folder becomes the root; an agent or a file
  /// opens alone in a new window; any other row opens as before; a link does what its
  /// original's row does (macs-22). Called outside `within`.
  func doubleClickListRow(_ item: SidebarItem, from opener: MacroWindow?) {
    cancelPendingReveal()
    let opener = opener ?? macroWindow
    if case .file(let file) = item.kind, let link = file.link {
      doubleClickLink(link, from: opener)
      return
    }
    guard let target = NewWindowItem(item.kind), !target.isFolder else {
      within(opener) { _ = openListRow(item) }
      return
    }
    openInNewMacroWindow(target, from: opener, leavingOpener: firstClickShowed(target, in: opener))
  }

  /// A favourite double-clicked: an agent opens alone in a new window, a folder becomes the
  /// root, a file does what a double-click on its row does, whether or not its row is listed
  /// (items 084230, 091433); a place did all it does on the click.
  /// Called outside `within`.
  func doubleClickFavourite(_ row: FavouriteRow, from opener: MacroWindow?) {
    cancelPendingReveal()
    let opener = opener ?? macroWindow
    switch row.kind {
    case .agent(_, let id?):
      openInNewMacroWindow(.session(id), from: opener, leavingOpener: firstClickShowed(.session(id), in: opener))
    case .folder(let favourite) where favourite.exists && favourite.isFolder:
      within(opener) { setListRoot(favourite.key) }
    case .folder(let favourite) where favourite.exists:
      let item = within(opener) {
        sidebarItems.first { $0.id == AnyHashable(favourite.key) } ?? linkRow(for: favourite.url)
      }
      if let item { doubleClickListRow(item, from: opener) }
    default: break
    }
  }

  /// Open in New Window: `item` in a new window opened from `opener` (its filter, folders and
  /// favourites as `addWindow` copies them). A folder is its root; an agent or a file is
  /// alone in it, the navigation and favourites hidden, unless a window already shows it
  /// alone, which comes forward. It opens another view: the opener keeps showing the item,
  /// unless `leavingOpener` (a double-click whose first click showed it there, or Move to
  /// New Window). Run within a window (a menu item), it waits for that to end and gives nil;
  /// otherwise it gives the window. Without `activatingApp` (an agent's `show-window`,
  /// 095948) the new window comes in front of the app's others, but the app isn't activated.
  @discardableResult
  func openInNewMacroWindow(
    _ item: NewWindowItem, from opener: MacroWindow, leavingOpener: Bool = false,
    activatingApp: Bool = true
  ) -> MacroWindow? {
    if withinWindow != nil {
      DispatchQueue.main.async { [weak self] in
        MainActor.assumeIsolated {
          _ = self?.openInNewMacroWindow(
            item, from: opener, leavingOpener: leavingOpener, activatingApp: activatingApp)
        }
      }
      return nil
    }
    cancelPendingReveal()
    let key = placedKey(of: item)
    if let key, let alone = windowAlone(showing: key) {
      activate(alone)
      bringWindowForward(alone)
      return alone
    }
    let window = addWindow(from: opener)
    if case .folder(let path) = item {
      within(window) { setListRoot(path) }
    } else {
      window.navigationHidden = true
      window.favouritesHidden = true
      if let key {
        if leavingOpener { putBack(key, in: opener) }
        if hasOneHost(key) { leavePlace(key, for: window) }
      }
      within(window) { showAlone(item) }
    }
    if activatingApp { spawnWindow(window) } else { spawnWindowQuietly(window) }
    return window
  }

  /// The window that shows `key` alone: its navigation hidden, its side panel showing it.
  func windowAlone(showing key: Placed) -> MacroWindow? {
    macroWindows.first { $0.navigationHidden && placements.shown(at: .sidePanel($0.id)) == key }
  }

  /// What the registry keys `item` by, once it is open; nil for a folder or a closed file.
  func placedKey(of item: NewWindowItem) -> Placed? {
    func key(_ viewer: ViewerSession?) -> Placed? {
      viewer.map { .item(.viewer(microspace: $0.microspaceID, path: $0.path)) }
    }
    switch item {
    case .folder: return nil
    case .session(let id): return placed(id)
    case .viewer(let id): return key(viewer(id))
    case .fileAgent(let place): return .item(.viewer(microspace: place.microspaceID, path: place.path))
    case .file(let file): return key(viewers.first { $0.fileURL == file.url })
    }
  }

  /// Moves an item whose view has one host (`hasOneHost`) to `window`'s side panel: the
  /// window that showed it goes back to the place before (nothing, with none), as Back
  /// would. It goes with the terminal session (backlog item 165016).
  private func leavePlace(_ key: Placed, for window: MacroWindow) {
    if let place = placements.place(of: key), place.window != window.id,
      let old = macroWindows.first(where: { $0.id == place.window })
    {
      // An agent stays selected in the window that showed it, which shows a placeholder now
      // (085219); anything else goes back to the place before.
      if case .item(.agent) = key {} else if case .item(.newAgent) = key {} else { putBack(key, in: old) }
    }
    placements.show(key, at: .sidePanel(window.id), oneHost: true)
  }

  /// When `window`'s side panel shows `key`, it goes back to the place before (nothing, with
  /// none), as Back would. Move to uses it too (macs-27).
  func putBack(_ key: Placed, in window: MacroWindow) {
    within(window) {
      guard sidePanelItem == key else { return }
      // The file goes on in another view: leaving it here must not close it (103321).
      window.handsViewerOver = true
      defer { window.handsViewerOver = false }
      if macroWindow.places.canGoBack { goBack() }
      guard sidePanelItem == key else { return }
      if case .item(.viewer) = key { setSelectedViewer(nil) } else { select(nil) }
    }
  }

  /// Shows `item` in the active window, as a click on its row does.
  private func showAlone(_ item: NewWindowItem) {
    switch item {
    case .folder: break
    case .session(let id): select(id)
    case .viewer(let id): selectViewer(id, keepingTab: true)
    case .fileAgent(let place): clickFileAgentRow(FileAgentRowID(fileKey: place.fileKey))
    case .file(let file): openSidebarFile(file, other: false)
    }
  }

  /// The row menu's item (a right-click-only exception since 102328: File's item is Open
  /// Panel in New Window).
  nonisolated static let openInNewWindowTitle = "Open in New Window"

  /// A row's item for Open in New Window: a link's is its original's
  /// (macs-22), so its own path never opens.
  func newWindowItem(for kind: SidebarItem.Kind) -> NewWindowItem? {
    if case .file(let file) = kind, let link = file.link { return linkOriginalItem(link) }
    return NewWindowItem(kind)
  }

  // MARK: Open Panel in New Window (102328)

  /// The title of every whole-panel pop-out (102328): the ↗ buttons, File's item, `/view-window`.
  nonisolated static let openPanelInNewWindowTitle = "Open Panel in New Window"

  /// What a window's content panel shows, for a new window to show too.
  private enum PanelSelection {
    case viewer(ViewerSession.ID)
    case session(Session.ID)
    case saved(MacroSpaceSettings.Selection)
  }

  /// The active window's content panel shows something to open (File's item).
  var canOpenPanelInNewWindow: Bool { panelSelection != nil }

  /// The active window's content panel: a place of the window's own (Macromail), a file's
  /// viewer, an agent, or else whatever its saved selection names.
  private var panelSelection: PanelSelection? {
    let saved = selectionToSave
    if let saved, let place = saved.place, place != .file { return .saved(saved) }
    if let id = macroWindow.selectedViewerID { return .viewer(id) }
    if let id = macroWindow.selectedSessionID { return .session(id) }
    return saved.map(PanelSelection.saved)
  }

  /// Open Panel in New Window (102328; every ↗, File's item, `/view-window`): `opener`'s
  /// whole content panel in a new window, its navigation and favourites hidden. The opener
  /// keeps its panel (D2); the two share the item's row (153923), so its columns come
  /// along. It is always a new window. A one-host item (a terminal) moves, drawn once. Run
  /// within a window (a menu item), it waits for that to end and returns nil.
  @discardableResult
  func openPanelInNewWindow(from opener: MacroWindow) -> MacroWindow? {
    if withinWindow != nil {
      DispatchQueue.main.async { [weak self, weak opener] in
        MainActor.assumeIsolated {
          guard let opener else { return }
          _ = self?.openPanelInNewWindow(from: opener)
        }
      }
      return nil
    }
    guard macroWindows.contains(where: { $0 === opener }) else { return nil }
    cancelPendingReveal()
    let found = within(opener) { () -> (PanelSelection, Placed?)? in
      switch panelSelection {
      case .viewer(let id)?: return (.viewer(id), placedKey(of: .viewer(id)))
      case .session(let id)?: return (.session(id), placed(id))
      case .saved(let saved)?: return (.saved(saved), nil)
      case nil: return nil
      }
    }
    guard let found else { return nil }
    let (selection, key) = found
    let window = addWindow(from: opener)
    window.navigationHidden = true
    window.favouritesHidden = true
    if let key, hasOneHost(key) { leavePlace(key, for: window) }
    within(window) {
      switch selection {
      case .viewer(let id): selectViewer(id, keepingTab: true)
      case .session(let id): select(id)
      case .saved(let saved): restoreSelection(saved)
      }
      syncItemLayout()
    }
    spawnWindow(window)
    return window
  }
}
