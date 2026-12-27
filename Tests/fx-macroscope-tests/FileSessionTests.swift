import AppKit
import Foundation
import MacroHarness
import MacsSharedCore
import MicroProtocol
import Testing
@testable import MacsEditor

@testable import fx_macroscope
import MacsModel

/// File sessions (v1.104.0, fx-agents-arch's stream D): the pane's split and its toggle,
/// the Bin and Rename with an editor open, a move keeping the buffer, and an orphan's row
/// and relinking. A file's view runs no agent of its own (103935): its attached agent's
/// tests are in `AttachedAgentTests` and `FileStartTests`. Over the same stand-in harness
/// connection as the editor's tests.
@MainActor
struct FileSessionTests {
  typealias FakeConnection = WindowHarnessTests.FakeConnection

  let root = URL(fileURLWithPath: "/tmp/macs-file-session-root")
  let path = "/tmp/macs-file-session-root/ms"
  private let made = Made()
  final class Made { var value: [FakeConnection] = [] }
  let factory = FakeSessionPaneFactory()
  let notifier = FakeAttentionNotifier()

  private var microspaceID: MicroSpace.ID { MicroSpace(url: URL(fileURLWithPath: path)).id }

  private func settle() async {
    await settleMainQueue()
  }

  /// An editor of `docs/notes.md`, shown, so its cursor is sent (`ownFileContext`). Named
  /// for where it was shown before macs-30; the side panel never shows an editor now, so it
  /// is in a column, unselected: selecting it would open a viewer of the file too.
  private func editorInSidePanel(_ model: AppModel) -> ViewerSession? {
    model.openEditor(path: "docs/notes.md", in: microspaceID)
  }

  private static func hello(features: [String] = [], version: String = "1.1.0") -> String {
    let list = features.map { "\"\($0)\"" }.joined(separator: ",")
    return
      #"{"type":"hello","protocol":1,"version":"\#(version)","kinds":["agent","mover","terminal","viewer","editor"],"root":"/tmp/macs-file-session-root","client":1,"features":[\#(list)]}"#
  }

  private func model(
    conversations: [Conversation] = [], features: [String] = [], version: String = "1.1.0"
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
    c.feed(Self.hello(features: features, version: version))
    await settle()
    return (model, c)
  }

