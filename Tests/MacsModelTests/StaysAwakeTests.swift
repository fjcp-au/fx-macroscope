import Foundation
import MacroHarness
import Testing

@testable import MacsModel

/// Agents set to stay awake (`/stay-awake-on`, item 013528), the model's part: the harness's
/// listing (`stay_awake`) for an inactive row, its summary for a running one, and a harness
/// run's word for an inactive row the harness runs unwatched.
struct StaysAwakeTests {
  @Test func theListingsStayAwakeReachesTheConversation() {
    let on = Conversation(harness: HarnessConversation(location: "m", id: "a", stayAwake: true))
    let off = Conversation(harness: HarnessConversation(location: "m", id: "b"))
    #expect(on.staysAwake)
    #expect(!off.staysAwake, "absent: not set")
  }

  @MainActor @Test func anInactiveRowTakesTheListingsWordAndARunningOneItsSummarys() throws {
    let store = MicroSpaceStore()
    let microspace = MicroSpace(url: URL(fileURLWithPath: "/tmp/macrospace/space"))
    store.openMicroSpace(microspace)
    let id = "2026-12-05-100000+0800"
    func listed(_ stays: Bool) -> [Conversation] {
      var conversation = Conversation(id: id, lastActive: nil, lock: .free)
      conversation.staysAwake = stays
      return [conversation]
    }
    store.reconcile(microspace.id, with: listed(true))
    let row = try #require(store.sessions(in: microspace.id).first)
    #expect(row.staysAwake && row.showsStaysAwake)

    // Running, the summary's word wins over a stale listing.
    store.markStarting(row.id)
    store.recordStaysAwake(row.id, false)
    store.reconcile(microspace.id, with: listed(true))
    #expect(store.session(row.id)?.staysAwake == false, "a running row keeps its summary's word")

    // Inactive again, the listing's.
    store.markInactive(row.id)
    store.reconcile(microspace.id, with: listed(true))
    #expect(store.session(row.id)?.staysAwake == true)
    store.reconcile(microspace.id, with: listed(false))
    #expect(store.session(row.id)?.staysAwake == false, "turned off while inactive")
  }

  @Test func aHarnessRunsWordStandsForTheRowsOwnOnlyWhenItHasOne() {
    var row = Session(id: UUID(), microspaceID: "m", ordinal: 1, createdAt: .now)
    row.staysAwake = true
    row.harnessRun = Session.HarnessRun(session: "s", status: .working)
    #expect(row.showsStaysAwake, "no summary yet: the listing's word")
    row.harnessRun = Session.HarnessRun(session: "s", status: .working, staysAwake: false)
    #expect(!row.showsStaysAwake, "the summary says not")
  }
}
