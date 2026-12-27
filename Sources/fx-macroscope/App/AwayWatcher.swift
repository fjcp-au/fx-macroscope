import AppKit
import CoreGraphics

/// When the human is away from the Mac (135114, from 134008; fx-agents-arch's
/// `2026-12-08-134008-missed-approval-alert-design.md`, "macs: drop focus when the human is
/// away"): the display asleep, the screen locked, or 2 minutes with no key or mouse input.
/// While away, no window tells its harness it has a session on screen, so an ask there
/// alerts the phone.
enum AwayRule {
  /// The input-free time after which the human counts as away.
  static let idleLimit: TimeInterval = 120
  /// How often the input-free time is read.
  static let checkEvery: TimeInterval = 15

  static func isAway(displayAsleep: Bool, locked: Bool, idleSeconds: TimeInterval) -> Bool {
    displayAsleep || locked || idleSeconds >= idleLimit
  }
}

/// Watches the display's sleep, the screen's lock and the time since the last input, and
/// says when `isAway` changes (`onChange`). The centres and the idle reading are given,
/// so the tests stand in for them.
@MainActor
final class AwayWatcher {
  private(set) var isAway = false
  /// Runs after `isAway` changes.
  var onChange: () -> Void = {}

  private var displayAsleep = false
  private var locked = false
  private let workspace: NotificationCenter
  private let distributed: NotificationCenter
  private let idleSeconds: () -> TimeInterval
  private var observers: [(NotificationCenter, any NSObjectProtocol)] = []
  private var timer: Timer?

  init(
    workspace: NotificationCenter = NSWorkspace.shared.notificationCenter,
    distributed: NotificationCenter = DistributedNotificationCenter.default(),
    idleSeconds: @escaping () -> TimeInterval = AwayWatcher.secondsSinceLastInput
  ) {
    self.workspace = workspace
    self.distributed = distributed
    self.idleSeconds = idleSeconds
  }

  /// The seconds since the last key or mouse input, from any app.
  nonisolated static func secondsSinceLastInput() -> TimeInterval {
    // `kCGAnyInputEventType` (~0) isn't imported: a C enum takes any raw value.
    guard let any = CGEventType(rawValue: ~0) else { return 0 }
    return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: any)
  }

  /// Starts watching: the display's sleep and wake, the screen's lock and unlock, and the
  /// idle time every `AwayRule.checkEvery` seconds.
  func start() {
    guard observers.isEmpty else { return }
    watch(workspace, NSWorkspace.screensDidSleepNotification) { $0.displayAsleep = true }
    watch(workspace, NSWorkspace.screensDidWakeNotification) { $0.displayAsleep = false }
    watch(distributed, Notification.Name("com.apple.screenIsLocked")) { $0.locked = true }
    watch(distributed, Notification.Name("com.apple.screenIsUnlocked")) { $0.locked = false }
    timer = Timer.scheduledTimer(withTimeInterval: AwayRule.checkEvery, repeats: true) {
      [weak self] _ in
      MainActor.assumeIsolated { self?.check() }
    }
  }

  func stop() {
    for (center, observer) in observers { center.removeObserver(observer) }
    observers = []
    timer?.invalidate()
    timer = nil
  }

  /// Reads the idle time again: true when `isAway` changed. `onChange` isn't called.
  @discardableResult
  func update() -> Bool {
    let away = AwayRule.isAway(
      displayAsleep: displayAsleep, locked: locked, idleSeconds: idleSeconds())
    guard away != isAway else { return false }
    isAway = away
    return true
  }

  /// `update`, then `onChange` when `isAway` changed.
  func check() {
    if update() { onChange() }
  }

  private func watch(
    _ center: NotificationCenter, _ name: Notification.Name,
    _ note: @escaping @MainActor @Sendable (AwayWatcher) -> Void
  ) {
    let observer = center.addObserver(forName: name, object: nil, queue: .main) {
      [weak self] _ in
      MainActor.assumeIsolated {
        guard let self else { return }
        note(self)
        self.check()
      }
    }
    observers.append((center, observer))
  }
}
