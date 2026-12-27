import EditorCore
import AppKit
import Foundation
import MacroHarness
import MacsSharedCore
import MicroProtocol
import Testing
@testable import MacsEditor

@testable import fx_macroscope
import MacsModel

/// Editor sessions in a window (fx-agents-arch's `editor-sessions-design.md`), over a
/// stand-in harness connection fed the editor fixture's frames: each opening route, the
/// row and its marks, a reader's read-only view and Take Over, the merge's choices and
/// Done, closing with a merge waiting, and an agent's editor joining.
@MainActor
struct EditorSessionTests {
  typealias FakeConnection = WindowHarnessTests.FakeConnection

  let root = URL(fileURLWithPath: "/tmp/macs-editor-root")
  let path = "/tmp/macs-editor-root/ms"
  private let made = Made()
  final class Made { var value: [FakeConnection] = [] }
  let factory = FakeSessionPaneFactory()
  let notifier = FakeAttentionNotifier()

  private var microspaceID: MicroSpace.ID { MicroSpace(url: URL(fileURLWithPath: path)).id }

  private func settle() async {
    await settleMainQueue()
  }

  private static func hello(_ kinds: String) -> String {
    #"{"type":"hello","protocol":1,"version":"1.1.0","kinds":[\#(kinds)],"root":"/tmp/macs-editor-root","client":1}"#
  }

  private static let allKinds = #""agent","mover","terminal","viewer","editor""#

