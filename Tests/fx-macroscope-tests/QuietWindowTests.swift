import AppKit
import Testing
import MacsTestSupport

@testable import fx_macroscope
import MacsModel

/// The test windows really are quiet: ordered in (so layout, key and responders work) yet
/// outside every screen, and the app is never brought forward.
@MainActor
@Suite(.outsideWindows)
struct QuietWindowTests {
  private func isOnAScreen(_ window: NSWindow) -> Bool {
    NSScreen.screens.contains { $0.frame.intersects(window.frame) }
  }

  @Test(.enabled(if: outsideTestsEnabled && !QuietWindow.staysOnScreen, "off-screen run only"))
  func aQuietWindowIsShownOffEveryScreen() throws {
    let window = quietWindow(size: NSSize(width: 300, height: 200))
    defer { window.close() }
    window.makeKeyAndOrderFront(nil)
    #expect(window.isVisible, "ordered in, so AppKit lays it out and routes keys to it")
    #expect(!isOnAScreen(window), "but on no screen: \(window.frame)")
    window.setFrameOrigin(NSPoint(x: 50, y: 50))
    window.orderFront(nil)
    #expect(!isOnAScreen(window), "showing it again parks it again")
    window.center()
    #expect(!isOnAScreen(window), "centring it doesn't bring it onto a screen")
  }

  @Test(.enabled(if: outsideTestsEnabled && !QuietWindow.staysOnScreen, "off-screen run only"))
  func theManagersWindowsAreQuietAndTheAppIsNotActivated() throws {
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.validate = { .success($0) }
    manager.installRealSpawn()
    manager.makeQuiet()
    var activations = 0
    manager.activateApp = { activations += 1 }
    let entry = try #require(manager.newWindow())
    let window = try #require(entry.window)
    defer { window.close() }
    #expect(window is QuietWindow)
    #expect(!isOnAScreen(window), "\(window.frame)")
    #expect(activations == 1, "the manager asked to activate; the test's hook swallowed it")
    #expect(!NSApp.isActive, "the test process never became the active app")
  }
}
