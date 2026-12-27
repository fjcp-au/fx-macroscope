import EditorCore
import Foundation
import MacroHarness
import MacsModel
import MacsTestSupport
import MicroProtocol
import Testing

@testable import fx_macroscope

/// View › Viewer and Editor (macs-10): they act on the file in front. A file's column in the
/// selected item's row flips in place, the same column (153923: once a strip column); a
/// selected file's own view flips in place too; ⌥'s Open in Viewer and Open in Editor add a
/// column to the row. Both are greyed with nothing in front. A file agent's column is in
/// `AttachedAgentTests`. Columns are written `RowColumn.Content(placed:)`, whichever case
/// holds a file's session.
@MainActor
struct FileFlipTests {
  typealias FakeConnection = WindowHarnessTests.FakeConnection

  private final class Made { var value: [FakeConnection] = [] }
  private let made = Made()

  /// A window over a harness that offers viewers and editors, its microspace `ms` holding
  /// `a.md` and `pic.png` on disk.
  private func rig() async throws -> (AppModel, FakeConnection, MicroSpace.ID, URL, ScratchDir) {
    let scratch = try ScratchDir()
    let root = scratch.url.appendingPathComponent("root").standardizedFileURL
    try scratch.dir("root/ms")
    for file in ["root/ms/a.md", "root/ms/pic.png"] { try scratch.file(file) }
    let microspace = root.appendingPathComponent("ms")
    let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    model.bringWindowForward = { _ in }
    let made = self.made
    model.makeHarness = { root in
      WindowHarness(root: root) { _, deliver in
        let connection = FakeConnection(deliver: deliver)
        made.value.append(connection)
        return connection
      }
    }
    model.openTestMacrospace(root.path, microspaces: [microspace.path])
    try #require(model.windowHarness).start()
    let c = try #require(made.value.last)
    c.feed(
      #"{"type":"hello","protocol":1,"version":"0.9.0","kinds":["agent","mover","terminal","viewer","editor"],"root":"\#(root.path)","client":1}"#
    )
    await settleMainQueue()
    let id = try #require(model.store.microspaces.first?.id)
    return (model, c, id, microspace, scratch)
  }

