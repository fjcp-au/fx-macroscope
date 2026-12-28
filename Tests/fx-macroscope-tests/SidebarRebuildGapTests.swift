import AppKit
import Foundation
import MacroHarness
import MacsModel
import Testing

@testable import fx_macroscope

/// Counts every ask for levels, changed or not.
@MainActor
final class CountingNavLevelChannel: NavLevelChannel {
  var offersNavLevels = true
  private(set) var asks = 0

  func syncLevels(open: Set<String>, showsHidden: Bool) -> Bool {
    asks += 1
    return false
  }
}

/// Item 144653 (fx-agents-arch's `docs/analyses/20261206233600-144653-sidebar-tree-rebuild-cpu.md`):
/// the list rebuilds at most once per `sidebarRebuildGap`, a burst of the harness's tree
/// changes asks for the levels once, and a pass that keeps the rows' shape redraws only the rows whose cells changed.
@MainActor
struct SidebarRebuildGapTests {
  /// A model whose agents are fakes, with one microspace in a macrospace: one opened on its
  /// own has no row in the list.
  private func model() -> AppModel {
    let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    let root = "/tmp/rebuild-gap-\(UUID())"
    model.openTestMacrospace(root, microspaces: [root + "/ms"])
    return model
  }

  /// The list of `model`, loaded but in no window, with every column shown.
  private func list(_ model: AppModel) -> ListNavigatorController {
    let manager = WindowManager(notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    let list = ListNavigatorController(model: model, manager: manager)
    list.view.frame = NSRect(x: 0, y: 0, width: 600, height: 600)
    list.view.layoutSubtreeIfNeeded()
    for column in list.outline.tableColumns { column.isHidden = false }
    return list
  }

  private func row(of id: Session.ID, in list: ListNavigatorController) -> Int? {
    (0..<list.outline.numberOfRows).first {
      (list.outline.item(atRow: $0) as? ListNode)?.item.id == AnyHashable(id)
    }
  }

  // MARK: The levels

  @Test func withNoGapEachAskForLevelsGoesAtOnce() throws {
    let model = model()
    let channel = CountingNavLevelChannel()
    model.navLevelChannelOverride = channel
    let before = channel.asks
    model.scheduleNavLevelsSync()
    model.scheduleNavLevelsSync()
    #expect(channel.asks == before + 2)
  }

  @Test func aBurstOfAsksForLevelsWithinTheGapGoesOnceAtItsEnd() async throws {
    let model = model()
    let channel = CountingNavLevelChannel()
    model.navLevelChannelOverride = channel
    // The macrospace's opening settles first: its own asks are not the burst's.
    await settleMainQueue()
    model.sidebarRebuildGap = .milliseconds(50)
    let before = channel.asks
    for _ in 0..<5 { model.scheduleNavLevelsSync() }
    #expect(channel.asks == before, "none before the gap's end")
    // Polled, not slept: under load the gap's end can come long after 400 ms (064817).
    let done = await waitFor(within: .seconds(30)) { channel.asks > before }
    #expect(done, "one at its end")
    #expect(channel.asks == before + 1, "one at its end")
    #expect(!model.navLevelsSyncPending)
  }

  @Test func theAppsWindowsGetTheGapAndATestsNone() {
    let manager = WindowManager(notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    #expect(manager.makeModel().sidebarRebuildGap == .zero)
    manager.sidebarRebuildGap = .milliseconds(100)
    #expect(manager.makeModel().sidebarRebuildGap == .milliseconds(100))
  }

  // MARK: The list's passes

  @Test func withNoGapTheListFollowsEachChangeAtOnce() async throws {
    let model = model()
    let list = list(model)
    let microspace = try #require(model.store.microspaces.first)
    let before = list.passCount
    _ = try #require(model.store.addSession(to: microspace.id, selecting: false))
    await settleMainQueue()
    #expect(list.passCount == before + 1)
  }

  @Test func aBurstOfChangesWithinTheGapIsOnePassAtItsEnd() async throws {
    let model = model()
    let list = list(model)
    let microspace = try #require(model.store.microspaces.first)
    // The macrospace's opening and the list's first pass settle first, with no gap: theirs
    // are not the burst's, and none is left waiting.
    await settleMainQueue()
    // Long enough to hold the three changes and their settling under a loaded parallel run.
    model.sidebarRebuildGap = .seconds(2)
    // A pass just now: a change long after the last pass goes at once, so the gap runs
    // from here.
    list.track()
    let before = list.passCount
    let begun = ContinuousClock.now
    var ids: [Session.ID] = []
    for index in 0..<3 {
      // A conversation each: since 153921 a row is a package's or a node's, and the fake tree
      // places an agent by its package, so an agent with none has no row.
      let stamp = "2026-12-07-02000\(index)+0800"
      let id = try #require(model.store.addSession(to: microspace.id, selecting: false)).id
      model.store.recordConversation(id, conversation: "\(stamp)-agent", stamp: stamp)
      ids.append(id)
      await settleMainQueue()
    }
    // A loaded full run can stall the burst past the gap (75 s seen): the count claims
    // hold only when the burst really finished well inside it.
    let inside = ContinuousClock.now - begun < .seconds(1)
    if inside { #expect(list.passCount == before, "none within the gap") }
    #expect(await waitFor(within: .seconds(120)) { list.passCount > before }, "a pass at its end")
    if inside { #expect(list.passCount == before + 1, "one pass only") }
    model.setExpanded(model.treeKeys(down: microspace.id), true)
    list.refresh()
    for id in ids { #expect(row(of: id, in: list) != nil, "the pass took every change") }
  }

  // MARK: Passes that change nothing shown (115939)

  @Test func aNotificationMakesNoPassAndARenameMakesOne() async throws {
    let model = model()
    let list = list(model)
    let microspace = try #require(model.store.microspaces.first)
    let id = try #require(model.store.addSession(to: microspace.id, selecting: false)).id
    await settleMainQueue()
    let before = list.passCount
    model.store.recordNotification(id, body: "done")
    await settleMainQueue()
    #expect(list.passCount == before, "a notification isn't shown: no pass")
    model.store.renameSession(id, to: "Renamed")
    await settleMainQueue()
    #expect(list.passCount == before + 1, "a name is shown: one pass")
  }

  /// Logged, not asserted: how long a pass takes at 20, 100 and 200 agents.
  @Test func aPassesTimeAtManyAgentsIsLogged() async throws {
    for count in [20, 100, 200] {
      let model = model()
      let list = list(model)
      let microspace = try #require(model.store.microspaces.first)
      for index in 0..<count {
        let stamp = String(format: "2026-12-07-%06d+0800", index)
        let id = try #require(model.store.addSession(to: microspace.id, selecting: false)).id
        model.store.recordConversation(id, conversation: "\(stamp)-agent", stamp: stamp)
      }
      model.setExpanded(model.treeKeys(down: microspace.id), true)
      await settleMainQueue()
      let start = ContinuousClock.now
      list.refresh()
      print("115939: a pass at \(count) agents took \(ContinuousClock.now - start)")
    }
  }

  // MARK: Redrawing only what changed

  @Test func aPassThatChangesNothingShownRedrawsNoRowAndAChangedRowAlone() throws {
    let model = model()
    let list = list(model)
    let microspace = try #require(model.store.microspaces.first)
    let first = try #require(model.store.addSession(to: microspace.id, selecting: false)).id
    let second = try #require(model.store.addSession(to: microspace.id, selecting: false)).id
    model.store.recordConversation(first, conversation: "2026-12-07-020000+0800-one", stamp: "2026-12-07-020000+0800")
    model.store.recordConversation(second, conversation: "2026-12-07-020100+0800-two", stamp: "2026-12-07-020100+0800")
    model.setExpanded(model.treeKeys(down: microspace.id), true)
    list.refresh()
    let secondRow = try #require(row(of: second, in: list))
    #expect(row(of: first, in: list) != nil)
    // Every row's cells, made as a window would show them.
    for index in 0..<list.outline.numberOfRows { _ = list.outline.rowView(atRow: index, makeIfNecessary: true) }
    list.refresh()
    list.refresh()
    #expect(list.redrawnRows.isEmpty, "nothing shown changed: no row redrawn")
    // The cup after its name: a change of its row's look that moves no row (a star would).
    model.store.recordStaysAwake(second, true)
    list.refresh()
    #expect(list.redrawnRows == IndexSet(integer: secondRow), "the changed agent's row alone")
  }

  /// 140642: a new step of an agent's output moves its cog and nothing else, so its row's Name
  /// and State cells are redrawn, and no pass looks at the other rows.
  @Test func aLineOfOutputRedrawsItsRowAloneAndStartsNoPass() async throws {
    let model = model()
    let list = list(model)
    let microspace = try #require(model.store.microspaces.first)
    let first = try #require(model.store.addSession(to: microspace.id, selecting: false)).id
    let second = try #require(model.store.addSession(to: microspace.id, selecting: false)).id
    for (id, stamp) in [(first, "2026-12-07-020000+0800"), (second, "2026-12-07-020100+0800")] {
      model.store.markStarting(id)
      model.store.recordConversation(id, conversation: stamp + "-agent", stamp: stamp)
    }
    // Running, with a first output: the one write that changes more than its time.
    model.store.recordActivity(second)
    model.setExpanded(model.treeKeys(down: microspace.id), true)
    list.track()
    await settleMainQueue()
    let secondRow = try #require(row(of: second, in: list))
    for index in 0..<list.outline.numberOfRows { _ = list.outline.rowView(atRow: index, makeIfNecessary: true) }
    list.refresh()
    list.refresh()
    await settleMainQueue()
    // The next step of the clock.
    try await Task.sleep(for: .milliseconds(400))
    let passes = list.passCount
    model.store.recordActivity(second)
    await settleMainQueue()
    #expect(list.redrawnRows == IndexSet(integer: secondRow), "the agent's row alone")
    #expect(list.passCount == passes, "no pass over the rows")
  }

  /// 140642: each window's list keeps its own place in the store's moves, so one list reading
  /// them leaves the other's unread.
  @Test func aLineOfOutputRedrawsItsRowInEveryWindowsList() async throws {
    let model = model()
    let list = list(model)
    let other = self.list(model)
    let microspace = try #require(model.store.microspaces.first)
    let first = try #require(model.store.addSession(to: microspace.id, selecting: false)).id
    let second = try #require(model.store.addSession(to: microspace.id, selecting: false)).id
    for (id, stamp) in [(first, "2026-12-07-020000+0800"), (second, "2026-12-07-020100+0800")] {
      model.store.markStarting(id)
      model.store.recordConversation(id, conversation: stamp + "-agent", stamp: stamp)
    }
    model.store.recordActivity(second)
    model.setExpanded(model.treeKeys(down: microspace.id), true)
    for each in [list, other] {
      each.track()
      await settleMainQueue()
      for index in 0..<each.outline.numberOfRows { _ = each.outline.rowView(atRow: index, makeIfNecessary: true) }
      each.refresh()
      each.refresh()
    }
    await settleMainQueue()
    try await Task.sleep(for: .milliseconds(400))
    let passes = [list.passCount, other.passCount]
    model.store.recordActivity(second)
    await settleMainQueue()
    for (each, before) in zip([list, other], passes) {
      let row = try #require(row(of: second, in: each))
      #expect(each.redrawnRows == IndexSet(integer: row), "the agent's row alone, in each list")
      #expect(each.passCount == before, "no pass over the rows")
    }
  }

  /// Polls `condition` every 20 ms until it holds or `limit` passes; whether it held.
  private func waitFor(within limit: Duration, _ condition: () -> Bool) async -> Bool {
    let end = ContinuousClock.now + limit
    while ContinuousClock.now < end {
      if condition() { return true }
      try? await Task.sleep(for: .milliseconds(20))
    }
    return condition()
  }
}
