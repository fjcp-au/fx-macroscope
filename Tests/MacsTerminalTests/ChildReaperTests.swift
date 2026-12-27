import Foundation
import Testing
import MacsTestSupport

@testable import MacsTerminal

/// Quit's wait for children (review 2026-10-20 ISSUE-011), with real child processes.
struct ChildReaperTests {
  private func spawn(_ script: String) throws -> Process {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/sh")
    process.arguments = ["-c", script]
    try process.run()
    return process
  }

  @Test func aChildThatExitsInTimeIsLeftAlone() async throws {
    let child = try spawn("sleep 0.2")
    #expect(ChildReaper.isLiveChild(child.processIdentifier))
    let killed = await ChildReaper.waitForExit([child.processIdentifier], grace: .seconds(5))
    #expect(killed.isEmpty)
    child.waitUntilExit()
    #expect(child.terminationReason == .exit)
  }

  /// Host-only: the sandbox denies `kill`, so the straggler would outlive the grace.
  @Test(.enabled(if: outsideTestsEnabled, "the sandbox denies kill; run via swift-test-outside"))
  func aChildThatIgnoresTheEndIsKilledAfterTheGrace() async throws {
    let child = try spawn("trap '' TERM HUP; sleep 30")
    let start = ContinuousClock.now
    let killed = await ChildReaper.waitForExit(
      [child.processIdentifier], grace: .milliseconds(200))
    #expect(killed == [child.processIdentifier])
    child.waitUntilExit()
    #expect(child.terminationReason == .uncaughtSignal)
    #expect(ContinuousClock.now - start < .seconds(5), "bounded: quit never hangs")
  }

  @Test func onlyRealChildrenCount() {
    #expect(!ChildReaper.isLiveChild(0), "never pid 0: that's the process group")
    #expect(!ChildReaper.isLiveChild(-1))
    #expect(!ChildReaper.isLiveChild(1), "launchd is nobody's child of ours")
    #expect(!ChildReaper.isLiveChild(getpid()))
  }

  @Test func nothingToWaitForReturnsAtOnce() async {
    let start = ContinuousClock.now
    let killed = await ChildReaper.waitForExit([0, 1], grace: .seconds(5))
    #expect(killed.isEmpty)
    #expect(ContinuousClock.now - start < .seconds(1))
  }
}