  private func startedEditor(_ c: FakeConnection, session: String = "e1") async {
    let req =
      c.requests.last { $0["type"] as? String == "start" && $0["kind"] as? String == "editor" }?[
        "req"] as? String ?? "?"
    c.feed(
      #"{"type":"started","req":"\#(req)","session":"\#(session)","kind":"editor","location":"ms"}"#
    )
    await event(c, #"{"type":"editor-role","role":"writer"}"#, session: session)
    await event(c, #"{"type":"editor-state","state":"ok","rev":1,"saved_rev":1}"#, session: session)
    await event(
      c,
      ##"{"type":"editor-content","rev":1,"path":"docs/notes.md","media_type":"text/markdown","length":8,"size":8,"sha256":"aa","modified":"2026-11-12T23:40:00+11:00","chunk":0,"chunks":1,"data":"# Notes\n"}"##,
      session: session)
  }

  private func event(_ c: FakeConnection, _ payload: String, session: String = "e1") async {
    c.feed(#"{"type":"event","session":"\#(session)","payload":\#(payload)}"#)
    await settle()
  }

  private func summary(_ c: FakeConnection, _ fields: String, session: String = "e1") async {
    c.feed(
      #"{"type":"session-updated","session":"\#(session)","summary":{"path":"docs/notes.md","microspace":"ms","state":"ok"\#(fields)}}"#
    )
    await settle()
  }

  // MARK: The pane

  @Test func theSplitIsRememberedPerKindAndClamped() throws {
    let defaults = try #require(UserDefaults(suiteName: "FileSessionTests-\(UUID())"))
    let layout = FileSessionLayout(defaults: defaults)
    #expect(layout.fraction(.editor) == FileSessionLayout.defaultFraction)
    #expect(layout.isTranscriptShown(.editor), "shown, at first")
    layout.setFraction(0.3, for: .editor)
    layout.setFraction(0.99, for: .viewer)
    #expect(layout.fraction(.editor) == 0.3)
    #expect(layout.fraction(.viewer) == FileSessionLayout.maximumFraction, "clamped")
    let again = FileSessionLayout(defaults: defaults)
    #expect(again.fraction(.editor) == 0.3, "kept in the settings")
    #expect(again.fraction(.viewer) == FileSessionLayout.maximumFraction)
  }

  @Test func theToggleHidesAndShowsTheTranscriptPerKind() throws {
    let defaults = try #require(UserDefaults(suiteName: "FileSessionTests-\(UUID())"))
    let layout = FileSessionLayout(defaults: defaults)
    layout.toggleTranscript(.editor)
    #expect(!layout.isTranscriptShown(.editor))
    #expect(layout.isTranscriptShown(.viewer), "the other kind's is its own")
    #expect(!FileSessionLayout(defaults: defaults).isTranscriptShown(.editor), "remembered")
    layout.toggleTranscript(.editor)
    #expect(layout.isTranscriptShown(.editor))
    #expect(FileSessionLayout.menuTitle(shown: true) == "Hide Conversation")
    #expect(FileSessionLayout.menuTitle(shown: false) == "Show Conversation")
  }

  @Test func theViewMenuHoldsTheToggleWithNoKeyAndNoItemTakesControlCommandT() {
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    let owner = ViewMenuOwner(manager: manager)
    let item = owner.menu.everyItem.first {
      $0.action == #selector(ViewMenuOwner.toggleFileTranscript(_:))
    }
    #expect(item != nil)
    #expect(item?.keyEquivalent.isEmpty == true, "no key since 2 Dec (item 091434)")
    #expect(item.map { owner.validateMenuItem($0) } == false, "no file session shown")
    // ⌃⌘T is nobody's: not Hide Conversation's, and not Add to Favourites'.
    let bar = MainMenu.build(
      file: FileMenuOwner(manager: manager).menu, view: owner.menu, go: owner.goMenu,
      agent: AgentMenuOwner(manager: manager).menu)
    func items(_ menu: NSMenu) -> [NSMenuItem] {
      menu.items.flatMap { [$0] + ($0.submenu.map(items) ?? []) }
    }
    let taken = items(bar).filter {
      $0.keyEquivalent.lowercased() == "t"
        && $0.keyEquivalentModifierMask.intersection([.command, .shift, .option, .control])
          == [.command, .control]
    }
    #expect(taken.isEmpty)
  }

  @Test func theSplitsWidthsKeepBothSidesUsable() {
    let width = FileSessionLayout.viewWidth(fraction: 0.6, in: 1007, divider: 7)
    #expect(width == 600)
    #expect(
      FileSessionLayout.viewWidth(fraction: 0.25, in: 600, divider: 0)
        == FileSessionLayout.minimumWidth, "never narrower than the minimum")
    #expect(FileSessionLayout.fraction(dragTo: 503.5, in: 1007, divider: 7) == 0.5)
    #expect(
      FileSessionLayout.fraction(dragTo: 0, in: 1007, divider: 7)
        == FileSessionLayout.minimumFraction)
  }

  // MARK: Move to Bin with an editor open (arch's review of the Explorer menu, 17 Nov)

  private var notesURL: URL { URL(fileURLWithPath: path).appendingPathComponent("docs/notes.md") }

  /// The editor's save has failed: edits wait, the case that must ask before a bin.
  private func failSave(_ c: FakeConnection) async {
    await event(c, #"{"type":"editor-state","state":"save-failed","rev":1,"saved_rev":1}"#)
  }

  @Test func theBinTakesTheFileBeforeItsCleanEditorCloses() async throws {
    let (model, c) = try await model()
    _ = try #require(editorInSidePanel(model))
    await settle()
    await startedEditor(c)
    var openAtTheBin: Int?
    await model.moveToBin(notesURL, trash: { _ in openAtTheBin = model.viewers.count })
    #expect(model.alert == nil, "nothing unsaved: no refusal")
    #expect(openAtTheBin == 1, "the Bin first, the editor still open")
    #expect(model.viewers.isEmpty, "then it closes")
  }

  @Test func unsavedEditsRefuseTheBinAndNothingMovesOrCloses() async throws {
    let (model, c) = try await model()
    _ = try #require(editorInSidePanel(model))
    await settle()
    await startedEditor(c)
    await failSave(c)
    var binned: [URL] = []
    #expect(await !model.moveToBin(notesURL, trash: { binned.append($0) }))
    #expect(binned.isEmpty, "the Bin was never asked")
    #expect(model.viewers.count == 1, "the editor stays open")
    let alert = try #require(model.alert)
    #expect(alert.title.contains("notes.md"))
    #expect(alert.message.contains("Save or close it first"))
  }

  @Test func aBinThatRefusesLeavesTheEditorOpenWithTheAlert() async throws {
    struct Refused: Error {}
    let (model, c) = try await model()
    _ = try #require(editorInSidePanel(model))
    await settle()
    await startedEditor(c)
    #expect(await !model.moveToBin(notesURL, trash: { _ in throw Refused() }))
    #expect(model.alert != nil)
    #expect(model.viewers.count == 1)
  }

  @Test func aFolderWithAnUnsavedEditorInsideRefusesTheBinToo() async throws {
    let (model, c) = try await model()
    _ = try #require(editorInSidePanel(model))
    await settle()
    await startedEditor(c)
    await failSave(c)
    var binned: [URL] = []
    let docs = notesURL.deletingLastPathComponent()
    #expect(await !model.moveToBin(docs, trash: { binned.append($0) }))
    #expect(binned.isEmpty)
    #expect(model.viewers.count == 1)
  }

  // MARK: Rename with an editor open (review of macs-3)

  @Test func unsavedEditsRefuseTheRenameAsTheBinDoes() async throws {
    let (model, c) = try await model()
    _ = try #require(editorInSidePanel(model))
    await settle()
    await startedEditor(c)
    await failSave(c)
    var moved = false
    #expect(model.renameItem(at: notesURL, to: "renamed.md", move: { _, _ in moved = true }) == nil)
    #expect(!moved)
    #expect(try #require(model.alert).message.contains("unsaved changes"))
    #expect(model.viewers.count == 1, "the editor stays open")
  }

  @Test func anOpenEditorRefusesTheRename() async throws {
    let (model, c) = try await model()
    _ = try #require(editorInSidePanel(model))
    await settle()
    await startedEditor(c)
    var moved = false
    #expect(model.renameItem(at: notesURL, to: "renamed.md", move: { _, _ in moved = true }) == nil)
    #expect(!moved, "the editor would save to the old path")
    #expect(try #require(model.alert).message.contains("open in a viewer or editor"))
  }

  @Test func aFolderWithAnEditorInsideRefusesTheRename() async throws {
    let (model, c) = try await model()
    _ = try #require(editorInSidePanel(model))
    await settle()
    await startedEditor(c)
    #expect(model.renameRefusal(of: notesURL.deletingLastPathComponent(), to: "papers") != nil)
  }

  /// What a Bin call that is waiting on a stop was given, for the tests below.
  @MainActor private final class Binned { var urls: [URL] = [] }

  /// Edits not yet saved (the file's revision ahead of the saved one): the editor's quiet dot.
  private func editsWait(_ c: FakeConnection) async {
    await event(
      c,
      #"{"type":"editor-changes","rev":2,"base_rev":1,"changes":[{"from":0,"to":0,"text":"x"}],"origin":"disk"}"#
    )
  }

  private func stopRequested(_ c: FakeConnection) -> Bool {
    c.requests.contains {
      $0["type"] as? String == "stop" && $0["session"] as? String == "e1"
    }
  }

  @Test func anEditorWithEditsWaitingIsStoppedAndWaitedForBeforeTheBin() async throws {
    let (model, c) = try await model()
    _ = try #require(editorInSidePanel(model))
    await settle()
    await startedEditor(c)
    await editsWait(c)
    #expect(model.unsavedEditors(at: notesURL).count == 1)
    let binned = Binned()
    let url = notesURL
    let bin = Task { await model.moveToBin(url, trash: { binned.urls.append($0) }) }
    await settle()
    #expect(
      stopRequested(c),
      "the editor is stopped at once (the stop saves its edits), not asked about other watchers (macs-28)")
    #expect(binned.urls.isEmpty, "the Bin waits for the stop to finish")
    #expect(model.alert == nil)
    #expect(await !model.moveToBin(url, trash: { binned.urls.append($0) }), "chosen again: nothing")
    #expect(model.alert == nil, "no alert for the second choice")
    #expect(c.requests.filter { $0["type"] as? String == "stop" }.count == 1)
    // The stop saves, then the session ends: now the file goes.
    await event(c, #"{"type":"editor-state","state":"ok","rev":2,"saved_rev":2}"#)
    c.feed(#"{"type":"session-ended","session":"e1","reason":"stopped","code":0}"#)
    await settle()
    #expect(await bin.value)
    #expect(binned.urls == [url])
    #expect(model.viewers.isEmpty)
    #expect(model.alert == nil)
  }

  @Test func aStopWhoseSaveFailsRefusesTheBinWithTheReason() async throws {
    let (model, c) = try await model()
    _ = try #require(editorInSidePanel(model))
    await settle()
    await startedEditor(c)
    await editsWait(c)
    let binned = Binned()
    let url = notesURL
    let bin = Task { await model.moveToBin(url, trash: { binned.urls.append($0) }) }
    await settle()
    #expect(stopRequested(c))
    await event(
      c,
      #"{"type":"editor-state","state":"save-failed","rev":2,"saved_rev":1,"detail":{"message":"No space left on the disk."}}"#
    )
    c.feed(#"{"type":"session-ended","session":"e1","reason":"stopped","code":0}"#)
    await settle()
    #expect(await !bin.value)
    #expect(binned.urls.isEmpty, "the Bin was never asked")
    let alert = try #require(model.alert)
    #expect(alert.title.contains("Couldn't save"))
    #expect(alert.message.contains("No space left on the disk."))
  }

  @Test func aCleanEditorIsNotStoppedBeforeTheBin() async throws {
    let (model, c) = try await model()
    _ = try #require(editorInSidePanel(model))
    await settle()
    await startedEditor(c)
    var stoppedAtTheBin: Bool?
    await model.moveToBin(notesURL, trash: { _ in stoppedAtTheBin = self.stopRequested(c) })
    #expect(stoppedAtTheBin == false, "nothing waits to be saved: the Bin first, as before")
  }

  @Test func theViewsFramesAndMICAsAreToldApart() {
    func isView(_ payload: String) -> Bool { SessionFrame(payload: payload).isViewFrame }
    #expect(isView(#"{"type":"editor-changes"}"#))
    #expect(isView(#"{"type":"viewer-state"}"#))
    #expect(!isView(#"{"type":"prompt"}"#))
    #expect(!isView(#"{"type":"diagnostic","text":"x"}"#))
    #expect(!isView("not json"))
  }

  // MARK: Following a move

  @Test func aRetargetKeepsTheBufferAndMovesTheRow() async throws {
    let (model, c) = try await model()
    let editor = try #require(editorInSidePanel(model))
    await settle()
    await startedEditor(c)
    let document = try #require(editor.editor)
    #expect(document.edit([EditorChange(from: 8, to: 8, text: "unsaved")]))
    await event(
      c,
      #"{"type":"editor-retargeted","from":"docs/notes.md","path":"archive/plans.md","rev":1}"#)
    #expect(editor.path == "archive/plans.md")
    #expect(editor.name == "plans.md", "the title follows")
    #expect(editor.folder == "archive")
    #expect(editor.handle.path == "archive/plans.md")
    #expect(document.text == "# Notes\nunsaved", "the buffer, unsaved edit and all")
    #expect(model.viewers.count == 1, "the same session, not a new one")
    // A viewer's move comes by the summary's path (`file-moved`).
    await summary(c, "")
    #expect(editor.path == "docs/notes.md", "the summary's path is followed too")
  }

  // MARK: Undo

  @Test func aConversationEditIsOneUndoGroup() throws {
    let document = EditorDocument(prefix: "t")
    var sent: [EditorInput] = []
    document.send = { sent.append($0) }
    for line in [
      #"{"type":"editor-state","state":"ok","rev":1,"saved_rev":1}"#,
      #"{"type":"editor-role","role":"writer"}"#,
      #"{"type":"editor-content","rev":1,"path":"a.txt","media_type":"text/plain","size":12,"sha256":"s","modified":"m","chunk":0,"chunks":1,"data":"hello, world"}"#,
    ] {
      document.take(try #require(EditorEvent(line: line)))
    }
    let peers = EditorPeers()
    let (scroll, textView) = EditorTextBuilder.make()
    scroll.frame = NSRect(x: 0, y: 0, width: 400, height: 160)
    let coordinator = EditorTextComponent.Coordinator(document: document, peers: peers)
    coordinator.attach(textView)
    textView.setEditable(true)
    let (scroll2, other) = EditorTextBuilder.make()
    scroll2.frame = scroll.frame
    EditorTextComponent.Coordinator(document: document, peers: peers).attach(other)
    document.take(
      try #require(
        EditorEvent(
          line:
            #"{"type":"editor-changes","rev":2,"base_rev":1,"changes":[{"from":0,"to":5,"text":"Goodbye"},{"from":9,"to":9,"text":"cruel "}],"origin":"conversation"}"#
        )))
    #expect(textView.plainText == "Goodbye, cruel world")
    #expect(other.plainText == "Goodbye, cruel world", "every view")
    let undo = try #require(coordinator.undo)
    #expect(undo.canUndo, "the history is kept, and takes it")
    #expect(undo.undoActionName == EditorTextComponent.Coordinator.conversationEditName)
    #expect(undo.undoMenuItemTitle == "Undo Conversation Edit")
    undo.undo()
    #expect(textView.plainText == "hello, world", "both changes, in one ⌘Z")
    #expect(other.plainText == "hello, world")
    #expect(document.text == "hello, world")
    #expect(
      sent.contains { if case .edit = $0 { true } else { false } },
      "the undo goes up as the writer's own edit")
  }

  // MARK: Orphans

  private func orphanConversation() -> Conversation {
    Conversation(
      id: "2026-11-13-100000+1100", lastActive: .now, lock: .free,
      about: Conversation.About(path: "docs/gone.md", orphaned: true))
  }

  @Test func anOrphanHasARowNotASession() async throws {
    let (model, _) = try await model(conversations: [
      orphanConversation(),
      Conversation(
        id: "2026-11-13-110000+1100", lastActive: .now, lock: .free,
        about: Conversation.About(path: "docs/notes.md")),
      Conversation(id: "2026-11-13-120000+1100", lastActive: .now, lock: .free),
    ])
    model.refreshConversations()
    let sessions = model.store.sessions.filter { $0.microspaceID == microspaceID }
    #expect(sessions.count == 1, "only the folder's conversation is a session row")
    #expect(
      model.fileConversation(path: "docs/notes.md", in: microspaceID)?.id
        == "2026-11-13-110000+1100")
    #expect(model.fileConversation(path: "docs/gone.md", in: microspaceID) == nil, "orphaned")
    let orphans = model.orphans(in: microspaceID, folder: "docs")
    #expect(orphans.map(\.name) == ["gone.md"])
    #expect(
      model.orphans(in: microspaceID, folder: nil).map(\.name) == ["gone.md"],
      "its folder isn't on disk: under the microspace")
    let orphan = try #require(orphans.first)
    #expect(FileOrphan(dragText: orphan.dragText) == orphan, "dragged, it's itself")
    #expect(FileOrphan(dragText: "docs/notes.md") == nil, "other text dropped isn't one")
    model.selectOrphan(orphan)
    #expect(model.sidebarSelection == AnyHashable(orphan))
    let pane = model.orphanPane(orphan)
    #expect(pane.composerNote != nil, "readable, not startable")
    #expect(!pane.transcript.isRunning)
  }

  @Test func anOrphanRelinksAndAFileWithOneAsksWhichToKeep() async throws {
    let (model, c) = try await model(conversations: [
      orphanConversation(),
      Conversation(
        id: "2026-11-13-110000+1100", lastActive: .now, lock: .free,
        about: Conversation.About(path: "docs/notes.md")),
    ])
    model.refreshConversations()
    let orphan = try #require(model.orphans(in: microspaceID, folder: "docs").first)
    let ms = URL(fileURLWithPath: path)
    // A file with a conversation of its own: which to keep?
    model.relink(orphan, to: ms.appendingPathComponent("docs/notes.md"))
    await settle()
    let question = try #require(model.relinkQuestion)
    #expect(question.existing == "2026-11-13-110000+1100")
    #expect(!c.requests.contains { $0["type"] as? String == "relink" }, "nothing yet")
    model.answerRelink(keepingOrphan: true)
    await settle()
    let replacing = try #require(c.requests.last { $0["type"] as? String == "relink" })
    #expect(replacing["replace"] as? Bool == true)
    #expect(replacing["path"] as? String == "docs/notes.md")
    #expect(replacing["conversation"] as? String == "2026-11-13-100000+1100")
    #expect(replacing["location"] as? String == "ms")
    // A file with none: relinked at once.
    model.selectOrphan(orphan)
    model.relink(orphan, to: ms.appendingPathComponent("docs/plans.md"))
    await settle()
    #expect(model.relinkQuestion == nil)
    let relink = try #require(c.requests.last { $0["type"] as? String == "relink" })
    #expect(relink["replace"] == nil)
    let req = try #require(relink["req"] as? String)
    c.feed(
      #"{"type":"relinked","req":"\#(req)","conversation":"2026-11-13-100000+1100","location":"ms","path":"docs/plans.md"}"#
    )
    await settle()
    #expect(model.macroWindow.selectedOrphan == nil, "its row goes")
    #expect(model.alert == nil)
  }

  @Test func deletingAConversationAsksThenSendsAndDropsTheRow() async throws {
    let id = "2026-11-13-120000+1100"
    let (model, c) = try await model(conversations: [
      Conversation(id: id, lastActive: .now, lock: .free)
    ])
    model.refreshConversations()
    let row = try #require(model.store.sessions(in: microspaceID).first { $0.conversationID == id })
    model.askDeleteConversation(row.id)
    #expect(model.deleteQuestion?.subject == .session(row.id))
    model.answerDelete(confirmed: false)
    #expect(model.deleteQuestion == nil)
    #expect(!c.requests.contains { $0["type"] as? String == "delete-conversation" }, "Cancel sends nothing")
    model.askDeleteConversation(row.id)
    model.answerDelete(confirmed: true)
    await settle()
    let request = try #require(c.requests.last { $0["type"] as? String == "delete-conversation" })
    #expect(request["conversation"] as? String == id)
    #expect(request["location"] as? String == "ms")
    let req = try #require(request["req"] as? String)
    // A refusal is shown, and the row stays.
    c.feed(#"{"type":"error","req":"\#(req)","message":"held by another harness"}"#)
    await settle()
    #expect(model.alert?.message == "held by another harness")
    #expect(model.store.session(row.id) != nil)
    // Done: the row goes.
    model.alert = nil
    model.askDeleteConversation(row.id)
    model.answerDelete(confirmed: true)
    await settle()
    let again = try #require(c.requests.last { $0["type"] as? String == "delete-conversation" })
    let req2 = try #require(again["req"] as? String)
    c.feed(
      #"{"type":"conversation-removed","req":"\#(req2)","location":"ms","conversation":"\#(id)","mail_recipient_cleared":false,"bin":"/Users/x/.Trash/\#(id).agent"}"#)
    await settle()
    #expect(model.alert == nil)
    #expect(model.store.session(row.id) == nil)
  }

  // MARK: Reattaching a lost package (001946)

  /// A lost package agent of `docs/gone.md`, as the harness lists it.
  private var lostPackage: FileOrphan {
    FileOrphan(
      microspaceID: microspaceID, conversation: "docs/gone.md.agent", path: "docs/gone.md",
      package: "docs/gone.md.agent", stamp: "2026-11-13-100000+1100")
  }

  @Test func aLostPackageReattachesAtOnceAndARefusalKeepsTheHarnesssWords() async throws {
    let (model, c) = try await model(
      conversations: [
        Conversation(
          id: "2026-11-13-110000+1100", lastActive: .now, lock: .free,
          about: Conversation.About(path: "docs/notes.md"))
      ], version: "1.156.0")
    model.refreshConversations()
    let ms = URL(fileURLWithPath: path)
    // A file with an agent: no question; the harness refuses it, with its reason.
    model.relink(lostPackage, to: ms.appendingPathComponent("docs/notes.md"))
    await settle()
    #expect(model.relinkQuestion == nil, "a lost package asks nothing")
    let first = try #require(c.requests.last { $0["type"] as? String == "relink" })
    #expect(first["replace"] == nil, "replace: false")
    #expect(first["conversation"] as? String == "2026-11-13-100000+1100", "by its stamp")
    #expect(first["path"] as? String == "docs/notes.md")
    let req = try #require(first["req"] as? String)
    c.feed(
      #"{"type":"error","req":"\#(req)","message":"docs/notes.md already has an agent","reason":"file-has-conversation"}"#
    )
    await settle()
    #expect(model.alert?.title == "Couldn’t attach “gone.md”")
    #expect(model.alert?.message == "docs/notes.md already has an agent")
    // A file with none: moved, and the row goes.
    model.alert = nil
    model.selectOrphan(lostPackage)
    #expect(model.macroWindow.selectedOrphan == lostPackage)
    model.relink(lostPackage, to: ms.appendingPathComponent("docs/plans.md"))
    await settle()
    let second = try #require(c.requests.last { $0["type"] as? String == "relink" })
    let req2 = try #require(second["req"] as? String)
    #expect(req2 != req)
    c.feed(
      #"{"type":"relinked","req":"\#(req2)","conversation":"2026-11-13-100000+1100","location":"ms","path":"docs/plans.md"}"#
    )
    await settle()
    #expect(model.macroWindow.selectedOrphan == nil, "its row goes")
    #expect(model.alert == nil)
  }

  /// No harness is told apart as too old by its build any more (item 105914): an old build
  /// number still offers Attach…, sends the drop's `relink`, and paces.
  @Test func anOldBuildNumberStillReattachesAndPaces() async throws {
    let (model, c) = try await model(version: "1.150.0")
    #expect(model.canDo(.attachToFile, onDormant: .lost(lostPackage)), "the menu's Attach… is offered")
    model.relink(lostPackage, to: URL(fileURLWithPath: path).appendingPathComponent("docs/plans.md"))
    await settle()
    #expect(model.alert == nil)
    #expect(c.requests.contains { $0["type"] as? String == "relink" })
    #expect(model.pacerPane().state == .noFigures, "no figures yet, never Needs a newer fx-macroharness")
    #expect(model.pacerMark == .off)
  }

  @Test func aRelinkToAnotherMicrospacesFileIsRefused() async throws {
    let (model, c) = try await model(conversations: [orphanConversation()])
    model.refreshConversations()
    let orphan = try #require(model.orphans(in: microspaceID, folder: "docs").first)
    model.relink(orphan, to: URL(fileURLWithPath: "/elsewhere/a.md"))
    await settle()
    #expect(model.alert?.title == "Couldn’t relink “gone.md”")
    #expect(!c.requests.contains { $0["type"] as? String == "relink" })
    // A lost package's refusal is an attach's.
    model.alert = nil
    model.relink(lostPackage, to: URL(fileURLWithPath: "/elsewhere/a.md"))
    #expect(model.alert?.title == "Couldn’t attach “gone.md”")
  }

  // MARK: Attach and Detach on a lost agent (macs-15)

  @Test func aLostAgentsAttachSendsAttachAgentByItsStamp() async throws {
    let (model, c) = try await model(features: ["attach-agent"])
    model.selectOrphan(lostPackage)
    model.relink(lostPackage, to: URL(fileURLWithPath: path).appendingPathComponent("docs/plans.md"))
    await settle()
    #expect(!c.requests.contains { $0["type"] as? String == "relink" }, "no old relink")
    let sent = try #require(c.requests.last { $0["type"] as? String == "attach-agent" })
    #expect(sent["agent"] as? String == "2026-11-13-100000+1100", "by its stamp")
    #expect(sent["location"] as? String == "ms")
    #expect(sent["path"] as? String == "docs/plans.md")
    let req = try #require(sent["req"] as? String)
    c.feed(
      #"{"type":"agent-attached","req":"\#(req)","agent":"2026-11-13-100000+1100","path":"docs/plans.md","package":"docs/plans.md.agent"}"#
    )
    await settle()
    #expect(model.macroWindow.selectedOrphan == nil, "its pane goes")
    #expect(model.alert == nil)
  }

  @Test func aLostAgentsDetachSendsDetachAgentAndItsPaneGoes() async throws {
    let (model, c) = try await model(features: ["attach-agent"])
    model.selectOrphan(lostPackage)
    model.detach(lostPackage)
    await settle()
    let sent = try #require(c.requests.last { $0["type"] as? String == "detach-agent" })
    #expect(sent["agent"] as? String == "2026-11-13-100000+1100")
    #expect(sent["location"] as? String == "ms")
    let req = try #require(sent["req"] as? String)
    c.feed(
      #"{"type":"agent-detached","req":"\#(req)","agent":"2026-11-13-100000+1100","package":"Untitled 1.agent"}"#
    )
    await settle()
    #expect(model.macroWindow.selectedOrphan == nil, "it is a folder agent now")
    #expect(model.alert == nil)
  }

  @Test func aRefusedDetachShowsTheHarnesssWords() async throws {
    let (model, c) = try await model(features: ["attach-agent"])
    model.selectOrphan(lostPackage)
    model.detach(lostPackage)
    await settle()
    let sent = try #require(c.requests.last { $0["type"] as? String == "detach-agent" })
    let req = try #require(sent["req"] as? String)
    c.feed(
      #"{"type":"error","req":"\#(req)","message":"the agent is mid-turn","reason":"agent-busy"}"#
    )
    await settle()
    #expect(model.alert?.title == "Couldn’t detach “gone.md”")
    #expect(model.alert?.message == "the agent is mid-turn")
    #expect(model.macroWindow.selectedOrphan == lostPackage, "nothing changed")
  }

  /// macs-15: an attached agent's Detach, through the menus' `perform`, sends
  /// `detach-agent` by the agent's stamp (103935: the file's agent is a session's).
  @Test func detachOnAnAttachedAgentSendsDetachAgentByItsStamp() async throws {
    let stamp = "2026-11-14-020000+1100"
    let (model, c) = try await model(features: ["attach-agent"])
    let agent = try #require(
      model.store.addSession(
        to: microspaceID, kind: .microAgent, conversation: stamp, selecting: false))
    model.store.recordAttachedFile(agent.id, path: "docs/notes.md")
    let subject = AgentSubject.session(agent.id)
    #expect(model.canDetach(subject))
    #expect(model.canDo(.detach, on: subject))
    model.perform(.detach, on: subject)
    await settle()
    let detach = try #require(c.requests.last { $0["type"] as? String == "detach-agent" })
    #expect(detach["agent"] as? String == stamp)
  }

  /// macs-15: a greyed Attach to File… says why.
  @Test func greyedAttachToFileSaysWhy() async throws {
    let (model, _) = try await model()
    let agent = try #require(
      model.store.addSession(
        to: microspaceID, kind: .microAgent, conversation: "2026-11-14-020000+1100",
        selecting: false))
    #expect(
      model.attachNote(for: .attachToFile, on: .session(agent.id))
        == AppModel.needsAttachHarnessNote)
  }

  // MARK: A closed file's agent, and a lost one, on their rows (macs-41)

  /// A closed `docs/notes.md`'s agent row, its conversation listed by the harness.
  private func closedFileAgentRow(_ model: AppModel) throws -> AppModel.SidebarItem {
    model.refreshConversations()
    let place = try #require(
      model.fileAgentPlace(
        fileKey: "docs/notes.md", microspaceID: microspaceID, path: "docs/notes.md",
        url: URL(fileURLWithPath: path).appendingPathComponent("docs/notes.md")))
    #expect(place.viewer == nil, "nothing open: the file is closed")
    return AppModel.SidebarItem(kind: .fileAgent(place), depth: 1, id: place.id)
  }

