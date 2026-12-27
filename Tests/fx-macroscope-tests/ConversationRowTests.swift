import Foundation
import Testing

@testable import fx_macroscope
import MacsModel

/// The store's conversation rows (restructuring 9): every conversation on disk is a row,
/// inactive until a session runs on it, and the rows follow the disk.
@MainActor
struct ConversationRowTests {
  let store = MicroSpaceStore()
  let space: MicroSpace

  init() {
    space = MicroSpace(url: URL(fileURLWithPath: "/tmp/macrospace/space"))
    store.openMicroSpace(space)
  }

  private func conversation(_ id: String, _ minutes: Double = 0, lock: Conversation.Lock = .free)
    -> Conversation
  {
    Conversation(id: id, lastActive: Date(timeIntervalSince1970: minutes * 60), lock: lock)
  }

  private var rows: [Session] { store.sessions(in: space.id) }
  private var ids: [String?] { rows.map(\.conversationID) }

  let a = "2026-11-06-100000+1100"
  let b = "2026-11-05-100000+1100-named"
  let c = "2026-11-04-100000+1100"

  @Test func everyConversationBecomesAnInactiveRowInOrder() {
    store.reconcile(space.id, with: [conversation(a, 3), conversation(b, 2), conversation(c, 1)])
    #expect(ids == [a, b, c])
    #expect(rows.allSatisfy { $0.state == .inactive })
    // A row names itself from its slug; a bare stamp has none: `new-agent` (macs-1, 142507).
    #expect(rows.map(\.title) == [Session.newAgentName, "named", Session.newAgentName])
    #expect(rows.allSatisfy { $0.status == .inactive })
    #expect(store.selectedSessionID == nil)
  }

  @Test func aReconcileKeepsRowsAndFollowsTheNewOrder() {
    store.reconcile(space.id, with: [conversation(a, 3), conversation(b, 2)])
    let before = rows.map(\.id)
    store.reconcile(space.id, with: [conversation(b, 5), conversation(a, 3)])
    #expect(rows.map(\.id) == [before[1], before[0]])
    #expect(rows[0].lastActiveOnDisk == Date(timeIntervalSince1970: 300))
  }

  @Test func aGoneConversationsInactiveRowGoesAndTheSelectionMoves() {
    store.reconcile(space.id, with: [conversation(a), conversation(b)])
    store.select(rows[1].id)
    store.reconcile(space.id, with: [conversation(a)])
    #expect(ids == [a])
    #expect(store.selectedSessionID == rows[0].id)
  }

  @Test func aRenamedConversationKeepsItsRow() {
    store.reconcile(space.id, with: [conversation(c)])
    let row = rows[0].id
    store.reconcile(space.id, with: [conversation(c + "-renamed")])
    #expect(rows.map(\.id) == [row])
    #expect(rows[0].savedConversation == c + "-renamed")
  }

  @Test func aLiveLockOnAnInactiveRowIsActiveElsewhere() {
    store.reconcile(space.id, with: [conversation(a, lock: .held(pid: 77)), conversation(b, lock: .free)])
    #expect(rows.map(\.activeElsewhere) == [true, false])
    #expect(rows[0].status == .elsewhere)
    store.reconcile(space.id, with: [conversation(a, lock: .held(pid: 77))], isOurs: { $0 == 77 })
    #expect(rows[0].activeElsewhere == false)
  }

  @Test func aSessionThatSwitchedTakesTheRowAndTheOldOneComesBack() {
    store.reconcile(space.id, with: [conversation(a), conversation(b)])
    let first = rows[0].id
    store.markStarting(first)
    store.recordConversation(first, conversation: "named", stamp: Conversation.stamp(of: b))
    store.reconcile(space.id, with: [conversation(a), conversation(b)])
    // The live row is b's now; a got a fresh inactive row, and b's old inactive one went.
    #expect(ids == [a, Conversation.stamp(of: b)])
    #expect(rows[1].id == first)
    #expect(rows[0].state == .inactive)
  }

