import Foundation
import MacroHarness
import MicroProtocol
import Testing

@testable import fx_macroscope
import MacsModel

/// Turning a folder session into a file session (fx-agents-arch's `file-sessions-design.md`,
/// "adopt a file"; the wire is fx-microprotocol's `docs/file-sessions.md`, "Relinking a folder
/// conversation"): the refusal's reason, who the menus offer, the one `relink` frame both
/// entry points send, and a refusal changing nothing. Over the same stand-in harness
/// connection as the file sessions' tests.
@MainActor
struct AdoptFileTests {
  typealias FakeConnection = WindowHarnessTests.FakeConnection

  let root = URL(fileURLWithPath: "/tmp/macs-adopt-file-root")
  let path = "/tmp/macs-adopt-file-root/ms"
  let conversation = "2026-11-16-090000+1100"
  private let made = Made()
  final class Made { var value: [FakeConnection] = [] }
  let factory = FakeSessionPaneFactory()
  let notifier = FakeAttentionNotifier()

  private var microspaceID: MicroSpace.ID { MicroSpace(url: URL(fileURLWithPath: path)).id }
  private var ms: URL { URL(fileURLWithPath: path) }

  private func settle() async {
    await settleMainQueue()
  }

  private func model(
    conversations: [Conversation] = [], features: [String] = []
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
    try #require(model.windowHarness).start()
    let c = try #require(made.value.last)
    let list = features.map { "\"\($0)\"" }.joined(separator: ",")
    c.feed(
      #"{"type":"hello","protocol":1,"version":"1.1.0","kinds":["agent","mover","terminal","viewer","editor"],"root":"/tmp/macs-adopt-file-root","client":1,"features":[\#(list)]}"#
    )
    await settle()
    return (model, c)
  }

