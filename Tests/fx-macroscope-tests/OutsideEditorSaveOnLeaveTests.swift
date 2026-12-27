import AppKit
import EditorCore
import Foundation
import MacroHarness
import MacsModel
import MacsTerminal
import MacsTestSupport
import MicroProtocol
import Testing

@testable import fx_macroscope

/// Leaving an editor's column tab saves at once, once; leaving a viewer's saves nothing
/// (macs-11, macs-24). Since the strip folded into the rows (153923) the columns are the row's,
/// and their tabs `.row(i)`: an editor's is an `.item(.editor)` column. The attached agent has
/// a stamp: an agent with none has no key, so no row and no columns. The four cases
/// `EditorSaveOnLeaveTests` lost when 103321 made a file alone have no tab bar: Tabs needs
/// an agent attached to the file and shown beside it, so
/// the window's file panels get a real `ProtocolPane` (the rig of
/// `OutsideFileViewerAloneSnapshotTests`, over a fake harness so nothing is launched).
/// Outside the sandbox, as the other suites that build a real pane; run via `swift-test-outside`.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real ProtocolPane; run via swift-test-outside"))
struct OutsideEditorSaveOnLeaveTests {
  typealias FakeConnection = WindowHarnessTests.FakeConnection

  /// Real panes, so an attached agent's panels can have a conversation tab.
  private struct RealPaneFactory: SessionPaneFactory {
    func makePane() -> SessionPane { ProtocolPane(activityInterval: 3600) }
  }

  private final class Made { var value: [FakeConnection] = [] }
  private let made = Made()

  private func rig() async throws -> (AppModel, FakeConnection, MicroSpace.ID, ScratchDir) {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let scratch = try ScratchDir()
    let root = scratch.url.appendingPathComponent("root").standardizedFileURL
    try scratch.dir("root/ms")
    try scratch.file("root/ms/a.md")
    let microspace = root.appendingPathComponent("ms")
    let model = AppModel(factory: RealPaneFactory(), validate: { .success($0) })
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
    return (model, c, id, scratch)
  }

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

  private func editorItem(_ id: MicroSpace.ID) -> Placed { .editor(microspace: id, path: "a.md") }

  /// `a.md`'s viewer `v1` selected, its panels in Tabs (`tabView`); then its editor `e1`, with
  /// an edit not yet saved, and a viewer of it, as columns of the row: their tabs.
  private func editorInRow(
    _ model: AppModel, _ c: FakeConnection, _ id: MicroSpace.ID
  ) async throws -> (AgentPanels, editorTab: PanelTab, viewerTab: PanelTab) {
    let viewer = try #require(model.openViewer(path: "a.md", in: id))
    await answerStart(c, kind: "viewer", session: "v1")
    let panels = try await tabView(model, id, viewer)
    model.editFile(path: "a.md", in: id)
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
    model.openInColumn(.item(.viewer(microspace: id, path: "a.md")))
    await settleMainQueue()
    let editorTab = try #require(
      panels.tabs.first { panels.content(of: $0) == .item(editorItem(id)) },
      "the editor is a column of the row")
    let viewerTab = try #require(
      panels.tabs.first { panels.content(of: $0) == .viewer(microspace: id, path: "a.md") },
      "the viewer is a column of the row")
    return (panels, editorTab, viewerTab)
  }

  /// The `editor-save` frames sent up so far, by their place among the requests.
  private func saveIndices(_ c: FakeConnection) -> [Int] {
    c.requests.indices.filter {
      c.requests[$0]["type"] as? String == "input"
        && (c.requests[$0]["payload"] as? [String: Any])?["type"] as? String == "editor-save"
    }
  }

  /// The attached agent's conversation: a stamp, so the agent has a key, and the row one.
  static let attachedStamp = "2026-12-07-090000+0800"

  /// An agent attached to `a.md` and shown beside it, the file's panels in Tabs: the row's
  /// columns are tabs of the file's bar.
  private func tabView(_ model: AppModel, _ id: MicroSpace.ID, _ editor: ViewerSession)
    async throws -> AgentPanels
  {
    let session = try #require(
      model.store.addSession(
        to: id, kind: .microAgent, conversation: Self.attachedStamp, selecting: false))
    model.store.recordAttachedFile(session.id, path: "a.md")
    model.attachPane(to: session, in: try #require(model.store.microspace(id)))
    await settleMainQueue()
    model.setAgentShown(true, for: FilePlace(microspaceID: id, path: "a.md"))
    model.setSelectedViewer(model.primaryViewer(of: editor).id)
    let panels = try #require(model.selectedPanels)
    #expect(panels.hasConversation, "the attached agent's pane is beside the file")
    #expect(panels.layoutKey?.stamp == Self.attachedStamp, "the attached agent's stamp keys the row")
    panels.setArrangement(.tabs)
    #expect(panels.arrangement == .tabs)
    model.syncFocus()
    await settleMainQueue()
    return panels
  }

  private func otherItem(_ model: AppModel, _ id: MicroSpace.ID) throws -> Session.ID {
    try #require(model.store.addSession(to: id, conversation: "conv-x", selecting: false)).id
  }

  @Test func anotherTabComingForwardSavesTheEditorsColumnLeft() async throws {
    let (model, c, id, scratch) = try await rig()
    _ = scratch
    let (panels, editorTab, _) = try await editorInRow(model, c, id)
    panels.select(editorTab)
    await settleMainQueue()
    let before = saveIndices(c).count
    panels.select(.conversation)
    await settleMainQueue()
    #expect(saveIndices(c).count == before + 1, "leaving it saves at once, once")
  }

  @Test func aViewersColumnTabLeftSavesNothing() async throws {
    let (model, c, id, scratch) = try await rig()
    _ = scratch
    let (panels, _, viewerTab) = try await editorInRow(model, c, id)
    panels.select(viewerTab)
    await settleMainQueue()
    let before = saveIndices(c).count
    panels.select(.conversation)
    await settleMainQueue()
    #expect(saveIndices(c).count == before)
  }

  /// Another item selected while the editor's column tab is in front: the column leaves the
  /// screen with no tab clicked, and saves.
  @Test func switchingItemsWithTheEditorsColumnTabInFrontSavesIt() async throws {
    let (model, c, id, scratch) = try await rig()
    _ = scratch
    let (panels, editorTab, _) = try await editorInRow(model, c, id)
    let other = try otherItem(model, id)
    panels.select(editorTab)
    model.syncFocus()
    await settleMainQueue()
    let before = saveIndices(c).count
    model.select(other)
    await settleMainQueue()
    #expect(saveIndices(c).count == before + 1, "saved at once, once")
    model.syncFocus()
    await settleMainQueue()
    #expect(saveIndices(c).count == before + 1, "only on the switch")
  }

  @Test func switchingItemsWithAViewersColumnTabInFrontSavesNothing() async throws {
    let (model, c, id, scratch) = try await rig()
    _ = scratch
    let (panels, _, viewerTab) = try await editorInRow(model, c, id)
    let other = try otherItem(model, id)
    panels.select(viewerTab)
    model.syncFocus()
    await settleMainQueue()
    let before = saveIndices(c).count
    model.select(other)
    await settleMainQueue()
    #expect(saveIndices(c).count == before)
  }
}