  /// Item 20261124230219: at launch the restored selection is a conversation's inactive
  /// row; a harness agent resumed in it gets a fresh row until MICA names the conversation,
  /// and the merge took the selection to the microspace's first row (then saved over the
  /// restored one).
  @Test func aSelectedRowMergedIntoALiveOneHandsItTheSelection() {
    store.reconcile(space.id, with: [conversation(a, 3), conversation(b, 2)])
    let restored = rows[1].id
    store.select(restored)
    let resumed = store.addSession(to: space.id, selecting: false)!.id
    store.markStarting(resumed)
    store.recordConversation(resumed, conversation: "named", stamp: Conversation.stamp(of: b))
    store.reconcile(space.id, with: [conversation(a, 3), conversation(b, 2)])
    #expect(store.session(restored) == nil, "the inactive row merged into the live one")
    #expect(store.selectedSessionID == resumed)
  }

  /// Item 20261124083336: the mail view named a running agent `code/<stamp's time>`, from
  /// the bare stamp `conversationID` gives it; its name is the slug.
  @Test func aRunningRowsConversationNameKeepsItsSlug() {
    store.reconcile(space.id, with: [conversation(b)])
    let row = rows[0].id
    #expect(store.session(row)?.conversationName == b, "inactive: the saved name")
    store.markStarting(row)
    store.recordConversation(row, conversation: "named", stamp: Conversation.stamp(of: b))
    #expect(store.session(row)?.conversationID == Conversation.stamp(of: b))
    #expect(store.session(row)?.conversationName == b)
    #expect(Conversation.shortID(of: store.session(row)!.conversationName!) == "named")
  }

  @Test func freshSessionsComeFirst() {
    let fresh = store.addSession(to: space.id)!.id
    store.reconcile(space.id, with: [conversation(a)])
    #expect(rows.count == 2)
    #expect(rows[0].id == fresh)
  }

  @Test func markInactiveKeepsTheConversationTheSessionWasIn() {
    store.reconcile(space.id, with: [conversation(a)])
    let id = rows[0].id
    store.markStarting(id)
    store.recordConversation(id, conversation: "named", stamp: Conversation.stamp(of: b))
    store.markInactive(id)
    #expect(rows[0].state == .inactive)
    #expect(rows[0].savedConversation == b, "named in full, slug and all")
    #expect(rows[0].title == "named", "not the stamp's time")
    #expect(rows[0].announcedStamp == nil)
  }

  @Test func anUnnamedConversationGoesInactiveAsItsBareStamp() {
    store.reconcile(space.id, with: [conversation(a)])
    let id = rows[0].id
    store.markStarting(id)
    store.recordConversation(id, conversation: "100000", stamp: a)
    store.markInactive(id)
    #expect(rows[0].savedConversation == a)
    #expect(rows[0].title == Session.newAgentName, "no slug: new-agent, not the stamp's time")
  }

  @Test func theDirectorysNameComesBackFromWhatProtocol2Announces() {
    #expect(Conversation.name(stamp: a, shortID: "analysis") == a + "-analysis")
    #expect(Conversation.name(stamp: a, shortID: "100000") == a, "no slug: the time")
  }

  @Test func theWalkSetsTheMicrospacesAndALiveGoneOneLingers() {
    let other = MicroSpace(url: URL(fileURLWithPath: "/tmp/macrospace/other"))
    let third = MicroSpace(url: URL(fileURLWithPath: "/tmp/macrospace/third"))
    store.setMicroSpaces([other, space])
    #expect(store.microspaces.map(\.id) == [other.id, space.id])
    let live = store.addSession(to: other.id)!
    store.setMicroSpaces([third])
    #expect(store.microspaces.map(\.id) == [third.id, other.id])
    store.markExited(live.id, code: 0)
    store.setMicroSpaces([third])
    #expect(store.microspaces.map(\.id) == [third.id])
  }

  @Test func theShortIDIsTheSlugOrTheStampsTime() {
    #expect(Conversation.shortID(of: "2026-11-04-220652+1100") == "220652")
    #expect(Conversation.shortID(of: "2026-11-04-220652+1100-locking") == "locking")
    #expect(Conversation.shortID(of: "odd") == "odd")
  }
}
