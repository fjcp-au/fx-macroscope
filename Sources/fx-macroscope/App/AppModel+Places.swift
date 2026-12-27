import Foundation
import MacsModel

/// Back and forward through the places a window has shown (backlog 20261121081842): one
/// history a window (`PlaceHistory`), recorded from the state, not from the callers, so
/// every way of getting somewhere counts (a sidebar click, ↑/↓, a notification, a link
/// opening a viewer, New Session). View › Back (⌘[) and Forward (⌘]) and the toolbar's
/// chevrons go along it.
///
/// - **Each step is a `Stop`:** the place and the list's root (macs-3), restored together,
///   so going back to a place shows its row in the list it was chosen from.
/// - **Recording** happens on the main queue's next turn after the detail column changes,
///   so the in-between states a `select…` passes through coalesce into one visit.
/// - **Going** never starts anything: an inactive agent is shown, as `restoreSelection`
///   shows one; a closed file is opened again as a click on its row opens it; a place that
///   can't come back (its microspace closed, its conversation deleted, its file moved or
///   deleted) is dropped quietly, and the next one along is tried.
/// - **Runtime only:** the history isn't saved; a relaunch starts a fresh one.
extension AppModel {
  /// What the detail column shows now, as a place; nil for nothing (an empty window, a
  /// microspace with no session).
  var currentPlace: Place? {
    let window = macroWindow
    if window.isMacromailSelected { return .macromail }
    if window.isAuditSelected { return .audit }
    if window.isResumingSelected { return .resuming }
    if window.isPacerSelected { return .pacer }
    if window.isProvidersSelected { return .providers }
    if window.isMcpServersSelected { return .mcpServers }
    if window.isLocationSelected { return .location }
    if window.isDefaultProviderSelected { return .defaultProvider }
    if let orphan = window.selectedOrphan { return .orphan(orphan) }
    if let viewer = selectedViewer {
      return .file(FilePlace(microspaceID: viewer.microspaceID, path: viewer.path), front: viewer.kind)
    }
    guard let session = store.selectedSession, session.kind == .microAgent else { return nil }
    if let conversation = session.conversationID {
      return .agent(microspace: session.microspaceID, conversation: conversation)
    }
    return .newAgent(session.id)
  }

  /// Starts recording `window`'s places: once a window, from `init` and `addWindow`, until
  /// the window is removed. Each change is saved as the window's selection too (macs-7): a
  /// place of the window's own, Macromail say, changes nothing in the store, whose changes
  /// save the rest. It fires on any change to the selected session; only a new place is
  /// saved (115118).
  func observePlaces(in window: MacroWindow) {
    let seen = SeenPlace()
    seen.place = withObservationTracking {
      within(window) { currentPlace }
    } onChange: { [weak self, weak window] in
      DispatchQueue.main.async {
        MainActor.assumeIsolated {
          guard let self, let window, self.macroWindows.contains(where: { $0 === window })
          else { return }
          self.within(window) {
            if self.currentPlace != nil, window.pendingPlace != nil { window.pendingPlace = nil }
            // A change the select… functions didn't make (the store moving the selection
            // on) is placed here (macs-20).
            self.placeSidePanel()
            self.recordPlace()
            if self.currentPlace != seen.place { self.onSelectionChanged?() }
          }
          self.observePlaces(in: window)
        }
      }
    }
  }

  /// The place an observation of the places saw when it started.
  private final class SeenPlace: @unchecked Sendable {
    var place: Place?
  }

  /// Records the place now shown, with the root, unless a back or forward is showing it.
  func recordPlace() {
    guard !macroWindow.isRestoringPlace, let place = currentPlace else { return }
    macroWindow.places.visit(
      Stop(place, root: macroWindow.listRoot), replacingCurrent: isNamingOfCurrent(place))
    syncPlaceNav()
  }

  /// Whether `place` is the current new agent's row, now with its conversation id.
  private func isNamingOfCurrent(_ place: Place) -> Bool {
    guard case .newAgent(let id) = macroWindow.places.current?.place,
      case .agent(_, let conversation) = place
    else { return false }
    return store.session(id)?.conversationID == conversation
  }

  /// One step back: the place before, skipping (and dropping) any that can't be shown.
  func goBack() {
    let window = macroWindow
    let origin = window.places.current
    guard var place = window.places.goBack() else { return }
    while !go(to: place) {
      window.places.drop(place)
      // The one before the dropped place stands in; at the start it is where we were.
      guard let next = window.places.current, next != origin else { break }
      place = next
    }
    syncPlaceNav()
  }