  /// A window over a harness that lists `kinds`, its microspace `ms` (or `microspaces`).
  private func model(
    kinds: String = allKinds, root: URL? = nil, microspaces: [String]? = nil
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
    model.openTestMacrospace((root ?? self.root).path, microspaces: microspaces ?? [path])
    try #require(model.windowHarness).start()
    let c = try #require(made.value.last)
    c.feed(Self.hello(kinds))
    await settle()
    // The mail mover's start is out from the hello on, and no run is offered a pane while a
    // start is out (084757): its reply is taken first, as the harness's would be.
    if let req = c.requests.last(where: { $0["type"] as? String == "start" && $0["kind"] as? String == "mover" })?[
      "req"] as? String
    {
      c.feed(#"{"type":"started","req":"\#(req)","session":"m1","kind":"mover","location":"."}"#)
      await settle()
    }
    return (model, c)
  }

  /// The rows as `depth:label`, an editor's `edit:` and a viewer's `view:`.
  private func rows(_ model: AppModel) -> [String] {
    model.sidebarItems.map { item in
      let label: String =
        switch item.kind {
        case .root: "root"
        case .macromail: "macromail"
        case .pacer: "pacer"
        case .audit: "audit"
        case .resuming: "resuming"
        case .favourites: "favourites"
        case .favourite(let favourite): "favourite:" + favourite.key
        case .mailNotMoved: "mail-not-moved"
        case .providers: "providers"
        case .location: "location"
        case .defaultProvider: "default-provider"
        case .services: "services"
        case .mcpServers: "mcp-servers"
        case .folder(let node): node.name + "/"
        case .microspace(_, let node): node.name + "*"
        case .directory(let node): node.name + "/"
        case .file(let file): "file:" + file.name
        case .orphan(let orphan): "orphan:" + orphan.name
        case .shell(let place): "shell:" + place.name
        case .notes: "notes"
        case .session: "session"
        case .viewer(let id):
          (model.viewer(id)?.kind == .editor ? "edit:" : "view:") + (model.viewer(id)?.name ?? "?")
        case .fileAgent(let place): "agent:" + AppModel.fileAgentName(place)
        case .reminder: "reminder"
        case .process(let place): "process:" + place.name
        case .more(let count): "more \(count)"
        }
      return "\(item.depth):" + label
    }
  }

  /// The column of `path`'s editor in an item's row (153923: once a strip column).
  private func editorColumn(_ path: String) -> RowColumn.Content {
    RowColumn.Content(placed: .editor(microspace: microspaceID, path: path))
  }

  /// The selected row's contents, left to right.
  private func contents(_ model: AppModel) -> [RowColumn.Content]? {
    model.selectedRow?.columns.map(\.content)
  }

  /// The paths of the editors with a column in `item`'s row (the selected item's by
  /// default), left to right (153923: once the strip's editor columns).
  private func editorColumns(_ model: AppModel, in item: ItemKey? = nil) -> [String] {
    guard let key = item ?? model.selectedItemKey else { return [] }
    return model.layouts.row(for: key).columns.compactMap { column in
      if case .item(.editor(_, let path)) = column.content { path } else { nil }
    }
  }

  /// An editor of `path` in a column, its row selected: the side panel shows the file's
  /// viewer, opened by the selection (macs-30), as it never shows an editor.
  private func editorInSidePanel(
    _ model: AppModel, _ path: String = "docs/notes.md"
  ) -> ViewerSession? {
    guard let editor = model.openEditor(path: path, in: microspaceID) else { return nil }
    model.selectViewer(editor.id)
    return editor
  }

  private func starts(_ c: FakeConnection, kind: String = "editor") -> [[String: Any]] {
    c.requests.filter { $0["type"] as? String == "start" && $0["kind"] as? String == kind }
  }

  /// The harness's `started` for the latest editor start, then the starter's role.
  /// Answers the `list` a close asks for (macs-28): `e1`, watched by macs alone, so the
  /// close stops it.
  private func onlyMacsWatches(_ c: FakeConnection) async {
    c.feed(
      #"{"type":"sessions","req":"\#(c.lastReq(of: "list") ?? "?")","sessions":[{"session":"e1","kind":"editor","location":"ms","watchers":1,"summary":{"path":"docs/notes.md","microspace":"ms","state":"ok"}}]}"#
    )
    await settle()
    await settle()
  }

  private func started(_ c: FakeConnection, _ session: String = "e1", role: String = "writer")
    async
  {
    let req = starts(c).last?["req"] as? String ?? "?"
    c.feed(
      #"{"type":"started","req":"\#(req)","session":"\#(session)","kind":"editor","location":"ms"}"#
    )
    await event(c, #"{"type":"editor-role","role":"\#(role)"}"#, session: session)
  }

  private func event(_ c: FakeConnection, _ payload: String, session: String = "e1") async {
    c.feed(#"{"type":"event","session":"\#(session)","payload":\#(payload)}"#)
    await settle()
  }

  /// The fixture's opening: state, content.
  private func opened(_ c: FakeConnection, session: String = "e1") async {
    await event(c, #"{"type":"editor-state","state":"ok","rev":1,"saved_rev":1}"#, session: session)
    await event(
      c,
      ##"{"type":"editor-content","rev":1,"path":"docs/notes.md","media_type":"text/markdown","length":8,"size":8,"sha256":"aa","modified":"2026-11-12T23:40:00+11:00","chunk":0,"chunks":1,"data":"# Notes\n"}"##,
      session: session)
  }

  /// The editor frames sent up so far (the payloads of the `input` requests).
  private func inputs(_ c: FakeConnection) -> [[String: Any]] {
    c.requests.filter { $0["type"] as? String == "input" }.compactMap {
      $0["payload"] as? [String: Any]
    }
  }

  private func inputTypes(_ c: FakeConnection) -> [String] {
    inputs(c).compactMap { $0["type"] as? String }
  }

  // MARK: Offered or not

  @Test func aHarnessWithoutTheKindOffersNoEditors() async throws {
    let (model, c) = try await model(kinds: #""agent","viewer""#)
    #expect(!model.offersEditors)
    #expect(model.openEditor(path: "docs/notes.md", in: microspaceID) == nil)
    await settle()
    #expect(starts(c).isEmpty)
    #expect(!model.viewerLinks(in: microspaceID).editorsOffered())
  }

  // MARK: Opening

  /// Open puts an editor in a new column at the end of the selected item's row, never in the
  /// side panel (macs-29; 153923); the file gets its navigation row, and the selection stays.
  @Test func openingStartsAnEditorInAColumn() async throws {
    let (model, c) = try await model()
    model.selectMacromail()
    let editor = try #require(model.openEditor(path: "docs/notes.md", in: microspaceID))
    await settle()
    let start = try #require(starts(c).last)
    #expect(start["location"] as? String == "ms")
    #expect((start["payload"] as? [String: Any])?["path"] as? String == "docs/notes.md")
    #expect(editor.kind == .editor)
    #expect(contents(model) == [.conversation, editorColumn("docs/notes.md")])
    #expect(model.selectedItemKey == .macromail, "the selection stays")
    #expect(model.macroWindow.selectedViewerID == nil)
    #expect(model.selectedEditor == nil)
    await started(c)
    #expect(model.rowViewers.map(\.id) == [editor.id], "its row")
    await opened(c)
    let document = try #require(editor.editor)
    #expect(document.text == "# Notes\n")
    #expect(document.canEdit)
  }

  @Test func aFileOpenInAnEditorIsRevealedNotStartedAgain() async throws {
    let (model, c) = try await model()
    model.selectMacromail()
    let first = try #require(model.openEditor(path: "docs/notes.md", in: microspaceID))
    await settle()
    await started(c)
    let column = editorColumn("docs/notes.md")
    model.selectRowFront(0)
    model.macroWindow.activeColumn = nil
    let again = try #require(model.openEditor(path: "./docs//notes.md", in: microspaceID))
    await settle()
    #expect(again === first)
    #expect(starts(c).count == 1)
    #expect(contents(model) == [.conversation, column], "no second column")
    #expect(model.selectedRow?.frontIndex == 1, "its column revealed")
    #expect(model.macroWindow.activeColumn == .row(.macromail, column))
  }

  /// A starred agent's file comes first among its folder's files (backlog 20261124063355),
  /// each group in Finder's order; the star is its attached agent's (103935).
  @Test func aStarredAgentsFileComesFirst() async throws {
    let (model, _) = try await model()
    // A window of its own selects each file, so opening the next doesn't close it (103321:
    // selecting another row closes the viewer left behind unless another window shows it).
    for path in ["alpha.txt", "bravo.txt", "charlie.txt"] {
      let viewer = try #require(model.openViewer(path: path, in: microspaceID))
      let other = model.addWindow()
      model.within(other) { model.selectViewer(viewer.id) }
    }
    await settle()
    let names = { model.sidebarViewers(in: microspaceID, folder: nil).map(\.name) }
    #expect(names() == ["alpha.txt", "bravo.txt", "charlie.txt"])
    func star(_ path: String) throws {
      let agent = try #require(model.store.addSession(to: microspaceID, selecting: false))
      model.store.recordAttachedFile(agent.id, path: path)
      model.store.recordStarred(agent.id, true)
    }
    try star("bravo.txt")
    #expect(names() == ["bravo.txt", "alpha.txt", "charlie.txt"])
    try star("alpha.txt")
    #expect(names() == ["alpha.txt", "bravo.txt", "charlie.txt"])
  }

  /// One file, one row, two tabs (the human, 16 Nov): the viewer is the file's first session,
  /// with its row and its agent; the editor joins it as the Edit tab.
  @Test func aViewerAndAnEditorOfOneFileAreOneRowAndTwoTabs() async throws {
    let (model, c) = try await model()
    let viewer = try #require(model.openViewer(path: "notes.txt", in: microspaceID))
    await settle()
    #expect(model.offersEdit(of: viewer), "a text file's viewer offers Edit")
    model.editViewer(viewer.id)
    await settle()
    #expect(starts(c).count == 1, "the Edit button starts an editor")
    let editor = try #require(model.fileSession(.editor, of: viewer))
    #expect(editor.path == "notes.txt")
    #expect(model.viewers.count == 2)
    #expect(rows(model).filter { $0.hasSuffix("notes.txt") }.count == 1, "one row")
    #expect(model.rowViewers.count == 1)
    #expect(
      model.macroWindow.selectedViewerID == viewer.id, "the row is the file's first session's")
    #expect(editorColumns(model).isEmpty, "the side panel's Edit flips in place: no column (122511)")
    #expect(model.selectedViewer === viewer, "the View tab stays in front")
    #expect(model.fileGroup(of: editor).map(\.kind) == [.viewer, .editor], "View, then Edit")
    #expect(model.primaryViewer(of: editor) === viewer, "the viewer is the file's first session")
    // And back: an editor that can't show its file offers a viewer, the one open.
    model.viewEditor(editor.id)
    await settle()
    #expect(model.macroWindow.selectedViewerID == viewer.id)
    #expect(model.selectedViewer === viewer, "the View tab in front")
    #expect(starts(c, kind: "viewer").count == 1)
    #expect(starts(c).count == 1)
  }

  @Test func openingAFileInTheOtherKindSwitchesTabsAndAddsNoRow() async throws {
    let (model, c) = try await model()
    let editor = try #require(editorInSidePanel(model))
    await settle()
    await started(c)
    let viewer = try #require(model.openViewer(path: "docs/notes.md", in: microspaceID))
    await settle()
    #expect(model.viewers.count == 2)
    #expect(model.rowViewers.count == 1)
    #expect(
      model.macroWindow.selectedViewerID == editor.id, "the editor, the first, has the row")
    #expect(model.selectedViewer === viewer, "View in front")
    #expect(model.primaryViewer(of: viewer) === editor)
    // A click on the row leaves the tab as it was.
    model.clickViewerRow(editor.id)
    #expect(model.selectedViewer === viewer)
    // The editor again: a column (macs-29), no new session; View stays in front.
    let again = try #require(model.openEditor(path: "docs/notes.md", in: microspaceID))
    #expect(again === editor)
    #expect(editorColumns(model) == ["docs/notes.md"])
    #expect(model.selectedViewer === viewer, "View in front")
    #expect(model.viewers.count == 2)
  }

  /// An agent's `/open-file-editor` on a file open as a viewer: a tab of the file, hidden
  /// while its agent has no place (macs-30), the viewer staying in front.
  @Test func anAgentsEditorOfAnOpenFileStaysBehindItsViewer() async throws {
    let (model, c) = try await model()
    let viewer = try #require(model.openViewer(path: "docs/notes.md", in: microspaceID))
    await settle()
    #expect(model.selectedViewer === viewer)
    // The viewer's start is answered first: no run is offered a pane while a start is out (084757).
    let viewerStart = c.requests.last { $0["type"] as? String == "start" && $0["kind"] as? String == "viewer" }
    c.feed(
      #"{"type":"started","req":"\#(viewerStart?["req"] as? String ?? "?")","session":"v1","kind":"viewer","location":"ms"}"#
    )
    await settle()
    c.feed(Self.editorStarted("e7", path: "docs/notes.md"))
    await settle()
    #expect(model.viewers.count == 2)
    #expect(model.rowViewers.count == 1, "no second row")
    #expect(rows(model).filter { $0.hasSuffix("notes.md") }.count == 1)
    let editor = try #require(model.fileSession(.editor, of: viewer))
    #expect(model.primaryViewer(of: editor) === viewer, "the viewer stays the first session")
    #expect(model.isHidden(editor), "no place: hidden")
    #expect(model.selectedViewer === viewer, "the side panel never shows an editor")
    #expect(model.macroWindow.selectedViewerID == viewer.id)
  }

  /// An agent attached to `docs/notes.md`, live.
  private func attachedAgent(_ model: AppModel) async throws -> Session.ID {
    let agent = try #require(model.store.addSession(to: microspaceID, selecting: false))
    model.store.recordAttachedFile(agent.id, path: "docs/notes.md")
    await settle()
    return agent.id
  }

  /// The review's L4 (macs-30): an agent's hidden editor closes when the agent attached to
  /// the file goes inactive (103935); the viewer, holding the row, stays.
  @Test func anAgentsHiddenEditorClosesWhenTheAttachedAgentStops() async throws {
    let (model, c) = try await model()
    let viewer = try #require(model.openViewer(path: "docs/notes.md", in: microspaceID))
    await settle()
    let req = starts(c, kind: "viewer").last?["req"] as? String ?? "?"
    c.feed(#"{"type":"started","req":"\#(req)","session":"v1","kind":"viewer","location":"ms"}"#)
    c.feed(Self.editorStarted("e7", path: "docs/notes.md"))
    await settle()
    let editor = try #require(model.fileSession(.editor, of: viewer))
    #expect(model.isHidden(editor))
    let agent = try await attachedAgent(model)
    #expect(model.fileSession(.editor, of: viewer) === editor, "live: it stays")
    model.store.markExited(agent, code: 0)
    await settle()
    await settle()
    #expect(model.fileSession(.editor, of: viewer) == nil, "stopped: the hidden editor closes")
    #expect(model.viewers.map(\.id) == [viewer.id], "the viewer and its row stay")
  }

  /// A hidden editor with a merge waiting stays when the agent stops: closing it needs
  /// the closing question (the review's M1).
  @Test func aHiddenEditorWithAMergeWaitingStaysWhenTheAgentStops() async throws {
    let (model, c) = try await model()
    let viewer = try #require(model.openViewer(path: "docs/notes.md", in: microspaceID))
    await settle()
    let req = starts(c, kind: "viewer").last?["req"] as? String ?? "?"
    c.feed(#"{"type":"started","req":"\#(req)","session":"v1","kind":"viewer","location":"ms"}"#)
    c.feed(Self.editorStarted("e7", path: "docs/notes.md"))
    await settle()
    let editor = try #require(model.fileSession(.editor, of: viewer))
    let attach = try #require(c.requests.last { $0["type"] as? String == "attach" })
    c.feed(
      #"{"type":"attached","req":"\#(attach["req"] as! String)","session":"e7","kind":"editor","location":"ms"}"#
    )
    await settle()
    await event(c, #"{"type":"editor-role","role":"writer"}"#, session: "e7")
    await opened(c, session: "e7")
    await merging(c, session: "e7")
    #expect(editor.editor?.merge != nil)
    #expect(model.isHidden(editor))
    let agent = try await attachedAgent(model)
    model.store.markExited(agent, code: 0)
    await settle()
    await settle()
    #expect(model.fileSession(.editor, of: viewer) === editor, "a merge waiting: it stays")
  }

  @Test func closingAFilesRowClosesBothTabs() async throws {
    let (model, c) = try await model()
    let viewer = try #require(model.openViewer(path: "notes.txt", in: microspaceID))
    await settle()
    model.editViewer(viewer.id)
    await settle()
    await started(c)
    await opened(c)
    #expect(model.viewers.count == 2)
    model.closeViewer(viewer.id)
    await settle()
    #expect(model.viewers.isEmpty)
    #expect(model.macroWindow.selectedViewerID == nil)
  }

  @Test func theFilesAgentPassesToTheOtherTabWhenItsFirstSessionEnds() async throws {
    let (model, c) = try await model()
    let viewer = try #require(model.openViewer(path: "notes.txt", in: microspaceID))
    await settle()
    model.editViewer(viewer.id)
    await settle()
    let editor = try #require(model.fileSession(.editor, of: viewer))
    #expect(model.selectedViewer === viewer, "the editor in a column")
    model.removeViewer(viewer.id)
    #expect(model.viewers.map(\.id) == [editor.id])
    #expect(
      model.macroWindow.selectedViewerID == editor.id, "the row and the selection move on")
    #expect(model.selectedViewer === editor)
    #expect(model.primaryViewer(of: editor) === editor, "the editor is the first session now")
    #expect(c.requests.isEmpty == false)
  }

  @Test func tabTitlesNameTheKindOnlyWhenThereAreTwo() async throws {
    let (model, _) = try await model()
    let viewer = try #require(model.openViewer(path: "notes.txt", in: microspaceID))
    await settle()
    #expect(PanelTabBar.fileTitle(of: viewer, among: [viewer]) == "notes.txt")
    model.editViewer(viewer.id)
    await settle()
    let editor = try #require(model.fileSession(.editor, of: viewer))
    #expect(PanelTabBar.fileTitle(of: viewer, among: [viewer, editor]) == "View")
    #expect(PanelTabBar.fileTitle(of: editor, among: [viewer, editor]) == "Edit")
  }

  @Test func anImagesViewerOffersNoEdit() async throws {
    let (model, _) = try await model()
    let viewer = try #require(model.openViewer(path: "a.png", in: microspaceID))
    await settle()
    #expect(!model.offersEdit(of: viewer))
  }

  /// A transcript's file link: a viewer, whatever the file (macs-9: every file opens in a
  /// viewer first); ⌥-click an editor (in a column, macs-29).
  @Test func aTranscriptLinkOpensAViewerAndOptionEdits() async throws {
    let (model, c) = try await model()
    let links = model.viewerLinks(in: microspaceID)
    let ms = URL(fileURLWithPath: path)
    links.open(ms.appendingPathComponent("src/main.rs"), .plain, nil)
    await settle()
    #expect(editorColumns(model).isEmpty, "code opens in a viewer too")
    #expect(model.selectedViewer?.kind == .viewer)
    #expect(model.selectedViewer?.path == "src/main.rs")
    links.open(ms.appendingPathComponent("docs/plan.md"), .plain, nil)
    #expect(model.selectedViewer?.kind == .viewer)
    links.open(ms.appendingPathComponent("docs/plan.md"), .here(otherKind: true), nil)
    #expect(editorColumns(model) == ["docs/plan.md"], "⌥-click: Markdown in an editor")
    links.open(ms.appendingPathComponent("src/main.rs"), .here(otherKind: true), nil)
    #expect(editorColumns(model) == ["docs/plan.md", "src/main.rs"], "⌥-click: code in an editor")
    let planRow = model.selectedItemKey
    links.open(ms.appendingPathComponent("a.png"), .here(otherKind: true), nil)
    await settle()
    #expect(
      editorColumns(model, in: planRow) == ["docs/plan.md", "src/main.rs"],
      "⌥-click: an image stays a viewer")
    #expect(model.selectedViewer?.path == "a.png")
    #expect(model.selectedViewer?.kind == .viewer)
    #expect(starts(c).count == 2)
    #expect(starts(c, kind: "viewer").count == 3)
  }

  /// A link with a line (v1.96.0): an editor there, even for Markdown; ⌥-click a viewer.
  @Test func aLinkWithALineOpensAnEditorThere() async throws {
    let (model, _) = try await model()
    model.selectMacromail()
    let links = model.viewerLinks(in: microspaceID)
    let ms = URL(fileURLWithPath: path)
    let place = EditorPlace(line: 42, column: 7)
    links.open(ms.appendingPathComponent("docs/plan.md"), .plain, place)
    let column = editorColumn("docs/plan.md")
    #expect(contents(model) == [.conversation, column], "a line means the editor, in a column")
    let editor = try #require(model.viewer(placed: .editor(microspace: microspaceID, path: "docs/plan.md")))
    #expect(editor.placeRequest?.place == place)
    links.open(ms.appendingPathComponent("docs/plan.md"), .here(otherKind: true), place)
    #expect(model.selectedViewer?.kind == .viewer, "⌥-click: the viewer")
    let first = editor.placeRequest
    model.selectMacromail()
    model.selectRowFront(0)
    model.macroWindow.activeColumn = nil
    links.open(ms.appendingPathComponent("docs/plan.md"), .plain, EditorPlace(line: 42, column: 7))
    #expect(contents(model) == [.conversation, column])
    #expect(model.selectedRow?.frontIndex == 1, "the editor open already, revealed")
    #expect(model.viewers.filter { $0.kind == .editor }.count == 1)
    #expect(editor.placeRequest != first, "the same line asked again is a new ask")
  }

  @Test func theTranscriptsLineRevealsTheAgentsEditor() async throws {
    let (model, c) = try await model()
    c.feed(Self.editorStarted("e7", path: "docs/notes.md"))
    await settle()
    let editor = try #require(model.viewers.first)
    model.selectMacromail()
    model.viewerLinks(in: microspaceID).revealEditor("docs/notes.md")
    #expect(contents(model) == [.conversation, editorColumn("docs/notes.md")], "in a column (macs-29)")
    #expect(model.viewers.map(\.id) == [editor.id])
    #expect(starts(c).isEmpty, "the one already open, not another")
  }

  /// File › Open for Editing… and the Finder service: by the file's URL, inside the
  /// window's microspaces only; one handed over before the harness offers editors opens
  /// once it does.
  @Test func openingByURLAndWaitingForTheHarness() async throws {
    let folder = FileManager.default.temporaryDirectory
      .appendingPathComponent("macs-editor-\(UUID().uuidString)").resolvingSymlinksInPath()
    let space = folder.appendingPathComponent("ms")
    try FileManager.default.createDirectory(
      at: space.appendingPathComponent("docs"), withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let notes = space.appendingPathComponent("docs/notes.md")
    try Data("# Notes\n".utf8).write(to: notes)

    let (model, c) = try await model(root: folder, microspaces: [space.path])
    #expect(model.canOpenEditor(of: notes))
    #expect(!model.canOpenEditor(of: space.appendingPathComponent("docs")), "not a folder")
    #expect(!model.canOpenEditor(of: folder.appendingPathComponent("outside.md")))
    model.selectMacromail()
    #expect(model.openEditor(of: notes))
    await settle()
    #expect(editorColumns(model) == ["docs/notes.md"])
    #expect(starts(c).count == 1)

    let (waiting, c2) = try await self.model(
      kinds: #""agent""#, root: folder, microspaces: [space.path])
    waiting.selectMacromail()
    waiting.pendingEditorFiles = [notes]
    #expect(starts(c2).isEmpty)
    c2.feed(Self.hello(Self.allKinds))
    await settle()
    waiting.harnessRegistryChanged()
    #expect(waiting.pendingEditorFiles.isEmpty)
    #expect(editorColumns(waiting) == ["docs/notes.md"])
  }

  // MARK: File › Open in Viewer and Edit (073438)

  /// Selects the row `session` shows on.
  private func selectRow(of session: ViewerSession, in model: AppModel) throws {
    let row = try #require(
      model.sidebarItems.first { item in
        if case .viewer(let id) = item.kind { id == session.id } else { false }
      }, "\(rows(model))")
    model.setSidebarSelection([row.id])
  }

  /// Open in Viewer on an editor's row opens a viewer of its file, and Edit on a viewer's
  /// row an editor in a column (as the row's Edit, macs-29), whatever the row's click opens.
  @Test func openInViewerOrEditorOpensThatKindOfTheRowsFile() async throws {
    let (model, c) = try await model()
    let editor = try #require(editorInSidePanel(model))
    await settle()
    await started(c)
    try selectRow(of: editor, in: model)
    #expect(model.canOpenSelection(as: .viewer))
    model.openSelection(as: .viewer)
    await settle()
    #expect(starts(c, kind: "viewer").count == 1)
    #expect(model.selectedViewer?.kind == .viewer, "the viewer in front")

    let (other, d) = try await self.model()
    let viewer = try #require(other.openViewer(path: "docs/notes.md", in: microspaceID))
    await settle()
    try selectRow(of: viewer, in: other)
    #expect(other.canOpenSelection(as: .editor))
    other.openSelection(as: .editor)
    await settle()
    #expect(starts(d).count == 1, "an editor started")
    #expect(editorColumns(other) == ["docs/notes.md"], "the editor in a column")
    #expect(other.selectedViewer === viewer, "the side panel keeps the viewer")
  }

  /// Edit is greyed on a file that isn't text, and when the harness starts no
  /// editors; Open in Viewer when it starts no viewers.
  @Test func openInViewerOrEditorIsGreyedWhereThatKindCantOpen() async throws {
    let (model, _) = try await model()
    let image = try #require(model.openViewer(path: "a.png", in: microspaceID))
    await settle()
    try selectRow(of: image, in: model)
    #expect(model.canOpenSelection(as: .viewer))
    #expect(!model.canOpenSelection(as: .editor), "an image isn't text")

    let (noEditors, _) = try await self.model(kinds: #""agent","mover","terminal","viewer""#)
    let viewer = try #require(noEditors.openViewer(path: "docs/notes.md", in: microspaceID))
    await settle()
    try selectRow(of: viewer, in: noEditors)
    #expect(noEditors.canOpenSelection(as: .viewer))
    #expect(!noEditors.canOpenSelection(as: .editor), "no editors here")

    let (noViewers, c) = try await self.model(kinds: #""agent","mover","terminal","editor""#)
    let editor = try #require(editorInSidePanel(noViewers))
    await settle()
    await started(c)
    try selectRow(of: editor, in: noViewers)
    #expect(noViewers.canOpenSelection(as: .editor))
    #expect(!noViewers.canOpenSelection(as: .viewer), "no viewers here")
  }

  // MARK: Typing

  @Test func typingReachesTheProcessAndBack() async throws {
    let (model, c) = try await model()
    let editor = try #require(model.openEditor(path: "docs/notes.md", in: microspaceID))
    await settle()
    await started(c)
    await opened(c)
    let document = try #require(editor.editor)
    #expect(document.edit([EditorChange(from: 8, to: 8, text: "Hello\n")]))
    let edit = try #require(inputs(c).last)
    #expect(edit["type"] as? String == "editor-edit")
    #expect(edit["base_rev"] as? Int == 1)
    #expect(editor.editorMark == .unsaved, "the row's dot, at once")
    await event(
      c,
      #"{"type":"editor-changes","rev":2,"base_rev":1,"changes":[{"from":8,"to":8,"text":"Hello\n"}],"origin":"writer"}"#
    )
    #expect(document.text == "# Notes\nHello\n")
    #expect(document.rev == 2)
    await event(c, #"{"type":"editor-saved","rev":2,"sha256":"bb","modified":"m"}"#)
    #expect(editor.editorMark == nil)
  }

  /// Quitting saves each writer's unsaved edits first (macs-33): its `editor-save` goes up
  /// before the harness's stdin closes (the fake drops a write after that, as the real
  /// process would). A reader, and a writer with nothing unsaved, send none.
  @Test func quittingSavesUnsavedWritersBeforeTheRelease() async throws {
    let (model, c) = try await model()
    var editors: [String: ViewerSession] = [:]
    for (session, file, role) in [
      ("e1", "docs/notes.md", "writer"), ("e2", "docs/read.md", "reader"),
      ("e3", "docs/saved.md", "writer"),
    ] {
      let editor = try #require(model.openEditor(path: file, in: microspaceID))
      editors[session] = editor
      await settle()
      await started(c, session, role: role)
      await opened(c, session: session)
    }
    let writer = try #require(editors["e1"]?.editor)
    #expect(writer.edit([EditorChange(from: 8, to: 8, text: "Hello\n")]))
    #expect(writer.isUnsaved)
    // A reader whose writer's save failed shows unsaved, but isn't its to save.
    await event(
      c, #"{"type":"editor-state","state":"save-failed","rev":1,"saved_rev":1}"#, session: "e2")
    #expect(editors["e2"]?.editor?.isUnsaved == true)
    #expect(editors["e3"]?.editor?.isUnsaved == false)
    let before = inputs(c).count
    _ = model.shutDown(.quit)
    #expect(c.closed, "the harness's stdin is closed")
    await settle()
    let saves = c.requests.filter {
      $0["type"] as? String == "input"
        && ($0["payload"] as? [String: Any])?["type"] as? String == "editor-save"
    }
    #expect(saves.map { $0["session"] as? String } == ["e1"])
    #expect(inputs(c).count == before + 1, "nothing else went up")
  }

  // MARK: Readers

  @Test func aReadersViewIsReadOnlyUntilItTakesOver() async throws {
    let (model, c) = try await model()
    let editor = try #require(model.openEditor(path: "docs/notes.md", in: microspaceID))
    await settle()
    let req = try #require(starts(c).last?["req"] as? String)
    // Another window writes already: this start joins it.
    c.feed(
      #"{"type":"attached","req":"\#(req)","session":"e1","kind":"editor","location":"ms"}"#)
    await settle()
    #expect(inputTypes(c).last == "editor-refresh", "an attach brings no text: ask")
    await event(c, #"{"type":"editor-role","role":"reader"}"#)
    await opened(c)
    let document = try #require(editor.editor)
    #expect(!document.canEdit)
    #expect(EditorBanner(document) == .reader)
    #expect(EditorPresentation.status(document) == "Read only")
    document.takeOver()
    #expect(inputTypes(c).last == "editor-take-over")
    await event(c, #"{"type":"editor-role","role":"writer"}"#)
    #expect(document.canEdit)
    #expect(EditorBanner(document) == nil)
  }

  // MARK: The row's marks

  @Test func theRowsMarksFollowTheState() async throws {
    let (model, c) = try await model()
    let editor = try #require(model.openEditor(path: "docs/notes.md", in: microspaceID))
    await settle()
    await started(c)
    await opened(c)
    #expect(editor.editorMark == nil)
    await event(
      c,
      #"{"type":"editor-state","state":"save-failed","detail":{"message":"No space left on device"},"rev":1,"saved_rev":1}"#
    )
    #expect(editor.editorMark == .saveFailed)
    await event(
      c,
      #"{"type":"editor-state","state":"merging","detail":{"message":"Changed on disk while your edits waited"},"rev":1,"saved_rev":0}"#
    )
    #expect(editor.editorMark == .merging)
    await event(
      c, #"{"type":"editor-state","state":"missing","detail":{"message":"File removed"},"rev":1,"saved_rev":1}"#)
    #expect(editor.isMissing)
    #expect(editor.editorMark == nil)
    #expect(EditorBanner(try #require(editor.editor)) == .missing)
  }

  @Test func anAgentsEditorsMarksComeFromItsSummary() async throws {
    let (model, c) = try await model()
    c.feed(Self.editorStarted("e7", path: "docs/notes.md", state: "ok", unsaved: true))
    await settle()
    let editor = try #require(model.viewers.first)
    #expect(editor.editorMark == .unsaved, "from the summary, before any frame")
    let attach = try #require(c.requests.last { $0["type"] as? String == "attach" })
    c.feed(
      #"{"type":"attached","req":"\#(attach["req"] as! String)","session":"e7","kind":"editor","location":"ms"}"#
    )
    await settle()
    c.feed(
      #"{"type":"session-updated","session":"e7","summary":{"path":"docs/notes.md","microspace":"ms","state":"merging","unsaved":true}}"#
    )
    await settle()
    #expect(editor.editorMark == .merging)
    c.feed(
      #"{"type":"session-updated","session":"e7","summary":{"path":"docs/notes.md","microspace":"ms","state":"missing"}}"#
    )
    await settle()
    #expect(editor.isMissing)
  }

  @Test func theMarksWordsAndSymbols() {
    #expect(EditorRowMark(state: .merging, unsaved: true) == .merging)
    #expect(EditorRowMark(state: .saveFailed, unsaved: false) == .saveFailed)
    #expect(EditorRowMark(state: .ok, unsaved: true) == .unsaved)
    #expect(EditorRowMark(state: .ok, unsaved: false) == nil)
    #expect(EditorRowMark(state: nil, unsaved: false) == nil)
    for mark in [EditorRowMark.merging, .saveFailed, .unsaved] {
      #expect(NSImage(systemSymbolName: mark.symbol, accessibilityDescription: nil) != nil)
      #expect(!mark.help.isEmpty)
    }
    #expect(NSImage(systemSymbolName: EditorRowMark.editorSymbol, accessibilityDescription: nil) != nil)
  }

  // MARK: An agent's editor

  private static func editorStarted(
    _ session: String, path: String, state: String = "ok", unsaved: Bool = false
  ) -> String {
    let unsaved = unsaved ? #","unsaved":true"# : ""
    return
      #"{"type":"session-started","session":"\#(session)","kind":"editor","location":"ms","summary":{"path":"\#(path)","microspace":"ms","state":"\#(state)"\#(unsaved)}}"#
  }

  @Test func anEditorAnAgentOpenedGetsARowButNotTheSelection() async throws {
    let (model, c) = try await model()
    c.feed(Self.editorStarted("e7", path: "docs/notes.md"))
    await settle()
    let editor = try #require(model.viewers.first)
    #expect(editor.kind == .editor)
    #expect(model.macroWindow.selectedViewerID == nil, "never selected")
    #expect(rows(model).contains("3:edit:notes.md"))
    let attach = try #require(c.requests.last { $0["type"] as? String == "attach" })
    #expect(attach["session"] as? String == "e7")
    c.feed(
      #"{"type":"attached","req":"\#(attach["req"] as! String)","session":"e7","kind":"editor","location":"ms"}"#
    )
    await settle()
    #expect(inputTypes(c).last == "editor-refresh")
    // The first watcher of an agent's editor writes.
    await event(c, #"{"type":"editor-role","role":"writer"}"#, session: "e7")
    #expect(editor.editor?.isWriter == true)
  }

  // MARK: The merge, and closing

  private func merging(_ c: FakeConnection, session: String = "e1") async {
    await event(
      c,
      ##"{"type":"editor-changes","rev":2,"base_rev":1,"changes":[{"from":0,"to":7,"text":"# My notes"}],"origin":"writer"}"##,
      session: session
    )
    await event(
      c,
      #"{"type":"editor-state","state":"merging","detail":{"message":"Changed on disk while your edits waited"},"rev":2,"saved_rev":1}"#,
      session: session
    )
    await event(
      c,
      ##"{"type":"editor-merge","yours_rev":2,"sha256":"85f8","modified":"2026-11-12T23:41:00+11:00","length":20,"differences":[{"yours":{"from":0,"to":11},"disk":{"from":0,"to":8}},{"yours":{"from":11,"to":11},"disk":{"from":8,"to":20}}],"chunk":0,"chunks":1,"data":"# Notes\nAgent line.\n"}"##,
      session: session
    )
  }

  @Test func theMergesChoicesAndDone() async throws {
    let (model, c) = try await model()
    let editor = try #require(model.openEditor(path: "docs/notes.md", in: microspaceID))
    await settle()
    await started(c, role: "reader")
    await opened(c)
    await merging(c)
    let document = try #require(editor.editor)
    #expect(document.text == "# My notes\n")
    #expect(EditorBanner(document) == .readerMerging, "a reader waits")
    await event(c, #"{"type":"editor-role","role":"writer"}"#)
    #expect(document.merge?.differences.count == 2)
    #expect(!document.canEdit)
    // Mine for the heading, the disk's added line: Done.
    #expect(document.resolve([0: .yours, 1: .disk]))
    let resolve = try #require(inputs(c).last)
    #expect(resolve["type"] as? String == "editor-resolve")
    #expect(resolve["sha256"] as? String == "85f8")
    #expect(resolve["data"] as? String == "# My notes\nAgent line.\n")
    #expect(document.resolveAll(.disk))
    #expect(inputs(c).last?["data"] as? String == "# Notes\nAgent line.\n", "Take All from Disk")
    #expect(document.resolveAll(.yours))
    #expect(inputs(c).last?["data"] as? String == "# My notes\n", "Keep All Mine")
  }

  @Test func closingWithAMergeWaitingAsksFirst() async throws {
    let (model, c) = try await model()
    let editor = try #require(model.openEditor(path: "docs/notes.md", in: microspaceID))
    await settle()
    await started(c)
    await opened(c)
    await merging(c)
    model.closeViewer(editor.id)
    await settle()
    #expect(model.closingEditorID == editor.id)
    #expect(c.requests.last { $0["type"] as? String == "stop" } == nil, "not yet")
    model.finishClosingEditor(editor.id, with: nil)
    #expect(model.closingEditorID == nil)
    #expect(model.viewer(editor.id) != nil, "Cancel keeps it")

    model.closeViewer(editor.id)
    await settle()
    model.finishClosingEditor(editor.id, with: .disk)
    await settle()
    await onlyMacsWatches(c)
    let requests = c.requests.map { $0["type"] as? String }
    let resolveAt = try #require(
      c.requests.lastIndex {
        ($0["payload"] as? [String: Any])?["type"] as? String == "editor-resolve"
      })
    let stopAt = try #require(requests.lastIndex(of: "stop"))
    #expect(resolveAt < stopAt, "the merged text goes up before the stop")
    #expect(model.viewers.isEmpty)
  }

  @Test func closingStopsTheEditor() async throws {
    let (model, c) = try await model()
    let editor = try #require(model.openEditor(path: "docs/notes.md", in: microspaceID))
    await settle()
    await started(c)
    await opened(c)
    model.closeViewer(editor.id)
    await settle()
    await onlyMacsWatches(c)
    let stop = try #require(c.requests.last { $0["type"] as? String == "stop" })
    #expect(stop["session"] as? String == "e1")
    #expect(model.viewers.isEmpty)
  }

  // MARK: What can't be edited

  @Test func aFileThatIsntTextOffersAViewer() async throws {
    let (model, c) = try await model()
    let editor = try #require(model.openEditor(path: "a.bin", in: microspaceID))
    await settle()
    await started(c)
    await event(
      c,
      #"{"type":"editor-state","state":"not-text","detail":{"message":"not UTF-8 text: open it in a viewer"},"rev":0,"saved_rev":0}"#
    )
    let document = try #require(editor.editor)
    #expect(!document.hasText)
    #expect(document.state?.offersViewer == true)
    let words = EditorPresentation.notice(.notText, detail: document.detail)
    #expect(words.text == "not UTF-8 text: open it in a viewer")
  }

  // MARK: The editor context (v1.103.0)

  /// The editor in front becomes its microspace's focus, and what it shows is the
  /// message's context: the selection, its text, the other open editors.
  @Test func theFocusedEditorIsTheMessagesContext() async throws {
    let (model, c) = try await model()
    // Unselected and with no column, as an agent's editors.
    let editor = try #require(model.openEditor(path: "docs/notes.md", in: microspaceID, selecting: false))
    await settle()
    await started(c)
    await opened(c)
    _ = try #require(model.openEditor(path: "src/main.rs", in: microspaceID, selecting: false))
    await settle()
    await started(c, "e2")
    let focus = model.editorFocus(in: microspaceID)
    #expect(focus.context == nil, "nothing focused since launch: no chip")

    model.noteFrontFile(editor)
    let first = focus.generation
    model.noteFrontFile(editor)
    #expect(focus.generation == first, "still in front: no new focus")
    editor.noteSelection(NSRange(location: 2, length: 5))
    let context = try #require(focus.context)
    #expect(context.path == "docs/notes.md")
    #expect(context.text == "Notes")
    #expect(
      context.selection
        == .init(from: .init(line: 1, column: 3), to: .init(line: 1, column: 8)))
    #expect(context.alsoOpen == ["src/main.rs"])
    #expect(context.label == "notes.md · line 1")
    #expect(context.rev == 1, "the text's rev the selection is in (084231)")

    model.noteFrontFile(nil)
    model.noteFrontFile(editor)
    #expect(focus.generation == first + 1, "back in front: a new focus, the chip back")

    // a viewer is "this file", with no selection
    let viewer = try #require(model.openViewer(path: "docs/c1.svg", in: microspaceID))
    await settle()
    model.noteFrontFile(viewer)
    #expect(focus.context == .viewer(path: "docs/c1.svg", alsoOpen: ["docs/notes.md", "src/main.rs"]))
    #expect(model.editorFocus(in: microspaceID) === focus, "one per microspace")

    model.removeViewer(viewer.id)
    await settle()
    #expect(focus.file == nil && focus.context == nil, "closed: nothing to send")
    model.selectMacromail()
    #expect(model.shownFile(in: .window) == nil)
  }

  /// An agent attached to `docs/notes.md`, its pane wired as the app wires every agent's
  /// (103935: a file's cursor goes to its attached agent, since the file runs none of its own).
  private func attachedPane(_ model: AppModel) throws -> ProtocolPane {
    let session = try #require(
      model.store.addSession(
        to: microspaceID, kind: .microAgent, conversation: nil, selecting: false))
    model.store.recordAttachedFile(session.id, path: "docs/notes.md")
    let pane = ProtocolPane(activityInterval: 3600)
    model.wireAttachedFile(of: pane, session: session.id)
    return pane
  }

  /// An agent attached to the file gets its editor context, the cursor or the selection with
  /// its `rev`, while the editor is shown in a column, whatever the setting says (084231,
  /// macs-30; 103935); nil while it is hidden or before it has a selection.
  @Test func anAttachedAgentGetsItsFilesCursorWhileItsEditorIsShown() async throws {
    let (model, c) = try await model()
    model.selectMacromail()
    let editor = try #require(model.openEditor(path: "docs/notes.md", in: microspaceID))
    await settle()
    await started(c)
    await opened(c)
    let pane = try attachedPane(model)
    let own = try #require(pane.ownFileContext)
    #expect(own() == nil, "no selection yet: the [file: …] line")

    // the cursor alone, then a selection, as the arrow keys and the mouse move it
    editor.noteSelection(NSRange(location: 4, length: 0))
    let cursor = try #require(own())
    #expect(cursor.path == "docs/notes.md")
    #expect(cursor.selection == nil && cursor.text == nil)
    #expect(cursor.cursor == .init(line: 1, column: 5))
    #expect(cursor.rev == 1)
    editor.noteSelection(NSRange(location: 2, length: 5))
    let selected = try #require(own())
    #expect(selected.text == "Notes")
    #expect(
      selected.selection
        == .init(from: .init(line: 1, column: 3), to: .init(line: 1, column: 8)))

    // Hidden (its column's ✕, its navigation row keeping it): nothing; in a column again:
    // the context
    let item = Placed.editor(microspace: microspaceID, path: "docs/notes.md")
    model.closeRowColumn(at: try #require(model.selectedRow?.index(of: editorColumn("docs/notes.md"))))
    await settle()
    #expect(model.isHidden(editor))
    #expect(own() == nil, "hidden: no cursor")
    model.openInColumn(item)
    #expect(own() == selected)
  }

  /// One context per message (103935, review): with `send-editor-context` on and another
  /// file's editor focused, an attached agent's message carries its own file's context
  /// alone; after its chip's ✕ it carries none, never the focused one instead.
  @Test func anAttachedAgentsMessageCarriesOnlyItsOwnFilesContext() async throws {
    let (model, c) = try await model()
    model.selectMacromail()
    let editor = try #require(model.openEditor(path: "docs/notes.md", in: microspaceID))
    await settle()
    await started(c)
    await opened(c)
    let pane = try attachedPane(model)
    editor.noteSelection(NSRange(location: 2, length: 5))
    let own = try #require(pane.ownFileContext?())
    #expect(own.path == "docs/notes.md")

    // the setting on, another file's editor focused: what the composer would send for it
    let focused = EditorContext(path: "docs/other.md", cursor: .init(line: 3, column: 1))
    let sent = MessageContext.choose(own: own, shown: { $0 }, focused: { focused })
    #expect(sent == own, "the attached file's context, not the focused file's")

    // the chip's ✕: nothing, never the focused context instead
    let dismissed = MessageContext.choose(own: own, shown: { _ in nil }, focused: { focused })
    #expect(dismissed == nil)

    // no attached file: the focused context, as the setting sends it
    #expect(MessageContext.choose(own: nil, shown: { $0 }, focused: { focused }) == focused)
  }

  /// The stored selection is a place in one text (review of 084231): its own typing, once
  /// confirmed, keeps it; a change no view followed (the agent's edit, the editor not
  /// showing) leaves it out, rather than name the wrong line, until the view that told it
  /// says where the change moved it.
  @Test func aSelectionTheTextChangedUnderUnseenIsNotSent() async throws {
    let (model, c) = try await model()
    model.selectMacromail()
    let editor = try #require(model.openEditor(path: "docs/notes.md", in: microspaceID))
    await settle()
    await started(c)
    await opened(c)
    let document = try #require(editor.editor)
    let pane = try attachedPane(model)
    let own = try #require(pane.ownFileContext)
    let view = NSObject()

    // typed: the view tells the place after it, and the confirmation keeps it
    #expect(document.edit([EditorChange(from: 8, to: 8, text: "Hello\n")]))
    editor.noteSelection(NSRange(location: 13, length: 0), from: view)
    #expect(try #require(own()).cursor == .init(line: 2, column: 6))
    await event(
      c,
      #"{"type":"editor-changes","rev":2,"base_rev":1,"changes":[{"from":8,"to":8,"text":"Hello\n"}],"origin":"writer"}"#
    )
    let typed = try #require(own(), "its own edit confirmed: the same text, the same place")
    #expect(typed.cursor == .init(line: 2, column: 6))
    #expect(typed.rev == 2)

    // the agent's edit, with no view to follow it: no place, and the focus's file alone
    await event(
      c,
      #"{"type":"editor-changes","rev":3,"base_rev":2,"changes":[{"from":0,"to":0,"text":"x"}],"origin":"conversation"}"#
    )
    #expect(document.text == "x# Notes\nHello\n")
    #expect(own() == nil, "the old place would name the wrong spot")
    model.noteFrontFile(editor)
    let alone = try #require(model.editorFocus(in: microspaceID).context)
    #expect(alone.cursor == nil && alone.selection == nil && alone.rev == 3)

    // another view's move doesn't count; the view that told it, does
    editor.noteSelectionMoved(NSRange(location: 14, length: 0), by: NSObject())
    #expect(own() == nil)
    editor.noteSelectionMoved(NSRange(location: 14, length: 0), by: view)
    let moved = try #require(own())
    #expect(moved.cursor == .init(line: 2, column: 6))
    #expect(moved.rev == 3)
  }

  // MARK: Routing

  @Test func whichFilesOpenInAnEditor() {
    for name in ["main.rs", "config.toml", "notes.txt", "Makefile", "data.json", "run.sh"] {
      #expect(EditorRouting.opensInEditor(fileName: name), "\(name)")
    }
    for name in ["plan.md", "a.png", "doc.pdf", "page.html", "diagram.svg"] {
      #expect(!EditorRouting.opensInEditor(fileName: name), "\(name): a viewer")
    }
    #expect(EditorRouting.isText(fileName: "plan.md"), "Markdown is text: ⌥-click edits it")
    #expect(!EditorRouting.isText(fileName: "a.png"))
  }
}
