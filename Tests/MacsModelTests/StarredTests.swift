import Foundation
import MacsTestSupport
import Testing

@testable import MacsModel

/// Starred agents (fx-microprotocol 6.5.0, backlog `20261124063355`), the model's part: the
/// record's `starred`, and a row's star from the record while inactive and from its
/// summary while it runs.
struct StarredTests {
  let scratch: ScratchDir
  let space: URL

  init() throws {
    scratch = try ScratchDir()
    space = try scratch.dir("space/.microspace/convos").deletingLastPathComponent()
      .deletingLastPathComponent()
  }

  private func conversation(_ id: String, meta: String) throws {
    let dir = try scratch.dir("space/.microspace/convos/\(id)")
    try meta.write(to: dir.appendingPathComponent("meta.json"), atomically: true, encoding: .utf8)
  }

  private static let head =
    #"{"format":"mica-conversation-meta","version":2,"core":"micro","last-active":"2026-11-01T09:00:00+11:00""#

  @Test func theRecordsStarIsReadAndOnlyTrueStars() throws {
    try conversation("2026-11-01-090000+1100", meta: Self.head + #","starred":true}"#)
    try conversation("2026-11-02-090000+1100", meta: Self.head + #","starred":false}"#)
    try conversation("2026-11-03-090000+1100", meta: Self.head + #","starred":"yes"}"#)
    try conversation("2026-11-04-090000+1100", meta: Self.head + "}")
    let starred = Dictionary(
      uniqueKeysWithValues: ConversationIndex.list(in: space).map { ($0.id, $0.isStarred) })
    #expect(starred["2026-11-01-090000+1100"] == true)
    #expect(starred["2026-11-02-090000+1100"] == false)
    #expect(starred["2026-11-03-090000+1100"] == false, "not a Bool: not starred")
    #expect(starred["2026-11-04-090000+1100"] == false, "absent: not starred")
  }

  @MainActor @Test func anInactiveRowTakesTheRecordsStarAndARunningOneItsSummarys() throws {
    let store = MicroSpaceStore()
    let microspace = MicroSpace(url: URL(fileURLWithPath: "/tmp/macrospace/space"))
    store.openMicroSpace(microspace)
    let id = "2026-11-06-100000+1100"
    store.reconcile(
      microspace.id, with: [Conversation(id: id, lastActive: nil, lock: .free, isStarred: true)])
    let row = try #require(store.sessions(in: microspace.id).first)
    #expect(row.isStarred && row.showsStar)

    // Running, the summary's word wins over a stale record.
    store.markStarting(row.id)
    store.recordStarred(row.id, false)
    store.reconcile(
      microspace.id, with: [Conversation(id: id, lastActive: nil, lock: .free, isStarred: true)])
    #expect(store.session(row.id)?.isStarred == false, "a running row keeps its summary's word")

    // Inactive again, the record's.
    store.markInactive(row.id)
    store.reconcile(
      microspace.id, with: [Conversation(id: id, lastActive: nil, lock: .free, isStarred: true)])
    #expect(store.session(row.id)?.isStarred == true)
  }

  @Test func aHarnessRunsStarStandsForTheRowsOwnOnlyWhenItHasOne() {
    var row = Session(id: UUID(), microspaceID: "m", ordinal: 1, createdAt: .now)
    row.isStarred = true
    row.harnessRun = Session.HarnessRun(session: "s", status: .working)
    #expect(row.showsStar, "no summary yet: the record's star")
    row.harnessRun = Session.HarnessRun(session: "s", status: .working, isStarred: false)
    #expect(!row.showsStar, "the summary says not")
  }
}
