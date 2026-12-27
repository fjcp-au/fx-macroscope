import Foundation
import MacsModel
import MacsSharedCore
import Testing

@testable import fx_macroscope

/// 042033: the sidebar's passes space out while the app hangs or the Mac runs hot, and the
/// idle linger starts a pass only when a linger really ended.
@MainActor
struct SidebarStrainTests {
  private let base: Duration = .milliseconds(100)

  @Test func aStrainedGapDoublesAndAnEasyOneIsAsBefore() {
    #expect(ListNavigatorController.gap(base: base, lastPass: .zero) == base)
    #expect(ListNavigatorController.gap(base: base, lastPass: .zero, strained: true) == base * 2)
    let slow = ListNavigatorController.gap(base: base, lastPass: .milliseconds(80), strained: true)
    #expect(slow == .milliseconds(480))
  }

  @Test func noGapStaysNoGapWhenStrained() {
    #expect(ListNavigatorController.gap(base: .zero, lastPass: .zero, strained: true) == .zero)
  }

  @Test func aHangInTheLastFiveSecondsStrains() {
    let now = SuspendingClock.now
    let strained = ListNavigatorController.isStrained(
      lastHang: now - .seconds(2), now: now, thermal: .nominal)
    #expect(strained)
    let old = ListNavigatorController.isStrained(
      lastHang: now - .seconds(6), now: now, thermal: .nominal)
    #expect(!old)
    #expect(!ListNavigatorController.isStrained(lastHang: nil, now: now, thermal: .fair))
  }

  @Test func aHotMacStrains() {
    let now = SuspendingClock.now
    #expect(ListNavigatorController.isStrained(lastHang: nil, now: now, thermal: .serious))
    #expect(ListNavigatorController.isStrained(lastHang: nil, now: now, thermal: .critical))
  }

  @Test func theWatchdogNotesWhenItsLastHangWas() {
    let watchdog = MainThreadWatchdog()
    #expect(watchdog.lastHang == nil)
    watchdog.record(wait: .milliseconds(100))
    #expect(watchdog.lastHang == nil, "a short wait is no hang")
    watchdog.record(wait: .milliseconds(400))
    #expect(watchdog.lastHang != nil)
  }

  // MARK: The idle linger

  private final class Clock {
    var date = Date(timeIntervalSince1970: 1_800_000_000)
  }

  @Test func aLingerTickBumpsOnlyWhenALingerEnded() throws {
    let clock = Clock()
    // The store alone: no model, windows or defaults, so nothing is shared with other tests.
    let store = MicroSpaceStore(now: { clock.date })
    let space = MicroSpace(url: URL(fileURLWithPath: "/tmp/strain-linger-ms/a"))
    store.setMicroSpaces([space])
    let agent = try #require(store.addSession(to: space.id)).id
    store.markStarting(agent)
    store.recordConversation(agent, conversation: "run-" + UUID().uuidString)
    store.recordAgentStatus(agent, .waitingOnAI)
    store.recordAgentStatus(agent, .idle)

    let before = store.idleTickForLog
    store.lingerEnded()
    #expect(store.idleTickForLog == before, "the linger has not ended")
    clock.date.addTimeInterval(AgentFilter.idleLinger + 1)
    store.lingerEnded()
    #expect(store.idleTickForLog == before + 1, "it ended")
    store.lingerEnded()
    #expect(store.idleTickForLog == before + 1, "a second call finds nothing new")
  }
}
