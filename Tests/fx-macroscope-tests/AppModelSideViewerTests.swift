import Foundation
import MacroHarness
import MacsSharedCore
import MacsTerminal
import MacsTestSupport
import MicroProtocol
import Testing

@testable import fx_macroscope
import MacsModel

/// A viewer in a column of the selected item's row (153923; once a side slot, backlog
/// `20261121041238`): a bare viewer beside the conversation, with no navigation row and no
/// file agent. The row is the item's, kept in the layouts; the swap on a selection change
/// starts the viewers its `.viewer` columns name.
@MainActor
struct AppModelSideViewerTests {
  typealias FakeConnection = WindowHarnessTests.FakeConnection

  private final class Made { var value: [FakeConnection] = [] }

  /// A window with a harness that starts viewers, its microspace `ms/a` holding three files.
  private func rig() async throws -> (AppModel, MicroSpace.ID, ScratchDir) {
    let scratch = try ScratchDir()
    let root = scratch.url.appendingPathComponent("ms").standardizedFileURL
    try scratch.dir("ms/a")
    for file in ["ms/a/plan.html", "ms/a/notes.md", "ms/a/third.md"] { try scratch.file(file) }
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.validate = { .success($0) }
    let model = manager.makeModel()
    let made = Made()
    model.makeHarness = { root in
      WindowHarness(root: root) { _, deliver in
        let connection = FakeConnection(deliver: deliver)
        made.value.append(connection)
        return connection
      }
    }
    model.openTestMacrospace(root.path, microspaces: [root.appendingPathComponent("a").path])
    try #require(model.windowHarness).start()
    let connection = try #require(made.value.last)
    connection.feed(
      #"{"type":"hello","protocol":1,"version":"0.9.0","kinds":["agent","mover","terminal","viewer","editor"],"root":"\#(root.path)","client":1}"#
    )
    for _ in 0..<3 {
      await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
    }
    let id = try #require(model.store.microspaces.first?.id)
    return (model, id, scratch)
  }

  /// A viewer column of `path` in `ms`.
  private func viewerColumn(_ ms: MicroSpace.ID, _ path: String) -> RowColumn.Content {
    .viewer(microspace: ms, path: path)
  }

  /// The live viewer behind the selected row's column for `path` (`liveContent(of:)`).
  private func viewer(_ model: AppModel, _ ms: MicroSpace.ID, _ path: String) -> SideViewer? {
    model.liveContent(of: viewerColumn(ms, path))?.viewer
  }

  /// The selected row's contents, left to right.
  private func contents(_ model: AppModel) -> [RowColumn.Content]? {
    model.selectedRow?.columns.map(\.content)
  }

  /// Shows a viewer of `path` in the selected item's row, at its end.
  private func show(_ model: AppModel, _ ms: MicroSpace.ID, _ path: String) {
    model.showInRow(viewerColumn(ms, path))
  }

  /// The index of `path`'s column in the selected row.
  private func index(_ model: AppModel, _ ms: MicroSpace.ID, _ path: String) -> Int? {
    model.selectedRow?.index(of: viewerColumn(ms, path))
  }

