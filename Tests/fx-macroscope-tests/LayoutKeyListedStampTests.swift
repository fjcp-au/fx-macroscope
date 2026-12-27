import Foundation
import MacsModel
import Testing

@testable import fx_macroscope

/// macs-3 (142505, design r8): an agent's layout key is the listed stamp, then the stamp its
/// run announced, then its conversation, so the key doesn't change when the listing lands.
@MainActor
struct LayoutKeyListedStampTests {
  static let stamp = "2026-12-07-100000+0800"
  static let conversation = "2026-12-07-100000+0800-tabs"
  let root = "/tmp/macs-key-root"
  var path: String { root + "/ms" }
  var microspaceID: MicroSpace.ID { MicroSpace(url: URL(fileURLWithPath: path)).id }

  @Test func aRunningAgentWithAnAnnouncedStampKeepsItsKeyWhenItsListingLands() throws {
    let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    var listed = Conversation(id: Self.conversation, lastActive: nil, lock: .free)
    var items = [listed]
    model.openTestMacrospace(root, microspaces: [path], conversations: [path: items])
    model.listConversations = { _ in items }
    let row = try #require(model.store.conversationRow(Self.conversation, in: microspaceID))
    model.store.recordConversation(row.id, conversation: Self.conversation, stamp: Self.stamp)
    let before = try #require(model.layoutKey(of: row.id), "keyed by the announced stamp")
    #expect(before == AgentLayoutKey(microspace: microspaceID, stamp: Self.stamp))

    listed.listedStamp = Self.stamp
    items = [listed]
    model.refreshConversations(in: [microspaceID])
    let after = try #require(model.store.conversationRow(Self.conversation, in: microspaceID))
    #expect(after.listedStamp == Self.stamp, "the listing landed")
    #expect(model.layoutKey(of: after.id) == before, "the key didn't flip")
  }

  /// 153923: the key is the stamp alone. A conversation name with no stamp announced or listed
  /// gives the stamp its name starts with, never the name itself, so a slug is not in the key.
  @Test func aConversationNameGivesItsStampAloneAsTheKey() throws {
    let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    let items = [Conversation(id: Self.conversation, lastActive: nil, lock: .free)]
    model.openTestMacrospace(root, microspaces: [path], conversations: [path: items])
    let row = try #require(model.store.conversationRow(Self.conversation, in: microspaceID))
    #expect(row.listedStamp == nil && row.announcedStamp == nil)
    #expect(
      model.layoutKey(of: row.id) == AgentLayoutKey(microspace: microspaceID, stamp: Self.stamp),
      "the stamp the name starts with, not the slugged name")
  }

  @Test func aShortIdGivesNoKey() throws {
    let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    let items = [Conversation(id: "125422", lastActive: nil, lock: .free)]
    model.openTestMacrospace(root, microspaces: [path], conversations: [path: items])
    let row = try #require(model.store.conversationRow("125422", in: microspaceID))
    #expect(model.layoutKey(of: row.id) == nil, "a short id is not unique: no key")
  }

  @Test func theKeyIgnoresTheConversationName() throws {
    let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    let items = [Conversation(id: Self.conversation, lastActive: nil, lock: .free)]
    model.openTestMacrospace(root, microspaces: [path], conversations: [path: items])
    let row = try #require(model.store.conversationRow(Self.conversation, in: microspaceID))
    model.store.recordConversation(row.id, conversation: Self.conversation, stamp: Self.stamp)
    let before = try #require(model.layoutKey(of: row.id))
    model.store.recordConversation(row.id, conversation: "2026-12-07-100000+0800-renamed", stamp: Self.stamp)
    #expect(model.layoutKey(of: row.id) == before, "a rename leaves the key")
  }
}
