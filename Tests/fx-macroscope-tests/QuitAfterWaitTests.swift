import AppKit
import Foundation
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// The hang of Quit When Their Turns End (040532). Once the wait ended, the app asked
/// itself to quit from a main-queue job (a `Task`). AppKit's wait for the `.terminateLater`
/// reply then ran nested inside that job, so the reply, itself a main-actor task, never ran:
/// the app hung with Quit disabled.
///
/// `FakeTerminate` stands in for AppKit's `terminate`, as far as the hang goes. The tests
/// await (never a synchronous wait, which would nest the fixed path inside the test's own
/// main-queue job too) and touch `NSApplication.shared` first, so the modal-panel mode is a
/// common mode, as in the app.
///
/// The suite runs through the window tests' gate (122928). A fake's wait drains every
/// run-loop block queued, and `OutsideAppRun.start`'s is one: `NSApp.run()` then ran
/// inside the fake's wait and never returned, so the fake never ended (the reply had
/// come) while a window suite ran beside it.
@MainActor
@Suite(.serialized, .aloneWithTheWindowTests)
struct QuitAfterWaitTests {
  /// How many of this suite's tests run at once. A fake's wait nests the run loop, which
  /// runs any other main-queue job queued, such as another test's own 2 s fake (the
  /// hang's reproduction), ahead of this fake's reply: the reply then misses the 2 s, and
  /// each test makes the next one late, up to 40 s in a full parallel run (040911).
  /// So the tests run one at a time, and each says it ran alone.
  @MainActor
  private enum Overlap {
    static var running = 0
    static var peak = 0
    static func enter() {
      running += 1
      peak = max(peak, running)
    }
    static func leave() { running -= 1 }
  }

  /// Replies later from a main-actor task, as `AppDelegate.endSessionsThenTerminate` does,
  /// then runs the modal-panel mode until the reply comes, as AppKit does. A test that
  /// expects the reply waits for it, not against a short clock (a starved run in a full
  /// parallel suite missed a 2 s one, 211253's lesson); the control test retries in 5 s
  /// tries, as another test's nested loop can run its block. No wait is unbounded (202904): a
  /// nested wait that never ends holds the main thread, and so the whole test run, so every
  /// fake gives up after `longestWait`, and the test then fails on `repliedInTime` instead
  /// of the run hanging. The hang's reproduction, which expects no reply, gives up sooner.
  @MainActor
  private final class FakeTerminate {
    private var replied = false
    /// Whether the reply came before the fake gave up.
    private(set) var repliedInTime = false
    private(set) var ended = false

    /// The longest a fake waits for a reply that is expected.
    nonisolated static let longestWait: TimeInterval = 90

    func terminate(giveUpAfter: TimeInterval = FakeTerminate.longestWait) {
      Task { @MainActor in self.replied = true }
      let mode = CFRunLoopMode(RunLoop.Mode.modalPanel.rawValue as CFString)
      let end = Date(timeIntervalSinceNow: giveUpAfter)
      while !replied, end.timeIntervalSinceNow > 0 {
        CFRunLoopRunInMode(mode, 0.05, true)
      }
      repliedInTime = replied
      // How long the reply really took: the worst case that sizes `longestWait`, in the run's log.
      let waited = giveUpAfter - end.timeIntervalSinceNow
      if waited > 5 {
        FileHandle.standardError.write(
          Data("QuitAfterWaitTests: a fake waited \(Int(waited)) s, replied: \(replied)\n".utf8))
      }
      ended = true
    }
  }

  /// Awaits the fake's end, for 100 s at most (past `longestWait`, under the tests' 2 min
  /// limit): another suite's test can hold the main thread for 25 s or more, and the
  /// reply queues behind it.
  private func ended(_ fake: FakeTerminate, within seconds: Int = 100) async {
    let end = ContinuousClock.now + .seconds(seconds)
    while !fake.ended, ContinuousClock.now < end {
      try? await Task.sleep(for: .milliseconds(10))
    }
  }

