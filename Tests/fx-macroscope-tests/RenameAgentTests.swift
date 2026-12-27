import AppKit
import Foundation
import MacroHarness
import MacsSharedCore
import MicroProtocol
import Testing

@testable import fx_macroscope
import MacsModel

/// Rename… on an agent row (fx-agents-arch's `docs/plans/2026-11-22-rename-agent-design.md`;
/// inline since macs-38, item 101959): MICA's slug rule, the menu item's enabling by the
/// harness's `rename-conversation` feature, Return and the menus starting the list's field
/// with the slug, and the field's Return over the stand-in harness connection: a renamed
/// row keeping its id and the selection, and the notes and refusals as alerts.
@MainActor
struct RenameAgentTests {
  typealias FakeConnection = WindowHarnessTests.FakeConnection

  let root = URL(fileURLWithPath: "/tmp/macs-rename-agent-root")
  let path = "/tmp/macs-rename-agent-root/ms"
  let stamp = "2026-11-22-120000+1100"
  private let made = Made()
  final class Made { var value: [FakeConnection] = [] }
  let factory = FakeSessionPaneFactory()
  let notifier = FakeAttentionNotifier()

  private var microspaceID: MicroSpace.ID { MicroSpace(url: URL(fileURLWithPath: path)).id }

  private static func hello(features: [String]) -> String {
    let list = features.map { "\"\($0)\"" }.joined(separator: ",")
    return
      #"{"type":"hello","protocol":1,"version":"1.1.0","kinds":["agent","mover","terminal","viewer","editor"],"root":"/tmp/macs-rename-agent-root","client":1,"features":[\#(list)]}"#
  }

  private func model(
    conversations: [Conversation], features: [String] = ["rename-conversation"],
    naming: ConversationNaming = ConversationNaming(name: nil, starter: nil, role: nil),
    mailAddress: String? = "code"
  ) async throws -> (AppModel, FakeConnection) {
    let model = AppModel(factory: factory, validate: { .success($0) }, notifier: notifier)
    let made = self.made
    model.makeHarness = { root in
      WindowHarness(root: root) { _, deliver in
        let connection = FakeConnection(deliver: deliver)
        made.value.append(connection)
        return connection
      }
    }
    model.openTestMacrospace(root.path, microspaces: [path], conversations: [path: conversations])
    model.readNaming = { _, _ in naming }
    model.readMailAddress = { _ in mailAddress }
    try #require(model.windowHarness).start()
    let c = try #require(made.value.last)
    c.feed(Self.hello(features: features))
    await settleMainQueue()
    model.refreshConversations()
    return (model, c)
  }

  private func row(_ model: AppModel) throws -> Session {
    try #require(model.store.sessions(in: microspaceID).first { $0.conversationID != nil })
  }

  /// The agent's row as the list has it.
  private func item(_ model: AppModel) throws -> AppModel.SidebarItem {
    let id = AnyHashable(try row(model).id)
    return AppModel.SidebarItem(kind: .session(try row(model).id), depth: 1, id: id)
  }

  private func renameRequest(_ c: FakeConnection) throws -> [String: Any] {
    try #require(c.requests.last { $0["type"] as? String == "rename-conversation" })
  }

  /// Types `name` into the agent row's field and presses Return; returns the request's id.
  private func commit(_ name: String, in model: AppModel, _ c: FakeConnection) async throws -> String {
    let item = try item(model)
    #expect(model.beginRename(item))
    model.commitRename(item, to: name)
    await settleMainQueue()
    #expect(model.renamingRowID == nil, "the field closes")
    return try #require(try renameRequest(c)["req"] as? String)
  }

  private func renamed(_ old: String, to new: String, req: String, pending: Bool = false) -> String {
    #"{"type":"conversation-renamed","req":"\#(req)","location":"ms","conversation":"\#(old)","renamed":"\#(new)","stamp":"\#(stamp)"\#(pending ? #","pending":true"# : "")}"#
  }

  // MARK: The rules

