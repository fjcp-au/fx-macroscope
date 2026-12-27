import Foundation
import Testing

@testable import fx_macroscope
import MacsModel

/// Archive (fx-agents-arch's `docs/2026-12-02-archive-done-agents-design.md`, macs-6; titled
/// as File › Archive since macs-15): below Move to Bin in the row menu, offered only for a
/// folder agent and only when the window's harness offers `archive-conversation`.
@MainActor
struct ArchiveAgentTests {
  let root = "/tmp/archive-agent-ms"
  let model: AppModel

  init() {
    model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    model.openTestMacrospace(
      root, microspaces: [root + "/a"],
      conversations: [
        root + "/a": [
          Conversation(
            id: "2026-12-01-090000+1100-done", lastActive: Date(timeIntervalSince1970: 1),
            lock: .free)
        ]
      ])
    model.setExpanded("a", true)
  }

  private var agent: Session.ID {
    let microspace = model.store.microspaces.first { $0.name == "a" }!.id
    return model.store.sessions(in: microspace)[0].id
  }

  @Test func itIsArchiveBelowMoveToBin() {
    #expect(AppModel.title(of: .archive) == "Archive", "no ellipsis: it asks nothing")
    #expect(AgentItem.archive.command == .archive)
    #expect(AgentItem.archive.group == .removing)
    #expect(RowCommand.moveToBin < RowCommand.archive)
    #expect(AgentItem.groups.last == [.delete, .archive])
  }

  /// The menu bar takes it through the agent items, not the several-row actions.
  @Test func itIsNoSeveralRowAction() {
    #expect(AgentItem.archive.selectionAction == nil)
    #expect(!AgentItem.archive.needsOneAgent)
  }

  /// The test's window has no harness, so nothing offers `archive-conversation`.
  @Test func itIsHiddenBeforeAHarnessThatOffersIt() {
    let subject = AgentSubject.session(agent)
    #expect(!model.offers(.archive, for: subject))
    #expect(!model.canDo(.archive, on: subject))
    let plan = model.rowMenuPlan(for: [.session(agent)])
    #expect(!plan.joined().contains { $0.command == .archive })
  }

  /// An inactive agent's row has nothing to say; a missing row neither.
  @Test func theNoteOnAnInactiveAgentIsEmpty() {
    #expect(model.archiveNote(forSession: agent) == "")
    #expect(model.archiveNote(forSession: UUID()) == "")
  }
}

/// Archive with a window harness that offers `archive-conversation`: which rows it
/// applies to, the request it sends, and what each answer does to the row.
@MainActor
struct ArchiveAgentHarnessTests {
  typealias FakeConnection = WindowHarnessTests.FakeConnection

  let root = URL(fileURLWithPath: "/tmp/macs-archive-agent-root")
  let path = "/tmp/macs-archive-agent-root/ms"
  let done = "2026-12-01-090000+1100-done"
  let stamp = "2026-12-01-090000+1100"
  private let made = Made()
  final class Made { var value: [FakeConnection] = [] }

  private var microspaceID: MicroSpace.ID { MicroSpace(url: URL(fileURLWithPath: path)).id }

  private static func hello(features: [String]) -> String {
    let list = features.map { "\"\($0)\"" }.joined(separator: ",")
    return
      #"{"type":"hello","protocol":1,"version":"1.1.0","kinds":["agent","mover","terminal","viewer","editor"],"root":"/tmp/macs-archive-agent-root","client":1,"features":[\#(list)]}"#
  }

  private func model(lock: Conversation.Lock = .free, more: [String] = []) async throws -> AppModel {
    let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    let made = self.made
    model.makeHarness = { root in
      WindowHarness(root: root) { _, deliver in
        let connection = FakeConnection(deliver: deliver)
        made.value.append(connection)
        return connection
      }
    }
    let conversation = Conversation(
      id: done, lastActive: Date(timeIntervalSince1970: 1), lock: lock)
    let others = more.map { Conversation(id: $0, lastActive: Date(timeIntervalSince1970: 2), lock: .free) }
    model.openTestMacrospace(
      root.path, microspaces: [path], conversations: [path: [conversation] + others])
    try #require(model.windowHarness).start()
    try #require(made.value.last).feed(Self.hello(features: ["archive-conversation"]))
    await settleMainQueue()
    return model
  }

  private func listedRow(_ model: AppModel) throws -> Session {
    try #require(model.store.sessions(in: microspaceID).first { $0.conversationID == done })
  }

