import Foundation
import MacroHarness
import Testing

@testable import fx_macroscope

/// The resume session on the window's harness (kind `resume`; fx-agents-arch's
/// `docs/resume-after-relaunch-design.md`): started when the harness's `hello` offers the
/// kind, its snapshots filling scopekit's `ResumeQueue`, its requests going out as `input`,
/// and the queue emptied when the harness goes.
@MainActor
struct HarnessResumeTests {
  typealias FakeConnection = WindowHarnessTests.FakeConnection

  let root = URL(fileURLWithPath: "/tmp/macs-resume-root")
  private let made = Made()
  final class Made { var value: [FakeConnection] = [] }

  private func harness() -> WindowHarness {
    let made = self.made
    return WindowHarness(root: root) { _, deliver in
      let connection = FakeConnection(deliver: deliver)
      made.value.append(connection)
      return connection
    }
  }

  private func hello(kinds: String) -> String {
    #"{"type":"hello","protocol":1,"version":"0.9.0","kinds":\#(kinds),"root":"/tmp/macs-resume-root","client":1}"#
  }

  private static let queued =
    #"{"type":"resume-queue","state":"running","entries":[{"microspace":"ms/alpha","stamp":"2026-11-19-143000+1100","name":"alpha","address":"ms/alpha","why":"mid-turn","state":"starting"},{"microspace":"ms/beta","stamp":"2026-11-19-143000+1100","name":"beta","address":"ms/beta","why":"mid-turn","state":"queued"}]}"#

  private func startRequest(_ c: FakeConnection) -> [String: Any]? {
    c.requests.first { $0["type"] as? String == "start" && $0["kind"] as? String == "resume" }
  }

  /// The harness running, its `hello` offering `kinds`.
  private func connected(
    _ h: WindowHarness, kinds: String = #"["agent","mover","terminal","resume"]"#
  ) async throws -> FakeConnection {
    try h.start()
    let c = try #require(made.value.last)
    c.feed(hello(kinds: kinds))
    await settleMainQueue()
    return c
  }

  /// The harness's `started` for the resume session.
  private func started(_ c: FakeConnection, as session: String = "r1") async throws {
    let start = try #require(startRequest(c))
    let req = try #require(start["req"] as? String)
    c.feed(
      #"{"type":"started","req":"\#(req)","session":"\#(session)","kind":"resume","location":"\#(HarnessKind.resumeLocation)","pid":4300}"#
    )
    await settleMainQueue()
  }

  private func snapshot(_ c: FakeConnection, _ payload: String, session: String = "r1") async {
    c.feed(#"{"type":"event","session":"\#(session)","payload":\#(payload)}"#)
    await settleMainQueue()
  }

  private func inputs(_ c: FakeConnection) -> [[String: Any]] {
    c.requests.filter { $0["type"] as? String == "input" }.compactMap {
      $0["payload"] as? [String: Any]
    }
  }

  @Test func theResumeSessionStartsWhenTheHarnessOffersTheKind() async throws {
    let h = harness()
    let c = try await connected(h)
    let start = try #require(startRequest(c))
    #expect(start["location"] as? String == HarnessKind.resumeLocation)
  }

  @Test func noResumeSessionWhenTheHarnessDoesNotOfferTheKind() async throws {
    let h = harness()
    let c = try await connected(h, kinds: #"["agent","mover","terminal"]"#)
    #expect(startRequest(c) == nil, "an older harness: no strip, no error")
    #expect(!h.resumeQueue.showsStrip)
  }

  @Test func theResumeSessionIsNotListedAsAnAgent() async throws {
    let h = harness()
    let c = try await connected(h)
    try await started(c)
    #expect(h.agents.isEmpty)
    #expect(h.midTurnAgentNames().isEmpty)
  }

  @Test func aSnapshotFillsTheQueueAndAnEmptyOneEmptiesIt() async throws {
    let h = harness()
    let c = try await connected(h)
    try await started(c)
    #expect(!h.resumeQueue.showsStrip, "nothing before the first snapshot")

    await snapshot(c, Self.queued)
    #expect(h.resumeQueue.showsStrip)
    #expect(h.resumeQueue.entries.map(\.name) == ["alpha", "beta"])

    await snapshot(c, #"{"type":"resume-queue","state":"running","entries":[]}"#)
    #expect(!h.resumeQueue.showsStrip, "the queue is done: the strip goes")
  }

  @Test func theButtonsSendTheirRequestsAsInputToTheSession() async throws {
    let h = harness()
    let c = try await connected(h)
    try await started(c)
    await snapshot(c, Self.queued)

    h.resumeQueue.pause()
    h.resumeQueue.skipAll()
    await settleMainQueue()
    let sent = inputs(c)
    #expect(sent.map { $0["type"] as? String } == ["resume-pause", "resume-skip"])
    #expect(sent.last?["all"] as? Bool == true)
    let session = c.requests.last { $0["type"] as? String == "input" }?["session"] as? String
    #expect(session == "r1")
  }

  @Test func aSnapshotForAnotherSessionIsNotTheQueues() async throws {
    let h = harness()
    let c = try await connected(h)
    try await started(c)
    await snapshot(c, Self.queued, session: "other")
    #expect(!h.resumeQueue.showsStrip)
  }

  @Test func theQueueIsEmptiedAndItsButtonsOffWhenTheHarnessGoes() async throws {
    let h = harness()
    let c = try await connected(h)
    try await started(c)
    await snapshot(c, Self.queued)
    #expect(h.resumeQueue.canPause)

    c.deliver(.exited(2))
    await settleMainQueue()
    #expect(!h.resumeQueue.showsStrip)
    #expect(!h.resumeQueue.canPause)
    h.resumeQueue.pause()
    #expect(inputs(c).isEmpty, "nothing goes to a harness that has gone")
  }
}
