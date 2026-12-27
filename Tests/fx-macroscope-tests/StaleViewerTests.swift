import Foundation
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// A viewer row or slot with no live session behind it must not stay shown as current (092143).
@MainActor
struct StaleViewerTests {
  private func harness() -> WindowHarness {
    WindowHarness(root: URL(fileURLWithPath: "/tmp/stale")) { _, deliver in
      WindowHarnessTests.FakeConnection(deliver: deliver)
    }
  }

  @Test func aStartingHandleIsNotStale() {
    let harness = harness()
    let handle = harness.viewer(location: ".", path: "a.svg")
    #expect(handle.isAwaitingStart)
    #expect(!harness.isStale(handle))
  }

  @Test func aClosedHandleWithNoSessionIsStale() {
    let harness = harness()
    let handle = harness.viewer(location: ".", path: "a.svg")
    handle.close()
    #expect(harness.isStale(handle))
  }
}