  /// One step forward, as `goBack` the other way.
  func goForward() {
    let window = macroWindow
    guard var place = window.places.goForward() else { return }
    while !go(to: place) {
      // The dropped place's stand-in is the one before it, where we were: on again.
      window.places.drop(place)
      guard let next = window.places.goForward() else { break }
      place = next
    }
    syncPlaceNav()
  }

  /// Shows `stop`'s root, then its place, recording nothing; false when the place can't be
  /// shown any more (the root is put back).
  @discardableResult
  func go(to stop: Stop) -> Bool {
    let window = macroWindow
    window.isRestoringPlace = true
    // Lowered only after the observer's coalesced record has run: `show`'s changes queue
    // that record at once, so the reset is queued after `show`, behind it (arch/reviewer,
    // 22 Nov: queued before, it ran first, and a place shown differently from its entry,
    // such as a report whose run has gone, was recorded as a new visit).
    defer {
      DispatchQueue.main.async { [weak window] in
        MainActor.assumeIsolated { window?.isRestoringPlace = false }
      }
    }
    let rootBefore = window.listRoot
    // A root that's gone falls back to its nearest folder (`applyListRoot`).
    applyListRoot(stop.root)
    if let place = stop.place, !show(place) {
      applyListRoot(rootBefore)
      return false
    }
    revealCount += 1
    return true
  }

  /// Shows `place`, recording it as any visit is; false when it can't be shown.
  func showPlace(_ place: Place) -> Bool { show(place) }

  /// The files restored windows wait to show (item 133304, `restoreSelection`): once the
  /// harness offers viewers, each window still showing nothing opens its file's viewer.
  /// Once it has `answered` without them (its hello lacked the kind, or its link failed),
  /// or the file has gone meanwhile, the window shows the microspace's row instead, as a
  /// restore with no viewers did before. Nothing changes before the hello.
  func settlePendingFiles(answered: Bool) {
    guard offersViewers || answered else { return }
    for window in macroWindows {
      guard case .file(let file, _)? = window.pendingPlace else { continue }
      within(window) {
        window.pendingPlace = nil
        guard currentPlace == nil else { return }
        if offersViewers, showPlace(.file(file, front: nil)) { return }
        if store.microspace(file.microspaceID) != nil { selectMicroSpace(file.microspaceID) }
      }
    }
  }

  private func show(_ place: Place) -> Bool {
    switch place {
    case .agent(let microspace, let conversation):
      guard let row = conversationRow(named: conversation, in: microspace) else { return false }
      select(row.id)
    case .newAgent(let id):
      guard store.session(id) != nil else { return false }
      select(id)
    case .file(let file, let front):
      guard store.microspace(file.microspaceID) != nil else { return false }
      if let open = viewers.first(where: { $0.microspaceID == file.microspaceID && $0.path == file.path }) {
        selectViewer(open.id, keepingTab: true)
        if let front { showFileTab(front, of: open) }
      } else if let root = store.microspace(file.microspaceID)?.url,
        !FileManager.default.fileExists(atPath: root.appendingPathComponent(file.path).path)
      {
        // Moved or deleted since (a scratch folder merged, say): dropped quietly, as at
        // launch, never opened to show "No such file" (macs-18).
        return false
      } else if let reopenFile {
        reopenFile(file)
      } else {
        openFileSession(file)
      }
    case .orphan(let orphan):
      guard orphans(in: orphan.microspaceID, folder: orphan.folder).contains(orphan) else { return false }
      selectOrphan(orphan)
    case .macromail:
      selectMacromail()
    case .audit:
      // The harness no longer serves the log: the place is gone.
      guard offersAudit else { return false }
      selectAudit()
    case .resuming:
      // Always there, empty or not (item 234044).
      selectResuming()
    case .pacer:
      // A window with no harness has no Pacer row.
      guard showsPacer else { return false }
      selectPacer()
    case .providers:
      selectProviders()
    case .mcpServers:
      // Always there, with servers or none.
      selectMcpServers()
    case .location:
      // Always there, with a source or none (finding 50).
      selectLocation()
    case .defaultProvider:
      // Only a window with a macrospace of its own has the row.
      guard canGo(.defaultProvider) else { return false }
      selectDefaultProvider()
    }
    return true
  }

  func syncPlaceNav() {
    let window = macroWindow
    let nav = PlaceNav(canBack: window.places.canGoBack, canForward: window.places.canGoForward)
    if window.placeNav != nav { window.placeNav = nav }
  }
}

/// Whether a window can go back and forward: observed, for the toolbar's chevrons, apart
/// from the history itself so that nothing redraws on a visit that changes neither.
struct PlaceNav: Equatable {
  var canBack = false
  var canForward = false
}
