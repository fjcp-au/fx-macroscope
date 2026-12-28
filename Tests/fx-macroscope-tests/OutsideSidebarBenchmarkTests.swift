import AppKit
import Foundation
import MacsModel
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// A fixed replay through the sidebar list, counting the work done (140642): exact on any
/// machine, so a later change that brings work back fails here. It prints each count and the
/// median main-thread CPU time over 5 runs, so a GitHub log holds them. The time is reported,
/// never asserted: runners are noisy.
///
/// The replay: many agents in one microspace listed in a window, then one agent's activity
/// ticking, look-only changes to its row, two rows added and one moved.
///
/// Host-only: it needs a real window (the outside suite).
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideSidebarBenchmarkTests {
  static let agents = 50
  /// Activity steps on one working agent: each moves its clock, as the harness's progress does.
  static let activitySteps = 100
  /// Changes to what the agent's row shows, but not to what the list's rows are made of.
  static let lookChanges = 20

  struct Result {
    var listPasses: Int
    var sidebarBuilds: Int
    var rowLooksRead: Int
    var rowsReloaded: Int
    var revisions: Int
    /// Rows the list showed before the replay.
    var rows: Int
    var cpuSeconds: Double
  }

  static func threadCPU() -> Double {
    var spec = timespec()
    clock_gettime(CLOCK_THREAD_CPUTIME_ID, &spec)
    return Double(spec.tv_sec) + Double(spec.tv_nsec) / 1e9
  }

  /// Lets the model's observation fire and the list's tracking task run.
  static func settle() async {
    for _ in 0..<4 { await Task.yield() }
  }

  static func run() async throws -> Result {
    // A macrospace on disk with microspace `a` open: its agents are listed under it.
    let (model, scratch) = try await RowMenuPlanTests.diskModel()
    defer { _ = scratch }
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    let store = model.store
    let space = try #require(store.microspaces.first)
    var ids: [Session.ID] = []
    for _ in 0..<agents {
      let session = try #require(store.addSession(to: space.id, selecting: false))
      store.markStarting(session.id)
      store.recordConversation(session.id, conversation: "run-" + UUID().uuidString)
      ids.append(session.id)
    }
    let list = ListNavigatorController(model: model, manager: manager)
    let window = QuietWindow(
      contentRect: NSRect(x: 0, y: 0, width: 900, height: 1600),
      styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentViewController = list
    window.setContentSize(NSSize(width: 900, height: 1600))
    window.orderFront(nil)
    defer { window.close() }
    // The view loads with the window, and loading starts the list's one watch of the model: a
    // second `track()` here would start another, and every change would pass twice.
    _ = list.view
    await settle()
    // Rows only count once they have views: open every row and lay the outline out.
    list.outline.expandItem(nil, expandChildren: true)
    window.contentView?.layoutSubtreeIfNeeded()
    list.outline.layoutSubtreeIfNeeded()
    let rows = list.outline.numberOfRows
    await settle()

    let working = ids[0]
    WorkCounts.reset()
    let firstRevision = store.sidebarRevision
    let start = threadCPU()
    for _ in 1...activitySteps {
      store.recordActivity(working)
      await settle()
    }
    for change in 1...lookChanges {
      store.recordModel(working, "model-\(change)")
      await settle()
    }
    for _ in 1...2 {
      store.addSession(to: space.id, selecting: false)
      await settle()
    }
    store.moveSession(ids[1], to: 0)
    await settle()
    return Result(
      listPasses: WorkCounts.listPasses, sidebarBuilds: WorkCounts.sidebarBuilds,
      rowLooksRead: WorkCounts.listRowLooksRead, rowsReloaded: WorkCounts.listRowsReloaded,
      revisions: store.sidebarRevision - firstRevision, rows: rows, cpuSeconds: threadCPU() - start)
  }

  @Test func aReplayCountsTheSidebarsWork() async throws {
    var results: [Result] = []
    for _ in 1...5 { results.append(try await Self.run()) }
    let median = results.map(\.cpuSeconds).sorted()[results.count / 2]
    let last = try #require(results.last)
    print(
      "SidebarBenchmark listPasses=\(last.listPasses) sidebarBuilds=\(last.sidebarBuilds)"
        + " rowLooksRead=\(last.rowLooksRead) rowsReloaded=\(last.rowsReloaded)"
        + " revisions=\(last.revisions) rows=\(last.rows) medianCPUSeconds=\(median)")
    // The counts are the baseline; each fix adds its own expected counts below this line.
    #expect(last.listPasses > 0)
    // One pass at most for each change to what the list shows, one build for each pass, and the
    // same passes in every run (the row looks and reloads vary by one with a label's timing).
    #expect(last.listPasses <= last.revisions, "passes \(last.listPasses), revisions \(last.revisions)")
    #expect(last.sidebarBuilds == last.listPasses)
    for each in results {
      #expect(
        each.listPasses == last.listPasses && abs(each.rowLooksRead - last.rowLooksRead) <= 2
          && abs(each.rowsReloaded - last.rowsReloaded) <= 2,
        "runs differ: \(each.listPasses) \(each.rowLooksRead) \(each.rowsReloaded) against \(last.listPasses) \(last.rowLooksRead) \(last.rowsReloaded)")
    }
  }

  /// The shown root is asked for by the favourites' views and the needs-you count on each
  /// draw: at the macrospace itself it is known, so it builds nothing.
  @Test func theShownRootAtTheMacrospaceBuildsNothing() async throws {
    let (model, scratch) = try await RowMenuPlanTests.diskModel()
    defer { _ = scratch }
    WorkCounts.reset()
    for _ in 1...10 { #expect(model.shownListRoot == MacroSpaceTree.rootKey) }
    #expect(WorkCounts.sidebarBuilds == 0)
  }
}
