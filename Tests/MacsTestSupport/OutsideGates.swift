import CoreGraphics
import Foundation
import Testing

/// The env gate for the tests that must run outside the sandbox: a real PTY, the pasteboard
/// server or the window server. Runs inside the sandbox skip them; `swift-test-outside` sets it.
package let outsideTestsEnabled =
  ProcessInfo.processInfo.environment["FX_MACROSCOPE_OUTSIDE_TESTS"] == "1"

/// The login session's screen is locked: AppKit then drops every synthesised scroll-wheel
/// event (a trackpad gesture or a plain wheel) sent to a scroll view, so tests that drive
/// one with them can't run (measured 10 Nov; see `docs/hard-won-knowledge.md`). Scrolling
/// the clip view directly still works.
package var screenIsLocked: Bool {
  let session = CGSessionCopyCurrentDictionary() as? [String: Any]
  return session?["CGSSessionScreenIsLocked"] as? Bool ?? false
}

/// For a test that scrolls with synthesised trackpad events: skipped, saying why, while
/// the screen is locked.
package let needsUnlockedScreen = ConditionTrait.enabled(
  if: !screenIsLocked, "synthesised scroll events are dropped while the screen is locked")

/// For a test that cannot work in an off-screen window (synthesised scroll gestures are
/// not acted on there; measured 14 Nov): it runs only in the opt-in run, which keeps its
/// windows on screen (`FX_MACROSCOPE_FRONT_TESTS=1`, run at release by hand), and
/// not while the screen is locked.
package let needsFrontWindow = ConditionTrait.enabled(
  if: QuietWindow.staysOnScreen && !screenIsLocked,
  "needs an on-screen window: set FX_MACROSCOPE_FRONT_TESTS=1 (a release-time run)")

extension Trait where Self == ConditionTrait {
  /// A test that reads a real pasteboard, which only the host's pasteboard server serves.
  package static var pasteboard: Self {
    .enabled(if: outsideTestsEnabled, "needs the pasteboard server; run via swift-test-outside")
  }
}