  @Test func anInactiveAgentCanBeArchived() async throws {
    let model = try await model()
    let row = try listedRow(model)
    let subject = AgentSubject.session(row.id)
    #expect(model.offers(.archive, for: subject))
    #expect(model.canDo(.archive, on: subject))
    #expect(model.note(for: .archive, on: subject) == "")
    let item = AppModel.SidebarItem(kind: .session(row.id), depth: 0, id: "agent")
    let plan = model.rowMenuPlan(for: [.session(row.id)], row: item)
    #expect(plan.joined().contains { $0.command == .archive })
  }

  /// File › Archive (the menus redesign, 153440; was Agent › Archive Agent): the selected
  /// agent's row; greyed for any other row.
  @Test func fileArchiveActsOnTheSelectedAgentsRow() async throws {
    let model = try await model()
    model.setExpanded("ms", true)
    let agent = try #require(
      model.sidebarItems.first { if case .session = $0.kind { true } else { false } },
      "\(model.sidebarItems.map(\.id))")
    model.setSidebarSelection([agent.id])
    #expect(model.canArchiveSelection)
    #expect(model.archiveSelectionNote == nil)
    model.setSidebarSelection([AnyHashable("ms")])
    #expect(!model.canArchiveSelection, "a microspace's row")
    #expect(model.archiveSelectionNote == nil)
  }

  @Test func aRunningAgentIsGreyedWithStopItFirst() async throws {
    let model = try await model()
    let id = try #require(model.store.addSession(to: microspaceID, conversation: stamp)?.id)
    let subject = AgentSubject.session(id)
    #expect(model.offers(.archive, for: subject))
    #expect(!model.canDo(.archive, on: subject))
    #expect(model.note(for: .archive, on: subject) == AppModel.archiveRunningNote)
  }

  /// An agent that ended here (exited, or failed to start) is no longer running.
  @Test func anEndedAgentCanBeArchived() async throws {
    let model = try await model()
    let id = try #require(model.store.addSession(to: microspaceID, conversation: stamp)?.id)
    model.store.markExited(id, code: 0)
    let subject = AgentSubject.session(id)
    #expect(model.store.session(id)?.state.isLive == false)
    #expect(model.canDo(.archive, on: subject))
    #expect(model.note(for: .archive, on: subject) == "")
  }

  @Test func anAgentActiveElsewhereIsGreyedWithItsNote() async throws {
    let model = try await model(lock: .held(pid: 99999))
    let row = try listedRow(model)
    let subject = AgentSubject.session(row.id)
    #expect(row.activeElsewhere)
    #expect(model.offers(.archive, for: subject))
    #expect(!model.canDo(.archive, on: subject))
    #expect(model.note(for: .archive, on: subject) == AppModel.archiveElsewhereNote)
  }

  /// No question first: the request goes at once; a refusal is shown and the row stays;
  /// once archived, the row goes.
  @Test func theAnswerDecidesWhetherTheRowGoes() async throws {
    let model = try await model()
    let row = try listedRow(model)
    let c = try #require(made.value.last)
    model.archiveConversation(row.id)
    await settleMainQueue()
    let request = try #require(c.requests.last { $0["type"] as? String == "archive-conversation" })
    #expect(request["conversation"] as? String == stamp)
    #expect(request["location"] as? String == "ms")
    let req = try #require(request["req"] as? String)
    c.feed(#"{"type":"error","req":"\#(req)","message":"it is running"}"#)
    await settleMainQueue()
    #expect(model.alert?.message == "it is running")
    #expect(model.store.session(row.id) != nil)

    model.alert = nil
    model.archiveConversation(row.id)
    await settleMainQueue()
    let again = try #require(c.requests.last { $0["type"] as? String == "archive-conversation" })
    let req2 = try #require(again["req"] as? String)
    #expect(req2 != req)
    c.feed(
      #"{"type":"conversation-archived","req":"\#(req2)","location":"ms","conversation":"\#(stamp)","archived":"z_archive/\#(stamp)","mail_recipient_cleared":false}"#
    )
    await settleMainQueue()
    #expect(model.alert == nil)
    #expect(model.store.session(row.id) == nil)
  }

  // MARK: Move to Bin's refusals (084233)

  /// One agent's alert names it and the Bin.
  @Test func aRefusedMoveToTheBinNamesTheAgent() async throws {
    let model = try await model()
    let row = try listedRow(model)
    let c = try #require(made.value.last)
    model.askDeleteConversation(row.id)
    model.answerDelete(confirmed: true)
    await settleMainQueue()
    let request = try #require(c.requests.last { $0["type"] as? String == "delete-conversation" })
    let req = try #require(request["req"] as? String)
    c.feed(#"{"type":"error","req":"\#(req)","message":"it is running"}"#)
    await settleMainQueue()
    #expect(model.alert?.title == "Couldn\u{2019}t move \u{201C}\(row.title)\u{201D} to the Bin")
    #expect(model.alert?.message == "it is running")
    #expect(model.store.session(row.id) != nil)
  }

  /// Several agents' alert counts those that couldn't go, once the last has answered.
  @Test func refusedMovesOfSeveralAreCounted() async throws {
    let model = try await model(more: ["2026-12-01-091000+1100-two", "2026-12-01-092000+1100-three"])
    let rows = model.store.sessions(in: microspaceID).filter { $0.conversationID != nil }
    try #require(rows.count == 3)
    let c = try #require(made.value.last)
    model.askDeleteConversations(rows.map(\.id))
    model.answerDelete(confirmed: true)
    await settleMainQueue()
    let requests = c.requests.filter { $0["type"] as? String == "delete-conversation" }
    try #require(requests.count == 3)
    for (n, request) in requests.enumerated() {
      let req = try #require(request["req"] as? String)
      let stamp = try #require(request["conversation"] as? String)
      #expect(model.alert == nil, "no alert until the last answer")
      c.feed(
        n == 0
          ? #"{"type":"conversation-removed","req":"\#(req)","location":"ms","conversation":"\#(stamp)","mail_recipient_cleared":false}"#
          : #"{"type":"error","req":"\#(req)","message":"it is running"}"#)
      await settleMainQueue()
    }
    #expect(model.alert?.title == "Couldn\u{2019}t move 2 of 3 to the Bin")
    // The first went, but its answer named no Bin: the alert says so too (093940).
    #expect(model.alert?.message.contains("Removed for good, not to the Bin:") == true)
  }

  // MARK: Put Back only when the agent went to the Bin (093940)

  /// An answer that names the Bin: the row goes, and nothing more is said.
  @Test func aMoveToTheBinSaysNothingMore() async throws {
    let model = try await model()
    let row = try listedRow(model)
    let c = try #require(made.value.last)
    model.askDeleteConversation(row.id)
    model.answerDelete(confirmed: true)
    await settleMainQueue()
    let request = try #require(c.requests.last { $0["type"] as? String == "delete-conversation" })
    let req = try #require(request["req"] as? String)
    c.feed(
      #"{"type":"conversation-removed","req":"\#(req)","location":"ms","conversation":"\#(stamp)","mail_recipient_cleared":false,"bin":"/Users/x/.Trash/\#(stamp).agent"}"#
    )
    await settleMainQueue()
    #expect(model.alert == nil)
    #expect(model.store.session(row.id) == nil)
  }

  /// An answer with no Bin (an older MICA, or one that couldn't reach it): the row goes,
  /// and an alert says Put Back can't bring it back.
  @Test func aMoveThatMissedTheBinSaysRemovedForGood() async throws {
    let model = try await model()
    let row = try listedRow(model)
    let c = try #require(made.value.last)
    model.askDeleteConversation(row.id)
    model.answerDelete(confirmed: true)
    await settleMainQueue()
    let request = try #require(c.requests.last { $0["type"] as? String == "delete-conversation" })
    let req = try #require(request["req"] as? String)
    c.feed(
      #"{"type":"conversation-removed","req":"\#(req)","location":"ms","conversation":"\#(stamp)","mail_recipient_cleared":false}"#
    )
    await settleMainQueue()
    #expect(model.alert?.title == "\u{201C}\(row.title)\u{201D} was removed for good")
    #expect(
      model.alert?.message
        == "It didn\u{2019}t go to the Bin, so the Finder\u{2019}s Put Back can\u{2019}t bring it back.")
    #expect(model.store.session(row.id) == nil)
  }

  /// Several removed for good: counted, and listed as the question listed them.
  @Test func severalRemovedForGoodAreCountedAndListed() {
    let items: [DeleteConversationQuestion.Item] = [
      .init(subject: .stored(microspace: microspaceID, conversation: "a"), title: "manager"),
      .init(subject: .stored(microspace: microspaceID, conversation: "b"), title: "plan.md", kind: .file),
    ]
    #expect(DeleteConversationQuestion.forGoodAlert([]) == nil)
    let alert = DeleteConversationQuestion.forGoodAlert(items)
    #expect(alert?.title == "2 agents were removed for good")
    #expect(alert?.message.hasSuffix(SelectionQuestion.bullets(["manager", "the agent for \u{201C}plan.md\u{201D}"])) == true)
    #expect(
      DeleteConversationQuestion.forGoodAlert([items[1]])?.title
        == "The agent for \u{201C}plan.md\u{201D} was removed for good")
  }
}
