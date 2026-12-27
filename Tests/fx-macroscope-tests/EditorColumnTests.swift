import EditorCore
import Foundation
import MacroHarness
import MacsModel
import MacsTestSupport
import MicroProtocol
import Testing

@testable import fx_macroscope

/// One editor per file (macs-29, 084224): Edit on a viewer's column of a row flips it to
/// the file's editor in place (153923), Edit in a file's menu opens it in a column, a
/// second Edit reveals that column, the side panel draws an editor only when Edit flipped
/// it there (122511), and its column's ✕ closes it. Each window has its own view of it
/// (macs-22): a ✕ with another view left closes only that view, and saves at once.
@MainActor
struct EditorColumnTests {
  typealias FakeConnection = WindowHarnessTests.FakeConnection

  private final class Made { var value: [FakeConnection] = [] }
  private let made = Made()

  /// A window over a harness that offers viewers and editors, its microspace `ms` holding
  /// `a.md`, `b.swift` and `pic.png` on disk.
  private func rig() async throws -> (AppModel, FakeConnection, MicroSpace.ID, URL, ScratchDir) {
    let scratch = try ScratchDir()
    let root = scratch.url.appendingPathComponent("root").standardizedFileURL
    try scratch.dir("root/ms")
    for file in ["root/ms/a.md", "root/ms/b.swift", "root/ms/pic.png"] { try scratch.file(file) }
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

  /// Answers the window's latest start of `kind` as session `session`.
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

  /// Answers the latest `list` (the one a close asks for): `e1`, watched by macs alone.
  private func onlyMacsWatches(_ c: FakeConnection) async {
    c.feed(
      #"{"type":"sessions","req":"\#(c.lastReq(of: "list") ?? "?")","sessions":[{"session":"e1","kind":"editor","location":"ms","watchers":1,"summary":{"path":"a.md","microspace":"ms","state":"ok"}}]}"#
    )
    await settleMainQueue()
    await settleMainQueue()
  }

  /// The last stop or detach the window sent.
  private func lastRelease(_ c: FakeConnection) -> [String: Any]? {
    c.requests.last { ["stop", "detach"].contains($0["type"] as? String ?? "") }
  }

  /// `a.md` opened as `v1` with an open row, Macromail selected (a file left behind by a
  /// selection closes), then shown in a column of Macromail's row (its `.viewer` column,
  /// 153923): its viewer, and the column's index in the row.
  private func viewerInRow(
    _ model: AppModel, _ c: FakeConnection, _ id: MicroSpace.ID
  ) async throws -> (ViewerSession, Int) {
    model.selectMacromail()
    let viewer = try #require(model.openViewer(path: "a.md", in: id, selecting: false))
    await answerStart(c, kind: "viewer", session: "v1")
    let column = RowColumn.Content.viewer(microspace: id, path: "a.md")
    model.showInRow(column)
    return (viewer, try #require(model.selectedRow?.index(of: column)))
  }

  /// The selected item's row, its columns' contents.
  private func contents(_ model: AppModel) -> [RowColumn.Content]? {
    model.selectedRow?.columns.map(\.content)
  }

  private func editorItem(_ id: MicroSpace.ID, _ path: String = "a.md") -> Placed {
    .editor(microspace: id, path: path)
  }

  // MARK: Edit on a viewer

  @Test func editInAViewersColumnFlipsItToTheEditorInPlace() async throws {
    let (model, c, id, _, scratch) = try await rig()
    _ = scratch
    let (viewer, index) = try await viewerInRow(model, c, id)
    model.flipRowColumn(at: index, to: .editor)
    await answerStart(c, kind: "editor", session: "e1")
    #expect(contents(model) == [.conversation, .item(editorItem(id))], "the same column")
    #expect(model.columnShowing(editorItem(id)) != nil)
    #expect(model.viewer(viewer.id) === viewer, "the viewer stays open: it has a row")
    #expect(model.frontViewer(of: viewer).kind == .viewer, "its View tab stays in front")
    #expect(model.viewers.filter { $0.kind == .editor }.count == 1)
  }

  @Test func aFileOpenOnlyForColumnsGetsAnEditorWithoutARow() async throws {
    let (model, c, id, microspace, scratch) = try await rig()
    _ = scratch
    model.selectMacromail()
    model.openFileInColumn(url: microspace.appendingPathComponent("a.md"))
    await answerStart(c, kind: "viewer", session: "v1")
    #expect(model.viewers.isEmpty, "the row's viewer column, with no list session (103614)")
    let index = try #require(model.selectedRow?.index(of: .viewer(microspace: id, path: "a.md")))
    model.flipRowColumn(at: index, to: .editor)
    await answerStart(c, kind: "editor", session: "e1")
    let editor = try #require(model.viewer(placed: editorItem(id)))
    #expect(editor.columnOnly, "open only for columns, as the file was")
    #expect(model.isColumnOnly(editor))
    #expect(model.sidebarViewers(in: id, folder: nil).isEmpty, "no open row")
  }

  @Test func aSecondEditRevealsTheEditorsColumn() async throws {
    let (model, c, id, _, scratch) = try await rig()
    _ = scratch
    let (viewer, index) = try await viewerInRow(model, c, id)
    model.flipRowColumn(at: index, to: .editor)
    await answerStart(c, kind: "editor", session: "e1")
    let column = RowColumn.Content.item(editorItem(id))
    model.selectRowFront(0)
    model.editViewer(viewer.id)
    #expect(contents(model) == [.conversation, column], "no second editor column")
    #expect(model.macroWindow.activeColumn == .row(.macromail, column), "Edit reveals it")
    model.selectRowFront(0)
    _ = model.openEditor(path: "a.md", in: id)
    #expect(model.macroWindow.activeColumn == .row(.macromail, column), "opening it again too")
    #expect(model.viewers.filter { $0.kind == .editor }.count == 1)
  }

  // MARK: In several windows (macs-22)

  /// The file's editor, flipped from a viewer's column of Macromail's row in the first
  /// window, made the writer with an edit not yet saved; then a second window, whose
  /// selected item (`b.swift`) shows it too: another item's row, so each window's column
  /// is its own (153923). The editor, and the two windows.
  private func editorInTwoWindows(
    _ model: AppModel, _ c: FakeConnection, _ id: MicroSpace.ID
  ) async throws -> (ViewerSession, MacroWindow, MacroWindow) {
    let one = model.macroWindow
    let (_, index) = try await viewerInRow(model, c, id)
    model.flipRowColumn(at: index, to: .editor)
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
    let two = model.addWindow()
    model.within(two) { _ = model.openViewer(path: "b.swift", in: id) }
    await answerStart(c, kind: "viewer", session: "v2")
    model.within(two) { model.openInColumn(editorItem(id)) }
    return (editor, one, two)
  }

  /// The `editor-save` frames sent up so far.
  private func saves(_ c: FakeConnection) -> Int {
    c.requests.filter {
      $0["type"] as? String == "input"
        && ($0["payload"] as? [String: Any])?["type"] as? String == "editor-save"
    }.count
  }

  @Test func anotherWindowGetsAViewOfItsOwn() async throws {
    let (model, c, id, _, scratch) = try await rig()
    _ = scratch
    let (editor, one, two) = try await editorInTwoWindows(model, c, id)
    let places = model.placements.places(of: editorItem(id))
    #expect(places.map(\.window) == [one.id, two.id].sorted { $0.uuidString < $1.uuidString })
    let strip = model.within(two) { model.stripColumns.map(\.item) }
    #expect(strip == [editorItem(id)], "a column of its own there")
    #expect(model.viewers.filter { $0.kind == .editor }.map(\.id) == [editor.id], "one editor")
    #expect(!model.hasOneHost(editorItem(id)))
    #expect(model.windowShowing(elsewhere: editorItem(id)) == nil, "no placeholder")
    // Edit again in either window opens no third view.
    model.within(two) { _ = model.openEditor(path: "a.md", in: id) }
    #expect(model.placements.places(of: editorItem(id)).count == 2, "no third view")
  }

  @Test func aViewsCrossSavesAtOnceAndLeavesTheOtherWindowsView() async throws {
    let (model, c, id, _, scratch) = try await rig()
    _ = scratch
    let (editor, one, two) = try await editorInTwoWindows(model, c, id)
    let before = saves(c)
    let column = try #require(model.within(two) { model.columnShowing(editorItem(id)) })
    model.within(two) { model.closeColumn(column) }
    await settleMainQueue()
    #expect(saves(c) == before + 1, "saved at once")
    #expect(lastRelease(c) == nil, "the editor stays open")
    #expect(model.viewer(editor.id) === editor)
    #expect(model.placements.places(of: editorItem(id)).map(\.window) == [one.id], "the first window's view stays")
    #expect(model.closingEditorID == nil, "no question")

    // The last view's ✕ closes the editor, as ever.
    let last = try #require(model.within(one) { model.columnShowing(editorItem(id)) })
    model.within(one) { model.closeColumn(last) }
    await settleMainQueue()
    #expect(model.viewer(editor.id) == nil)
    await onlyMacsWatches(c)
    #expect(lastRelease(c)?["session"] as? String == "e1")
  }

  @Test func closingAWindowSavesItsEditorAndLeavesTheOthersView() async throws {
    let (model, c, id, _, scratch) = try await rig()
    _ = scratch
    let (editor, one, two) = try await editorInTwoWindows(model, c, id)
    let before = saves(c)
    model.removeWindow(two)
    await settleMainQueue()
    #expect(saves(c) == before + 1, "saved at once")
    #expect(lastRelease(c) == nil)
    #expect(model.viewer(editor.id) === editor)
    #expect(model.placements.places(of: editorItem(id)).map(\.window) == [one.id])
  }

  // MARK: The side panel draws an editor only when flipped in place (122511)

  @Test func aColumnedEditorNeverShowsInTheSidePanel() async throws {
    let (model, c, id, _, scratch) = try await rig()
    _ = scratch
    let (viewer, index) = try await viewerInRow(model, c, id)
    _ = model.openEditor(path: "a.md", in: id, selecting: false)
    await answerStart(c, kind: "editor", session: "e1")
    #expect(model.sidePanelFiles(of: viewer).map(\.kind) == [.viewer], "no column: hidden")
    #expect(model.isHidden(try #require(model.viewer(placed: editorItem(id)))))
    model.flipRowColumn(at: index, to: .editor)
    #expect(model.sidePanelFiles(of: viewer).map(\.kind) == [.viewer])
    #expect(model.sidePanelColumn == nil, "the viewer stays in the side panel")
  }

  @Test func selectingAnEditorOnlyFileOpensItsViewerInTheSidePanel() async throws {
    let (model, c, id, _, scratch) = try await rig()
    _ = scratch
    // Hidden first, as an agent's editor is: its row's click shows a viewer.
    let editor = try #require(model.openEditor(path: "b.swift", in: id, selecting: false))
    await answerStart(c, kind: "editor", session: "e1")
    model.selectViewer(editor.id)
    await answerStart(c, kind: "viewer", session: "v1")
    #expect(model.selectedViewer?.kind == .viewer, "its viewer, opened now")
    #expect(model.placements.shown(at: .sidePanel(model.macroWindow.id)) == .item(.viewer(microspace: id, path: "b.swift")))
    #expect(model.isHidden(editor), "the editor stays hidden")
    #expect(model.sidePanelColumn == nil)
    model.openInColumn(editorItem(id, "b.swift"))
    #expect(model.columnShowing(editorItem(id, "b.swift")) != nil)
    #expect(model.selectedViewer?.kind == .viewer, "the side panel keeps the viewer")
  }

  @Test func aSelectedHiddenEditorStaysBehindTheViewer() async throws {
    let (model, c, id, _, scratch) = try await rig()
    _ = scratch
    let viewer = try #require(model.openViewer(path: "a.md", in: id))
    await answerStart(c, kind: "viewer", session: "v1")
    let editor = try #require(model.openEditor(path: "a.md", in: id, selecting: false))
    model.selectViewer(editor.id)
    await answerStart(c, kind: "editor", session: "e1")
    #expect(model.frontViewer(of: viewer).kind == .viewer, "selected, the editor stays behind")
    #expect(model.isHidden(editor))
    model.openInColumn(editorItem(id))
    #expect(model.columnShowing(editorItem(id)) != nil)
    #expect(!model.isHidden(editor))
    #expect(model.frontViewer(of: viewer).kind == .viewer)
    let item = Placed.item(.viewer(microspace: id, path: "a.md"))
    #expect(model.fileItem(of: viewer) == item)
    #expect(model.columnItem(for: .viewer(viewer.id)) == item, "Open in Content Panel adds a view")
  }

  // MARK: Editors in a column, and the side panel only flipped in place

  /// `item` has a column in this window's strip and the side panel doesn't show it: an editor
  /// is in a column or flipped in place (122511), never both.
  private func inAColumn(_ model: AppModel, _ item: Placed) -> Bool {
    model.columnShowing(item) != nil
      && model.placements.shown(at: .sidePanel(model.macroWindow.id)) != item
  }

  @Test func openingAnEditorPutsItInAColumn() async throws {
    let (model, c, id, microspace, scratch) = try await rig()
    _ = scratch
    model.selectMacromail()
    _ = try #require(model.openEditor(path: "a.md", in: id))
    await answerStart(c, kind: "editor", session: "e1")
    #expect(inAColumn(model, editorItem(id)), "openEditor")
    #expect(model.openEditor(of: microspace.appendingPathComponent("b.swift")))
    await answerStart(c, kind: "editor", session: "e2")
    #expect(inAColumn(model, editorItem(id, "b.swift")), "the Finder service, a pending file")
    #expect(model.macroWindow.selectedViewerID == nil, "the side panel keeps what it showed")
  }

  @Test func aTranscriptsLinksAndLinesPutTheEditorInAColumn() async throws {
    let (model, c, id, microspace, scratch) = try await rig()
    _ = scratch
    model.selectMacromail()
    model.openLinkedFile(microspace.appendingPathComponent("b.swift"), other: true)
    await answerStart(c, kind: "editor", session: "e1")
    #expect(inAColumn(model, editorItem(id, "b.swift")), "a link to code, ⌥-clicked (macs-9)")
    model.openLinkedFile(microspace.appendingPathComponent("a.md"), other: false, at: EditorPlace(line: 2))
    await answerStart(c, kind: "editor", session: "e2")
    #expect(inAColumn(model, editorItem(id)), "a link with a line")
    // Its row keeps it past its column's ✕, hidden (`keepsEditor`); the transcript's line
    // puts it back in a column.
    model.closeColumn(try #require(model.columnShowing(editorItem(id))))
    await settleMainQueue()
    #expect(model.viewer(placed: editorItem(id)).map(model.isHidden) == true, "kept, hidden")
    model.revealEditor(path: "a.md", in: id)
    #expect(inAColumn(model, editorItem(id)), "an Opened an editor line")
  }

  @Test func theSidePanelsEditFlipsInPlaceAndFileEditPutsTheEditorInAColumn() async throws {
    let (model, c, id, _, scratch) = try await rig()
    _ = scratch
    let viewer = try #require(model.openViewer(path: "a.md", in: id))
    await answerStart(c, kind: "viewer", session: "v1")
    let viewerItem = Placed.item(.viewer(microspace: id, path: "a.md"))
    model.editViewer(viewer.id)
    await answerStart(c, kind: "editor", session: "e1")
    // The side panel's Edit flips the panel in place (122511): no column.
    let editor = try #require(model.fileSession(.editor, of: viewer))
    #expect(!inAColumn(model, editorItem(id)), "the side panel viewer's Edit flips in place")
    #expect(model.isPanelEditor(editor))
    model.viewEditor(editor.id)
    await settleMainQueue()
    #expect(!model.isPanelEditor(editor))
    #expect(model.placements.shown(at: .sidePanel(model.macroWindow.id)) == viewerItem)
    let row = try #require(
      model.sidebarItems.first { item in
        if case .viewer(let rowID) = item.kind { rowID == viewer.id } else { false }
      })
    model.setSidebarSelection([row.id])
    model.openSelection(as: .editor)
    await answerStart(c, kind: "editor", session: "e2")
    #expect(inAColumn(model, editorItem(id)), "File › Edit")
    #expect(model.placements.shown(at: .sidePanel(model.macroWindow.id)) == viewerItem)
  }

  // MARK: Editing a file (`editFile`; a row's Edit went with macs-15)

  @Test func editingAFileOpensItsEditorInAColumn() async throws {
    let (model, c, id, microspace, scratch) = try await rig()
    _ = scratch
    model.selectMacromail()
    let url = microspace.appendingPathComponent("a.md")
    model.editFile(url, at: EditorPlace(line: 3))
    await answerStart(c, kind: "editor", session: "e1")
    #expect(model.stripColumns.map(\.item) == [editorItem(id)])
    let editor = try #require(model.viewer(placed: editorItem(id)))
    #expect(editor.columnOnly, "a file not open before gets no row")
    #expect(model.macroWindow.selectedViewerID == nil, "the side panel keeps what it showed")
    model.editFile(url)
    #expect(model.stripColumns.count == 1, "a second edit reveals it")
  }

  @Test func editOnAnOpenFileKeepsItsRow() async throws {
    let (model, c, id, microspace, scratch) = try await rig()
    _ = scratch
    model.selectMacromail()
    _ = try #require(model.openViewer(path: "a.md", in: id, selecting: false))
    await answerStart(c, kind: "viewer", session: "v1")
    model.editFile(microspace.appendingPathComponent("a.md"))
    await answerStart(c, kind: "editor", session: "e1")
    let editor = try #require(model.viewer(placed: editorItem(id)))
    #expect(!editor.columnOnly, "the file has a row: its editor joins it")
    #expect(model.stripColumns.map(\.item) == [editorItem(id)])
  }

  // MARK: Its column's ✕

  @Test func anEditorsColumnCrossClosesTheEditorAndKeepsTheViewer() async throws {
    let (model, c, id, _, scratch) = try await rig()
    _ = scratch
    let (viewer, index) = try await viewerInRow(model, c, id)
    model.flipRowColumn(at: index, to: .editor)
    await answerStart(c, kind: "editor", session: "e1")
    model.closeColumn(try #require(model.columnShowing(editorItem(id))))
    await settleMainQueue()
    #expect(contents(model) == [.conversation], "the column goes with its editor")
    #expect(model.viewers.map(\.id) == [viewer.id], "the viewer stays")
    await onlyMacsWatches(c)
    let release = try #require(lastRelease(c))
    #expect(release["type"] as? String == "stop")
    #expect(release["session"] as? String == "e1")
  }

  @Test func theColumnCrossKeepsAnEditorThatHoldsTheFilesAgentAndEditFlipsItInPlace() async throws {
    let (model, c, id, _, scratch) = try await rig()
    _ = scratch
    let editor = try #require(model.openEditor(path: "a.md", in: id))
    await answerStart(c, kind: "editor", session: "e1")
    let viewer = try #require(model.openViewer(path: "a.md", in: id))
    await answerStart(c, kind: "viewer", session: "v1")
    #expect(model.primaryViewer(of: viewer) === editor, "opened first: its row and agent")
    model.openInColumn(editorItem(id))
    model.closeColumn(try #require(model.columnShowing(editorItem(id))))
    await settleMainQueue()
    #expect(model.columnShowing(editorItem(id)) == nil, "the column goes")
    #expect(Set(model.viewers.map(\.id)) == [editor.id, viewer.id], "the editor stays open")
    #expect(model.primaryViewer(of: viewer) === editor, "its row and agent unchanged")
    #expect(model.isHidden(editor), "hidden: shown nowhere")
    #expect(model.sidePanelFiles(of: editor).map(\.kind) == [.viewer], "no Edit tab in the side panel")
    #expect(model.frontViewer(of: editor) === viewer)
    #expect(model.fileItem(of: editor) == .item(.viewer(microspace: id, path: "a.md")))
    #expect(lastRelease(c) == nil, "nothing stopped")
    model.editViewer(viewer.id)
    #expect(!inAColumn(model, editorItem(id)), "flipped in place")
    #expect(model.columnShowing(editorItem(id)) == nil)
    #expect(model.sidePanelFiles(of: editor).map(\.kind) == [.editor])
    #expect(!model.isHidden(editor))
    #expect(Set(model.viewers.map(\.id)) == [editor.id, viewer.id], "the same editor")
  }

  // MARK: Edit on a file shown alone flips in place (122511)

  @Test func editOnALoneFileFlipsThePanelToTheEditorWithNoColumn() async throws {
    let (model, c, id, _, scratch) = try await rig()
    _ = scratch
    let viewer = try #require(model.openViewer(path: "a.md", in: id))
    await answerStart(c, kind: "viewer", session: "v1")
    model.editViewer(viewer.id)
    await answerStart(c, kind: "editor", session: "e1")
    let editor = try #require(model.viewer(placed: editorItem(id)))
    #expect(model.stripColumns.isEmpty, "no column added")
    #expect(model.isPanelEditor(editor))
    #expect(model.frontSession(of: viewer) === editor, "the panel's front session is the editor")
    #expect(model.sidePanelFiles(of: viewer).map(\.kind) == [.editor])
    #expect(!model.isHidden(editor))
    #expect(model.viewers.filter { $0.kind == .editor }.count == 1)
  }

  /// `a.md` opened (viewer `v1`), Edit flipped the panel, the editor `e1` its writer with
  /// an unsaved edit.
  private func panelEditor(
    _ model: AppModel, _ c: FakeConnection, _ id: MicroSpace.ID
  ) async throws -> (ViewerSession, ViewerSession) {
    let viewer = try #require(model.openViewer(path: "a.md", in: id))
    await answerStart(c, kind: "viewer", session: "v1")
    model.editViewer(viewer.id)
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
    return (viewer, editor)
  }

  @Test func viewingAPanelEditorSavesOnceAndClosesTheEditorNothingElseStopped() async throws {
    let (model, c, id, _, scratch) = try await rig()
    _ = scratch
    let (viewer, editor) = try await panelEditor(model, c, id)
    #expect(model.isPanelEditor(editor))
    let before = saves(c)
    model.viewEditor(editor.id)
    await settleMainQueue()
    #expect(saves(c) == before + 1, "one save, not two")
    #expect(model.viewer(editor.id) == nil, "a fellow's editor closes: nothing keeps it")
    #expect(model.frontSession(of: viewer) === viewer)
    #expect(model.stripColumns.isEmpty)
    #expect(model.viewers.map(\.id) == [viewer.id], "the viewer stays")
  }

  @Test func viewingAPanelEditorThatHoldsTheFilesRowKeepsItHiddenAndSaved() async throws {
    let (model, c, id, _, scratch) = try await rig()
    _ = scratch
    // The editor was opened first: it holds the file's row and agent (keepsEditor).
    let editor = try #require(model.openEditor(path: "a.md", in: id, selecting: false))
    await answerStart(c, kind: "editor", session: "e1")
    let viewer = try #require(model.openViewer(path: "a.md", in: id))
    await answerStart(c, kind: "viewer", session: "v1")
    model.editViewer(viewer.id)
    #expect(model.isPanelEditor(editor))
    await event(c, #"{"type":"editor-role","role":"writer"}"#)
    await event(c, #"{"type":"editor-state","state":"ok","rev":1,"saved_rev":1}"#)
    await event(
      c,
      ##"{"type":"editor-content","rev":1,"path":"a.md","media_type":"text/markdown","length":8,"size":8,"sha256":"aa","modified":"2026-11-12T23:40:00+11:00","chunk":0,"chunks":1,"data":"# Notes\n"}"##
    )
    let document = try #require(editor.editor)
    #expect(document.edit([EditorChange(from: 8, to: 8, text: "More\n")]))
    let before = saves(c)
    model.viewEditor(editor.id)
    #expect(saves(c) == before + 1, "saved as it goes behind")
    #expect(model.viewer(editor.id) === editor, "the row's editor stays open")
    #expect(model.isHidden(editor))
  }

  @Test func aWaitingMergeRefusesTheFlipBackAndKeepsTheText() async throws {
    let (model, c, id, _, scratch) = try await rig()
    _ = scratch
    let (viewer, editor) = try await panelEditor(model, c, id)
    await event(
      c,
      #"{"type":"editor-state","state":"merging","detail":{"message":"Changed on disk while your edits waited"},"rev":2,"saved_rev":1}"#
    )
    await event(
      c,
      ##"{"type":"editor-merge","yours_rev":2,"sha256":"85f8","modified":"2026-11-12T23:41:00+11:00","length":20,"differences":[{"yours":{"from":0,"to":11},"disk":{"from":0,"to":8}},{"yours":{"from":11,"to":11},"disk":{"from":8,"to":20}}],"chunk":0,"chunks":1,"data":"# Notes\nAgent line.\n"}"##
    )
    #expect(editor.editor?.merge != nil)
    let before = saves(c)
    model.viewEditor(editor.id)
    model.openOtherKind(viewer.id)
    #expect(model.isPanelEditor(editor), "stays: the merge needs its view")
    #expect(saves(c) == before)
    #expect(model.viewer(editor.id) === editor)
    #expect(!model.canShowFileInFront(as: .viewer), "the menu is greyed")
  }

  @Test func optionClickOnARowTogglesEditAndView() async throws {
    let (model, c, id, _, scratch) = try await rig()
    _ = scratch
    let viewer = try #require(model.openViewer(path: "a.md", in: id))
    await answerStart(c, kind: "viewer", session: "v1")
    model.openOtherKind(viewer.id)
    await answerStart(c, kind: "editor", session: "e1")
    let editor = try #require(model.viewer(placed: editorItem(id)))
    #expect(model.isPanelEditor(editor), "Edit flipped it in place")
    model.openOtherKind(viewer.id)
    await settleMainQueue()
    #expect(model.frontSession(of: viewer) === viewer, "flipped back")
    #expect(model.stripColumns.isEmpty)
  }

  @Test func selectingAHiddenEditorDoesNotMakeItThePanelEditor() async throws {
    let (model, c, id, _, scratch) = try await rig()
    _ = scratch
    let viewer = try #require(model.openViewer(path: "a.md", in: id))
    await answerStart(c, kind: "viewer", session: "v1")
    let editor = try #require(model.openEditor(path: "a.md", in: id, selecting: false))
    await answerStart(c, kind: "editor", session: "e1")
    model.selectViewer(editor.id)
    #expect(!model.isPanelEditor(editor), "only Edit makes one")
    #expect(model.isHidden(editor))
    #expect(model.frontSession(of: viewer) === viewer)
  }

  @Test func theWindowHoldingTheEditorsOnlyColumnClosingLeavesItHidden() async throws {
    let (model, c, id, _, scratch) = try await rig()
    _ = scratch
    let (viewer, index) = try await viewerInRow(model, c, id)
    model.flipRowColumn(at: index, to: .editor)
    await answerStart(c, kind: "editor", session: "e1")
    let editor = try #require(model.viewer(placed: editorItem(id)))
    let one = model.macroWindow
    let two = model.addWindow()
    // The editor's tab in front there (`frontKind == .editor`, as the old rule read it).
    model.within(two) { model.selectViewer(editor.id) }
    // Selecting a hidden editor gives the panel the file's viewer (`giveSidePanelViewer`):
    // the tab in front is set by hand, as a tab click does.
    model.primaryViewer(of: viewer).frontKind = .editor
    #expect(model.primaryViewer(of: viewer).frontKind == .editor)
    model.removeWindow(one)
    await settleMainQueue()
    #expect(!model.isPanelEditor(editor), "a lost last place doesn't flip a panel")
    #expect(model.viewer(editor.id) == nil || model.isHidden(editor), "hidden, or closed")
    #expect(model.frontSession(of: viewer) === viewer)
  }

  @Test func anEditorThatGainsAPlaceAfterTheFlipIsHiddenWhenItLosesItAgain() async throws {
    let (model, c, id, _, scratch) = try await rig()
    _ = scratch
    let (viewer, editor) = try await panelEditor(model, c, id)
    #expect(model.isPanelEditor(editor))
    // A place by any path (an agent's, a detached view): not through `editorTookColumn`.
    let two = model.addWindow()
    _ = model.placements.show(editorItem(id), at: .newColumn(two.id, at: nil), oneHost: false)
    #expect(!editor.shownInPanel, "the place releases the panel")
    model.removeWindow(two)
    await settleMainQueue()
    #expect(!model.isPanelEditor(editor), "not back in the panel")
    #expect(model.viewer(editor.id) == nil || model.isHidden(editor), "hidden, or closed")
    #expect(model.frontSession(of: viewer) === viewer)
  }

  @Test func aSelectionKeepsThePanelOnItsEditorAndTheFileOpen() async throws {
    let (model, c, id, _, scratch) = try await rig()
    _ = scratch
    let viewer = try #require(model.openViewer(path: "a.md", in: id))
    await answerStart(c, kind: "viewer", session: "v1")
    model.editViewer(viewer.id)
    await answerStart(c, kind: "editor", session: "e1")
    let editor = try #require(model.viewer(placed: editorItem(id)))
    let other = try #require(model.openViewer(path: "b.swift", in: id))
    await answerStart(c, kind: "viewer", session: "v2")
    #expect(model.selectedViewer === other)
    #expect(model.viewers.contains { $0 === viewer }, "the file with an editor stays open")
    #expect(model.isPanelEditor(editor), "not hidden, not closed as hidden")
    model.selectViewer(viewer.id)
    #expect(model.frontSession(of: viewer) === editor, "selecting does not switch it back")
    model.giveSidePanelViewers()
    #expect(model.frontSession(of: viewer) === editor, "nor does a relaunch's refill")
  }

  @Test func editOnAFileWithAnEditorColumnBringsThatColumnForward() async throws {
    let (model, c, id, _, scratch) = try await rig()
    _ = scratch
    let (viewer, index) = try await viewerInRow(model, c, id)
    model.flipRowColumn(at: index, to: .editor)
    await answerStart(c, kind: "editor", session: "e1")
    model.editViewer(viewer.id)
    #expect(model.viewers.filter { $0.kind == .editor }.count == 1, "no second editor")
    #expect(model.columnShowing(editorItem(id)) != nil)
    #expect(!model.isPanelEditor(try #require(model.viewer(placed: editorItem(id)))))
  }

  @Test func theColumnCrossKeepsAnEditorOnlyFileOpenedFromTheList() async throws {
    let (model, c, id, _, scratch) = try await rig()
    _ = scratch
    model.selectMacromail()
    let editor = try #require(model.openEditor(path: "b.swift", in: id))
    await answerStart(c, kind: "editor", session: "e1")
    model.openInColumn(editorItem(id, "b.swift"))
    model.closeColumn(try #require(model.columnShowing(editorItem(id, "b.swift"))))
    await settleMainQueue()
    #expect(model.stripColumns.isEmpty)
    #expect(model.viewers.map(\.id) == [editor.id], "its row keeps it")
    #expect(model.isHidden(editor))
    #expect(lastRelease(c) == nil)
    // A click on its row shows a viewer in the side panel, as for any file.
    model.clickViewerRow(editor.id)
    await answerStart(c, kind: "viewer", session: "v1")
    let viewer = try #require(model.viewer(placed: .item(.viewer(microspace: id, path: "b.swift"))))
    #expect(model.primaryViewer(of: viewer) === editor, "the editor keeps its row and agent")
    #expect(model.selectedViewer === viewer)
    #expect(model.placements.shown(at: .sidePanel(model.macroWindow.id)) == .item(.viewer(microspace: id, path: "b.swift")))
    #expect(model.sidePanelFiles(of: editor).map(\.kind) == [.viewer])
    // Edit reveals the hidden editor in a new column.
    model.editFile(path: "b.swift", in: id)
    #expect(inAColumn(model, editorItem(id, "b.swift")))
    #expect(!model.isHidden(editor))
    #expect(model.viewers.filter { $0.kind == .editor }.map(\.id) == [editor.id])
  }

  @Test func theColumnCrossOfASelectedEditorOnlyFileShowsItsViewer() async throws {
    let (model, c, id, _, scratch) = try await rig()
    _ = scratch
    let editor = try #require(model.openEditor(path: "b.swift", in: id, selecting: false))
    await answerStart(c, kind: "editor", session: "e1")
    model.selectViewer(editor.id, keepingTab: true)
    // Its column in its own row (153923: a column is the selected item's).
    model.openInColumn(editorItem(id, "b.swift"))
    model.closeColumn(try #require(model.columnShowing(editorItem(id, "b.swift"))))
    await answerStart(c, kind: "viewer", session: "v1")
    #expect(model.isHidden(editor))
    #expect(model.selectedViewer?.kind == .viewer, "its viewer, opened now")
    #expect(model.placements.shown(at: .sidePanel(model.macroWindow.id)) == .item(.viewer(microspace: id, path: "b.swift")))
  }

  @Test func withAMergeWaitingItsColumnCrossAsksFirst() async throws {
    let (model, c, id, _, scratch) = try await rig()
    _ = scratch
    let (viewer, index) = try await viewerInRow(model, c, id)
    model.flipRowColumn(at: index, to: .editor)
    await answerStart(c, kind: "editor", session: "e1")
    await event(c, #"{"type":"editor-role","role":"writer"}"#)
    await event(c, #"{"type":"editor-state","state":"ok","rev":1,"saved_rev":1}"#)
    await event(
      c,
      ##"{"type":"editor-content","rev":1,"path":"a.md","media_type":"text/markdown","length":8,"size":8,"sha256":"aa","modified":"2026-11-12T23:40:00+11:00","chunk":0,"chunks":1,"data":"# Notes\n"}"##
    )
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
    let editor = try #require(model.viewer(placed: editorItem(id)))
    #expect(editor.editor?.merge != nil)
    let column = try #require(model.columnShowing(editorItem(id)))
    model.closeColumn(column)
    #expect(model.closingEditorID == editor.id)
    #expect(model.closingEditorColumn == column)
    #expect(lastRelease(c) == nil, "not yet")
    model.finishClosingEditor(editor.id, with: nil)
    #expect(model.closingEditorColumn == nil)
    #expect(model.columnShowing(editorItem(id)) == column, "Cancel keeps it")

    model.closeColumn(column)
    model.closingEditorID = nil  // the dialog's dismissal may come before its answer
    model.finishClosingEditor(editor.id, with: .disk)
    await settleMainQueue()
    #expect(model.columnShowing(editorItem(id)) == nil)
    #expect(model.viewers.map(\.id) == [viewer.id], "only the editor closes")
    await onlyMacsWatches(c)
    let release = try #require(lastRelease(c))
    #expect(release["session"] as? String == "e1")
  }
}
