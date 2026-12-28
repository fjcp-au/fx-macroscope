import AppKit
import Observation

/// The list's one 10 s clock (103735): every row's time reads `now` from here, so one timer
/// serves them all, where each row's `TimelineView` had its own. It moves only while a
/// window of the app can be seen; a hidden or fully covered app draws nothing, and the
/// first change to showing again catches the times up at once.
///
/// The timer wakes every 10 s but moves `now` (and so redraws every time cell) only when a
/// cell has said a label is due to change (`expectChange`), or that it needs every tick
/// (`expectEveryTick`); with no cell heard from, it moves as it always did (140642).
@MainActor
@Observable
final class ListTick {
  static let shared = ListTick()

  static let interval: TimeInterval = 10

  private(set) var now = Date()

  /// Whether a window of the app can be seen; a test sets it.
  @ObservationIgnored private let shows: () -> Bool
  /// Whether it could be seen at the last look, so only a change to showing catches up.
  @ObservationIgnored private var showing: Bool
  @ObservationIgnored private var timer: Timer?
  @ObservationIgnored private var watch: NSObjectProtocol?
  /// The soonest moment a cell's label changes, as the cells drawn since `now` last moved said.
  @ObservationIgnored private var changeAt: Date?
  /// A cell shows something that depends on `now` in ways not known ahead (a progress bar's
  /// staleness, a limit's words).
  @ObservationIgnored private var everyTick = false

  init(shows: @escaping () -> Bool = { ListTick.somethingShows }) {
    self.shows = shows
    showing = shows()
  }

  /// Starts the timer; a second call does nothing.
  func start() {
    guard timer == nil else { return }
    let timer = Timer(timeInterval: Self.interval, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.fire() }
    }
    timer.tolerance = 1
    RunLoop.main.add(timer, forMode: .common)
    self.timer = timer
    // Every window of the app reports here (tooltips, menus), so only a change from nothing
    // shown to something shown moves `now`.
    watch = NotificationCenter.default.addObserver(
      forName: NSWindow.didChangeOcclusionStateNotification, object: nil, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated { self?.windowChanged() }
    }
  }

  /// The 10 s tick: moves `now` when a window of the app can be seen.
  func fire() {
    showing = shows()
    if showing && due { move() }
  }

  /// A cell shows a time label that next changes at `at`, an absolute moment (the `now` the
  /// cell drew with, plus `secondsUntilLabelChanges`): `now` may be old, so a moment already
  /// past makes the next tick move it.
  func expectChange(at: Date) {
    changeAt = min(changeAt ?? at, at)
  }

  /// A cell shows what depends on `now` in ways not known ahead, so every tick moves it.
  func expectEveryTick() { everyTick = true }

  /// Whether `now` should move: a cell needs every tick, a label is due, or none has said.
  private var due: Bool {
    if everyTick { return true }
    guard let changeAt else { return true }
    return Date() >= changeAt
  }

  /// Moves `now`; the cells drawn for it say again what they need.
  private func move() {
    now = Date()
    changeAt = nil
    everyTick = false
  }

  /// How long until the relative label of `date` (`SessionRowPresentation.relativeTime`,
  /// not a lift) next reads differently at `now`: it counts whole minutes, then hours, then
  /// days, and reads "now" under a minute. A little over, so the label has changed by then.
  nonisolated static func secondsUntilLabelChanges(of date: Date, at now: Date) -> TimeInterval {
    let elapsed = max(0, now.timeIntervalSince(date))
    let step: TimeInterval = elapsed < 3600 ? 60 : elapsed < 86400 ? 3600 : 86400
    return step - elapsed.truncatingRemainder(dividingBy: step) + 0.05
  }

  /// A window's visibility changed: catch up only when the app has just become visible.
  func windowChanged() {
    let was = showing
    showing = shows()
    if showing && !was { move() }
  }

  static var somethingShows: Bool {
    NSApp?.windows.contains { $0.isVisible && $0.occlusionState.contains(.visible) } ?? true
  }
}
