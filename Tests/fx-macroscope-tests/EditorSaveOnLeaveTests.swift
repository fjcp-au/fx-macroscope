import EditorCore
import Foundation
import MacroHarness
import MacsModel
import MacsTestSupport
import MicroProtocol
import Testing

@testable import fx_macroscope

/// Leaving an editor in any way saves at once (macs-11; fx-agents-arch's
/// `2026-12-06-menus-redesign-design.md`), not a second after the last edit: its column's ✕
/// (closing or hiding it), its file closing, another column of its row coming to the front,
/// its column's tab going behind another or off screen in tab view (macs-24), and the app
/// going back. A window closing and a view's ✕ with another left are `EditorColumnTests`'.
@MainActor
struct EditorSaveOnLeaveTests {
  typealias FakeConnection = WindowHarnessTests.FakeConnection

  private final class Made { var value: [FakeConnection] = [] }
  private let made = Made()

  /// A window over a harness that offers viewers and editors, its microspace `ms` holding
  /// `a.md` on disk.
  private func rig() async throws -> (AppModel, FakeConnection, MicroSpace.ID, URL, ScratchDir) {
    let scratch = try ScratchDir()
    let root = scratch.url.appendingPathComponent("root").standardizedFileURL
    try scratch.dir("root/ms")
    try scratch.file("root/ms/a.md")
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

  private func event(_ c: FakeConnection, _ payload: String) async {
    c.feed(#"{"type":"event","session":"e1","payload":\#(payload)}"#)
    await settleMainQueue()
  }

  /// Makes the editor `e1` the writer of `a.md`, with an edit not yet saved.
  private func unsavedEdit(_ model: AppModel, _ c: FakeConnection, _ id: MicroSpace.ID) async throws
    -> ViewerSession
  {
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
    return editor
  }

  /// `a.md`'s viewer opened from the list as `v1`, Macromail selected, and the file shown
  /// in a column of Macromail's row (its `.viewer` column, 153923); then that column flipped
  /// to its editor `e1` in place (View › Editor), in front, with an edit not yet saved. The
  /// editor, and its column's index in the row.
  private func editorInRow(
    _ model: AppModel, _ c: FakeConnection, _ id: MicroSpace.ID
  ) async throws -> (ViewerSession, index: Int) {
    model.selectMacromail()
    _ = try #require(model.openViewer(path: "a.md", in: id, selecting: false))
    await answerStart(c, kind: "viewer", session: "v1")
    let column = RowColumn.Content.viewer(microspace: id, path: "a.md")
    model.showInRow(column)
    let index = try #require(model.selectedRow?.index(of: column))
    model.flipRowColumn(at: index, to: .editor)
    await answerStart(c, kind: "editor", session: "e1")
    let editor = try await unsavedEdit(model, c, id)
    try #require(model.selectedRow?.columns[index].content == .item(editorItem(id)))
    try #require(model.rowFrontEditor == editorItem(id), "the editor in front")
    return (editor, index)
  }

  private func editorItem(_ id: MicroSpace.ID) -> Placed { .editor(microspace: id, path: "a.md") }

  /// The `editor-save` frames sent up so far, by their place among the requests.
  private func saveIndices(_ c: FakeConnection) -> [Int] {
    c.requests.indices.filter {
      c.requests[$0]["type"] as? String == "input"
        && (c.requests[$0]["payload"] as? [String: Any])?["type"] as? String == "editor-save"
    }
  }

  // MARK: Its column's ✕

  @Test func theLastViewsCrossSavesBeforeTheStop() async throws {
    let (model, c, id, _, scratch) = try await rig()
    _ = scratch
    let (_, index) = try await editorInRow(model, c, id)
    let before = saveIndices(c).count
    model.closeRowColumn(at: index)
    await settleMainQueue()
    #expect(saveIndices(c).count == before + 1, "saved at once")
    c.feed(
      #"{"type":"sessions","req":"\#(c.lastReq(of: "list") ?? "?")","sessions":[{"session":"e1","kind":"editor","location":"ms","watchers":1,"summary":{"path":"a.md","microspace":"ms","state":"ok"}}]}"#
    )
    await settleMainQueue()
    await settleMainQueue()
    let stop = try #require(c.requests.lastIndex { $0["type"] as? String == "stop" })
    #expect(try #require(saveIndices(c).last) < stop, "the save goes ahead of the stop")
  }

  @Test func hidingAnEditorThatHoldsTheFilesAgentSavesAtOnce() async throws {
    let (model, c, id, _, scratch) = try await rig()
    _ = scratch
    _ = try #require(model.openEditor(path: "a.md", in: id))
    await answerStart(c, kind: "editor", session: "e1")
    let editor = try await unsavedEdit(model, c, id)
    _ = try #require(model.openViewer(path: "a.md", in: id))
    await answerStart(c, kind: "viewer", session: "v1")
    model.openInColumn(editorItem(id))
    let before = saveIndices(c).count
    model.closeColumn(try #require(model.columnShowing(editorItem(id))))
    await settleMainQueue()
    #expect(model.isHidden(editor), "hidden, as ever")
    #expect(saveIndices(c).count == before + 1, "saved at once")
  }

  // MARK: Its file closing

  @Test func closingTheFilesSessionsSavesItsEditorFirst() async throws {
    let (model, c, id, _, scratch) = try await rig()
    _ = scratch
    let (editor, _) = try await editorInRow(model, c, id)
    let before = saveIndices(c).count
    model.closeFileSessions(model.fileGroup(of: editor))
    await settleMainQueue()
    #expect(saveIndices(c).count == before + 1, "saved at once")
    #expect(model.viewer(editor.id) == nil)
  }

  // MARK: Switching away

  /// The row's own tab or column forward (`selectRowFront`), as the strip's tab was.
  @Test func anotherRowColumnComingToTheFrontSavesTheEditorLeft() async throws {
    let (model, c, id, _, scratch) = try await rig()
    _ = scratch
    let (_, index) = try await editorInRow(model, c, id)
    let before = saveIndices(c).count
    model.selectRowFront(index)
    #expect(saveIndices(c).count == before, "the editor already in front saves nothing")
    model.selectRowFront(0)
    await settleMainQueue()
    #expect(model.selectedRow?.frontIndex == 0, "the conversation in front")
    #expect(saveIndices(c).count == before + 1, "leaving it saves at once")
    model.selectRowFront(index)
    await settleMainQueue()
    #expect(model.rowFrontEditor == editorItem(id))
    #expect(saveIndices(c).count == before + 1, "coming to an editor saves nothing")
  }

  // Not tested here: leaving an editor's row tab in a file's bar in Tabs (by a tab click, or
  // by selecting another item), and that a viewer's saves nothing. A file alone has no tab
  // bar since 103321 (Tabs needs an attached agent's pane), so these cases need a real
  // `ProtocolPane`: they are `OutsideEditorSaveOnLeaveTests`'.

  @Test func theAppGoingBackSavesItsEditorsOnce() async throws {
    let (model, c, id, _, scratch) = try await rig()
    _ = scratch
    _ = try await editorInRow(model, c, id)
    var front: FrontView? = .window
    model.frontView = { front }
    let before = saveIndices(c).count
    model.syncFocus()
    await settleMainQueue()
    #expect(saveIndices(c).count == before, "coming forward saves nothing")
    front = nil
    model.syncFocus()
    await settleMainQueue()
    #expect(saveIndices(c).count == before + 1, "going back saves at once")
    model.syncFocus()
    await settleMainQueue()
    #expect(saveIndices(c).count == before + 1, "only on the change")
  }

  // MARK: Never for a file gone from disk

  /// A file deleted under an editor with edits waiting stays gone: a plain save would be
  /// Save Again, which writes it back. Neither the app going back nor its column's ✕
  /// sends one; the harness's own save on stop (`if_present`) covers the ✕.
  @Test func leavingAnEditorWhoseFileHasGoneSavesNothing() async throws {
    let (model, c, id, _, scratch) = try await rig()
    _ = scratch
    let (editor, index) = try await editorInRow(model, c, id)
    await event(c, #"{"type":"editor-state","state":"missing","rev":1,"saved_rev":1}"#)
    let document = try #require(editor.editor)
    try #require(document.state == .missing)
    try #require(document.isUnsaved)
    let before = saveIndices(c).count
    var front: FrontView? = .window
    model.frontView = { front }
    model.syncFocus()
    front = nil
    model.syncFocus()
    await settleMainQueue()
    #expect(saveIndices(c).count == before, "the app going back saves nothing")
    model.closeRowColumn(at: index)
    await settleMainQueue()
    c.feed(
      #"{"type":"sessions","req":"\#(c.lastReq(of: "list") ?? "?")","sessions":[{"session":"e1","kind":"editor","location":"ms","watchers":1,"summary":{"path":"a.md","microspace":"ms","state":"missing"}}]}"#
    )
    await settleMainQueue()
    await settleMainQueue()
    #expect(c.requests.contains { $0["type"] as? String == "stop" }, "the editor stops")
    #expect(saveIndices(c).count == before, "its column's ✕ sends no save before the stop")
  }
}