  @Test func theSlugFollowsMICAsRule() {
    #expect(AgentName.slug("Code Reviewer") == "code-reviewer")
    #expect(AgentName.slug("  --Tester 2--  ") == "tester-2")
    #expect(AgentName.slug("Café 2") == "caf-2")
    #expect(AgentName.slug("a__b..c") == "a-b-c")
    #expect(AgentName.slug("!!!") == "")
    #expect(AgentName.slug("") == "")
  }

  @Test func anAgentWithARoleOrAStarterIsAddressed() {
    #expect(!ConversationNaming(name: "x", starter: nil, role: nil).isAddressed)
    #expect(!ConversationNaming(name: nil, starter: "", role: "").isAddressed)
    #expect(ConversationNaming(name: nil, starter: "arch/2026-11-22-1", role: nil).isAddressed)
    #expect(ConversationNaming(name: nil, starter: nil, role: "review").isAddressed)
  }

  // MARK: The menu item

  @Test func renameIsOfferedOnlyWhereTheHarnessOffersIt() async throws {
    let (without, _) = try await model(
      conversations: [Conversation(id: stamp, lastActive: .now, lock: .free)], features: [])
    #expect(without.renameStartName(for: try item(without)) == nil)
    #expect(!without.beginRename(try item(without)), "no field where the harness can't rename")
    let (with, _) = try await model(
      conversations: [Conversation(id: stamp, lastActive: .now, lock: .free)])
    #expect(with.renameStartName(for: try item(with)) != nil)
  }

  /// The row hides Rename… where it can't act; File › Rename… greys it, saying why (macs-15).
  @Test func fileRenameSaysWhyAnAgentCantBeRenamed() async throws {
    let (without, _) = try await model(
      conversations: [Conversation(id: stamp, lastActive: .now, lock: .free)], features: [])
    let id = try row(without).id
    without.setExpanded(without.treeKeys(down: try row(without)), true)
    without.setSidebarSelection([AnyHashable(id)])
    #expect(without.selectedRenameItem == nil)
    #expect(without.selectedRenameNote == AppModel.renameNote)
    let (with, _) = try await model(
      conversations: [Conversation(id: stamp, lastActive: .now, lock: .free)])
    let renamable = try row(with).id
    with.setExpanded(with.treeKeys(down: try row(with)), true)
    with.setSidebarSelection([AnyHashable(renamable)])
    #expect(with.selectedRenameNote == nil)
  }

  // MARK: Starting the field

