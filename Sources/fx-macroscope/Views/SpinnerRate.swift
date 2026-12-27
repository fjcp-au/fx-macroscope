import Foundation

/// The human, 21 Nov: "we don't need sixty frames per second on our spinners": what the app does
/// per event is capped to a few a second. The working cog's own frame rate is scopekit's
/// (`WorkingCogLayer`, since macs-10), as are the streamed text's and the pulse's wake-ups
/// (`MicaTranscript.streamRedrawInterval` and `pulseRedrawInterval`).
///
/// A minimum time between two events, by a monotonic clock the caller reads: `allow` says
/// whether one may happen at `now` and, if so, notes it. Main thread only.
struct RateCap {
  let gap: Double
  private var last = -Double.infinity

  init(gap: Double) { self.gap = gap }

  /// `force` (a last, catching-up event) always may.
  mutating func allow(at now: Double, force: Bool = false) -> Bool {
    guard force || now - last >= gap else { return false }
    last = now
    return true
  }

  /// Seconds on the monotonic clock the callers use.
  static var now: Double { ProcessInfo.processInfo.systemUptime }
}
