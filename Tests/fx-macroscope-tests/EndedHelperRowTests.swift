import Foundation
import MacroHarness
import MacsModel
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// An agent that ends itself leaves the Active list (item 004700, the ended agent row
/// design): a helper's exit 0 is its `end-agent`, and its row goes inactive as a Stop makes
/// it; every other exit stays as it was.
@MainActor
struct EndedHelperRowTests {
  let factory = FakeSessionPaneFactory()
  let model: AppModel
  let wsA = URL(fileURLWithPath: "/tmp/ws-ended-helper")

  init() {
    model = AppModel(factory: factory, validate: { .success($0) })
    // The helper's conversation is on disk, so the row a Stop leaves stays listed.
    model.listConversations = { _ in [Conversation(id: "helper", lastActive: .now, lock: .free)] }
  }

  private var store: MicroSpaceStore { model.store }

  /// A live conversation row; `endsItself` as its summary would say.
  private func rig(endsItself: Bool) throws -> (Session.ID, FakeSessionPane) {
    model.openMicroSpace(at: wsA)
    let id = try #require(store.selectedSessionID)
    let pane = try #require(factory.made.first)
    pane.emit(.conversationChanged("helper"))
    pane.emit(.startedBy(endsItself ? "arch/arch, review" : nil))
    if endsItself { pane.emit(.endsItself(true)) }
    return (id, pane)
  }

  @Test func aHelpersCleanExitEndsAsStopDoes() throws {
    let (id, pane) = try rig(endsItself: true)
    pane.emit(.exited(code: 0))
    #expect(store.session(id)?.state == .inactive, "out of Active, as after a Stop")
    #expect(pane.terminateCount == 1, "Stop's ending: the gone pane is let go")
  }

  @Test func aHelperThatCrashesStaysFailed() throws {
    let (id, pane) = try rig(endsItself: true)
    pane.emit(.exited(code: 1))
    #expect(store.session(id)?.state == .exited(code: 1))
  }

  @Test func aHelperKilledBySignalStaysFailed() throws {
    let (id, pane) = try rig(endsItself: true)
    pane.emit(.exited(code: nil))
    #expect(store.session(id)?.state == .exited(code: nil))
  }

  @Test func humansOwnOrAStandingAgentsCleanExitStaysExited() throws {
    let (id, pane) = try rig(endsItself: false)
    pane.emit(.exited(code: 0))
    #expect(store.session(id)?.state == .exited(code: 0), "kept in Active, to be noticed")
    #expect(pane.terminateCount == 0)
  }

  @Test func aStandingAgentTurnedHelperIsToldAndBack() throws {
    let (id, pane) = try rig(endsItself: true)
    pane.emit(.endsItself(false))
    pane.emit(.exited(code: 0))
    #expect(store.session(id)?.state == .exited(code: 0))
  }

  @Test func aRepeatedExitChangesNothing() throws {
    let (id, pane) = try rig(endsItself: true)
    pane.emit(.exited(code: 0))
    pane.emit(.exited(code: 0))
    #expect(store.session(id)?.state == .inactive)
    #expect(pane.terminateCount == 1, "the stale-exit guard drops the second")
  }

  // MARK: The channel

  /// The harness's channel tells `endsItself` from each summary: on the first one always
  /// (so a relaunched row drops a value from its last run), then only as it changes.
  @Test func theChannelTellsEndsItselfFirstThenOnAChange() async throws {
    var connection: WindowHarnessTests.FakeConnection?
    let h = WindowHarness(root: URL(fileURLWithPath: "/tmp/macs-ended-root")) { _, deliver in
      let made = WindowHarnessTests.FakeConnection(deliver: deliver)
      connection = made
      return made
    }
    try h.start()
    try #require(connection).feed(
      #"{"type":"hello","protocol":1,"version":"1.2.0","kinds":["agent"],"root":"/tmp/macs-ended-root","client":1}"#)
    await settleMainQueue()
    let channel = h.channel(attachingTo: "s1")
    var told: [Bool] = []
    try channel.start { event in
      if case .endsItself(let endsItself) = event { told.append(endsItself) }
    }
    await settleMainQueue()
    let standing = HarnessSessionSummary(starter: "arch/arch", role: .coding)
    let helper = HarnessSessionSummary(starter: "arch/arch", role: .review)
    channel.summaryChanged(standing)
    #expect(told == [false], "the first summary always tells it")
    channel.summaryChanged(standing)
    #expect(told == [false], "no change, nothing told")
    channel.summaryChanged(helper)
    channel.summaryChanged(helper)
    channel.summaryChanged(standing)
    #expect(told == [false, true, false])
  }
}
