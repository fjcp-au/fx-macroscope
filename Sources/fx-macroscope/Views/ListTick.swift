import AppKit
import Observation

/// The list's one 10 s clock (103735): every row's time reads `now` from here, so one timer
/// serves them all, where each row's `TimelineView` had its own. It moves only while a
/// window of the app can be seen; a hidden or fully covered app draws nothing, and the
/// first change to showing again catches the times up at once.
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
    if showing { now = Date() }
  }

  /// A window's visibility changed: catch up only when the app has just become visible.
  func windowChanged() {
    let was = showing
    showing = shows()
    if showing && !was { now = Date() }
  }

  static var somethingShows: Bool {
    NSApp?.windows.contains { $0.isVisible && $0.occlusionState.contains(.visible) } ?? true
  }
}
