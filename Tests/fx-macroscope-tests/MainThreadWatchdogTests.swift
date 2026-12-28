import Foundation
import Testing

@testable import fx_macroscope

@Suite("MainThreadWatchdog (175721)")
struct MainThreadWatchdogTests {
  /// A clock that moves only when told, as the one that stops in a sleep does.
  final class FakeClock: @unchecked Sendable {
    var instant = SuspendingClock.now
    func now() -> SuspendingClock.Instant { instant }
  }

  @Test("a stalled main queue counts one hang, with its length")
  func stalledCountsOne() {
    let dog = MainThreadWatchdog()
    let clock = FakeClock()
    dog.probe(post: { block in
      clock.instant = clock.instant + .milliseconds(400)
      block()
    }, now: clock.now)
    let line = dog.takeLine()
    #expect(line == "main thread: 1 hangs over 250 ms in 60 s, longest 400 ms")
  }

  @Test("a wait across a sleep counts none: the clock stood still while the block was held")
  func sleepCountsNone() {
    let dog = MainThreadWatchdog()
    let clock = FakeClock()
    // The block runs late, as after a sleep, but the suspending clock never moved.
    dog.probe(post: { block in block() }, now: clock.now)
    #expect(dog.takeLine() == nil)
  }

  @Test("a quick wait counts none, and a minute without a hang logs nothing")
  func quickCountsNone() {
    let dog = MainThreadWatchdog()
    let clock = FakeClock()
    dog.probe(post: { block in
      clock.instant = clock.instant + .milliseconds(20)
      block()
    }, now: clock.now)
    #expect(dog.takeLine() == nil)
  }

  @Test("the line takes the worst wait and starts a fresh minute")
  func worstThenFresh() {
    let dog = MainThreadWatchdog()
    dog.record(wait: .milliseconds(300))
    dog.record(wait: .milliseconds(900))
    #expect(dog.takeLine() == "main thread: 2 hangs over 250 ms in 60 s, longest 900 ms")
    #expect(dog.takeLine() == nil)
  }
}

@Suite("ListPassStats causes (175721)")
struct ListPassStatsCausesTests {
  @Test("the causes read most first, then by name")
  func causesText() {
    let text = ListNavigatorController.ListPassStats.causesText(["selection": 3, "sidebarRevision": 120, "other": 3])
    #expect(text == "by sidebarRevision 120, other 3, selection 3")
  }

  @Test("a pass started by idleTick alone is counted under idleTick")
  func idleTickAlone() {
    let before = ListPassSnapshot()
    var after = before
    after.idleTick += 1
    #expect(after.changes(from: before) == ["idleTick"])
  }

  @Test("each watched value names itself, and several can change at once")
  func eachValueNamesItself() {
    let before = ListPassSnapshot()
    var after = before
    after.sidebarRevision = 1
    after.mailMarks = [UUID()]
    after.reminders = [UUID()]
    after.runningShells = [UUID()]
    after.selection = "row"
    #expect(
      after.changes(from: before) == ["sidebarRevision", "selection", "mailMarks", "reminders", "runningShells"])
  }

  @Test("a pass with nothing changed is counted as none")
  func noneChanged() {
    let snapshot = ListPassSnapshot()
    #expect(snapshot.changes(from: snapshot).isEmpty)
    var stats = ListNavigatorController.ListPassStats()
    stats.note(.milliseconds(1), at: .now, causes: [])
    #expect(stats.causes == ["none": 1])
    stats.note(.milliseconds(1), at: .now, causes: ["idleTick", "mailMarks"])
    #expect(stats.causes == ["none": 1, "idleTick": 1, "mailMarks": 1])
    // A pass whose causes were not worked out (log above debug, 140642) counts nothing.
    stats.note(.milliseconds(1), at: .now, causes: nil)
    #expect(stats.causes == ["none": 1, "idleTick": 1, "mailMarks": 1])
  }
}
