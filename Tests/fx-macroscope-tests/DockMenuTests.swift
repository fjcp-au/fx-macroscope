import AppKit
import Foundation
import MacroHarness
import Testing

@testable import fx_macroscope
import MacsModel

/// The Dock icon's menu (v1.139.0, the human 19 Nov): New Scratch Agent, then the latest
/// five conversations across microspaces, most recent first, each opening its conversation;
/// and the microspace row's New Agent Here.
@MainActor
struct DockMenuTests {
  let factory = FakeSessionPaneFactory()
  let manager: WindowManager
  let model: AppModel

  let msA = "/tmp/dock-menu/ms/a"
  let msB = "/tmp/dock-menu/ms/b"

  init() {
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.validate = { .success($0) }
    manager.settings = MacroSpaceSettings(defaults: UserDefaults(suiteName: "dock-\(UUID())")!)
    self.manager = manager
    model = manager.makeModel(factory: factory)
    manager.register(model: model, window: nil)
  }

  private func conversation(_ name: String, at seconds: Double) -> Conversation {
    Conversation(
      id: "2026-11-01-090000+1100-\(name)", lastActive: Date(timeIntervalSince1970: seconds),
      lock: .free)
  }

  /// Seven conversations over two microspaces, the odd-numbered ones in `a`, activity
  /// at their number's second.
  private func openWithSevenConversations() {
    model.openTestMacrospace(
      "/tmp/dock-menu/ms", microspaces: [msA, msB],
      conversations: [
        msA: [1, 3, 5, 7].map { conversation("c\($0)", at: Double($0)) },
        msB: [2, 4, 6].map { conversation("c\($0)", at: Double($0)) },
      ])
  }

  private func saved(_ recent: RecentConversation) -> String? {
    recent.model.store.session(recent.session)?.savedConversation
  }

  @Test func theLatestFiveAcrossMicrospacesNewestFirst() {
    openWithSevenConversations()
    let recents = manager.recentConversations()
    #expect(recents.count == WindowManager.recentConversationLimit)
    #expect(
      recents.compactMap(saved).map { String($0.suffix(2)) } == ["c7", "c6", "c5", "c4", "c3"])
    #expect(recents.map(\.microspaceTitle) == ["a", "b", "a", "b", "a"])
  }

  @Test func aConversationStartedNowIsTheNewest() throws {
    openWithSevenConversations()
    let id = try #require(model.newSession(in: MicroSpace(url: URL(fileURLWithPath: msB)).id))
    #expect(manager.recentConversations().first?.session == id)
  }

  @Test func aSecondWindowOnTheMacrospaceListsNothingTwice() {
    openWithSevenConversations()
    manager.register(model: model, window: nil, macroWindow: model.addWindow())
    let recents = manager.recentConversations()
    #expect(Set(recents.map(\.session)).count == recents.count)
    #expect(
      recents.compactMap(saved).map { String($0.suffix(2)) } == ["c7", "c6", "c5", "c4", "c3"])
  }

  @Test func theMenuIsTheScratchItemsThenAHeaderAndTheConversationsEachWithItsMicrospace() {
    openWithSevenConversations()
    // An item's target is weak: the owner must outlive the check.
    let owner = DockMenuOwner(manager: manager)
    let items = owner.menu().items
    defer { withExtendedLifetime(owner) {} }
    #expect(items.count == 3 + 1 + WindowManager.recentConversationLimit)
    #expect(items[0].title == DockMenuOwner.scratchTitle)
    #expect(items[1].title == DockMenuOwner.scratchNoteTitle)
    #expect(items[2].isSeparatorItem)
    #expect(items[3].title == DockMenuOwner.recentHeader)
    #expect(items[4...].map(\.subtitle) == ["a", "b", "a", "b", "a"])
    #expect(items[4...].allSatisfy { $0.action != nil && $0.target != nil })
  }

  @Test func newScratchConversationIsOfferedOnlyWhereTheScratchMacrospaceIsKnown() {
    openWithSevenConversations()
    // The app sets the scratch folder; a test manager has none (File's item greys out the
    // same), and the item no longer waits on any one window's harness.
    #expect(!manager.canMakeScratch)
    let owner = DockMenuOwner(manager: manager)
    #expect(!owner.menu().items[0].isEnabled)
    #expect(!owner.menu().items[1].isEnabled)
    manager.scratchFolder = URL(fileURLWithPath: "/tmp/dock-menu/scratch")
    #expect(manager.canMakeScratch)
    #expect(owner.menu().items[0].isEnabled)
    #expect(owner.menu().items[1].isEnabled)
  }

  @Test func withNoConversationsTheMenuIsJustTheScratchItems() {
    let menu = DockMenuOwner(manager: manager).menu()
    #expect(menu.items.map(\.title) == [DockMenuOwner.scratchTitle, DockMenuOwner.scratchNoteTitle])
  }

  @Test func openingAnInactiveConversationStartsAndSelectsIt() throws {
    openWithSevenConversations()
    let top = try #require(manager.recentConversations().first)
    #expect(model.store.session(top.session)?.state == .inactive)
    manager.openRecent(top)
    #expect(model.store.session(top.session)?.state.isLive == true)
    #expect(model.store.selectedSessionID == top.session)
    #expect(factory.made.count == 1)
  }

  @Test func openingALiveConversationJustSelectsIt() throws {
    openWithSevenConversations()
    let a = MicroSpace(url: URL(fileURLWithPath: msA)).id
    let live = try #require(model.newSession(in: a))
    let other = try #require(model.newSession(in: a))
    #expect(model.store.selectedSessionID == other)
    let recent = try #require(manager.recentConversations().first { $0.session == live })
    manager.openRecent(recent)
    #expect(model.store.selectedSessionID == live)
    #expect(factory.made.count == 2, "no third pane")
  }
}
