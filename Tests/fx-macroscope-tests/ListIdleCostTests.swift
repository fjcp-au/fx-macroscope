import AppKit
import Foundation
import MacroHarness
import MacsModel
import Testing

@testable import fx_macroscope

/// Item 092456 (fx-agents-arch's `docs/analyses/092456-macs-idle-cpu-list-passes.md`): a busy
/// macrospace's list pass costs about 80 ms (debug, 3131 rows), and ran every 100 ms while the
/// tree changed, so the app idled at 40-80% of a core. The wait between passes grows with
/// the last pass's cost, so the passes' share of the main thread is bounded.
@MainActor
struct ListIdleCostTests {
  @Test func aCheapPassKeepsTheModelsGap() {
    let gap = ListNavigatorController.gap(base: .milliseconds(100), lastPass: .milliseconds(5))
    #expect(gap == .milliseconds(100))
  }

  @Test func aCostlyPassWaitsThreeTimesItsCost() {
    let gap = ListNavigatorController.gap(base: .milliseconds(100), lastPass: .milliseconds(80))
    #expect(gap == .milliseconds(240))
  }

  /// With 3 x, passes take at most a quarter of the time, however costly.
  @Test func passesTakeAtMostAQuarterOfTheTime() {
    for cost in [1, 30, 33, 80, 400, 2000] {
      let pass = Duration.milliseconds(cost)
      let gap = ListNavigatorController.gap(base: .milliseconds(100), lastPass: pass)
      let share = Double(cost) / Double(cost + Int(gap / .milliseconds(1)))
      #expect(share <= 0.25 + 1e-9 || gap == .milliseconds(100), "cost \(cost) ms")
    }
  }

  @Test func noGapStaysNoGap() {
    #expect(ListNavigatorController.gap(base: .zero, lastPass: .seconds(1)) == .zero)
  }
}

/// Item 092456, step 1: the harness resends the tree about every second with the same rows,
/// and each resend bumped the store's `version`, so `navTree != tree` and a full list pass
/// ran for nothing. A tree with the rows it already held is not taken.
@MainActor
struct ListIdleTreeTests {
  private func tree(_ labels: [String]) -> NavTreeStore {
    var store = NavTreeStore()
    store.apply(.root(nodes: [NavNode(key: "ms", kind: .microspace, label: "ms", location: "ms")]))
    store.apply(
      .microspace(
        location: "ms",
        nodes: labels.map { NavNode(key: "agent:ms|\($0)", kind: .agent, label: $0, id: $0) }))
    return store
  }

  private func list(_ model: AppModel) -> ListNavigatorController {
    let manager = WindowManager(notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    let list = ListNavigatorController(model: model, manager: manager)
    list.view.frame = NSRect(x: 0, y: 0, width: 600, height: 600)
    list.view.layoutSubtreeIfNeeded()
    return list
  }

  @Test func aResendOfTheSameRowsRunsNoPass() async {
    let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    let root = NSTemporaryDirectory() + "idle-tree-\(UUID())"
    model.openTestMacrospace(root, microspaces: [root + "/ms"])
    let list = list(model)
    var held = tree(["a", "b"])
    model.takeNavTree(held)
    await settleMainQueue()
    let before = list.passCount
    for _ in 0..<5 {
      held.apply(.microspace(location: "ms", nodes: held.microspaces["ms"] ?? []))
      model.takeNavTree(held)
      await settleMainQueue()
    }
    #expect(list.passCount == before, "five resends of the same rows")
  }

  @Test func aChangedRowRunsOnePass() async {
    let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    let root = NSTemporaryDirectory() + "idle-tree-\(UUID())"
    model.openTestMacrospace(root, microspaces: [root + "/ms"])
    let list = list(model)
    model.takeNavTree(tree(["a", "b"]))
    await settleMainQueue()
    let before = list.passCount
    model.takeNavTree(tree(["a", "c"]))
    await settleMainQueue()
    #expect(list.passCount == before + 1)
  }

  @Test func theTrafficNamesWhatChanged() {
    let held = tree(["a", "b"])
    var same = held
    same.apply(.microspace(location: "ms", nodes: held.microspaces["ms"] ?? []))
    #expect(NavTreeTraffic.differences(held, same).isEmpty, "the version alone is no change")
    #expect(NavTreeTraffic.differences(held, tree(["a", "c"])) == ["ms"])
    #expect(NavTreeTraffic.differences(nil, held) == ["first tree"])
  }

  @Test func theTrafficCountsSkippedAndChanged() {
    var traffic = NavTreeTraffic()
    traffic.note([])
    traffic.note([])
    traffic.note(["ms"])
    #expect(traffic.arrived == 3)
    #expect(traffic.skipped == 2)
  }
}
