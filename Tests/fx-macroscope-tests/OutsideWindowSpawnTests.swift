import AppKit
import Testing
import MacsTestSupport

@testable import fx_macroscope
import MacsModel

/// Real AppKit windows from `WindowManager.spawnWindow`: the ⌘N path that v0.2.0 broke
/// (the window was never retained or shown). Host-only, like the other window tests.
@MainActor
@Suite(
  .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs real NSWindows; run via swift-test-outside"))
struct OutsideWindowSpawnTests {
  private func makeManager() -> WindowManager {
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.validate = { .success($0) }
    manager.installRealSpawn()
    manager.makeQuiet()
    return manager
  }

  @Test func newWindowIsRetainedRegisteredUntabbedAndOnScreen() throws {
    let manager = makeManager()
    let entry = try #require(manager.newWindow())
    let window = try #require(entry.window)
    #expect(manager.entries.count == 1)
    #expect(manager.spawnedWindowCount == 1)
    #expect(window.isVisible)
    #expect(window.tabbingMode == .disallowed)
    #expect(window.delegate is WindowCloseGuard)
    window.close()
  }

  @Test func closingASpawnedWindowUnregistersAndEndsItsSessions() async throws {
    let manager = makeManager()
    let entry = try #require(manager.newWindow())
    entry.model.openMicroSpace(at: URL(fileURLWithPath: "/tmp/ws-a"))
    let window = try #require(entry.window)
    window.close()  // close() skips windowShouldClose, so no prompt
    #expect(manager.entries.isEmpty)
    #expect(entry.model.pane(for: entry.model.store.sessions[0].id) == nil)
    try await Task.sleep(for: .milliseconds(50))
    #expect(manager.spawnedWindowCount == 0)
  }

  @Test func twoNewWindowsAreTwoWindows() throws {
    let manager = makeManager()
    let a = try #require(manager.newWindow()?.window)
    let b = try #require(manager.newWindow()?.window)
    #expect(a !== b)
    #expect(manager.entries.count == 2)
    a.close()
    b.close()
  }
}
