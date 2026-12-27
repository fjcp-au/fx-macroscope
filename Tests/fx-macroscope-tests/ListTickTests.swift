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
}
