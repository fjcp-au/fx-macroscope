import Foundation
import MacsModel
import MacsSharedCore
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// macs-3 (153924, 142505): a window's saved record is held, as saved, until the harness
/// has listed every microspace it names an agent of; each listing is its own. Packages use
/// the `.agent-test` suffix (the sandbox refuses a `*.agent` path).
@MainActor
struct HeldWindowRestoreTests {
  typealias FakeConnection = WindowHarnessTests.FakeConnection
  final class Made { var value: [FakeConnection] = [] }

  static let stampA = "2026-12-07-100000+0800"
  static let stampB = "2026-12-07-110000+0800"

  let made = Made()
  let model: AppModel
  let scratch: ScratchDir
  let root: URL
  let spaceA: URL
  let spaceB: URL
  let outside: URL

  init() throws {
    model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    model.packageSuffix = ".agent-test"
    let made = self.made
    model.makeHarness = { root in
      WindowHarness(root: root) { _, deliver in
        let connection = FakeConnection(deliver: deliver)
        made.value.append(connection)
        return connection
      }
    }
    scratch = try ScratchDir()
    root = scratch.url.appendingPathComponent("ms").standardizedFileURL
    spaceA = try scratch.dir("ms/a").standardizedFileURL
    spaceB = try scratch.dir("ms/b").standardizedFileURL
    // A microspace the harness's root doesn't hold: it never gets a location, so no listing.
    outside = try scratch.dir("elsewhere").standardizedFileURL
    _ = try scratch.dir("ms/a/one.agent-test")
    _ = try scratch.dir("ms/b/two.agent-test")
    model.openTestMacrospace(
      root.path, microspaces: [spaceA.path, spaceB.path, outside.path])
  }

  private func id(_ url: URL) -> MicroSpace.ID { MicroSpace(url: url).id }

  private func agent(_ space: URL, _ stamp: String) -> Placed {
    .item(.agent(microspace: id(space), stamp: stamp))
  }

  private func saved(_ name: String, _ space: URL, _ stamp: String) -> WindowRecord {
    WindowRecord(
      id: name,
      selection: .init(microspace: space.path, conversation: stamp),
      columns: [.init(item: agent(space, stamp))])
  }

  private func manager() -> WindowManager {
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.validate = { .success($0) }
    manager.settings = MacroSpaceSettings(
      defaults: UserDefaults(suiteName: "held-restore-\(UUID())")!)
    manager.spawn = { [weak manager] model, _ in manager?.register(model: model, window: nil) }
    manager.spawnAnother = { [weak manager] model, part, _ in
      manager?.register(model: model, window: nil, macroWindow: part)
    }
    return manager
  }

  /// The harness says hello (packages, viewers).
  private func hello() async throws -> FakeConnection {
    try #require(model.windowHarness).start()
    let connection = try #require(made.value.last)
    connection.feed(
      #"{"type":"hello","protocol":1,"version":"1.179.0","kinds":["agent","mover","terminal","viewer","editor"],"root":"\#(root.path)","client":1,"features":["agent-packages"]}"#
    )
    await settleMainQueue()
    return connection
  }

