import AppKit
import Testing
import MacsTestSupport

@testable import fx_macroscope

/// `WindowCloseGuard` interposes the window's delegate and forwards by `forwardingTarget`,
/// which only behaves for real against a live `NSWindow`. Host-only, like the PTY tests.
@MainActor
@Suite(.enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct WindowCloseGuardTests {

  /// Records what reaches the real (downstream) delegate.
  private final class RecordingDelegate: NSObject, NSWindowDelegate {
    private(set) var shouldCloseCalls = 0
    private(set) var didBecomeMainCalls = 0
    var allowClose = true

    func windowShouldClose(_ sender: NSWindow) -> Bool {
      shouldCloseCalls += 1
      return allowClose
    }

    func windowDidBecomeMain(_ notification: Notification) {
      didBecomeMainCalls += 1
    }
  }

  /// The window with a guard installed, plus a live read of how often `mayClose` ran.
  private func guardedWindow(downstream: NSWindowDelegate?) -> (NSWindow, () -> Int) {
    var asks = 0
    let window = NSWindow()
    window.delegate = downstream
    WindowCloseGuard.install(
      on: window,
      mayClose: {
        asks += 1
        return true
      })
    return (window, { asks })
  }

  @Test func installWrapsTheExistingDelegateAndIsIdempotent() throws {
    let window = NSWindow()
    let downstream = RecordingDelegate()
    window.delegate = downstream
    WindowCloseGuard.install(on: window, mayClose: { true })
    let guardDelegate = try #require(window.delegate as? WindowCloseGuard)
    #expect(guardDelegate !== downstream, "the guard sits in front of the old delegate")
    WindowCloseGuard.install(on: window, mayClose: { true })
    #expect(window.delegate as? WindowCloseGuard === guardDelegate)
  }

  @Test func selectorsTheGuardDoesNotOwnReachTheDownstreamDelegate() throws {
    let downstream = RecordingDelegate()
    let (window, _) = guardedWindow(downstream: downstream)
    let delegate = try #require(window.delegate)
    let becameMain = #selector(NSWindowDelegate.windowDidBecomeMain(_:))
    #expect(delegate.responds(to: becameMain), "responds on the downstream's behalf")
    let note = Notification(name: NSWindow.didBecomeMainNotification, object: window)
    delegate.windowDidBecomeMain?(note)
    #expect(downstream.didBecomeMainCalls == 1)
  }

  @Test func aDownstreamVetoWinsWithoutAsking() {
    let downstream = RecordingDelegate()
    downstream.allowClose = false
    let (window, asks) = guardedWindow(downstream: downstream)
    #expect(window.delegate?.windowShouldClose?(window) == false)
    #expect(downstream.shouldCloseCalls == 1)
    #expect(asks() == 0)
  }

  @Test func whenTheDownstreamAgreesMayCloseDecides() {
    let downstream = RecordingDelegate()
    var allow = true
    let window = NSWindow()
    window.delegate = downstream
    WindowCloseGuard.install(on: window, mayClose: { allow })

    #expect(window.delegate?.windowShouldClose?(window) == true)
    #expect(downstream.shouldCloseCalls == 1)

    allow = false
    #expect(window.delegate?.windowShouldClose?(window) == false)
    #expect(downstream.shouldCloseCalls == 2, "the downstream is consulted every time")
  }

  @Test func withoutADownstreamMayCloseDecidesAlone() {
    var asks = 0
    let window = NSWindow()
    WindowCloseGuard.install(
      on: window,
      mayClose: {
        asks += 1
        return true
      })
    #expect(window.delegate?.windowShouldClose?(window) == true)
    #expect(asks == 1)
  }
}