  /// Return on a selected agent row in the list starts its name's field, as on a file.
  @Test func returnOnAnAgentRowStartsTheField() async throws {
    let (model, _) = try await model(
      conversations: [Conversation(id: "\(stamp)-old-name", lastActive: .now, lock: .free)])
    let manager = WindowManager(notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    let list = ListNavigatorController(model: model, manager: manager)
    _ = list.view
    model.setExpanded(model.treeKeys(down: try row(model)), true)
    let id = try row(model).id
    model.setSidebarSelection([AnyHashable(id)])
    list.refresh()
    let enter = try #require(
      NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
        context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false,
        keyCode: 36))
    #expect(list.handleKey(enter), "Return is the list's")
    // The list's next pass opens the field; a field it couldn't open would end the rename.
    list.refresh()
    #expect(model.renamingRowID == AnyHashable(id), "the agent's row edits its name")
    let outline = list.outline
    let row = try #require(
      (0..<outline.numberOfRows).first { (outline.item(atRow: $0) as? ListNode)?.item.id == AnyHashable(id) })
    let column = outline.column(withIdentifier: ListNameCell.identifier)
    let cell = try #require(outline.view(atColumn: column, row: row, makeIfNecessary: false) as? ListNameCell)
    let field = try #require(cell.textField)
    #expect(field.isEditable, "the name cell's field is open")
    #expect(field.stringValue == "old-name", "it holds the slug")
  }

  /// The field holds the slug alone, not the name `meta.json` gave it.
  @Test func theFieldStartsWithTheSlug() async throws {
    let (model, _) = try await model(
      conversations: [Conversation(id: "\(stamp)-old-name", lastActive: .now, lock: .free)],
      naming: ConversationNaming(name: "Old Name", starter: nil, role: nil))
    #expect(model.renameStartName(for: try item(model)) == "old-name")
  }

  /// The row menu's Rename… starts the field, and so does File › Rename… on a selected
  /// agent row: no sheet (macs-15: the Agent menu has none). A row in a collapsed microspace is shown
  /// first, so its field can open.
  @Test func theMenusStartTheSameField() async throws {
    let (model, _) = try await model(
      conversations: [Conversation(id: "\(stamp)-old", lastActive: .now, lock: .free)])
    let id = try row(model).id
    let keys = model.treeKeys(down: try row(model))
    #expect(!keys.isEmpty)
    model.setExpanded(keys, false)
    let plan = model.rowMenuPlan(for: [.session(id)], row: try item(model))
    let entry = try #require(plan.joined().first { $0.command == .rename })
    model.perform(entry)
    #expect(model.renamingRowID == AnyHashable(id))
    #expect(keys.allSatisfy { model.isExpanded($0) }, "the rows above it open")
    model.cancelRename()
    model.setExpanded(model.treeKeys(down: try row(model)), true)
    model.setSidebarSelection([AnyHashable(id)])
    #expect(model.selectedRenameItem?.id == AnyHashable(id))
  }

  // MARK: Return

  @Test func aRenamedRowKeepsItsIdAndTheSelection() async throws {
    let (model, c) = try await model(
      conversations: [Conversation(id: "\(stamp)-old", lastActive: .now, lock: .free)])
    let before = try row(model)
    model.select(before.id)
    let req = try await commit("New One", in: model, c)
    let request = try renameRequest(c)
    #expect(request["conversation"] as? String == stamp, "named by stamp")
    #expect(request["location"] as? String == "ms")
    #expect(request["name"] as? String == "New One")
    // The disk now lists the renamed conversation, under the same stamp.
    let renamed = "\(stamp)-new-one"
    model.listConversations = { _ in [Conversation(id: renamed, lastActive: .now, lock: .free)] }
    c.feed(self.renamed("\(stamp)-old", to: renamed, req: req))
    await settleMainQueue()
    #expect(model.alert == nil, "nothing to say")
    let after = try row(model)
    #expect(after.id == before.id, "the same row")
    #expect(after.conversationID == renamed)
    #expect(model.store.selectedSessionID == before.id, "still selected")
    #expect(model.store.sessions(in: microspaceID).filter { $0.conversationID != nil }.count == 1)
  }

  @Test func anAddressedAgentIsToldItsOldAddressStops() async throws {
    let (model, c) = try await model(
      conversations: [Conversation(id: "\(stamp)-old-name", lastActive: .now, lock: .free)],
      naming: ConversationNaming(name: nil, starter: "arch/2026-11-21-1", role: "review"))
    let req = try await commit("new", in: model, c)
    c.feed(renamed("\(stamp)-old-name", to: "\(stamp)-new", req: req))
    await settleMainQueue()
    #expect(model.alert?.message.contains("code/old-name") == true)
  }

  @Test func withNoMailAddressThereIsNoNote() async throws {
    let (model, c) = try await model(
      conversations: [Conversation(id: "\(stamp)-old", lastActive: .now, lock: .free)],
      naming: ConversationNaming(starter: "arch/2026-11-21-1", role: "review"), mailAddress: nil)
    let req = try await commit("new", in: model, c)
    c.feed(renamed("\(stamp)-old", to: "\(stamp)-new", req: req))
    await settleMainQueue()
    #expect(model.alert == nil, "nobody mails it there")
  }

  @Test func aMidTurnRenameShowsTheNote() async throws {
    let (model, c) = try await model(
      conversations: [Conversation(id: "\(stamp)-old", lastActive: .now, lock: .free)])
    let req = try await commit("Later On", in: model, c)
    c.feed(renamed("\(stamp)-old", to: "\(stamp)-later-on", req: req, pending: true))
    await settleMainQueue()
    #expect(model.alert?.title == AppModel.renamePendingNote)
    #expect(model.alert?.message.contains("takes the name later-on ") == true, "the slug it ends up with")
  }

  @Test func aRefusalIsAnAlertAndTheOldNameStays() async throws {
    let (model, c) = try await model(
      conversations: [Conversation(id: "\(stamp)-old", lastActive: .now, lock: .free)])
    let req = try await commit("taken", in: model, c)
    c.feed(#"{"type":"error","req":"\#(req)","message":"name already taken"}"#)
    await settleMainQueue()
    #expect(model.alert?.title.contains("renamed") == true)
    #expect(model.alert?.message == "name already taken")
    #expect(try row(model).conversationID == "\(stamp)-old")
  }

  @Test func theSameSlugOrAnEmptyFieldAsksNothing() async throws {
    let (model, c) = try await model(
      conversations: [Conversation(id: "\(stamp)-old", lastActive: .now, lock: .free)])
    let item = try item(model)
    for name in ["old", " Old ", "", "  "] {
      #expect(model.beginRename(item))
      model.commitRename(item, to: name)
      #expect(model.renamingRowID == nil)
    }
    await settleMainQueue()
    #expect(!c.requests.contains { $0["type"] as? String == "rename-conversation" })
    #expect(model.alert == nil)
  }

  @Test func aNameWithNothingToSlugIsRefusedHere() async throws {
    let (model, c) = try await model(
      conversations: [Conversation(id: "\(stamp)-old", lastActive: .now, lock: .free)])
    let item = try item(model)
    #expect(model.beginRename(item))
    model.commitRename(item, to: "!!!")
    await settleMainQueue()
    #expect(!c.requests.contains { $0["type"] as? String == "rename-conversation" })
    #expect(model.alert?.title.contains("renamed") == true)
  }

  // MARK: A new agent opens its field when the listing brings its row (142506)

  @Test func aNewAgentOpensItsNameFieldWhenItsNodeArrives() async throws {
    let (model, _) = try await model(conversations: [])
    let id = try #require(model.newSession(in: microspaceID))
    model.store.recordConversation(id, conversation: "100000", stamp: stamp)
    model.store.recordPackage(id, package: "new-agent.agent", notice: nil)
    model.openNameFieldOfNewAgents()
    #expect(model.renamingRowID == nil, "no run, so no node names it: no row to put a field in")
    // The stand-in tree (`FakeNavTree`) sends the node once the run is named.
    model.store.attachHarnessRun(id, Session.HarnessRun(session: "S1", status: .starting))
    model.openNameFieldOfNewAgents()
    #expect(model.renamingRowID == AnyHashable(id), "the listing brought the row: it asks for a name")
    model.renamingRowID = nil
    model.openNameFieldOfNewAgents()
    #expect(model.renamingRowID == nil, "asked once")
  }

  /// Where the harness offers no rename, the node's arrival still ends the wait: the agent's
  /// ordinary exit later is no failed start (reviewer G2, 142506).
  @Test func aNewAgentNotOfferedRenameLeavesTheWaitWhenItsNodeArrives() async throws {
    let (model, _) = try await model(conversations: [], features: [])
    let id = try #require(model.newSession(in: microspaceID))
    let pane = try #require(factory.made.last)
    model.store.recordConversation(id, conversation: "100000", stamp: stamp)
    model.store.recordPackage(id, package: "new-agent.agent", notice: nil)
    model.store.attachHarnessRun(id, Session.HarnessRun(session: "S1", status: .starting))
    model.openNameFieldOfNewAgents()
    #expect(model.renamingRowID == nil, "no rename offered: no field")
    #expect(!model.newAgentsAwaitingRow.contains(id), "the node came: it is listed")
    pane.onEvent?(.exited(code: 0))
    #expect(model.alert == nil, "an ordinary exit, hours later, is no failed start")
  }

  /// A stop is the user's, not a failed start (reviewer G3, 142506).
  @Test func aNewAgentTheUserStopsBeforeItsNodeShowsNoAlert() async throws {
    let (model, _) = try await model(conversations: [])
    let id = try #require(model.newSession(in: microspaceID))
    let pane = try #require(factory.made.last)
    model.stopSession(id, confirm: { _ in true })
    pane.onEvent?(.exited(code: nil))
    #expect(model.alert == nil)
    #expect(!model.newAgentsAwaitingRow.contains(id))
  }
}