  @Test func openingShowsTheFileWithNoRowAndNoAgent() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    model.selectMacromail()
    let file = FilePlace(microspaceID: ms, path: "plan.html")
    #expect(model.canOpenInSideColumn(file))
    show(model, ms, "plan.html")
    #expect(contents(model) == [.conversation, viewerColumn(ms, "plan.html")])
    let side = try #require(viewer(model, ms, "plan.html"), "the swap starts the column's viewer")
    #expect(side.place == file)
    #expect(side.session.kind == .viewer)
    #expect(model.viewers.isEmpty, "no navigation row")
    #expect(model.attachedAgent(beside: side.session) == nil, "no agent")
    #expect(model.macroWindow.selectedViewerID == nil, "never the selection")
  }

  @Test func closingAColumnTakesItOutAndEndsItsSession() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    model.selectMacromail()
    show(model, ms, "plan.html")
    let session = try #require(viewer(model, ms, "plan.html")?.session)
    model.closeRowColumn(at: try #require(index(model, ms, "plan.html")))
    #expect(contents(model) == [.conversation])
    #expect(session.handle.isClosed)
    #expect(viewer(model, ms, "plan.html") == nil)
  }

  @Test func closingOneColumnLeavesTheOther() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    model.selectMacromail()
    show(model, ms, "plan.html")
    show(model, ms, "notes.md")
    model.closeRowColumn(at: try #require(index(model, ms, "plan.html")))
    #expect(contents(model) == [.conversation, viewerColumn(ms, "notes.md")])
    #expect(viewer(model, ms, "notes.md")?.place.path == "notes.md")
  }

  @Test func theConversationColumnNeverCloses() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    model.selectMacromail()
    model.closeRowColumn(at: 0)
    #expect(contents(model) == [.conversation], "the last column stays")
    model.setRowColumnWidth(420, at: 0)
    show(model, ms, "plan.html")
    model.moveRowColumn(from: 0, to: 1)
    #expect(contents(model) == [viewerColumn(ms, "plan.html"), .conversation])
    model.closeRowColumn(at: 1)
    #expect(
      model.selectedRow?.columns
        == [RowColumn(viewerColumn(ms, "plan.html")), RowColumn(.conversation, width: 420)],
      "refused: not closed and put back, so its place and width stay")
  }

  @Test func theColumnsStartingSessionGetsNoNavigationRow() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    model.selectMacromail()
    let file = FilePlace(microspaceID: ms, path: "plan.html")
    show(model, ms, "plan.html")
    let listed: HarnessSessionID = "s-listed"
    #expect(model.isSideColumnSession(file, kind: .viewer, session: listed))
    #expect(!model.isSideColumnSession(file, kind: .editor, session: listed))
    #expect(
      !model.isSideColumnSession(
        FilePlace(microspaceID: ms, path: "notes.md"), kind: .viewer, session: listed))
    model.closeRowColumn(at: try #require(index(model, ms, "plan.html")))
    #expect(!model.isSideColumnSession(file, kind: .viewer, session: listed))
  }

  @Test func aReplacedHarnessDropsTheViewersButKeepsTheColumns() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    model.selectMacromail()
    show(model, ms, "plan.html")
    #expect(viewer(model, ms, "plan.html") != nil)
    model.forgetViewers()
    #expect(viewer(model, ms, "plan.html") == nil, "its viewer is gone")
    #expect(
      model.layouts.row(for: .macromail).columns.map(\.content)
        == [.conversation, viewerColumn(ms, "plan.html")],
      "its column waits for the item to come back")
  }

  // MARK: One row per item

  @Test func eachItemHasItsOwnRow() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    model.selectMacromail()
    show(model, ms, "plan.html")
    #expect(viewer(model, ms, "plan.html") != nil)
    model.selectAudit()
    #expect(contents(model) == [.conversation], "Audit's own row: its conversation alone")
    #expect(viewer(model, ms, "plan.html") == nil, "not shown for another item")
    show(model, ms, "notes.md")
    model.selectMacromail()
    #expect(contents(model) == [.conversation, viewerColumn(ms, "plan.html")])
    #expect(viewer(model, ms, "plan.html") != nil, "Macromail's viewer is back")
    #expect(viewer(model, ms, "notes.md") == nil)
    #expect(
      model.layouts.row(for: .audit).columns.map(\.content)
        == [.conversation, viewerColumn(ms, "notes.md")])
  }

  @Test func noSelectionShowsNoRow() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    model.selectMacromail()
    show(model, ms, "plan.html")
    model.select(nil)
    #expect(model.selectedItemKey == nil)
    #expect(model.selectedRow == nil, "the macrospace has no row")
    #expect(viewer(model, ms, "plan.html") == nil, "nothing shows")
    show(model, ms, "notes.md")
    #expect(
      model.layouts.row(for: .macromail).columns.count == 2, "no item, so no row changes")
  }

  @Test func anItemsSavedColumnsComeBack() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    model.selectMacromail()
    let saved = ItemRow(columns: [
      RowColumn(.conversation),
      RowColumn(viewerColumn(ms, "notes.md"), width: 320),
      RowColumn(viewerColumn(ms, "gone.md")),
    ])
    model.layouts.setRow(saved, for: .audit)
    model.selectAudit()
    #expect(viewer(model, ms, "notes.md")?.place.path == "notes.md")
    #expect(viewer(model, ms, "gone.md") == nil, "a file that has gone shows nothing")
    #expect(
      model.layouts.row(for: .audit).columns == Array(saved.columns.prefix(2)),
      "its column is dropped; the other keeps its width")
  }

  @Test func anItemsOldColumnsFoldIntoItsRowAndShow() async throws {
    // A layout saved before 153923 holds `columns`, not a row: they fold in after the
    // conversation, and the swap shows them.
    let (model, ms, scratch) = try await rig()
    _ = scratch
    model.selectMacromail()
    model.layouts.setColumns(
      [LayoutColumn(.viewer(microspace: ms, path: "notes.md"), width: 280)], for: .audit)
    model.selectAudit()
    #expect(model.selectedRow?.columns == [
      RowColumn(.conversation), RowColumn(viewerColumn(ms, "notes.md"), width: 280),
    ])
    #expect(viewer(model, ms, "notes.md") != nil)
  }

  @Test func eachColumnsWidthIsItsItemsOwn() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    model.selectMacromail()
    show(model, ms, "plan.html")
    let at = try #require(index(model, ms, "plan.html"))
    #expect(model.selectedRow?.columns[at].width == nil, "none kept yet: the default")
    model.setRowColumnWidth(300, at: at)
    #expect(model.selectedRow?.columns[at].width == 300)
    #expect(model.layouts.row(for: .macromail).columns[at].width == 300, "kept by item")
    model.selectAudit()
    show(model, ms, "plan.html")
    #expect(model.selectedRow?.columns[at].width == nil, "another item's column is its own")
    model.selectMacromail()
    #expect(model.selectedRow?.columns[at].width == 300, "and the first item's comes back")
  }

  @Test func theConversationsWidthIsAColumnsWidth() async throws {
    // It replaces `conversationWidth`: the conversation is the row's column 0.
    let (model, _, scratch) = try await rig()
    _ = scratch
    model.selectMacromail()
    model.setRowColumnWidth(420, at: 0)
    #expect(model.selectedRow?.columns.first == RowColumn(.conversation, width: 420))
    model.selectAudit()
    #expect(model.selectedRow?.columns.first?.width == nil)
    model.selectMacromail()
    #expect(model.selectedRow?.columns.first?.width == 420)
  }

  @Test func aShellColumnWhoseAgentIsntRunningWaitsAndIsKept() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    let shell = RowColumn.Content.shell(microspace: ms, stamp: "2026-11-01-090000+1100", name: "1")
    model.layouts.setRow(ItemRow(columns: [RowColumn(.conversation), RowColumn(shell)]), for: .macromail)
    model.selectMacromail()
    let live = if case .shell? = model.liveContent(of: shell) { true } else { false }
    #expect(!live, "no such agent running: a placeholder at most")
    #expect(contents(model) == [.conversation, shell], "the column waits in the row")
    model.selectAudit()
    #expect(
      model.layouts.row(for: .macromail).columns.map(\.content) == [.conversation, shell],
      "not lost")
  }

  // MARK: - An agent's file-view beside its transcript (074108)

  /// A folder agent in `ms/a`, selected; with a conversation, so it has a row (one still
  /// resuming has none).
  private func selectedAgent(
    _ model: AppModel, _ ms: MicroSpace.ID, stamp: String = "2026-12-02-150000+0800"
  ) throws -> Session.ID {
    let id = try #require(model.newSession(in: ms, conversation: stamp))
    model.select(id)
    return id
  }

  @Test func anAgentsFileViewShowsBesideItsTranscript() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    let agent = try selectedAgent(model, ms)
    model.handle(.openedViewer(path: "notes.md"), from: agent)
    #expect(contents(model) == [.conversation, viewerColumn(ms, "notes.md")])
    let side = try #require(viewer(model, ms, "notes.md"), "the file is in a column")
    #expect(side.place == FilePlace(microspaceID: ms, path: "notes.md"))
    #expect(model.macroWindow.selectedSessionID == agent, "the transcript stays selected")
    #expect(model.macroWindow.selectedViewerID == nil)
  }

  @Test func theSameFileAgainOpensNoSecondColumn() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    let agent = try selectedAgent(model, ms)
    model.handle(.openedViewer(path: "notes.md"), from: agent)
    model.handle(.openedViewer(path: "notes.md"), from: agent)
    #expect(contents(model) == [.conversation, viewerColumn(ms, "notes.md")])
  }

  @Test func anotherSpellingOfTheSameFileOpensNoSecondColumn() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    let agent = try selectedAgent(model, ms)
    model.handle(.openedViewer(path: "notes.md"), from: agent)
    model.handle(.openedViewer(path: "./notes.md"), from: agent)
    model.handle(.openedViewer(path: "docs/../notes.md"), from: agent)
    model.revealViewer(path: "./notes.md", in: ms)
    #expect(contents(model) == [.conversation, viewerColumn(ms, "notes.md")])
    #expect(viewer(model, ms, "notes.md")?.place == FilePlace(microspaceID: ms, path: "notes.md"))
  }

  @Test func aPathOutsideTheMicrospaceOpensNothing() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    let agent = try selectedAgent(model, ms)
    model.handle(.openedViewer(path: "../secret.md"), from: agent)
    model.handle(.openedViewer(path: "/etc/hosts"), from: agent)
    #expect(contents(model) == [.conversation])
  }

  @Test func anUnselectedAgentsFileViewLeavesTheSelectedRowAlone() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    let agent = try selectedAgent(model, ms)
    let other = try selectedAgent(model, ms, stamp: "2026-12-02-150100+0800")
    #expect(model.macroWindow.selectedSessionID == other)
    model.handle(.openedViewer(path: "notes.md"), from: agent)
    #expect(contents(model) == [.conversation])
    #expect(viewer(model, ms, "notes.md") == nil)
  }

  /// A replay brings back the open's notice, a history entry, never the open itself.
  @Test func aReplayedFileViewOpensNothing() {
    let pane = ProtocolPane(activityInterval: 3600)
    var events: [SessionEvent] = []
    pane.onEvent = { events.append($0) }
    pane.receive(.message(.historyBegin(conversation: "2026-12-06-080000+1100", reason: .start)))
    pane.receive(
      .message(
        .history(
          MicaRecordEntry(
            seq: 1, at: "t", body: .notice(text: "Opened a viewer: notes.md", voice: .harness)))))
    pane.receive(.message(.historyDone(omitted: 0)))
    #expect(!events.contains { if case .openedViewer = $0 { true } else { false } })
    pane.receive(.message(.openFile(path: "notes.md")))
    #expect(events.contains { if case .openedViewer(let path) = $0 { path == "notes.md" } else { false } })
  }

  @Test func theTranscriptLinesClickShowsTheFileBesideIt() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    let agent = try selectedAgent(model, ms)
    model.revealViewer(path: "plan.html", in: ms)
    #expect(index(model, ms, "plan.html") != nil)
    #expect(viewer(model, ms, "plan.html") != nil)
    #expect(model.macroWindow.selectedSessionID == agent, "the transcript stays selected")
    #expect(model.viewers.isEmpty, "no row")
  }

  @Test func noHarnessNoViewer() throws {
    let scratch = try ScratchDir()
    try scratch.dir("ws")
    let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    model.openMicroSpace(at: scratch.url.appendingPathComponent("ws"))
    let ms = try #require(model.store.microspaces.first?.id)
    let file = FilePlace(microspaceID: ms, path: "x.md")
    #expect(!model.canOpenInSideColumn(file))
    model.selectMacromail()
    let column = RowColumn.Content.viewer(microspace: ms, path: "x.md")
    model.showInRow(column)
    #expect(model.liveContent(of: column) == nil, "no viewer starts")
    #expect(
      model.selectedRow?.columns.map(\.content) == [.conversation, column],
      "the column is kept, waiting, as a stopped agent's shell is")
  }

  @Test func aSlotWithNoLiveSessionIsEmptiedForTheRunningOne() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    model.selectMacromail()
    let file = FilePlace(microspaceID: ms, path: "plan.html")
    show(model, ms, "plan.html")
    let side = try #require(viewer(model, ms, "plan.html"))
    let harness = try #require(model.windowHarness)
    #expect(!harness.isStale(side.handle), "starting is not stale")
    side.handle.onEnded = nil
    side.handle.close()
    #expect(harness.isStale(side.handle))
    model.emptyStaleSideSlots(for: file, in: harness)
    #expect(!model.isSideColumnSession(file, kind: .viewer, session: "s-listed"))
    #expect(viewer(model, ms, "plan.html") == nil, "the slot is empty")
  }
}
