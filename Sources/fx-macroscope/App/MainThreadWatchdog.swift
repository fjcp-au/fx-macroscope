import AppKit
import FXLog
import Foundation

/// Counts the main thread's hangs (175721): a thread posts a tiny block to the main queue every
/// 100 ms and times how long it waits to run; a wait over 250 ms is a hang. The app logs the
/// count once a minute, in a minute that had one, so a change that helps responsiveness can be
/// shown to (`docs/log-lines.md`).
///
/// - Waits are timed on a `SuspendingClock`, which stops while the Mac sleeps, so a sleep is
///   never a hang.
/// - It counts only while the app is active and not hidden.
final class MainThreadWatchdog: @unchecked Sendable {
  static let shared = MainThreadWatchdog()

  static let interval: Duration = .milliseconds(100)
  static let threshold: Duration = .milliseconds(250)

  private let lock = NSLock()
  private var hangs = 0
  private var longest: Duration = .zero
  private var lastHangAt: SuspendingClock.Instant?
  private var active = true
  private var started = false

  /// Starts the probing thread and the active and hidden watch; the app calls it once, at launch,
  /// on the main thread.
  @MainActor
  func start() {
    lock.lock()
    guard !started else { return lock.unlock() }
    started = true
    active = NSApp.isActive && !NSApp.isHidden
    lock.unlock()
    let center = NotificationCenter.default
    for (name, value) in [
      (NSApplication.didBecomeActiveNotification, true), (NSApplication.didUnhideNotification, true),
      (NSApplication.didResignActiveNotification, false), (NSApplication.didHideNotification, false),
    ] {
      center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
        self?.setActive(value)
      }
    }
    let thread = Thread { [weak self] in
      while let self {
        Thread.sleep(forTimeInterval: Self.interval / .seconds(1))
        guard self.isActive else { continue }
        self.probe(post: { DispatchQueue.main.async(execute: $0) })
      }
    }
    thread.name = "au.fjcp.fx-macroscope.main-watchdog"
    thread.qualityOfService = .userInitiated
    thread.start()
  }

  func setActive(_ value: Bool) {
    lock.lock()
    active = value
    lock.unlock()
  }

  var isActive: Bool {
    lock.lock()
    defer { lock.unlock() }
    return active
  }

  /// One probe: `post` runs a block on the main queue (a test's stand-in stalls it), and the wait
  /// until it runs is timed with `now`.
  func probe(
    post: (@escaping @Sendable () -> Void) -> Void,
    now: () -> SuspendingClock.Instant = { SuspendingClock.now }
  ) {
    let gate = DispatchSemaphore(value: 0)
    let began = now()
    post { gate.signal() }
    gate.wait()
    record(wait: began.duration(to: now()))
  }

  /// Counts `wait` as a hang when it is over the threshold.
  func record(wait: Duration) {
    guard wait > Self.threshold else { return }
    lock.lock()
    hangs += 1
    longest = max(longest, wait)
    lastHangAt = SuspendingClock.now
    lock.unlock()
  }

  /// When the last hang ended (042033: the sidebar spaces its passes out for a few seconds after);
  /// nil before the first. Unlike the minute's count, `takeLine` leaves it.
  var lastHang: SuspendingClock.Instant? {
    lock.lock()
    defer { lock.unlock() }
    return lastHangAt
  }

  /// The log line for the minute so far, and a fresh minute; nil when it had no hang.
  func takeLine(seconds: Int = 60) -> String? {
    lock.lock()
    let (count, worst) = (hangs, longest)
    hangs = 0
    longest = .zero
    lock.unlock()
    guard count > 0 else { return nil }
    let ms = Int(worst / .milliseconds(1))
    return "main thread: \(count) hangs over \(Int(Self.threshold / .milliseconds(1))) ms in \(seconds) s, longest \(ms) ms"
  }
}