  /// Answers the package listing asked for `location` with one folder agent.
  private func answer(
    _ connection: FakeConnection, location: String, package: String, stamp: String
  ) async throws {
    let item =
      #"{"location":"\#(location)","id":"\#(package)","stamp":"\#(stamp)","short":"x","active_elsewhere":false,"package":"\#(package)"}"#
    let asked = connection.requests.filter {
      $0["type"] as? String == "conversations" && $0["location"] as? String == location
    }
    let reqs = asked.compactMap { $0["req"] as? String }
    try #require(!reqs.isEmpty, "the listing of \(location) was asked for")
    for req in reqs {
      connection.feed(#"{"type":"conversations","req":"\#(req)","items":[\#(item)]}"#)
    }
    await settleMainQueue()
  }

  private func columns(of part: MacroWindow) -> [Placed] {
    model.placements.window(part.id).columns.map(\.item)
  }

  /// The stamp of the agent `part` selects; nil with none.
  private func selectedStamp(of part: MacroWindow) -> String? {
    part.selectedSessionID.flatMap { model.store.session($0)?.stamp }
  }

  /// Two windows on two microspaces, listed one after the other: each restores when its own
  /// microspace is listed, and the other keeps waiting. The records are read as a launch
  /// reads them, through 153923's migration: each agent's column is its row's conversation.
  @Test func eachWindowRestoresWhenItsOwnMicrospaceIsListed() async throws {
    let manager = manager()
    manager.register(model: model, window: nil)
    try model.adoptMigrated([
      saved("w0", spaceA, Self.stampA), saved("w1", spaceB, Self.stampB),
    ])
    #expect(manager.restoreMacroWindows(of: model))
    let parts = model.macroWindows
    try #require(parts.count == 2)
    #expect(parts.allSatisfy { $0.heldRecord != nil }, "both wait for the harness")
    let connection = try await hello()

    try await answer(connection, location: "a", package: "one.agent-test", stamp: Self.stampA)
    #expect(parts[0].heldRecord == nil, "its microspace is listed")
    #expect(selectedStamp(of: parts[0]) == Self.stampA, "it selects its agent")
    #expect(model.selectedRow(in: parts[0])?.columns.map(\.content) == [.conversation])
    #expect(parts[1].heldRecord != nil, "b is not listed yet")
    #expect(selectedStamp(of: parts[1]) == nil)

    try await answer(connection, location: "b", package: "two.agent-test", stamp: Self.stampB)
    #expect(parts[1].heldRecord == nil)
    #expect(selectedStamp(of: parts[1]) == Self.stampB)
    #expect(model.selectedRow(in: parts[1])?.columns.map(\.content) == [.conversation])
  }

  /// A window naming a microspace the harness never lists keeps its record unchanged, even
  /// through a save of every window.
  @Test func aWindowOnAMicrospaceNeverListedKeepsItsRecordUnchanged() async throws {
    let manager = manager()
    manager.register(model: model, window: nil)
    let record = saved("w0", outside, "2026-12-07-120000+0800")
    model.layouts.windows = [record]
    #expect(manager.restoreMacroWindows(of: model))
    let connection = try await hello()
    try await answer(connection, location: "a", package: "one.agent-test", stamp: Self.stampA)
    model.saveWindowRecords()
    let part = try #require(model.macroWindows.first)
    #expect(part.heldRecord != nil, "it still waits")
    let kept = try #require(model.layouts.windows.first)
    #expect(kept.columns == record.columns)
    #expect(kept.selection == record.selection)
  }

  /// A click in a waiting window: the click's selection stands, and the held record is not
  /// applied when the listing arrives.
  @Test func aClickInAWaitingWindowDropsTheHeldRecord() async throws {
    let manager = manager()
    manager.register(model: model, window: nil)
    model.layouts.windows = [saved("w0", spaceA, Self.stampA)]
    #expect(manager.restoreMacroWindows(of: model))
    let part = try #require(model.macroWindows.first)
    #expect(part.heldRecord != nil)
    model.selectSidebarRow(AnyHashable(AppModel.macromailRowID))
    #expect(part.heldRecord == nil, "the click wins")
    let connection = try await hello()
    try await answer(connection, location: "a", package: "one.agent-test", stamp: Self.stampA)
    #expect(selectedStamp(of: part) == nil, "the held record's agent is not selected later")
    #expect(model.currentPlace == .macromail)
  }

  /// A restore through two relaunches leaves the saved record, and its agent's row, as the
  /// migration left them (153923: the columns are the row's).
  @Test func aRestoreThroughTwoRelaunchesLeavesTheRecordsEqual() async throws {
    let manager = manager()
    manager.register(model: model, window: nil)
    try model.adoptMigrated([saved("w0", spaceA, Self.stampA)])
    let record = try #require(model.layouts.windows.first)
    let key = ItemKey.agent(microspace: id(spaceA), stamp: Self.stampA)
    let row = model.layouts.row(for: key)
    #expect(row.columns.map(\.content) == [.conversation], "the agent's own column is its conversation")
    #expect(manager.restoreMacroWindows(of: model))
    // The first relaunch quits before the harness says hello: nothing is saved over it.
    model.saveWindowRecords()
    let first = try #require(model.layouts.windows.first)
    #expect(first.columns == record.columns && first.selection == record.selection)
    // The second sees the listing and settles, then saves what it shows.
    let connection = try await hello()
    try await answer(connection, location: "a", package: "one.agent-test", stamp: Self.stampA)
    model.saveWindowRecords()
    let second = try #require(model.layouts.windows.first)
    #expect(second.columns == record.columns)
    #expect(second.selection == record.selection)
    #expect(model.layouts.row(for: key) == row, "the agent's row is as it was")
    let part = try #require(model.macroWindows.first)
    #expect(model.selectedRow(in: part) == row, "and is what the window shows")
  }

  /// A harness whose hello offers no packages ends the wait: the old store is read from
  /// disk, as before.
  @Test func aHelloWithoutPackagesReleasesTheHeldRecord() async throws {
    let manager = manager()
    manager.register(model: model, window: nil)
    model.layouts.windows = [saved("w0", spaceA, Self.stampA)]
    #expect(manager.restoreMacroWindows(of: model))
    let part = try #require(model.macroWindows.first)
    #expect(part.heldRecord != nil)
    try #require(model.windowHarness).start()
    let connection = try #require(made.value.last)
    connection.feed(
      #"{"type":"hello","protocol":1,"version":"1.179.0","kinds":["agent","mover","terminal"],"root":"\#(root.path)","client":1,"features":[]}"#
    )
    await settleMainQueue()
    #expect(part.heldRecord == nil, "no listing is coming")
  }

  /// A window moved or resized while it still waits saves its new frame, with the held
  /// columns and selection: neither is lost (a microspace that never lists keeps them for good).
  @Test func aHeldWindowMovedSavesItsNewFrameWithTheHeldColumnsAndSelection() async throws {
    let manager = manager()
    manager.register(model: model, window: nil)
    let record = saved("w0", outside, "2026-12-07-120000+0800")
    model.layouts.windows = [record]
    #expect(manager.restoreMacroWindows(of: model))
    let part = try #require(model.macroWindows.first)
    #expect(part.heldRecord != nil)
    part.frame = "{{40, 50}, {900, 700}}"
    model.saveWindowRecords()
    let kept = try #require(model.layouts.windows.first)
    #expect(kept.frame == "{{40, 50}, {900, 700}}", "the move is saved")
    #expect(kept.columns == record.columns, "the held columns stay")
    #expect(kept.selection == record.selection, "and the held selection")
    #expect(part.heldRecord != nil, "it still waits")
  }

  /// A package the human opens from the Finder is his choice: it drops the held record, so the
  /// listing that follows doesn't put the saved selection back over it.
  @Test func aPackageOpenedInAWaitingWindowDropsTheHeldRecord() async throws {
    let manager = manager()
    manager.register(model: model, window: nil)
    model.layouts.windows = [saved("w0", spaceA, Self.stampA)]
    #expect(manager.restoreMacroWindows(of: model))
    let part = try #require(model.macroWindows.first)
    #expect(part.heldRecord != nil)
    model.openPackage(spaceA.appendingPathComponent("one.agent-test"), in: id(spaceA))
    #expect(part.heldRecord == nil, "his open wins")
    let connection = try await hello()
    try await answer(connection, location: "a", package: "one.agent-test", stamp: Self.stampA)
    #expect(selectedStamp(of: part) == nil, "the held record's agent is not selected later")
  }
}