  private func answerStart(_ c: FakeConnection, kind: String, session: String) async {
    await settleMainQueue()
    let start = c.requests.last { $0["type"] as? String == "start" && $0["kind"] as? String == kind }
    let req = start?["req"] as? String ?? "?"
    c.feed(#"{"type":"started","req":"\#(req)","session":"\#(session)","kind":"\#(kind)","location":"ms"}"#)
    await settleMainQueue()
  }

  private func event(_ c: FakeConnection, _ payload: String, session: String = "e1") async {
    c.feed(#"{"type":"event","session":"\#(session)","payload":\#(payload)}"#)
    await settleMainQueue()
  }

  /// The `editor-save` frames sent up so far.
  private func saves(_ c: FakeConnection) -> Int {
    c.requests.filter {
      $0["type"] as? String == "input"
        && ($0["payload"] as? [String: Any])?["type"] as? String == "editor-save"
    }.count
  }

  private func viewerItem(_ id: MicroSpace.ID, _ path: String = "a.md") -> Placed {
    .item(.viewer(microspace: id, path: path))
  }

  private func editorItem(_ id: MicroSpace.ID) -> Placed { .editor(microspace: id, path: "a.md") }

  /// `placed`'s column in an item's row.
  private func column(_ placed: Placed) -> RowColumn.Content { RowColumn.Content(placed: placed) }

  /// The selected row's contents, left to right.
  private func contents(_ model: AppModel) -> [RowColumn.Content]? {
    model.selectedRow?.columns.map(\.content)
  }

  /// The window's active column, were it the selected item's column showing `placed`.
  private func active(_ model: AppModel, _ placed: Placed) throws -> ActiveColumn {
    .row(try #require(model.selectedItemKey), column(placed))
  }

  /// A folder agent with a stamp (so it has a row), selected.
  @discardableResult
  private func selectAgent(_ model: AppModel, _ id: MicroSpace.ID) throws -> Session.ID {
    let agent = try #require(model.newSession(in: id, conversation: "2026-12-02-160000+0800"))
    model.select(agent)
    return agent
  }

  /// `path` opened in a column of a selected agent's row, the active one, its viewer `v1`
  /// started: the column's index.
  @discardableResult
  private func viewerColumn(
    _ model: AppModel, _ c: FakeConnection, _ id: MicroSpace.ID, path: String = "a.md"
  ) async throws -> Int {
    try selectAgent(model, id)
    model.openInColumn(viewerItem(id, path))
    await answerStart(c, kind: "viewer", session: "v1")
    let at = try #require(model.selectedRow?.index(of: column(viewerItem(id, path))))
    try #require(model.macroWindow.activeColumn == (try active(model, viewerItem(id, path))))
    return at
  }

  /// The active viewer column flipped to the editor, made the writer with an edit not yet
  /// saved: the editor and its column's index.
  private func unsavedEditorColumn(
    _ model: AppModel, _ c: FakeConnection, _ id: MicroSpace.ID
  ) async throws -> (ViewerSession, Int) {
    let at = try await viewerColumn(model, c, id)
    model.flipFileInFront(to: .editor)
    await answerStart(c, kind: "editor", session: "e1")
    await event(c, #"{"type":"editor-role","role":"writer"}"#)
    await event(c, #"{"type":"editor-state","state":"ok","rev":1,"saved_rev":1}"#)
    await event(
      c,
      ##"{"type":"editor-content","rev":1,"path":"a.md","media_type":"text/markdown","length":8,"size":8,"sha256":"aa","modified":"2026-11-12T23:40:00+11:00","chunk":0,"chunks":1,"data":"# Notes\n"}"##
    )
    let editor = try #require(model.viewer(placed: editorItem(id)))
    let document = try #require(editor.editor)
    #expect(document.edit([EditorChange(from: 8, to: 8, text: "More\n")]))
    try #require(document.isUnsaved)
    return (editor, at)
  }

  // MARK: Nothing in front

  @Test func withNoFileInFrontBothAreGreyedAndUnticked() async throws {
    let (model, _, _, _, scratch) = try await rig()
    _ = scratch
    #expect(model.fileInFront == nil)
    for kind in [ViewerSession.Kind.viewer, .editor] {
      #expect(!model.canShowFileInFront(as: kind))
      #expect(!model.canOpenFileInFront(as: kind))
    }
  }

  // MARK: A file's column flips in place

  @Test func aViewersColumnFlipsToTheEditorInPlace() async throws {
    let (model, c, id, _, scratch) = try await rig()
    _ = scratch
    let at = try await viewerColumn(model, c, id)
    #expect(model.fileInFront?.kind == .viewer, "Viewer ticked")
    #expect(model.canShowFileInFront(as: .editor))
    #expect(!model.canOpenFileInFront(as: .viewer), "⌥ Open in Viewer greyed on a viewer")
    model.flipFileInFront(to: .editor)
    await answerStart(c, kind: "editor", session: "e1")
    #expect(contents(model) == [.conversation, column(editorItem(id))], "in the same column, no new one")
    #expect(model.macroWindow.activeColumn == (try active(model, editorItem(id))), "still the active column")
    #expect(model.activeRowColumn == at)
    #expect(model.fileInFront?.kind == .editor, "Editor ticked")
    #expect(model.viewers.filter { $0.kind == .editor }.count == 1)
  }

  @Test func choosingTheKindInFrontDoesNothing() async throws {
    let (model, c, id, _, scratch) = try await rig()
    _ = scratch
    try await viewerColumn(model, c, id)
    let before = contents(model)
    model.flipFileInFront(to: .viewer)
    #expect(contents(model) == before)
    #expect(!model.viewers.contains { $0.kind == .editor })
  }

  @Test func anEditorsColumnFlipsBackToTheViewerAndSavesFirst() async throws {
    let (model, c, id, _, scratch) = try await rig()
    _ = scratch
    let (editor, _) = try await unsavedEditorColumn(model, c, id)
    let before = saves(c)
    #expect(model.canShowFileInFront(as: .viewer))
    model.flipFileInFront(to: .viewer)
    await settleMainQueue()
    #expect(saves(c) == before + 1, "leaving the editor saves at once")
    #expect(contents(model) == [.conversation, column(viewerItem(id))], "the viewer, in the same column")
    #expect(model.viewer(editor.id) == nil, "the editor, shown nowhere and holding nothing, closes")
    #expect(model.fileInFront?.kind == .viewer)
  }

  /// An editor that holds its file's row and agent (opened first) is hidden by the flip,
  /// not closed, and its file's View tab comes to the front.
  @Test func aKeptEditorFlippedToTheViewerIsHiddenNotClosed() async throws {
    let (model, c, id, _, scratch) = try await rig()
    _ = scratch
    let editor = try #require(model.openEditor(path: "a.md", in: id))
    await answerStart(c, kind: "editor", session: "e1")
    _ = try #require(model.openViewer(path: "a.md", in: id))
    await answerStart(c, kind: "viewer", session: "v1")
    try #require(model.primaryViewer(of: editor) === editor, "opened first: its row and agent")
    try selectAgent(model, id)
    model.openInColumn(editorItem(id))
    try #require(model.macroWindow.activeColumn == (try active(model, editorItem(id))))
    editor.frontKind = .editor
    model.flipFileInFront(to: .viewer)
    await settleMainQueue()
    #expect(contents(model) == [.conversation, column(viewerItem(id))])
    #expect(model.viewer(editor.id) === editor, "kept open")
    #expect(model.isHidden(editor), "shown nowhere")
    #expect(editor.frontKind == .viewer, "the View tab in front")
    #expect(!c.requests.contains { ["stop", "detach"].contains($0["type"] as? String ?? "") }, "nothing stopped")
  }

  /// Two windows on one item share its row (153923): a flip in one shows in the other.
  @Test func aFlipInOneWindowShowsInTheOtherOnTheSameItem() async throws {
    let (model, c, id, _, scratch) = try await rig()
    _ = scratch
    let one = model.macroWindow
    _ = try await unsavedEditorColumn(model, c, id)
    let agent = try #require(model.macroWindow.selectedSessionID)
    let two = model.addWindow()
    model.within(two) { model.select(agent) }
    try #require(model.within(two) { contents(model) } == [.conversation, column(editorItem(id))])
    let before = saves(c)
    model.within(one) { model.flipFileInFront(to: .viewer) }
    await settleMainQueue()
    #expect(model.within(one) { contents(model) } == [.conversation, column(viewerItem(id))], "flipped here")
    #expect(model.within(two) { contents(model) } == [.conversation, column(viewerItem(id))], "and there")
    #expect(saves(c) == before + 1, "the file's one session saves once")
  }

  @Test func anEditorWithAMergeWaitingCannotFlipToTheViewer() async throws {
    let (model, c, id, _, scratch) = try await rig()
    _ = scratch
    let (editor, _) = try await unsavedEditorColumn(model, c, id)
    // The file changed on disk under the writer's edit: a merge waits on the writer.
    await event(
      c,
      ##"{"type":"editor-changes","rev":2,"base_rev":1,"changes":[{"from":0,"to":7,"text":"# My notes"}],"origin":"writer"}"##
    )
    await event(
      c,
      #"{"type":"editor-state","state":"merging","detail":{"message":"Changed on disk while your edits waited"},"rev":2,"saved_rev":1}"#
    )
    await event(
      c,
      ##"{"type":"editor-merge","yours_rev":2,"sha256":"85f8","modified":"2026-11-12T23:41:00+11:00","length":20,"differences":[{"yours":{"from":0,"to":11},"disk":{"from":0,"to":8}},{"yours":{"from":11,"to":11},"disk":{"from":8,"to":20}}],"chunk":0,"chunks":1,"data":"# Notes\nAgent line.\n"}"##
    )
    try #require(editor.editor?.merge != nil)
    #expect(!model.canShowFileInFront(as: .viewer))
    model.flipFileInFront(to: .viewer)
    #expect(contents(model) == [.conversation, column(editorItem(id))], "unchanged")
  }

  @Test func editorIsGreyedForAFileNoEditorOpens() async throws {
    let (model, c, id, _, scratch) = try await rig()
    _ = scratch
    try await viewerColumn(model, c, id, path: "pic.png")
    #expect(model.canShowFileInFront(as: .viewer))
    #expect(!model.canShowFileInFront(as: .editor))
    #expect(!model.canOpenFileInFront(as: .editor))
  }

  // MARK: A selected file's own view flips in place (122511)

  @Test func theSidePanelsEditorFlipsInPlaceAndIsTickedThere() async throws {
    let (model, c, id, _, scratch) = try await rig()
    _ = scratch
    _ = try #require(model.openViewer(path: "a.md", in: id))
    await answerStart(c, kind: "viewer", session: "v1")
    #expect(model.fileInFront?.kind == .viewer, "the side panel's file")
    model.flipFileInFront(to: .editor)
    await answerStart(c, kind: "editor", session: "e1")
    #expect(contents(model) == [.conversation], "no column opens in the file's row")
    #expect(model.fileInFront?.kind == .editor, "Editor ticked in the panel")
    let editor = try #require(model.viewers.first { $0.kind == .editor })
    #expect(model.isPanelEditor(editor), "the side panel shows the editor")
    model.flipFileInFront(to: .viewer)
    await settleMainQueue()
    #expect(contents(model) == [.conversation])
    #expect(model.fileInFront?.kind == .viewer, "Viewer flips it back")
  }

  // MARK: ⌥: a new column

  @Test func openInEditorOpensANewColumnAndKeepsTheViewersColumn() async throws {
    let (model, c, id, _, scratch) = try await rig()
    _ = scratch
    try await viewerColumn(model, c, id)
    #expect(model.canOpenFileInFront(as: .editor))
    model.openFileInFront(as: .editor)
    await answerStart(c, kind: "editor", session: "e1")
    #expect(contents(model) == [.conversation, column(viewerItem(id)), column(editorItem(id))])
  }

  @Test func openInViewerOnAnEditorOpensANewViewerColumn() async throws {
    let (model, c, id, _, scratch) = try await rig()
    _ = scratch
    _ = try await unsavedEditorColumn(model, c, id)
    let before = saves(c)
    #expect(model.canOpenFileInFront(as: .viewer))
    #expect(!model.canOpenFileInFront(as: .editor), "greyed on an editor")
    model.openFileInFront(as: .viewer)
    await settleMainQueue()
    #expect(contents(model) == [.conversation, column(editorItem(id)), column(viewerItem(id))])
    #expect(saves(c) == before + 1, "leaving the editor saves at once")
    // Again, from the editor: the viewer's column comes forward, no new column.
    model.macroWindow.activeColumn = try active(model, editorItem(id))
    model.openFileInFront(as: .viewer)
    #expect(model.selectedRow?.columns.count == 3)
    #expect(model.selectedRow?.frontIndex == 2, "the viewer's column in front")
    #expect(model.macroWindow.activeColumn == (try active(model, viewerItem(id))))
  }

  // MARK: The menu

  @Test func contentHasViewerAndEditorWithTheirOptionAlternates() {
    let items = ViewMenuOwner.fileKindItems()
    #expect(items.map(\.title) == ["Viewer", "Open in Viewer", "Editor", "Open in Editor"])
    #expect(items.map(\.isAlternate) == [false, true, false, true])
    #expect(items.map(\.keyEquivalentModifierMask) == [[], .option, [], .option])
    #expect(items.allSatisfy { $0.keyEquivalent.isEmpty }, "no new shortcuts")
    #expect(items.map { ViewMenuOwner.fileKind(of: $0) } == [.viewer, .viewer, .editor, .editor])
  }
}