  /// A folder session running on `conversation`.
  private func folderSession(_ model: AppModel, conversation: String? = nil) throws -> Session {
    try #require(
      model.store.addSession(
        to: microspaceID, kind: .microAgent, conversation: conversation ?? self.conversation,
        selecting: false))
  }

  private func relinks(_ c: FakeConnection) -> [[String: Any]] {
    c.requests.filter { $0["type"] as? String == "relink" }
  }

  private func sent(_ c: FakeConnection, _ type: String) -> [[String: Any]] {
    c.requests.filter { $0["type"] as? String == type }
  }

  // MARK: The refusal's reason

  @Test func aRefusalsReasonIsKnownOnlyWhenItIsOneOfTheWireOnes() {
    // The fixture's refusals: each reason, none (an older harness), and one not yet invented.
    let reasons = [
      "file-has-conversation", "replace-not-for-folder", "outside-microspace", "not-a-file",
      "held-elsewhere", "already-a-file-conversation", "not-found",
    ]
    #expect(reasons == RelinkReason.allCases.map(\.rawValue))
    for reason in reasons {
      #expect(RelinkRefusal(message: "m", reason: reason).known?.rawValue == reason)
    }
    #expect(RelinkRefusal(message: "words only").known == nil, "an older harness")
    #expect(RelinkRefusal(message: "m", reason: "a-new-reason").known == nil, "ignored")
    #expect(RelinkRefusal(message: "words only").message == "words only")
  }

  // MARK: Who the menus offer

  @Test func onlyAnOpenFolderSessionOnAConversationCanBeAdoptedInto() async throws {
    let (model, _) = try await model(conversations: [
      Conversation(id: "2026-11-12-080000+1100", lastActive: .now, lock: .free)
    ])
    model.refreshConversations()
    #expect(model.adoptableSessions(in: microspaceID).isEmpty, "a conversation's row is inactive")
    let session = try folderSession(model)
    _ = try #require(model.store.addSession(to: microspaceID, kind: .microAgent, selecting: false))
    #expect(
      model.adoptableSessions(in: microspaceID).map(\.id) == [session.id],
      "not a session MICA hasn't named a conversation for")
    #expect(model.canTurnIntoFileSession(session.id))
    // A file's row offers the sessions of its own microspace.
    #expect(model.adoptTargets(for: ms.appendingPathComponent("docs/a.md")).map(\.id) == [session.id])
    #expect(
      model.adoptTargets(for: URL(fileURLWithPath: "/elsewhere/a.md")).isEmpty,
      "a file outside every microspace has none: the item greys out")
    model.store.markInactive(session.id)
    #expect(model.canTurnIntoFileSession(session.id), "a stopped conversation is linked at once")
    #expect(
      model.adoptTargets(for: ms.appendingPathComponent("docs/a.md")).isEmpty,
      "the file's submenu offers running sessions only")
  }

  @Test func aStoppedConversationsRowOffersTurnIntoFileSession() async throws {
    let (model, _) = try await model(conversations: [
      Conversation(id: conversation, lastActive: .now, lock: .free)
    ])
    model.refreshConversations()
    let row = try #require(
      model.store.sessions(in: microspaceID).first { $0.conversationID == conversation })
    #expect(row.state == .inactive)
    #expect(model.canTurnIntoFileSession(row.id))
    model.windowHarness = nil
    #expect(!model.canTurnIntoFileSession(row.id), "no harness to relink")
  }

  @Test func theItemsNeedTheWindowsHarnessAndAFolderSession() async throws {
    let (model, _) = try await model()
    let session = try folderSession(model)
    model.windowHarness = nil
    #expect(!model.canTurnIntoFileSession(session.id), "no harness to relink")
    #expect(model.adoptTargets(for: ms.appendingPathComponent("docs/a.md")).isEmpty)
  }

  // MARK: The relink

  @Test func adoptingAFileSendsOneRelinkWithNoReplaceAndSelectsItsSessionWhenRelinked() async throws {
    let (model, c) = try await model()
    let session = try folderSession(model)
    model.adopt(ms.appendingPathComponent("docs/plans.md"), into: session.id)
    await settle()
    let sent = relinks(c)
    #expect(sent.count == 1)
    let relink = try #require(sent.last)
    #expect(relink["conversation"] as? String == conversation)
    #expect(relink["location"] as? String == "ms")
    #expect(relink["path"] as? String == "docs/plans.md")
    #expect(relink["replace"] == nil, "a folder conversation never replaces a file's own")
    #expect(model.alert == nil)
    let req = try #require(relink["req"] as? String)
    c.feed(
      #"{"type":"relinked","req":"\#(req)","conversation":"\#(conversation)","location":"ms","path":"docs/plans.md"}"#
    )
    await settle()
    #expect(model.alert == nil)
    #expect(
      model.adoptedFile == FilePlace(microspaceID: microspaceID, path: "docs/plans.md"),
      "its session is selected when it shows up")
  }

  @Test func relinkingAStoppedConversationOpensTheFilesSessionItself() async throws {
    let (model, c) = try await model(conversations: [
      Conversation(id: conversation, lastActive: .now, lock: .free)
    ])
    model.refreshConversations()
    let row = try #require(
      model.store.sessions(in: microspaceID).first { $0.conversationID == conversation })
    func fileStarts() -> [[String: Any]] {
      c.requests.filter {
        $0["type"] as? String == "start"
          && ["editor", "viewer"].contains($0["kind"] as? String ?? "")
      }
    }
    #expect(fileStarts().isEmpty)
    model.adopt(ms.appendingPathComponent("docs/plans.md"), into: row.id)
    await settle()
    #expect(relinks(c).count == 1)
    #expect(fileStarts().isEmpty, "nothing opens until the harness has linked it")
    let req = try #require(relinks(c).last?["req"] as? String)
    c.feed(
      #"{"type":"relinked","req":"\#(req)","conversation":"\#(conversation)","location":"ms","path":"docs/plans.md"}"#
    )
    await settle()
    #expect(model.alert == nil)
    #expect(model.adoptedFile == nil, "the harness opened nothing to wait for: this window opens it")
    #expect(fileStarts().count == 1, "as a click on the file would")
  }

  @Test func aRefusalShowsItsMessageAndChangesNothing() async throws {
    let (model, c) = try await model()
    let session = try folderSession(model)
    model.adopt(ms.appendingPathComponent("docs/plans.md"), into: session.id)
    await settle()
    let req = try #require(relinks(c).last?["req"] as? String)
    c.feed(
      #"{"type":"error","req":"\#(req)","message":"docs/plans.md is not a file","reason":"not-a-file"}"#
    )
    await settle()
    #expect(model.alert?.message == "docs/plans.md is not a file")
    #expect(model.alert?.opensSession == nil)
    #expect(model.adoptedFile == nil)
    #expect(model.store.session(session.id) != nil, "the folder session carries on")
    // An older harness: words only.
    model.alert = nil
    model.adopt(ms.appendingPathComponent("docs/other.md"), into: session.id)
    await settle()
    let again = try #require(relinks(c).last?["req"] as? String)
    c.feed(#"{"type":"error","req":"\#(again)","message":"an older harness: words only"}"#)
    await settle()
    #expect(model.alert?.message == "an older harness: words only")
  }

  @Test func aFileWithAConversationIsRefusedBeforeAnythingIsSentWithOpenItsSession() async throws {
    let (model, c) = try await model(conversations: [
      Conversation(
        id: "2026-11-12-101500+1100", lastActive: .now, lock: .free,
        about: Conversation.About(path: "docs/taken.md"))
    ])
    model.refreshConversations()
    let session = try folderSession(model)
    model.adopt(ms.appendingPathComponent("docs/taken.md"), into: session.id)
    await settle()
    #expect(relinks(c).isEmpty, "nothing sent")
    #expect(model.alert?.opensSession == FilePlace(microspaceID: microspaceID, path: "docs/taken.md"))
    #expect(model.alert?.message.contains("docs/taken.md") == true)
    #expect(model.adoptedFile == nil)
  }

  /// The race: the file had no conversation when `adopt` checked, and the harness refuses with
  /// `file-has-conversation` (scopekit 6.0.0 carries the `reason` through); the alert is the
  /// pre-check's, with Open Its Agent.
  @Test func theHarnessRefusingAFileWithAConversationOffersItsSessionAsThePreCheckDoes() async throws {
    let (model, c) = try await model()
    let session = try folderSession(model)
    model.adopt(ms.appendingPathComponent("docs/raced.md"), into: session.id)
    await settle()
    let req = try #require(relinks(c).last?["req"] as? String)
    #expect(model.alert == nil, "the pre-check saw no conversation, so it was sent")
    c.feed(
      #"{"type":"error","req":"\#(req)","message":"docs/raced.md has a conversation already","reason":"file-has-conversation"}"#
    )
    await settle()
    #expect(model.alert?.message == "docs/raced.md has a conversation already")
    #expect(
      model.alert?.opensSession == FilePlace(microspaceID: microspaceID, path: "docs/raced.md"))
    #expect(model.adoptedFile == nil)
    #expect(model.store.session(session.id) != nil, "the folder session carries on")
  }

  @Test func theHarnessReasonForAFileWithAConversationOffersItsSession() {
    let file = FilePlace(microspaceID: "ms", path: "docs/taken.md")
    #expect(RelinkRefusal(message: "m", reason: "file-has-conversation").known == .fileHasConversation)
    // The alert carries the file only for that reason (`showAdoptRefusal`).
    let offers = AppAlert(title: "t", message: "m", opensSession: file)
    #expect(offers.opensSession == file)
    #expect(AppAlert(title: "t", message: "m").opensSession == nil)
  }

  @Test func aFileOutsideTheSessionsMicrospaceOrASessionWithNoConversationSendsNothing() async throws {
    let (model, c) = try await model()
    let session = try folderSession(model)
    model.adopt(URL(fileURLWithPath: "/elsewhere/a.md"), into: session.id)
    await settle()
    #expect(model.alert != nil)
    #expect(relinks(c).isEmpty)
    model.alert = nil
    let bare = try #require(model.store.addSession(to: microspaceID, kind: .microAgent, selecting: false))
    model.adopt(ms.appendingPathComponent("docs/plans.md"), into: bare.id)
    await settle()
    #expect(model.alert?.message.contains("no conversation yet") == true)
    #expect(relinks(c).isEmpty)
  }

  // MARK: Attach and Detach (macs-15)

  @Test func aHarnessWithAttachAgentGetsAttachAgentByTheStamp() async throws {
    let (model, c) = try await model(features: ["attach-agent"])
    let session = try folderSession(model)
    #expect(model.canAttachToFile(.session(session.id)))
    model.adopt(ms.appendingPathComponent("docs/plans.md"), into: session.id)
    await settle()
    #expect(relinks(c).isEmpty, "no old relink")
    let attach = try #require(sent(c, "attach-agent").last)
    #expect(attach["agent"] as? String == conversation, "by its stamp")
    #expect(attach["location"] as? String == "ms")
    #expect(attach["path"] as? String == "docs/plans.md")
    let req = try #require(attach["req"] as? String)
    c.feed(
      #"{"type":"agent-attached","req":"\#(req)","agent":"\#(conversation)","path":"docs/plans.md","package":"docs/plans.md.agent"}"#
    )
    await settle()
    #expect(model.alert == nil)
  }

  /// 103321: the harness's answer goes to the window that asked, even when another is the
  /// active one by then: its switch is set, and the other window's is not.
  @Test func attachSetsTheSwitchInTheWindowThatAskedNotTheActiveOne() async throws {
    let (model, c) = try await model(features: ["attach-agent"])
    let session = try folderSession(model)
    let one = model.macroWindow
    let two = model.addWindow()
    model.adopt(ms.appendingPathComponent("docs/plans.md"), into: session.id)
    await settle()
    model.activate(two)  // the user moved on before the harness answered
    let req = try #require(sent(c, "attach-agent").last?["req"] as? String)
    c.feed(
      #"{"type":"agent-attached","req":"\#(req)","agent":"\#(conversation)","path":"docs/plans.md","package":"docs/plans.md.agent"}"#
    )
    await settle()
    let file = FilePlace(microspaceID: microspaceID, path: "docs/plans.md")
    #expect(one.agentShownFiles == [file], "the asking window shows the agent")
    #expect(two.agentShownFiles.isEmpty, "the active one does not")
    #expect(model.macroWindow === two, "and the answer did not move the active window")
  }

  @Test func aFileWithAnAgentOffersDetachItAndAttach() async throws {
    let (model, c) = try await model(features: ["attach-agent"])
    let session = try folderSession(model)
    model.adopt(ms.appendingPathComponent("docs/taken.md"), into: session.id)
    await settle()
    let req = try #require(sent(c, "attach-agent").last?["req"] as? String)
    c.feed(
      #"{"type":"error","req":"\#(req)","message":"docs/taken.md has an agent","reason":"file-has-agent","file_agent":"2026-11-10-080000+1100"}"#
    )
    await settle()
    #expect(model.alert?.message == "docs/taken.md has an agent")
    let retry = try #require(model.alert?.detachesFirst)
    #expect(retry.fileAgent == "2026-11-10-080000+1100")
    // Detach It and Attach: the file's agent is detached first, then this one attached.
    model.alert = nil
    model.detachThenAttach(retry)
    await settle()
    let detach = try #require(sent(c, "detach-agent").last)
    #expect(detach["agent"] as? String == "2026-11-10-080000+1100")
    #expect(sent(c, "attach-agent").count == 1, "the attach waits for the detach")
    let detachReq = try #require(detach["req"] as? String)
    c.feed(
      #"{"type":"agent-detached","req":"\#(detachReq)","agent":"2026-11-10-080000+1100","package":"Untitled 1.agent"}"#
    )
    await settle()
    let again = try #require(sent(c, "attach-agent").last)
    #expect(sent(c, "attach-agent").count == 2)
    #expect(again["agent"] as? String == conversation)
    #expect(again["path"] as? String == "docs/taken.md")
  }

  /// D4: a mid-turn agent is refused until it is idle; the harness's words are shown, and
  /// nothing tries again.
  @Test func aBusyAgentsRefusalShowsTheHarnesssWords() async throws {
    let (model, c) = try await model(features: ["attach-agent"])
    let session = try folderSession(model)
    model.adopt(ms.appendingPathComponent("docs/plans.md"), into: session.id)
    await settle()
    let req = try #require(sent(c, "attach-agent").last?["req"] as? String)
    c.feed(
      #"{"type":"error","req":"\#(req)","message":"the agent is mid-turn","reason":"agent-busy"}"#
    )
    await settle()
    #expect(model.alert?.message == "the agent is mid-turn")
    #expect(model.alert?.detachesFirst == nil)
    #expect(sent(c, "attach-agent").count == 1, "no retry")
  }

  @Test func detachIsGreyedOutOnAFolderAgentAndBeforeAHarnessThatOffersIt() async throws {
    let (model, _) = try await model()
    let session = try folderSession(model)
    #expect(!model.offersAttach)
    #expect(!model.canDetach(.session(session.id)))
    #expect(model.attachNote(for: .detach, on: .session(session.id)) == AppModel.notAttachedNote)
    #expect(model.canAttachToFile(.session(session.id)), "the old relink still takes a folder agent")
  }
}
