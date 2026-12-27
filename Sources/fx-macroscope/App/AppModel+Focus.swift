import AppKit
import MacroHarness
import MacsModel
import MacsTerminal

extension SessionPane {
  /// The harness session the pane watches (`harnessHandle`, which MacsTerminal keeps opaque
  /// because the handle class is the app's); nil for a pane outside the harness.
  var harness: HarnessSessionHandle? { harnessHandle as? HarnessSessionHandle }
}

/// Which of a window's views is in front: the macrospace window itself (since macs-32 the
/// only one). Nil when it isn't the key window of the active app.
enum FrontView: Equatable {
  case window
}

/// The Mac's focus and the banners that follow `on-screen` (fx-macroharness 1.2.0,
/// "Phone notifications"; fx-agents-arch's `phone-notifications-design.md`): a session
/// on screen anywhere, here or on the phone, notifies nowhere.
extension AppModel {
  /// The harness session `view` shows: the mover in the Mailer's pane, a viewer, or the
  /// session in the main pane. Nil for a pane outside the
  /// harness (a remote microspace's, or one outside the macrospace), or nothing shown.
  func shownHandle(in view: FrontView) -> HarnessSessionHandle? {
    switch view {
    case .window:
      let window = macroWindow
      if window.isMacromailSelected { return macromail.harnessHandle }
      if window.isAuditSelected || window.isResumingSelected || window.isPacerSelected
        || window.isProvidersSelected || window.isMcpServersSelected || window.isLocationSelected
        || window.isDefaultProviderSelected
      {
        return nil
      }
      if let id = window.selectedViewerID { return viewer(id)?.handle }
      return store.selectedSessionID.flatMap { pane(for: $0)?.harness }
    }
  }

  /// Tells the window's harness which session it has on screen: the one its frontmost
  /// view shows while the app is active, else none. The harness sends only a change, so
  /// this runs whenever anything it reads may have changed (the selection, a pane's
  /// session, the app or a window coming forward or going back). Its windows going back
  /// (another app, another macrospace's window, or the app's own sheet, alert or Settings
  /// in front) leave its editors: each saves at once (macs-11). In a merge the process
  /// answers `merging` and writes nothing. While the human is away from the Mac (`isAway`,
  /// 135114) the harness is told none, so an ask alerts the phone, and the Audit trail marks
  /// nothing seen (140228); its editors stay as they are.
  func syncFocus() {
    // An item switch that takes a strip column's tab off screen saves its editor (macs-24),
    // read before the slots swap.
    leaveColumnTabOnItemSwitch()
    // The selected item's side columns (macs-4 part 1), before anything reads the slots.
    syncItemLayout()
    let front = frontView()
    if wasInFront, front == nil { saveEditors() }
    wasInFront = front != nil
    noteFrontFile(front.flatMap(shownFile(in:)))
    // The Audit trail coming forward marks what it shows seen.
    markAuditViewed()
    guard let windowHarness else { return }
    windowHarness.focus(on: isAway() ? nil : front.flatMap(shownHandle(in:)))
  }

  /// The editor or viewer `view` shows; nil for a session, the Mailer's pane, nothing.
  func shownFile(in view: FrontView) -> ViewerSession? {
    switch view {
    case .window:
      let window = macroWindow
      if window.isMacromailSelected || window.isAuditSelected || window.isResumingSelected
        || window.isPacerSelected || window.isProvidersSelected || window.isMcpServersSelected
        || window.isLocationSelected || window.isDefaultProviderSelected
      {
        return nil
      }
      return selectedViewer
    }
  }

  // MARK: The editor context (v1.103.0)

  /// The microspace's focused editor or viewer, made on first asking.
  func editorFocus(in id: MicroSpace.ID) -> EditorFocus {
    if let focus = editorFocuses[id] { return focus }
    let focus = EditorFocus(openFiles: { [weak self] in
      self?.viewers.filter { $0.microspaceID == id } ?? []
    })
    editorFocuses[id] = focus
    return focus
  }

  /// `file` is in front now (nil: none is): coming in front, from anything else, it
  /// becomes its microspace's focused file, and a chip dismissed since comes back.
  func noteFrontFile(_ file: ViewerSession?) {
    defer { frontFileID = file?.id }
    guard let file, file.id != frontFileID else { return }
    editorFocus(in: file.microspaceID).focus(file)
  }

  /// The file session `id` closed: no microspace's focus is it any more.
  func forgetFocus(of id: ViewerSession.ID) {
    for focus in editorFocuses.values { focus.forget(id) }
    if frontFileID == id { frontFileID = nil }
  }

  /// Some client of the harness has the session in focus (the summary's `on-screen`):
  /// the phone shows it, or this Mac does.
  func isOnScreenElsewhere(_ id: Session.ID) -> Bool {
    pane(for: id)?.harness?.summary?.onScreen == true
  }

  /// The mover is on screen here: the Mailer's pane in front. Its held-message banner waits
  /// for that only; the phone's claim doesn't matter (110830).
  var isMoverOnScreen: Bool {
    macroWindow.isMacromailSelected && frontView() == .window
  }
}