  private static let closedAgent = Conversation(
    id: "2026-11-14-020000+1100", lastActive: .now, lock: .free,
    about: Conversation.About(path: "docs/notes.md"))

  @Test func aClosedFilesAgentRowAttachesAndDetaches() async throws {
    let (model, c) = try await model(conversations: [Self.closedAgent], features: ["attach-agent"])
    let row = try closedFileAgentRow(model)
    let entries = Self.agentItems(model.rowMenuPlan(for: [model.target(of: row)], row: row))
    #expect(
      Set(entries.map(\.command)) == [AgentItem.start.command, .attachToFile, .detach, .moveToBin])
    #expect(entries.map(\.title).contains(AppModel.title(of: .attachToFile)))
    let detach = try #require(entries.first { $0.command == .detach })
    #expect(detach.disabledReason == nil)
    model.perform(detach)
    await settle()
    let sent = try #require(c.requests.last { $0["type"] as? String == "detach-agent" })
    #expect(sent["agent"] as? String == "2026-11-14-020000+1100")
    #expect(sent["location"] as? String == "ms")
  }

  /// Start and Move to Bin need no harness feature (103935: Start is a plain agent start).
  @Test func aClosedFilesAgentRowOffersStartAndMoveToBinWithoutHarnessFeatures() async throws {
    let (model, _) = try await model(conversations: [Self.closedAgent])
    let row = try closedFileAgentRow(model)
    let entries = Self.agentItems(model.rowMenuPlan(for: [model.target(of: row)], row: row))
    #expect(Set(entries.map(\.command)) == [AgentItem.start.command, .moveToBin])
  }

  // MARK: A closed file's agent row's Start and Archive (macs-2)

  /// macs-2, 103935: a closed file's agent row offers Start; it opens the file and resumes
  /// the agent at once, as the file's Start box would, its box pending until it attaches.
  @Test func aClosedFilesAgentRowStartsItsAgent() async throws {
    let stamp = "2026-11-14-020000+1100"
    let (model, c) = try await model(conversations: [Self.closedAgent], features: ["attach-agent"])
    let row = try closedFileAgentRow(model)
    let entries = Self.agentItems(model.rowMenuPlan(for: [model.target(of: row)], row: row))
    let start = try #require(entries.first { $0.command == AgentItem.start.command })
    #expect(start.disabledReason == nil)
    model.perform(start)
    await settle()
    #expect(
      c.requests.contains { $0["type"] as? String == "start" && $0["kind"] as? String == "viewer" },
      "the file opens")
    let viewer = try #require(model.viewers.first { $0.path == "docs/notes.md" })
    #expect(viewer.startPending)
    #expect(model.fileStartBox(of: viewer).note == FileStartBox.pendingNote)
    let agents = model.store.sessions(in: microspaceID).filter { $0.stamp == stamp }
    #expect(agents.count == 1, "the file's agent is resumed")
  }

  /// macs-2 (macs/reviewer's M2): another app holds the agent, so nothing that would take it
  /// from under that app is offered.
  @Test func aClosedFilesAgentHeldElsewhereOffersNoStartBinOrArchive() async throws {
    let held = Conversation(
      id: "2026-11-14-020000+1100", lastActive: .now, lock: .held(pid: 99999),
      about: Conversation.About(path: "docs/notes.md"))
    let (model, _) = try await model(
      conversations: [held], features: ["restart-agent", "archive-conversation"])
    let row = try closedFileAgentRow(model)
    let commands = Self.agentItems(model.rowMenuPlan(for: [model.target(of: row)], row: row))
      .map(\.command)
    #expect(!commands.contains(AgentItem.start.command))
    #expect(!commands.contains(.moveToBin))
    #expect(!commands.contains(AgentItem.archive.command))
    #expect(!model.canArchiveRow(row.kind), "File › Archive is greyed too")
  }

  @Test func aClosedFilesAgentRowArchivesButNeverRenames() async throws {
    let (model, c) = try await model(
      conversations: [Self.closedAgent], features: ["rename-conversation", "archive-conversation"])
    let row = try closedFileAgentRow(model)
    let entries = Self.agentItems(model.rowMenuPlan(for: [model.target(of: row)], row: row))
    let commands = Set(entries.map(\.command))
    #expect(!commands.contains(.rename), "a file's agent is named by its file")
    #expect(model.renameStartName(for: row) == nil)
    #expect(commands.contains(AgentItem.archive.command))
    model.perform(try #require(entries.first { $0.command == AgentItem.archive.command }))
    await settle()
    let archive = try #require(
      c.requests.last { $0["type"] as? String == "archive-conversation" })
    #expect(archive["conversation"] as? String == "2026-11-14-020000+1100")
  }

  /// File › Archive (153440) acts where the row's Archive does: a closed file's agent.
  @Test func fileArchiveArchivesAClosedFilesAgent() async throws {
    let (model, c) = try await model(
      conversations: [Self.closedAgent], features: ["archive-conversation"])
    let row = try closedFileAgentRow(model)
    #expect(model.canArchiveRow(row.kind))
    model.archiveRow(row.kind)
    await settle()
    let archive = try #require(
      c.requests.last { $0["type"] as? String == "archive-conversation" })
    #expect(archive["conversation"] as? String == "2026-11-14-020000+1100")
  }

  /// macs-2 (leadarch): while its agent runs attached, a file's agent row is that agent's:
  /// Detach, Start and the rest act on its folder session.
  @Test func anAttachedAgentsFileRowActsOnItsSession() async throws {
    let (model, _) = try await model(conversations: [Self.closedAgent], features: ["attach-agent"])
    let agent = try #require(
      model.store.addSession(
        to: microspaceID, kind: .microAgent, conversation: "2026-11-14-020000+1100",
        selecting: false))
    model.store.recordAttachedFile(agent.id, path: "docs/notes.md")
    let row = try closedFileAgentRow(model)
    #expect(model.rowAgentSubject(of: row.kind) == .session(agent.id))
    let plan = model.rowMenuPlan(for: [model.target(of: row)], row: row)
    #expect(Self.agentItems(plan).isEmpty, "its items are the session's, not the closed file's")
    let detach = try #require(plan.joined().first { $0.command == .detach })
    #expect(detach.disabledReason == nil, "Detach, the file closed")
  }

  /// macs/reviewer's B1: an attached agent's package is a file agent's, which the harness
  /// won't rename, so Rename is greyed with the file agent's note.
  @Test func anAttachedAgentIsNotRenamed() async throws {
    let (model, _) = try await model(features: ["rename-conversation"])
    let agent = try #require(
      model.store.addSession(
        to: microspaceID, kind: .microAgent, conversation: "2026-11-14-020000+1100",
        selecting: false))
    #expect(model.canRenameSession(agent.id), "a folder agent renames")
    model.store.recordAttachedFile(agent.id, path: "docs/notes.md")
    #expect(!model.canRenameSession(agent.id))
    #expect(model.renameNote(forSession: agent.id) == AppModel.renameFileNote)
  }

  /// A plan's agent items (its folder's New Folder and New Text File aside).
  private static func agentItems(_ plan: [[RowMenuEntry]]) -> [RowMenuEntry] {
    plan.joined().filter { if case .dormantAgent = $0.run { true } else { false } }
  }

  @Test func aLostAgentsRowHasItsPanesItemsAndNothingThatNeedsTheFile() async throws {
    let (model, c) = try await model(features: ["attach-agent"])
    let row = AppModel.SidebarItem(kind: .orphan(lostPackage), depth: 1, id: lostPackage)
    let plan = model.rowMenuPlan(for: [model.target(of: row)], row: row)
    let entries = Array(plan.joined())
    #expect(Set(entries.map(\.command)) == [.attachToFile, .detach, .moveToBin])
    #expect(plan.first?.map(\.command) == [.attachToFile, .detach], "Attach and Detach at the top")
    #expect(entries.allSatisfy { $0.disabledReason == nil })
    model.selectOrphan(lostPackage)
    model.perform(try #require(entries.first { $0.command == .detach }))
    await settle()
    let sent = try #require(c.requests.last { $0["type"] as? String == "detach-agent" })
    #expect(sent["agent"] as? String == "2026-11-13-100000+1100")
  }

  @Test func anOldStoreOrphansRowGetsNoAgentItems() async throws {
    let (model, _) = try await model(features: ["attach-agent"])
    let orphan = FileOrphan(
      microspaceID: microspaceID, conversation: "2026-11-13-100000+1100", path: "docs/gone.md")
    let row = AppModel.SidebarItem(kind: .orphan(orphan), depth: 1, id: orphan)
    #expect(model.rowMenuPlan(for: [model.target(of: row)], row: row).isEmpty)
  }
}
