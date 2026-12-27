import Foundation
import MacsModel
import MacsSharedCore
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// Item 142505's reproduction (arch/investigator-h, 2026-12-07): after a quit and relaunch,
/// each window must get back the folder agent it showed. The human's agents are folder agents
/// (`<name>.agent/` packages), which only the harness lists, after its `hello`; the windows
/// restore before that. Every test here is expected to FAIL on today's code (v1.281.1).
/// Packages use the `.agent-test` suffix (the sandbox refuses a `*.agent` path).
@MainActor
struct RelaunchRestoreReproTests {
  typealias FakeConnection = WindowHarnessTests.FakeConnection
  final class Made { var value: [FakeConnection] = [] }

  static let stamps = ["2026-12-07-100000+0800", "2026-12-07-110000+0800", "2026-12-07-120000+0800"]
  static func package(_ index: Int) -> String { "agent\(index).agent-test" }

  let made = Made()
  let model: AppModel
  let scratch: ScratchDir
  let root: URL
  let microspace: URL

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
    microspace = try scratch.dir("ms/a").standardizedFileURL
    for index in Self.stamps.indices {
      _ = try scratch.dir("ms/a/\(Self.package(index))")
      _ = try scratch.file("ms/a/doc\(index).md")
    }
    // No old-store conversations: a folder agent is listed by the harness alone.
    model.openTestMacrospace(root.path, microspaces: [microspace.path])
  }

  private var microspaceID: MicroSpace.ID { MicroSpace(url: microspace).id }

  private func agentItem(_ index: Int) -> Placed {
    .item(.agent(microspace: microspaceID, stamp: Self.stamps[index]))
  }

  /// Window `index` as the quit saved it: its agent selected, the agent's column, and the
  /// column of the agent's file's viewer.
  private func saved(_ index: Int) -> WindowRecord {
    WindowRecord(
      id: "saved-\(index)",
      selection: .init(microspace: microspace.path, conversation: Self.stamps[index]),
      columns: [
        .init(item: agentItem(index)),
        .init(item: .item(.viewer(microspace: microspaceID, path: "doc\(index).md"))),
      ])
  }

  private func manager() -> WindowManager {
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.validate = { .success($0) }
    manager.settings = MacroSpaceSettings(defaults: UserDefaults(suiteName: "repro-142505-\(UUID())")!)
    manager.spawn = { [weak manager] model, _ in manager?.register(model: model, window: nil) }
    manager.spawnAnother = { [weak manager] model, part, _ in
      manager?.register(model: model, window: nil, macroWindow: part)
    }
    return manager
  }

  /// The harness says hello (offering packages and viewers), and each package listing it
  /// was asked for is answered with the three folder agents, inactive.
  private func helloAndListing() async throws {
    try #require(model.windowHarness).start()
    let connection = try #require(made.value.last)
    connection.feed(
      #"{"type":"hello","protocol":1,"version":"1.179.0","kinds":["agent","mover","terminal","viewer","editor"],"root":"\#(root.path)","client":1,"features":["agent-packages"]}"#
    )
    await settleMainQueue()
    let items = Self.stamps.indices.map { index in
      #"{"location":"a","id":"\#(Self.package(index))","stamp":"\#(Self.stamps[index])","short":"agent\#(index)","active_elsewhere":false,"package":"\#(Self.package(index))"}"#
    }.joined(separator: ",")
    let reqs = connection.requests.filter { $0["type"] as? String == "conversations" }
      .compactMap { $0["req"] as? String }
    try #require(!reqs.isEmpty, "the hello asks for the package listing")
    for req in reqs {
      connection.feed(#"{"type":"conversations","req":"\#(req)","items":[\#(items)]}"#)
    }
    await settleMainQueue()
  }

  // MARK: Before the listing

  /// Launch restores before the harness's hello: the saved agent must be kept (pending),
  /// not dropped, so the window's record still says what it showed.
  @Test func aRestoreBeforeTheListingKeepsTheWindowsAgent() {
    model.apply(saved(0))
    let now = model.windowRecord
    #expect(now.columns == saved(0).columns, "the agent's column is dropped today")
    #expect(now.selection == saved(0).selection, "the selection falls to the folder today")
  }

  /// The restore must not overwrite the saved records with the empty windows it made:
  /// a second relaunch would then have nothing to restore.
  @Test func theRestoreLeavesTheSavedRecordsAsTheyWere() async throws {
    let manager = manager()
    manager.register(model: model, window: nil)
    model.layouts.windows = Self.stamps.indices.map(saved)
    #expect(manager.restoreMacroWindows(of: model))
    await settleMainQueue()
    let records = model.layouts.windows
    #expect(records.count == 3)
    for (index, record) in records.enumerated() {
      #expect(record.columns == saved(index).columns, "window \(index)'s columns are overwritten")
      #expect(record.selection == saved(index).selection, "window \(index)'s selection is overwritten")
    }
  }

  // MARK: Once the listing arrives

  /// The human's report: three windows, each with its own folder agent and its file's viewer;
  /// after the relaunch and the harness's listing, each window shows its agent again. The
  /// records are read as a launch reads them, through 153923's migration: the viewer's
  /// column is now in the agent's row, and the agent's own column is the row's conversation.
  @Test func eachWindowGetsItsAgentBackOnceTheAgentsAreListed() async throws {
    let manager = manager()
    manager.register(model: model, window: nil)
    try model.adoptMigrated(Self.stamps.indices.map(saved))
    #expect(manager.restoreMacroWindows(of: model))
    try await helloAndListing()
    #expect(model.macroWindows.count == 3)
    // The windows are made last first, so `macroWindows` is not in record order: each
    // record's window is the one its id was renamed to (`restoreMacroWindows`).
    for (index, record) in model.layouts.windows.enumerated() {
      let part = try #require(model.macroWindows.first { $0.id.uuidString == record.id })
      let row = model.store.session(part.selectedSessionID ?? UUID())
      #expect(row?.stamp == Self.stamps[index], "window \(index) selects no agent today")
      #expect(
        model.selectedRow(in: part)?.columns.map(\.content) == [
          .conversation, .viewer(microspace: microspaceID, path: "doc\(index).md"),
        ], "window \(index)'s row is its agent and its file's viewer")
    }
  }

  // MARK: An inactive folder agent's key

  /// An inactive folder agent's row names its package path, not its stamp
  /// (`savedConversation`), so `layoutKey(of:)` finds no key: its column can't be placed
  /// as the agent, and is saved as a fresh agent's placeholder; its own layout can't be read.
  @Test func anInactiveFolderAgentHasItsLayoutKey() async throws {
    try await helloAndListing()
    let row = try #require(model.store.sessions(in: microspaceID).first { $0.stamp == Self.stamps[0] })
    #expect(row.state == .inactive)
    #expect(
      model.layoutKey(of: row.id) == AgentLayoutKey(microspace: microspaceID, stamp: Self.stamps[0]),
      "nil today: the key is read from the package path")
    #expect(model.placed(row.id) == agentItem(0), "a fresh agent's key today")
  }
}
