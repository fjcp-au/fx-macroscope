import Foundation
import MacroHarness
import MacsModel
import Testing

@testable import fx_macroscope

/// The star on a live agent's row (backlog 20261124063355): the harness's channel tells it
/// only as it changes. A file's star is its attached agent's (103935): `EditorSessionTests`.
@MainActor
struct StarredRowsTests {
  typealias FakeConnection = WindowHarnessTests.FakeConnection

  // MARK: The channel

  @Test func theChannelTellsTheStarOnlyAsItChanges() async throws {
    let root = URL(fileURLWithPath: "/tmp/macs-starred-root")
    var connection: FakeConnection?
    let h = WindowHarness(root: root) { _, deliver in
      let made = FakeConnection(deliver: deliver)
      connection = made
      return made
    }
    try h.start()
    try #require(connection).feed(
      #"{"type":"hello","protocol":1,"version":"1.2.0","kinds":["agent"],"root":"/tmp/macs-starred-root","client":1}"#)
    await settleMainQueue()
    let channel = h.channel(attachingTo: "s1")
    var told: [Bool] = []
    try channel.start { event in
      if case .starred(let starred) = event { told.append(starred) }
    }
    await settleMainQueue()
    channel.summaryChanged(nil)
    #expect(told == [], "no summary yet: the row keeps its record's star")
    channel.summaryChanged(HarnessSessionSummary())
    #expect(told == [false], "the first summary always tells it")
    channel.summaryChanged(HarnessSessionSummary())
    #expect(told == [false], "no change, nothing told")
    channel.summaryChanged(HarnessSessionSummary(isStarred: true))
    channel.summaryChanged(HarnessSessionSummary(isStarred: true))
    channel.summaryChanged(nil)
    channel.summaryChanged(HarnessSessionSummary(isStarred: false))
    #expect(told == [false, true, false])
  }
}
