import AppKit
import FXLog
import MacroHarness

private let viewerWindowLog = FXLog.Logger(category: "viewer-window")

/// An agent's viewer in a window of its own (arch's design 095948, item 112415): an agent's
/// `file-view` with `window` makes the harness open the viewer, then broadcast
/// `show-window` with its session. The model whose harness sent it opens the viewer alone in
/// a new window, as Open in New Window does, whatever the human is looking at.
///
/// - **Front, not active:** the window comes in front of FXMacroscope's windows, but the app
///   isn't activated, so another app the human is using keeps the focus.
/// - **Once:** a viewer already alone in a window brings that window forward instead
///   (`windowAlone`, in `openInNewMacroWindow`).
/// - **A file already beside a transcript** (044225): its viewer is a side slot's, with no
///   row, so the file opens alone in a new window as Open in New Window opens a file
///   (`.file`); the slot keeps its own.
/// - **A viewer not attached yet:** `show-window` follows `session-started`, but the
///   viewer's row may come a little later (`attachViewer` waits for its summary's path). The
///   session waits `viewerWindowWait` for it; one that never comes opens nothing.
extension AppModel {
  /// How long a `show-window` waits for its viewer to be attached.
  static let viewerWindowWait: TimeInterval = 10

  /// The harness's `show-window` for `session`.
  func showViewerWindow(_ session: HarnessSessionID, now: Date = Date()) {
    if let viewer = viewers.first(where: { Self.harnessSession(of: $0) == session }) {
      openViewerWindow(viewer)
      return
    }
    if let side = sideViewer(of: session), openSideViewerWindow(side) { return }
    viewerWindowsWaiting = viewerWindowsWaiting.filter { now.timeIntervalSince($0.value) < Self.viewerWindowWait }
    viewerWindowsWaiting[session] = now
    viewerWindowLog.info("show-window for \(session): no viewer yet; waits for it")
  }

  /// A viewer just attached to `session` (`attachViewer`): its window, if a `show-window`
  /// waits for it.
  func takeWaitingViewerWindow(_ viewer: ViewerSession, session: HarnessSessionID, now: Date = Date()) {
    guard let asked = viewerWindowsWaiting.removeValue(forKey: session) else { return }
    guard now.timeIntervalSince(asked) < Self.viewerWindowWait else {
      viewerWindowLog.info("show-window for \(session): its viewer came too late; no window")
      return
    }
    openViewerWindow(viewer)
  }

  /// The harness's session a viewer shows: its own once begun, else the one it is joining.
  static func harnessSession(of viewer: ViewerSession) -> HarnessSessionID? {
    viewer.handle.session ?? viewer.handle.attachingTo
  }

  /// The side slot's viewer of `session`, in any of this model's windows, shown or parked.
  func sideViewer(of session: HarnessSessionID) -> SideViewer? {
    for window in macroWindows {
      let panels = window.panels
      let slots = panels.slots + panels.parked.values.flatMap(\.slots)
      if let side = slots.lazy.compactMap({ $0?.viewer }).first(where: { $0.handle.session == session }) {
        return side
      }
    }
    return nil
  }

  /// A side slot's file, alone in a new window, quietly; false when it has no tree key. A
  /// viewer of its place already open (the window an earlier `show-window` opened) goes
  /// the viewer's way, so that window comes forward: found by the place, not the URL, which
  /// a symlink (`/tmp`) or another form would miss.
  private func openSideViewerWindow(_ side: SideViewer) -> Bool {
    let place = side.place
    if let open = viewers.first(where: {
      $0.microspaceID == place.microspaceID && $0.path == place.path && $0.kind == .viewer
    }) {
      openViewerWindow(open)
      return true
    }
    guard let url = store.microspace(side.place.microspaceID)?.url?.appendingPathComponent(side.place.path),
      let key = fileKey(for: url)
    else { return false }
    viewerWindowLog.info("show-window: \(side.place.path), beside a transcript, in a window of its own")
    let file = SidebarFile(key: key, name: url.lastPathComponent, url: url, opens: true)
    openInNewMacroWindow(.file(file), from: macroWindow, activatingApp: false)
    return true
  }

  private func openViewerWindow(_ viewer: ViewerSession) {
    viewerWindowLog.info("show-window: \(viewer.path) in a window of its own")
    openInNewMacroWindow(.viewer(viewer.id), from: macroWindow, activatingApp: false)
  }
}
