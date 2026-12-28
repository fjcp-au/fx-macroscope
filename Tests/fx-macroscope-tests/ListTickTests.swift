import Foundation
import Testing

@testable import fx_macroscope

/// The list's one 10 s clock moves only while a window of the app can be seen (103735).
@MainActor
struct ListTickTests {
  private final class Shown: @unchecked Sendable { var value = true }

  @Test func aTickWithNothingShownLeavesTheTimeAlone() {
    let shown = Shown()
    shown.value = false
    let tick = ListTick(shows: { shown.value })
    let start = tick.now
    tick.fire()
    #expect(tick.now == start)
    shown.value = true
    Thread.sleep(forTimeInterval: 0.01)
    tick.fire()
    #expect(tick.now > start, "the first tick once shown moves it")
  }

  @Test func onlyAChangeToShowingCatchesUp() {
    let shown = Shown()
    shown.value = false
    let tick = ListTick(shows: { shown.value })
    let start = tick.now
    Thread.sleep(forTimeInterval: 0.01)
    tick.windowChanged()
    #expect(tick.now == start, "a window change with nothing shown does nothing")
    shown.value = true
    tick.windowChanged()
    let caught = tick.now
    #expect(caught > start, "going from hidden to shown catches up")
    Thread.sleep(forTimeInterval: 0.01)
    tick.windowChanged()
    #expect(tick.now == caught, "a window change while already shown does not move it")
  }

  @Test func aTickMovesTimeOnlyWhenALabelIsDue() {
    let tick = ListTick(shows: { true })
    tick.expectChange(at: Date().addingTimeInterval(3600))
    let start = tick.now
    Thread.sleep(forTimeInterval: 0.01)
    tick.fire()
    #expect(tick.now == start, "no label is due yet, so no cell redraws")
    tick.expectChange(at: Date())
    Thread.sleep(forTimeInterval: 0.01)
    tick.fire()
    #expect(tick.now > start, "a label is due")
    let moved = tick.now
    tick.expectChange(at: Date().addingTimeInterval(3600))
    Thread.sleep(forTimeInterval: 0.01)
    tick.fire()
    #expect(tick.now == moved, "the due time was cleared when it moved, and set again")
  }

  @Test func aLabelDueBySomeoneElsesStaleClockMovesTheNextTick() {
    let tick = ListTick(shows: { true })
    tick.expectChange(at: Date().addingTimeInterval(3600))
    // A cell drawn with a `now` 40 minutes old, its label due 30 s after that `now`.
    let stale = Date().addingTimeInterval(-40 * 60)
    tick.expectChange(at: stale.addingTimeInterval(30))
    let start = tick.now
    Thread.sleep(forTimeInterval: 0.01)
    tick.fire()
    #expect(tick.now > start, "a moment already past is due at once")
  }

  @Test func aCellNeedingEveryTickGetsIt() {
    let tick = ListTick(shows: { true })
    tick.expectChange(at: Date().addingTimeInterval(3600))
    tick.expectEveryTick()
    let start = tick.now
    Thread.sleep(forTimeInterval: 0.01)
    tick.fire()
    #expect(tick.now > start)
  }

  @Test func theNextLabelChangeIsTheNextWholeUnit() {
    let now = Date(timeIntervalSince1970: 1_000_000)
    func until(_ age: TimeInterval) -> TimeInterval {
      ListTick.secondsUntilLabelChanges(of: now.addingTimeInterval(-age), at: now)
    }
    #expect(abs(until(10) - 50.05) < 0.001, "under a minute reads now, until the minute")
    #expect(abs(until(61) - 59.05) < 0.001, "minutes change on the minute")
    #expect(abs(until(3599) - 1.05) < 0.001, "the last minute of the hour")
    #expect(abs(until(3600) - 3600.05) < 0.001, "hours change on the hour")
    #expect(abs(until(86399) - 1.05) < 0.001, "the last hour of the day")
    #expect(abs(until(86400) - 86400.05) < 0.001, "days change on the day")
    #expect(until(-5) > 0, "a date ahead of now is treated as now")
  }
}
