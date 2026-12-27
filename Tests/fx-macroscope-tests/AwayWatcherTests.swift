import AppKit
import Foundation
import MacsModel
import Testing

@testable import fx_macroscope

/// When the human is away from the Mac (135114, from bug 134008): the rule, the watcher over
/// stand-in notification centres and idle time, and the manager telling its windows.
/// `HarnessFocusTests` has the window's side: away, it names no session to its harness.
@MainActor
struct AwayWatcherTests {
  let workspace = NotificationCenter()
  let distributed = NotificationCenter()
  private let idle = Idle()
  final class Idle { var seconds: TimeInterval = 0 }

  private func watcher() -> AwayWatcher {
    let idle = self.idle
    return AwayWatcher(workspace: workspace, distributed: distributed, idleSeconds: { idle.seconds })
  }

  private func post(_ center: NotificationCenter, _ name: Notification.Name) async {
    center.post(name: name, object: nil)
    await settleMainQueue()
  }

  @Test func awayIsTheDisplayAsleepTheScreenLockedOrTwoMinutesWithoutInput() {
    #expect(!AwayRule.isAway(displayAsleep: false, locked: false, idleSeconds: 0))
    #expect(AwayRule.isAway(displayAsleep: true, locked: false, idleSeconds: 0))
    #expect(AwayRule.isAway(displayAsleep: false, locked: true, idleSeconds: 0))
    #expect(!AwayRule.isAway(displayAsleep: false, locked: false, idleSeconds: 119))
    #expect(AwayRule.isAway(displayAsleep: false, locked: false, idleSeconds: 120))
  }

  @Test func theDisplaySleepingAndWakingIsAwayAndBack() async {
    let w = watcher()
    var changes = 0
    w.onChange = { changes += 1 }
    w.start()
    defer { w.stop() }
    await post(workspace, NSWorkspace.screensDidSleepNotification)
    #expect(w.isAway)
    #expect(changes == 1)
    await post(workspace, NSWorkspace.screensDidWakeNotification)
    #expect(!w.isAway)
    #expect(changes == 2)
  }

  @Test func theScreenLockedAndUnlockedIsAwayAndBack() async {
    let w = watcher()
    var changes = 0
    w.onChange = { changes += 1 }
    w.start()
    defer { w.stop() }
    await post(distributed, Notification.Name("com.apple.screenIsLocked"))
    #expect(w.isAway)
    await post(distributed, Notification.Name("com.apple.screenIsUnlocked"))
    #expect(!w.isAway)
    #expect(changes == 2)
  }

  @Test func twoMinutesWithoutInputIsAwayAndTheNextInputIsBack() {
    let w = watcher()
    var changes = 0
    w.onChange = { changes += 1 }
    idle.seconds = 119
    w.check()
    #expect(!w.isAway)
    #expect(changes == 0, "no change, nothing said")
    idle.seconds = 120
    w.check()
    #expect(w.isAway)
    w.check()
    #expect(changes == 1, "said once")
    idle.seconds = 3
    w.check()
    #expect(!w.isAway)
    #expect(changes == 2)
  }

  @Test func awayWhileTheIdleTimeSaysBackStaysAway() async {
    let w = watcher()
    w.start()
    defer { w.stop() }
    await post(workspace, NSWorkspace.screensDidSleepNotification)
    idle.seconds = 0
    w.check()
    #expect(w.isAway, "the display still sleeps")
  }

  @Test func aStoppedWatcherHearsNothing() async {
    let w = watcher()
    w.start()
    w.stop()
    await post(workspace, NSWorkspace.screensDidSleepNotification)
    #expect(!w.isAway)
  }

  /// The manager's windows read its watcher, and a change makes every window tell its
  /// harness again at once.
  @Test func theManagerTellsItsWindowsWhenHumanGoesAndComesBack() async {
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.validate = { .success($0) }
    manager.settings = MacroSpaceSettings(defaults: UserDefaults(suiteName: "away-tests-\(UUID())")!)
    let w = watcher()
    manager.watchAway(w)
    defer { w.stop() }
    let model = manager.makeModel()
    manager.register(model: model, window: nil)
    model.frontView = { .window }
    await settleMainQueue()
    model.wasInFront = false
    #expect(!model.isAway())
    await post(workspace, NSWorkspace.screensDidSleepNotification)
    #expect(model.isAway())
    #expect(model.wasInFront, "the change synced the window's focus")
    model.wasInFront = false
    await post(workspace, NSWorkspace.screensDidWakeNotification)
    #expect(!model.isAway())
    #expect(model.wasInFront, "and again on the way back")
  }
}
