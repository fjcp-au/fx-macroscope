import Darwin
import Foundation
import MacsTestSupport
import MicroProtocol
import Testing

@testable import fx_macroscope

/// v1.116.0: FXMacroscope opens the next five-hour window with `fx-microharness
/// --start-window`; the harness is faked here.
@MainActor
struct WindowStarterTests {
  let base = Date(timeIntervalSince1970: 1_794_402_300)

  @Test func theDelayIsTheResetPlusAFewSeconds() {
    #expect(WindowStarter.delay(reset: base + 600, now: base) == 600 + WindowStarter.settle)
  }

  @Test func aPastOrUnknownResetRetriesLater() {
    #expect(WindowStarter.delay(reset: base - 1, now: base) == WindowStarter.retry)
    #expect(WindowStarter.delay(reset: nil, now: base) == WindowStarter.retry)
  }

  @Test func theFiveHourResetIsReadFromTheFile() {
    let json = """
      {"claude-subscription": {"windows": [
        {"name": "seven_day", "resets_at": 5},
        {"name": "five_hour", "resets_at": 1794402300}]}}
      """
    #expect(WindowStarter.fiveHourReset(json: Data(json.utf8)) == base)
    #expect(WindowStarter.fiveHourReset(json: Data("{}".utf8)) == nil)
    #expect(WindowStarter.fiveHourReset(json: Data("nope".utf8)) == nil)
  }

  @Test func theLastNonEmptyLineIsTheHarnessLine() {
    #expect(WindowStarter.lastLine(of: "chatter\nstart-window: off\n\n") == "start-window: off")
    #expect(WindowStarter.lastLine(of: "") == "(no output)")
  }

  @Test func aRunIsNeverStartedWhileOneGoes() async {
    let starter = WindowStarter()
    var runs = 0
    var release: CheckedContinuation<Void, Never>?
    starter.run = { _ in
      runs += 1
      await withCheckedContinuation { release = $0 }
      return "ok"
    }
    starter.readReset = { nil }
    let first = Task { await starter.runNow() }
    while release == nil { await Task.yield() }
    #expect(starter.isRunning)
    await starter.runNow()  // skipped
    #expect(runs == 1)
    release?.resume()
    await first.value
    #expect(!starter.isRunning)
    starter.stop()
  }

  @Test func aRunReschedulesFromTheFreshFigures() async {
    let starter = WindowStarter()
    var reads = 0
    starter.run = { _ in "ok" }
    starter.readReset = {
      reads += 1
      return nil
    }
    await starter.runNow()
    #expect(reads == 1)
    starter.stop()
  }

  // MARK: A quit ends the run (item 033844)

  /// Whether `pid` is still a process (a zombie of someone else's counts as gone soon after).
  static func alive(_ pid: pid_t) -> Bool { kill(pid, 0) == 0 }

  /// A quit while a run goes ends it, and what it started: the stand-in shell starts a
  /// `sleep` as the login shell starts the harness, and writes its pid down. Before the fix
  /// nothing ended the run at quit, and it outlived the app for up to its timeout.
  @Test func aQuitEndsTheRunAndWhatItStarted() async throws {
    let scratch = try ScratchDir()
    let file = scratch.url.appending(path: "child.pid")
    let starter = WindowStarter()
    starter.readReset = { nil }
    starter.run = { starter in
      await starter.runHarness(
        ["/bin/sh", "-c", "sleep 60 & echo $! > '\(file.path)'; wait"], timeout: 60)
    }
    let run = Task { await starter.runNow() }
    var child: pid_t?
    for _ in 0..<100 where child == nil {
      try await Task.sleep(for: .milliseconds(20))
      child = (try? String(contentsOf: file, encoding: .utf8))
        .flatMap { pid_t($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }
    let pid = try #require(child, "the stand-in started its child")
    defer { kill(pid, SIGKILL) }
    #expect(starter.isRunning)

    await AppDelegate.waitForChildren([], starter: starter)

    var gone = !Self.alive(pid)
    for _ in 0..<50 where !gone {
      try await Task.sleep(for: .milliseconds(20))
      gone = !Self.alive(pid)
    }
    #expect(gone, "the run's child outlived the quit")
    kill(pid, SIGKILL)
    await run.value
    #expect(!starter.isRunning)
    starter.stop()
  }

  /// A run past its timeout is ended with what it started (a login zsh ignores the
  /// SIGTERM `Process.terminate()` sent, so the old timeout ended nothing).
  @Test func aTimedOutRunEndsWhatItStarted() async throws {
    let scratch = try ScratchDir()
    let file = scratch.url.appending(path: "child.pid")
    let starter = WindowStarter()
    let line = await starter.runHarness(
      ["/bin/sh", "-c", "trap '' TERM; sleep 60 & echo $! > '\(file.path)'; wait"], timeout: 1)
    let pid = try #require(
      (try? String(contentsOf: file, encoding: .utf8))
        .flatMap { pid_t($0.trimmingCharacters(in: .whitespacesAndNewlines)) })
    defer { kill(pid, SIGKILL) }
    #expect(line == "timed out after 1 s")
    var gone = !Self.alive(pid)
    for _ in 0..<50 where !gone {
      try await Task.sleep(for: .milliseconds(20))
      gone = !Self.alive(pid)
    }
    #expect(gone, "the timed-out run's child lives on")
  }

  @Test func theRowSaysFreeSinceOncePast() {
    let now = base + 7200
    let gauge = UsageGauge(
      MicaUsageLimits(
        source: MicaUsageLimits.claudeSubscription, observedAt: base,
        windows: [.init(name: "five_hour", utilization: 0.4, resetsAt: base)]),
      now: now)
    let text = UsageGaugeView.rowTime(gauge.lines[0])
    #expect(text.hasPrefix("Free since "))
    #expect(!text.lowercased().contains("reset"))
    let future = UsageGauge(
      MicaUsageLimits(
        source: MicaUsageLimits.claudeSubscription, observedAt: base,
        windows: [.init(name: "five_hour", utilization: 0.4, resetsAt: now + 60)]),
      now: now)
    #expect(!UsageGaugeView.rowTime(future.lines[0]).hasPrefix("Free"))
  }
}
