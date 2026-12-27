import Foundation
import MacroHarness
import MacsModel
import MacsSharedCore
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// Restart keeps the lines queued for an agent (122248, 195811): where the hub offers
/// `restart-folder-agent`, Restart asks for the hub's `restart-agent`, which moves the
/// queued lines to the new session, instead of ending the pane's session (the hub drops
/// its queue, and the pane clears its own) and launching again.
@MainActor
struct RestartKeepsQueueTests {
  typealias FakeConnection = WindowHarnessTests.FakeConnection

  private final class Made { var value: [FakeConnection] = [] }

  /// A window over a stand-in hub offering `features`, with real agent panes, and its
  /// microspace `ms/a`.
  private func rig(features: [String]) async throws
    -> (AppModel, MicroSpace.ID, FakeConnection, ScratchDir)
  {
    let scratch = try ScratchDir()
    let root = scratch.url.appendingPathComponent("ms").standardizedFileURL
    try scratch.dir("ms/a")
    let manager = WindowManager(
      notifier: nil, factory: ProtocolPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.validate = { .success($0) }
    let model = manager.makeModel()
    let made = Made()
    model.makeHarness = { root in
      WindowHarness(root: root) { _, deliver in
        let connection = FakeConnection(deliver: deliver)
        made.value.append(connection)
        return connection
      }
    }
    model.openTestMacrospace(root.path, microspaces: [root.appendingPathComponent("a").path])
    try #require(model.windowHarness).start()
    let connection = try #require(made.value.last)
    let list = features.map { "\"\($0)\"" }.joined(separator: ",")
    connection.feed(
      #"{"type":"hello","protocol":1,"version":"1.203.0","kinds":["agent","mover","terminal","viewer","editor"],"root":"\#(root.path)","client":1,"features":[\#(list)]}"#
    )
    await settleMainQueue()
    let id = try #require(model.store.microspaces.first?.id)
    return (model, id, connection, scratch)
  }

  /// A queued-lines summary for `session`.
  private func queued(_ session: String, _ text: String) -> String {
    #"{"type":"session-updated","session":"\#(session)","summary":{"state":"working","queued":[{"id":"q1","source":"watcher","client":1,"text":"\#(text)"}]}}"#
  }

  /// A running agent `s1`, with a line the human queued on the hub's queue.
  private func agentWithAQueuedLine(_ model: AppModel, in ms: MicroSpace.ID, _ c: FakeConnection)
    async throws -> (Session.ID, ProtocolPane)
  {
    let id = try #require(model.newSession(in: ms))
    await settleMainQueue()
    let start = try #require(
      c.requests.last { $0["type"] as? String == "start" && $0["kind"] as? String == "agent" },
      "the new agent's start")
    c.started("s1", at: start["location"] as? String ?? "")
    await settleMainQueue()
    c.feed(queued("s1", "try this next"))
    await settleMainQueue()
    let pane = try #require(model.pane(for: id) as? ProtocolPane)
    #expect(model.store.session(id)?.state.isLive == true)
    #expect(pane.harnessQueue.lines.map(\.text) == ["try this next"])
    return (id, pane)
  }

  /// The types of the requests for `session` written after the first `count`.
  private func typesFor(_ session: String, _ c: FakeConnection, after count: Int) -> [String] {
    c.requests.dropFirst(count).filter { $0["session"] as? String == session }
      .compactMap { $0["type"] as? String }
  }

  /// Fails on the code before 195811: Restart ended the session (a `detach`), so the hub
  /// dropped the queued line, and the pane cleared its queue on the exit.
  @Test func restartAsksTheHubSoTheQueuedLineGoesToTheNewSession() async throws {
    let (model, ms, c, scratch) = try await rig(features: ["restart-folder-agent"])
    _ = scratch
    let (id, pane) = try await agentWithAQueuedLine(model, in: ms, c)
    let before = c.requests.count

    #expect(model.restart(id, confirm: { _ in true }) == true)
    await settleMainQueue()
    #expect(typesFor("s1", c, after: before) == ["restart-agent"], "nothing that ends it")
    let req = try #require(c.lastReq(of: "restart-agent"))
    c.feed(#"{"type":"agent-restarting","req":"\#(req)","session":"s1","was":"awake"}"#)
    await settleMainQueue()
    #expect(!model.restarting.contains(id), "no relaunch waits on an exit")
    #expect(model.store.session(id)?.state.isLive == true)
    #expect(pane.harnessQueue.lines.map(\.text) == ["try this next"], "still shown")

    // The hub's handover, the queued line moved to the new session (maha 1.203.0).
    c.feed(#"{"type":"session-started","session":"s2","kind":"agent","location":"ms"}"#)
    c.feed(#"{"type":"session-ending","session":"s1","reason":"restarting","replaced_by":"s2"}"#)
    c.feed(#"{"type":"attached","session":"s2","kind":"agent","location":"ms"}"#)
    c.feed(
      #"{"type":"session-ended","session":"s1","reason":"restarting","code":0,"replaced_by":"s2"}"#)
    c.feed(queued("s2", "try this next"))
    await settleMainQueue()
    #expect(model.pane(for: id) === pane, "the same row and pane")
    #expect(model.store.session(id)?.state.isLive == true)
    #expect(pane.harnessQueue.lines.map(\.text) == ["try this next"], "queued on the new session")
  }

  /// A confirmed Restart that lifts the agent's stop says so on the hub's request.
  @Test func restartLiftingTheStopSaysSoToTheHub() async throws {
    let (model, ms, c, scratch) = try await rig(features: ["restart-folder-agent"])
    _ = scratch
    let (id, _) = try await agentWithAQueuedLine(model, in: ms, c)
    #expect(model.restart(id, liftStop: true, confirm: { _ in true }) == true)
    await settleMainQueue()
    let restart = try #require(c.requests.last { $0["type"] as? String == "restart-agent" })
    #expect(restart["lift_stop"] as? Bool == true)
    #expect(!model.liftStopOnStart.contains(id), "the hub lifts it, no start does")
  }

  /// A no to the question keeps the agent running and sends nothing.
  @Test func aRefusedConfirmSendsNoRestart() async throws {
    let (model, ms, c, scratch) = try await rig(features: ["restart-folder-agent"])
    _ = scratch
    let (id, _) = try await agentWithAQueuedLine(model, in: ms, c)
    let before = c.requests.count
    #expect(model.restart(id, confirm: { _ in false }) == false)
    await settleMainQueue()
    #expect(typesFor("s1", c, after: before).isEmpty)
  }

  /// A hub without `restart-folder-agent` keeps the old path: the pane's session ends and
  /// the row starts again once it has.
  @Test func anOlderHubEndsTheSessionAndStartsAgain() async throws {
    let (model, ms, c, scratch) = try await rig(features: [])
    _ = scratch
    let (id, _) = try await agentWithAQueuedLine(model, in: ms, c)
    let before = c.requests.count
    #expect(model.restart(id, confirm: { _ in true }) == true)
    await settleMainQueue()
    let sent = typesFor("s1", c, after: before)
    #expect(!sent.contains("restart-agent"))
    #expect(sent.contains("detach"), "the old path ends it: \(sent)")
    #expect(model.restarting.contains(id))
  }
}
