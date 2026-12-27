import Foundation
import MacroHarness
import MamaProtocol
import MacsTestSupport
import Testing

@testable import fx_macroscope
import MacsModel

/// macs-4: file agents are macromail recipients. A file conversation on disk shows only
/// while mail waits for it; since 103935 a running agent attached to a file is a folder
/// session, listed once, live.
struct FileMailRecipientsTests {
  let root = "/tmp/fx-agents/a"
  let open = "2026-11-23-101500+1100"
  let closed = "2026-11-22-090000+1100"

  func file(_ id: String) -> Conversation {
    Conversation(id: id, lastActive: nil, lock: .free, about: .init(path: "docs/x.md"))
  }

  @Test func aFileConversationOnDiskIsNotLiveAndIsNamedByItsSlugElseItsFile() {
    let rows = AppModel.fileMailConversations(
      onDisk: [file("\(open)-notes"), file(closed)], location: root)
    #expect(rows.map(\.stamp) == [open, closed])
    #expect(rows.map(\.short) == ["notes", "docs/x.md"], "no slug: its file, never its stamp")
    #expect(rows.allSatisfy { $0.session == nil && $0.location == root })
  }

  /// A package agent with no slug: the listed short id is its stamp's time, so the row
  /// takes its file instead.
  @Test func anUnnamedPackageFileAgentIsNamedByItsFile() {
    var package = file("x.md.agent")
    package.listedStamp = closed
    package.listedShort = "090000"
    let rows = AppModel.fileMailConversations(onDisk: [package], location: root)
    #expect(rows.first?.short == "docs/x.md")
  }

  /// An empty slug or path falls through to the next name, never a blank row.
  @Test func anEmptySlugOrPathFallsThrough() {
    var emptySlug = file("x.md.agent")
    emptySlug.listedSlug = ""
    let noPath = Conversation(id: "y.md.agent", lastActive: nil, lock: .free, about: .init(path: ""))
    let rows = AppModel.fileMailConversations(onDisk: [emptySlug, noPath], location: root)
    #expect(rows.map(\.short) == ["docs/x.md", "Agent"])
  }

  @Test func aFolderAgentIsNamedBySlugElsePackageElseAgent() {
    #expect(AppModel.mailDisplayName(slug: "coder", package: "coder.agent") == "coder")
    #expect(AppModel.mailDisplayName(slug: nil, package: "sub/coder-2.agent") == "coder-2")
    #expect(AppModel.mailDisplayName(slug: "", package: nil) == "Agent")
  }

  /// macs-11: a package file agent's id is its path; its row carries the listed stamp,
  /// short id and slug, so its address reads `a/notes`, never the path.
  @Test func aPackageFileAgentIsNamedByItsListedSlug() {
    var package = file("notes.md.agent")
    package.listedStamp = closed
    package.listedShort = "notes"
    package.listedSlug = "notes"
    let rows = AppModel.fileMailConversations(onDisk: [package], location: root)
    #expect(rows.first?.id == "notes.md.agent")
    #expect(rows.first?.stamp == closed)
    #expect(rows.first?.short == "notes")
    #expect(rows.first?.slug == "notes")
  }

  @Test func aStampASessionListsIsLeftOut() {
    let rows = AppModel.fileMailConversations(
      onDisk: [file("\(open)-notes"), file(closed)], location: root, except: [open])
    #expect(rows.map(\.stamp) == [closed])
  }

  @Test func aClosedFilesAgentIsARecipientOnlyWithMail() {
    let conversations = AppModel.fileMailConversations(onDisk: [file(closed)], location: root)
    let quiet = Microbox(path: root, address: "a")
    #expect(MailRecipients.rows(for: quiet, conversations: conversations).isEmpty)
    let waiting = Microbox(
      path: root, address: "a", inbox: 1,
      inboxMessages: [InboxMessage(id: "m1", toConversation: closed)])
    let rows = MailRecipients.rows(for: waiting, conversations: conversations)
    #expect(rows.map(\.stamp) == [closed])
    #expect(rows.first?.live == false)
    #expect(rows.first?.unread == 1)
  }

  /// The review of 103935: a live attached agent is a session and a listed file
  /// conversation too; it is one recipient, and live.
  @MainActor
  @Test func aLiveAttachedAgentIsOneRecipientAndLive() throws {
    let scratch = try ScratchDir()
    let microspace = try scratch.dir("ms")
    let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    model.openTestMacrospace(scratch.url.path, microspaces: [microspace.path])
    let id = MicroSpace(url: microspace).id
    let agent = try #require(model.store.addSession(to: id, selecting: false))
    model.store.recordConversation(agent.id, conversation: "notes", stamp: open)
    model.store.recordAttachedFile(agent.id, path: "docs/x.md")
    model.fileConversations[id] = [file("\(open)-notes")]
    let conversations = model.mailConversations().filter { $0.stamp == open }
    #expect(conversations.count == 1)
    #expect(conversations.first?.session != nil, "the session's entry, live")
    let waiting = Microbox(
      path: microspace.path, address: "a", inbox: 1,
      inboxMessages: [InboxMessage(id: "m1", toConversation: open)])
    let rows = MailRecipients.rows(for: waiting, conversations: model.mailConversations())
    #expect(rows.filter { $0.stamp == open }.count == 1)
    #expect(rows.first { $0.stamp == open }?.live == true)
  }
}
