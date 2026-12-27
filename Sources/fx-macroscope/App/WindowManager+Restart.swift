import AppKit
import MacsModel

/// Restart FXMacroscope (item 021610; fx-agents-arch's
/// `docs/designs/2026-12-09-021610-restart-menu-item-design.md`): the app asks FXNanovisor
/// to restart it, the same request the phone sends.
extension WindowManager {
  /// The bundle id FXNanovisor finds the app by: a development run can't be restarted.
  static let restartableBundleID = "au.fjcp.fx-macroscope1"

  /// Whether the Restart menu item is enabled.
  static func canRestart(bundleID: String? = Bundle.main.bundleIdentifier) -> Bool {
    bundleID == restartableBundleID
  }

  /// Checks FXNanovisor first (a notice per failure, no question), then asks as Quit does
  /// (`restartQuestion`): Restart Now sends at once, When Their Turns End waits and then
  /// sends, Cancel sends nothing. `client`, `ask` and `notify` are the tests' doubles.
  func restart(
    client: NanovisorClient? = nil,
    ask: (@MainActor (EndQuestion) -> EndAnswer)? = nil,
    notify: (@MainActor (String) -> Void)? = nil
  ) async {
    guard quitWait == nil, !restartInFlight else { return }
    restartInFlight = true
    defer { restartInFlight = false }
    let client = client ?? NanovisorClient(token: tokenStore.load(for: Self.macTokenAccount)?.raw)
    let tell = notify ?? Self.showRestartNotice
    do {
      try await client.checkRunning()
      quitLog.info("restart: FXNanovisor answers")
    } catch {
      quitLog.info("restart: status check failed: \(error)")
      tell((error as? NanovisorFailure ?? .notRunning).notice)
      return
    }
    guard quitWait == nil else { return }
    guard let question = restartQuestion() else {
      await sendRestart(client, notify: tell)
      return
    }
    switch (ask ?? askEnd)(question) {
    case .now:
      await sendRestart(client, notify: tell)
    case .whenTurnsEnd:
      startQuitWait(
        then: .restart,
        quit: { [weak self] in
          Task { @MainActor in await self?.sendRestart(client, notify: tell) }
        }, cancelled: {})
    case .cancel:
      quitLog.info("restart: cancelled")
    }
  }

  /// `POST /v1/app/restart`; a refusal is a notice, and the app stays up.
  /// The agents compact first (`compactBeforeLeaving`; item 133819).
  func sendRestart(_ client: NanovisorClient, notify: @MainActor (String) -> Void) async {
    await compactBeforeLeaving(restarting: true)
    do {
      try await client.restart()
      quitLog.info("restart: FXNanovisor accepted (202)")
    } catch {
      quitLog.info("restart: request failed: \(error)")
      notify((error as? NanovisorFailure ?? .notRunning).notice)
    }
  }

  @MainActor fileprivate static func showRestartNotice(_ words: String) {
    let alert = NSAlert()
    alert.messageText = "Can't restart FXMacroscope"
    alert.informativeText = words
    alert.runModal()
  }
}

/// The app menu's Restart item, just above Quit: enabled only for the release bundle
/// (`WindowManager.canRestart`).
@MainActor
final class RestartMenuOwner: NSObject, NSMenuItemValidation {
  private weak var manager: WindowManager?
  /// The item `MainMenu.build(restart:)` puts above Quit: no key equivalent.
  let item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
  private let bundleID: String?

  init(manager: WindowManager, bundleID: String? = Bundle.main.bundleIdentifier) {
    self.manager = manager
    self.bundleID = bundleID
    super.init()
    item.title = "Restart \(MainMenu.appName)"
    item.target = self
    item.action = #selector(restart(_:))
  }

  func validateMenuItem(_ item: NSMenuItem) -> Bool { WindowManager.canRestart(bundleID: bundleID) }

  @objc func restart(_ sender: Any?) {
    guard let manager else { return }
    Task { @MainActor in await manager.restart() }
  }
}