  /// The control: called from the run loop, not from a main-queue job, the fake gets its
  /// reply. So a failure below can only come from the nesting.
  @Test(.timeLimit(.minutes(2))) func theFakeGetsItsReplyFromTheRunLoop() async {
    Overlap.enter()
    defer { Overlap.leave() }
    _ = NSApplication.shared
    // The block is a default-mode one, so a nest of another test's (a main-queue job that runs
    // the loop) can pick it up and run it inside that job, where no reply can come (202904:
    // once in three M-R runs it never ended). A shorter wait each time, and another try: the
    // fake must get its reply from the run loop at least once.
    var fake = FakeTerminate()
    var tries = 0
    repeat {
      tries += 1
      fake = FakeTerminate()
      let attempt = fake
      CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue) {
        MainActor.assumeIsolated { attempt.terminate(giveUpAfter: 5) }
      }
      CFRunLoopWakeUp(CFRunLoopGetMain())
      await ended(attempt, within: 20)
    } while !fake.repliedInTime && tries < 5
    if tries > 1 {
      FileHandle.standardError.write(
        Data("QuitAfterWaitTests: the control took \(tries) tries, replied: \(fake.repliedInTime)\n".utf8))
    }
    #expect(fake.ended)
    #expect(fake.repliedInTime, "no reply from the run loop in \(tries) tries")
    #expect(Overlap.peak == 1, "the suite's tests ran at once")
  }

  /// The hang, reproduced: the old way, a terminate from a task, never gets its reply.
  /// If this ever gets one, the fake no longer shows the hang, and the next test proves
  /// nothing.
  @Test func aTerminateFromATaskNeverGetsItsReply() async {
    Overlap.enter()
    defer { Overlap.leave() }
    _ = NSApplication.shared
    let fake = FakeTerminate()
    Task { @MainActor in fake.terminate(giveUpAfter: 2) }
    await ended(fake)
    #expect(fake.ended)
    #expect(!fake.repliedInTime)
    #expect(Overlap.peak == 1, "the suite's tests ran at once")
  }

  /// The fix: the wait ends inside its own task, and `terminateAgain` asks from the run
  /// loop, so the reply comes.
  @Test(.timeLimit(.minutes(2))) func theQuitAfterTheWaitGetsItsReply() async {
    Overlap.enter()
    defer { Overlap.leave() }
    _ = NSApplication.shared
    let fake = FakeTerminate()
    var looks = 0
    let wait = TurnsWait(
      names: ["alpha"], limit: .seconds(30), poll: .milliseconds(5),
      look: {
        looks += 1
        return looks < 2 ? ["alpha"] : []
      },
      done: { outcome in
        if outcome.goesOn { AppDelegate.terminateAgain { fake.terminate() } }
      })
    wait.start()
    await ended(fake)
    withExtendedLifetime(wait) {}
    #expect(wait.outcome == .turnsEnded)
    #expect(fake.ended)
    #expect(fake.repliedInTime, "the quit's reply comes: no hang")
    #expect(Overlap.peak == 1, "the suite's tests ran at once")
  }

  /// Another app's quit during the wait (FXNanovisor's restart) ends it from inside
  /// `applicationShouldTerminate`; its terminate is asked from the run loop too.
  @Test(.timeLimit(.minutes(2))) func aQuitFromAnotherAppAfterTheWaitGetsItsReply() async {
    Overlap.enter()
    defer { Overlap.leave() }
    _ = NSApplication.shared
    let fake = FakeTerminate()
    let wait = TurnsWait(
      names: ["alpha"], limit: .seconds(30), poll: .milliseconds(5), look: { ["alpha"] },
      done: { outcome in
        if outcome.goesOn { AppDelegate.terminateAgain { fake.terminate() } }
      })
    wait.start()
    Task { @MainActor in wait.endNow() }
    await ended(fake)
    #expect(wait.outcome == .endedNow)
    #expect(fake.repliedInTime)
    #expect(Overlap.peak == 1, "the suite's tests ran at once")
  }
}
