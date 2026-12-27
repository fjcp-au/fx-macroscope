import Foundation
import MacsModel
import MacsSharedCore
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// Item 142505, the kept-awake half: after a quit and relaunch the harness still runs the
/// agents that stay awake. Each window must show its agent again, running, as its selected
/// item's row (153923: the strip's columns went into the rows). The harness lists the folder
/// agents after its `hello` and then reports each running session (`session-started`).
/// Packages use the `.agent-test` suffix (the sandbox refuses a `*.agent` path).
@MainActor
struct KeptAwakeRelaunchReproTests {
  typealias FakeConnection = WindowHarnessTests.FakeConnection
  final class Made { var value: [FakeConnection] = [] }

  static let stamp = "2026-12-07-100000+0800"
  static let package = "kept.agent-test"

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
    _ = try scratch.dir("ms/a/\(Self.package)")
    model.openTestMacrospace(root.path, microspaces: [microspace.path])
  }

  private var microspaceID: MicroSpace.ID { MicroSpace(url: microspace).id }

  /// The window as the quit saved it, in 153923's shape: the kept-awake agent selected, and
  /// no strip (an old record's columns are the migration's, `StripFoldTests`).
  private var saved: WindowRecord {
    WindowRecord(
      id: "saved-0",
      selection: .init(microspace: microspace.path, conversation: Self.stamp),
      columns: [])
  }

  private var agentKey: ItemKey { .agent(microspace: microspaceID, stamp: Self.stamp) }

  /// Launch: the window restores, the harness says hello, lists the folder agent, and
  /// reports the agent it kept running.
  private func relaunch(about: String? = nil) async throws {
    model.apply(saved)
    try #require(model.windowHarness).start()
    let connection = try #require(made.value.last)
    connection.feed(
      #"{"type":"hello","protocol":1,"version":"1.179.0","kinds":["agent","mover","terminal","viewer","editor"],"root":"\#(root.path)","client":1,"features":["agent-packages","nav-tree"]}"#
    )
    await settleMainQueue()
    // The mail mover's start is out from the hello on, and no run is offered a pane while a
    // start is out (084757): its reply is taken first, as the harness's would be.
    let mover = connection.requests.last {
      $0["type"] as? String == "start" && $0["kind"] as? String == "mover"
    }
    if let req = mover?["req"] as? String {
      connection.feed(
        #"{"type":"started","req":"\#(req)","session":"m1","kind":"mover","location":"."}"#)
      await settleMainQueue()
    }
    let item =
      #"{"location":"a","id":"\#(Self.package)","stamp":"\#(Self.stamp)","short":"kept","active_elsewhere":false,"package":"\#(Self.package)"}"#
    let reqs = connection.requests.filter { $0["type"] as? String == "conversations" }
      .compactMap { $0["req"] as? String }
    try #require(!reqs.isEmpty, "the hello asks for the package listing")
    for req in reqs {
      connection.feed(#"{"type":"conversations","req":"\#(req)","items":[\#(item)]}"#)
    }
    await settleMainQueue()
    // The harness's tree names the run's node (the row a run joins comes from the listing).
    connection.feed(
      #"{"type":"nav-root","nodes":[{"key":"a","kind":"microspace","label":"a","children":[],"location":"a"}]}"#)
    connection.feed(
      #"{"type":"nav-microspace","location":"a","nodes":[{"key":"agent:\#(Self.package)","kind":"agent","label":"x","children":[],"id":"\#(Self.package)","session":"k1"}]}"#
    )
    await settleMainQueue()
    let attached = about.map {
      #","package":"\#(Self.package)","about":"\#($0)""#
    } ?? ""
    connection.feed(
      #"{"type":"session-started","session":"k1","kind":"agent","location":"a","summary":{"conversation":"\#(Self.stamp)","state":"running","stay_awake":true\#(attached)}}"#
    )
    await settleMainQueue()
  }

  @Test func aKeptAwakeAgentIsRunningInItsWindowAfterARelaunch() async throws {
    try await relaunch()
    let row = model.store.sessions(in: microspaceID).first { $0.stamp == Self.stamp }
    #expect(row?.state.isLive == true, "the harness runs it: its row is live")
    #expect(
      model.store.session(model.macroWindow.selectedSessionID ?? UUID())?.stamp == Self.stamp,
      "it is the window's selection again, not the folder's row")
    #expect(model.selectedItemKey == agentKey, "the window shows the agent's own row")
    #expect(model.selectedRow != nil)
  }

  /// The human's case: the agent is attached to a file, and shows beside a view of it (the
  /// file's own, as selecting it does, `showAttachedFile(ofSession:)`). The file comes from
  /// the live agent, so it is not in the saved record: the pane says it after the restore
  /// has selected the agent, and the file must come back then.
  @Test func anAttachedKeptAwakeAgentGetsItsFileViewBackAfterARelaunch() async throws {
    try scratch.file("ms/a/notes.md")
    try await relaunch(about: "notes.md")
    #expect(
      model.windowRecord.selection == saved.selection,
      "the record still names the agent after the restore, not overwritten")
    // The pane's channel tells the row its file (`.attached`, from the summary's `about`); the
    // fake pane factory makes no such pane, so the model is told as the pane tells it.
    let row = try #require(model.store.sessions(in: microspaceID).first { $0.stamp == Self.stamp })
    model.handle(.attachedChanged("notes.md"), from: row.id)
    await settleMainQueue()
    let shown = model.macroWindow.selectedViewerID.flatMap { model.viewer($0) }
    #expect(
      shown?.place == FilePlace(microspaceID: microspaceID, path: "notes.md"),
      "the agent's file view is back beside it; the deck alone before the fix")
    #expect(model.macroWindow.selectsFileAgent)
    #expect(model.store.selectedSession?.id == row.id, "the agent stays selected underneath")
    #expect(model.selectedRow != nil)
  }

  @Test func theKeptAwakeAgentAppearsOnceNotAsANumberedRow() async throws {
    try await relaunch()
    let rows = model.store.sessions(in: microspaceID).filter { $0.kind == .microAgent }
    #expect(rows.count == 1, "one row for the one agent, not a second 'agent 123568' row")
  }
}
