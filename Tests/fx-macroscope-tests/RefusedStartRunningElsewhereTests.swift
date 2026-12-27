import Foundation
import MacroHarness
import MacsSharedCore
import MacsTestSupport
import Testing

@testable import fx_macroscope
import MacsModel

/// 220501 (macs 2): exit 2 with the agent's package on disk is MICA's refusal. When the hub
/// lists the agent running elsewhere, the row ends as stopped and takes its running mark;
/// no fresh agent is made.
@MainActor
struct RefusedStartRunningElsewhereTests {
  typealias FakeConnection = WindowHarnessTests.FakeConnection
  final class Made { var value: [FakeConnection] = [] }

  static let stamp = "2026-12-07-100000+0800"
  static let package = "twin.agent-test"

  let made = Made()
  let factory = FakeSessionPaneFactory()
  let model: AppModel
  let scratch: ScratchDir
  let root: URL
  let microspace: URL

  init() throws {
    model = AppModel(factory: factory, validate: { .success($0) })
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

  /// The row (starting, with a pane) of the package, and the hub listing its run S1.
  /// Race (S2): had the hub's list not yet shown S1 at the exit 2, the row would end with
  /// the refusal instead; that case is `AppModelRestartTests`.
  private func startedRowWithARunElsewhere() async throws -> (Session.ID, FakeSessionPane) {
    let row = try #require(
      model.store.addSession(to: microspaceID, conversation: Self.stamp, selecting: false))
    model.store.recordPackage(row.id, package: Self.package, notice: nil)
    model.startPendingSessions()
    let pane = try #require(factory.made.last)
    try #require(model.windowHarness).start()
    let connection = try #require(made.value.last)
    connection.feed(
      #"{"type":"hello","protocol":1,"version":"1.179.0","kinds":["agent","mover","terminal","viewer","editor"],"root":"\#(root.path)","client":1,"features":["agent-packages","nav-tree"]}"#
    )
    await settleMainQueue()
    if let req = connection.requests.last(where: {
      $0["type"] as? String == "start" && $0["kind"] as? String == "mover"
    })?["req"] as? String {
      connection.feed(#"{"type":"started","req":"\#(req)","session":"m1","kind":"mover","location":"."}"#)
      await settleMainQueue()
    }
    let node =
      #"{"key":"agent:\#(Self.package)","kind":"agent","label":"x","children":[],"id":"\#(Self.package)","session":"S1"}"#
    connection.feed(
      #"{"type":"nav-root","nodes":[{"key":"a","kind":"microspace","label":"a","children":[],"location":"a"}]}"#)
    connection.feed(#"{"type":"nav-microspace","location":"a","nodes":[\#(node)]}"#)
    // The package listing, so the row survives the re-list its stop makes.
    let item =
      #"{"location":"a","id":"\#(Self.package)","stamp":"\#(Self.stamp)","short":"twin","active_elsewhere":false,"package":"\#(Self.package)"}"#
    for req in connection.requests.filter({ $0["type"] as? String == "conversations" })
      .compactMap({ $0["req"] as? String })
    {
      connection.feed(#"{"type":"conversations","req":"\#(req)","items":[\#(item)]}"#)
    }
    await settleMainQueue()
    connection.feed(
      #"{"type":"session-started","session":"S1","kind":"agent","location":"a","summary":{"conversation":"\#(Self.stamp)","state":"running","package":"\#(Self.package)"}}"#
    )
    await settleMainQueue()
    return (row.id, pane)
  }

  @Test func aRefusedStartOfAnAgentRunningElsewhereEndsInactiveWithItsRunningMark() async throws {
    let (id, pane) = try await startedRowWithARunElsewhere()
    let before = factory.made.count
    pane.emit(.exited(code: 2))
    await settleMainQueue()
    #expect(factory.made.count == before, "no fresh agent")
    let row = try #require(model.store.session(id))
    #expect(row.state == .inactive, "ended as stopped, not exited")
    #expect(row.harnessRun?.session == "S1", "its running mark")
  }
}
