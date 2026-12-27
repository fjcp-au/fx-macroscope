import Foundation
import MacroHarness
import MacsModel
import MacsSharedCore
import MacsTestSupport
import Testing

@testable import fx_macroscope
import MacsTerminal

/// An attached agent's transcript beside its file (084222, macs-14): the file it is attached
/// to, from its summary; the pairing with the file's view by path; and selecting it.
@MainActor
struct AttachedAgentTests {
  typealias FakeConnection = WindowHarnessTests.FakeConnection

  private final class Made { var value: [FakeConnection] = [] }

  // MARK: The file, from the summary

  @Test func theFileIsThePackagesFolderJoinedWithAbout() {
    let summary = HarnessSessionSummary(package: "docs/plan.md.agent", about: "plan.md")
    #expect(AttachedFile.path(of: summary) == "docs/plan.md")
  }

  @Test func aPackageAtTheRootGivesTheFileAlone() {
    let summary = HarnessSessionSummary(package: "notes.md.agent", about: "notes.md")
    #expect(AttachedFile.path(of: summary) == "notes.md")
  }

  @Test func aDetachedAgentHasNoFile() {
    #expect(AttachedFile.path(of: HarnessSessionSummary(package: "docs/x.agent")) == nil)
    #expect(AttachedFile.path(of: HarnessSessionSummary(about: "plan.md")) == nil, "no package")
  }

  @Test func aFileOutsideTheMicrospaceIsNone() {
    let summary = HarnessSessionSummary(package: "docs/x.agent", about: "../../secret.md")
    #expect(AttachedFile.path(of: summary) == nil)
  }

  // MARK: The agent's name, away from the tree (arch, 2 Dec)

  private func session(attachedTo file: String?) -> Session {
    var session = Session(id: UUID(), microspaceID: "m", kind: .microAgent, ordinal: 3, createdAt: .now)
    session.attachedFile = file
    return session
  }

  @Test func anAttachedAgentIsNamedByItsConversationTitle() {
    var agent = session(attachedTo: "docs/plan.md")
    agent.customTitle = "Plan review"
    #expect(AttachedFile.agentName(of: agent) == "Plan review")
    agent.customTitle = nil
    agent.terminalTitle = "drafting the plan"
    #expect(AttachedFile.agentName(of: agent) == "drafting the plan")
  }

  @Test func anUntitledAttachedAgentIsNamedByItsFile() {
    var agent = session(attachedTo: "docs/plan.md")
    #expect(AttachedFile.agentName(of: agent) == "plan.md")
    agent.announcedConversation = "2026-12-02-101500+1100"
    #expect(AttachedFile.agentName(of: agent) == "plan.md", "its file, not its conversation's id")
  }

  @Test func aDetachedAgentKeepsItsTitle() {
    let agent = session(attachedTo: nil)
    #expect(AttachedFile.agentName(of: agent) == agent.title)
    #expect(AttachedFile.agentName(of: agent) == Session.newAgentName, "never a number (113130)")
  }

  // MARK: Pairing and selecting

  /// A window with a harness that starts viewers and real protocol panes for agents, its
  /// microspace `ms/a` holding `notes.md` and `tool.swift`.
  private func rig() async throws -> (AppModel, MicroSpace.ID, ScratchDir) {
    let (model, id, scratch, _) = try await rigged()
    return (model, id, scratch)
  }

  /// `rig()`, with the harness's fake connection.
  private func rigged() async throws -> (AppModel, MicroSpace.ID, ScratchDir, FakeConnection) {
    let scratch = try ScratchDir()
    let root = scratch.url.appendingPathComponent("ms").standardizedFileURL
    try scratch.dir("ms/a")
    try scratch.file("ms/a/notes.md")
    try scratch.file("ms/a/tool.swift")
    let manager = WindowManager(
      notifier: nil, factory: ProtocolPaneFactory(), hosts: HostStore(fileURL: nil))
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
    return (model, id, scratch, connection)
  }

  /// An agent in `ms`, attached to `path` when one is given.
  private func agent(_ model: AppModel, in ms: MicroSpace.ID, attachedTo path: String?) throws
    -> Session.ID
  {
    let id = try #require(model.newSession(in: ms))
    model.store.recordAttachedFile(id, path: path)
    return id
  }

  @Test func theFilesViewShowsTheAttachedAgentsTranscript() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    let viewer = try #require(model.openViewer(path: "notes.md", in: ms))
    let id = try agent(model, in: ms, attachedTo: "notes.md")
    #expect(model.attachedFile(ofSession: id) == FilePlace(microspaceID: ms, path: "notes.md"))
    let pane = try #require(model.pane(for: id) as? ProtocolPane)
    #expect(model.filePane(of: viewer) === pane)
    #expect(AgentPanels.file(viewer, files: [viewer], pane: pane).hasConversation)
  }

  /// 103935 (review): closing the file's viewer leaves its attached agent running: the
  /// session stays live and attached, and nothing stops, ends or detaches it.
  @Test func closingTheFilesViewerLeavesTheAttachedAgentRunning() async throws {
    let (model, ms, scratch, c) = try await rigged()
    _ = scratch
    let viewer = try #require(model.openViewer(path: "notes.md", in: ms))
    let id = try agent(model, in: ms, attachedTo: "notes.md")
    await settle()
    let start = try #require(
      c.requests.last { $0["type"] as? String == "start" && $0["kind"] as? String == "agent" })
    c.feed(
      #"{"type":"started","req":"\#(start["req"] as? String ?? "?")","session":"a1","kind":"agent","location":"\#(start["location"] as? String ?? "")","pid":4300}"#
    )
    await settle()
    #expect(model.store.session(id)?.state.isLive == true)
    let before = c.requests.count

    model.removeViewer(viewer.id)
    await settle()
    await settle()
    #expect(model.store.session(id)?.state.isLive == true, "still running")
    #expect(model.attachedFile(ofSession: id) == FilePlace(microspaceID: ms, path: "notes.md"))
    let after = c.requests.dropFirst(before)
    let stopping: Set = ["stop-agent", "detach-agent", "stop-after-turn", "restart-agent"]
    #expect(!after.contains { stopping.contains($0["type"] as? String ?? "") })
    #expect(!after.contains { $0["type"] as? String == "stop" && $0["session"] as? String == "a1" })
  }

  /// 103935: a file with no attached agent has no pane beside it (its Start box instead).
  @Test func aDetachedAgentLeavesTheFileWithNoPane() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    let viewer = try #require(model.openViewer(path: "notes.md", in: ms))
    let id = try agent(model, in: ms, attachedTo: nil)
    #expect(model.attachedFile(ofSession: id) == nil)
    #expect(model.filePane(of: viewer) == nil)
  }

  @Test func selectingAnAttachedAgentShowsItsFileAndHidesTheDeck() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    let viewer = try #require(model.openViewer(path: "notes.md", in: ms))
    let id = try agent(model, in: ms, attachedTo: "notes.md")
    model.select(nil)
    model.select(id)
    // Leaving the viewer closed it (103321): selecting the agent opens the file's viewer again.
    let shown = try #require(model.macroWindow.selectedViewerID.flatMap { model.viewer($0) })
    #expect(shown.place == viewer.place, "the agent's file")
    #expect(model.macroWindow.selectsFileAgent)
    #expect(model.store.selectedSession?.id == id, "the agent stays selected underneath")
    #expect(model.deckSelection == nil, "one composer: the transcript beside the file")
  }

  @Test func selectingAnAttachedAgentOpensItsFileWhenClosed() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    let id = try agent(model, in: ms, attachedTo: "notes.md")
    model.select(id)
    let viewer = try #require(model.macroWindow.selectedViewerID.flatMap { model.viewer($0) })
    #expect(viewer.place == FilePlace(microspaceID: ms, path: "notes.md"))
  }

  @Test func selectingADetachedAgentKeepsTheDeck() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    let id = try agent(model, in: ms, attachedTo: nil)
    model.select(id)
    #expect(model.macroWindow.selectedViewerID == nil)
    #expect(same(model.deckSelection, model.pane(for: id)))
  }

  @Test func aSecondAttachedAgentShowsInTheDeck() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    let viewer = try #require(model.openViewer(path: "notes.md", in: ms))
    let first = try agent(model, in: ms, attachedTo: "notes.md")
    let second = try agent(model, in: ms, attachedTo: "notes.md")
    #expect(model.filePane(of: viewer) === model.pane(for: first) as? ProtocolPane)
    model.select(second)
    #expect(model.macroWindow.selectedViewerID == nil)
    #expect(same(model.deckSelection, model.pane(for: second)))
  }

  // MARK: A file's star (103935)

  /// A file whose attached agent is starred sorts ahead of its folder's other files, as a
  /// starred agent's row does; `sidebarViewersByFile` keeps each file's sessions by id.
  @Test func aStarredAgentsFileSortsFirst() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    let notes = try #require(model.openViewer(path: "notes.md", in: ms))
    // tool.swift opens unselected, so notes.md isn't left behind and closed (103321).
    let tool = try #require(model.openViewer(path: "tool.swift", in: ms, selecting: false))
    await settle()
    _ = try agent(model, in: ms, attachedTo: "notes.md")
    let starred = try agent(model, in: ms, attachedTo: "tool.swift")
    #expect(model.sidebarViewers(in: ms, folder: nil).map(\.id) == [notes.id, tool.id])
    model.store.recordStarred(starred, true)
    #expect(model.sidebarViewers(in: ms, folder: nil).map(\.id) == [tool.id, notes.id])
    let key = AppModel.ViewerFileKey(microspace: ms, folder: nil, name: "tool.swift")
    #expect(model.sidebarViewersByFile()[key]?.map(\.id) == [tool.id])
  }

  /// A file's star is its first live attached agent's, as the agent beside it is: a second
  /// attached agent's star doesn't star the file.
  @Test func aFilesStarIsItsFirstAttachedAgents() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    let first = try agent(model, in: ms, attachedTo: "notes.md")
    let second = try agent(model, in: ms, attachedTo: "notes.md")
    let place = FilePlace(microspaceID: ms, path: "notes.md")
    model.store.recordStarred(second, true)
    #expect(model.starredFiles().isEmpty)
    model.store.recordStarred(first, true)
    #expect(model.starredFiles() == [place])
  }

  private func same(_ a: SessionPane?, _ b: SessionPane?) -> Bool {
    guard let a, let b else { return false }
    return (a as AnyObject) === (b as AnyObject)
  }

  // MARK: In a column (macs-30)

  private func settle() async {
    for _ in 0..<3 {
      await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
    }
  }

  /// A stamped agent in `ms`, attached to `file`, its column opened in the row of another
  /// stamped agent, selected in `window` (the active one when nil) (153923: once a strip
  /// column); its placed key.
  private func agentInAColumn(
    _ model: AppModel, in ms: MicroSpace.ID, file: String = "notes.md", window: MacroWindow? = nil
  ) async throws -> (Session.ID, Placed) {
    let id = try #require(model.newSession(in: ms, conversation: "2026-12-02-150000+0800"))
    model.store.recordAttachedFile(id, path: file)
    let host = try #require(model.newSession(in: ms, conversation: "2026-12-02-150100+0800"))
    await settle()
    let item = try #require(model.placed(id))
    model.within(window ?? model.macroWindow) {
      model.select(host)
      model.openInColumn(item)
    }
    await settle()
    return (id, item)
  }

  /// `placed`'s column in an item's row.
  private func column(_ placed: Placed) -> RowColumn.Content { RowColumn.Content(placed: placed) }

  /// The selected row's contents, left to right.
  private func contents(_ model: AppModel) -> [RowColumn.Content]? {
    model.selectedRow?.columns.map(\.content)
  }

  /// Makes `placed`'s column of the selected row the window's active column.
  private func makeActive(_ model: AppModel, _ placed: Placed) throws {
    model.macroWindow.activeColumn = .row(try #require(model.selectedItemKey), column(placed))
  }

  /// The ✕ on `placed`'s column of the selected row.
  private func closeColumn(_ model: AppModel, _ placed: Placed) throws {
    model.closeRowColumn(at: try #require(model.selectedRow?.index(of: column(placed))))
  }

  /// An attached agent's column shows its file's view beside it, which counts as the
  /// file's: the side panel's view of the file draws no agent of its own.
  @Test func anAttachedAgentsColumnCountsAsItsFilesView() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    let (_, item) = try await agentInAColumn(model, in: ms)
    let key = try #require(AppModel.agentKey(item))
    #expect(model.placements.attached[key] == MacsModel.AttachedFile(path: "notes.md", kind: .viewer))
    #expect(contents(model) == [.conversation, column(item)], "no column of the file's own")
    guard case .fileAgent(_, _, let view) = model.columnContent(item) else {
      Issue.record("not the agent with its file")
      return
    }
    #expect(view.path == "notes.md")
    #expect(view.columnOnly, "opened for the column alone")
    #expect(model.attachedAgent(beside: view) == nil, "its column shows it in this window")
  }

  /// An attached agent's column offers no Edit: it would flip the side panel's file, not
  /// this column's (the lead's 115330, option 3). Once detached, the file's own column
  /// offers it again.
  @Test func anAttachedAgentsColumnOffersNoEdit() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    let (id, item) = try await agentInAColumn(model, in: ms)
    let attached = model.columnContent(item)
    guard case .fileAgent = attached else {
      Issue.record("not the agent with its file")
      return
    }
    #expect(!attached.offersEdit, "no Edit beside the agent")
    model.store.recordAttachedFile(id, path: nil)
    await settle()
    let file = Placed.item(.viewer(microspace: ms, path: "notes.md"))
    try #require(contents(model) == [.conversation, column(item), column(file)])
    let own = model.columnContent(file)
    guard case .file = own else {
      Issue.record("not the file's own column")
      return
    }
    #expect(own.offersEdit, "the file's own column offers Edit")
  }

  /// A detach leaves the file's view as a column of its own, right of the agent's.
  @Test func aDetachLeavesTheFilesViewAsAColumn() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    let (id, item) = try await agentInAColumn(model, in: ms)
    model.store.recordAttachedFile(id, path: nil)
    await settle()
    let file = Placed.item(.viewer(microspace: ms, path: "notes.md"))
    #expect(contents(model) == [.conversation, column(item), column(file)])
    guard case .agent = model.columnContent(item) else {
      Issue.record("still drawn with its file")
      return
    }
  }

  /// The ✕ on an attached agent's column lets go of a file opened only for it.
  @Test func theCrossOnAnAttachedAgentsColumnLetsGoOfItsFile() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    let (_, item) = try await agentInAColumn(model, in: ms)
    #expect(model.viewers.contains { $0.path == "notes.md" })
    try closeColumn(model, item)
    #expect(!model.viewers.contains { $0.path == "notes.md" })
  }

  /// Closing the one window whose selected row showed an attached agent's column lets go of
  /// the file opened only for it (the review's leak 1).
  @Test func closingTheWindowLetsGoOfTheAttachedFile() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    let one = model.macroWindow
    let two = model.addWindow()
    await settle()
    _ = try await agentInAColumn(model, in: ms, window: two)
    model.within(one) { model.selectMacromail() }
    await settle()
    #expect(model.viewers.contains { $0.path == "notes.md" }, "window two's row shows it")
    model.removeWindow(two)
    await settle()
    #expect(!model.viewers.contains { $0.path == "notes.md" }, "no window's selected row shows it")
  }

  /// Closing one of two windows on the host keeps the file: the other's row still shows it.
  @Test func closingOneOfTwoWindowsOnTheHostKeepsTheAttachedFile() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    let two = model.addWindow()
    await settle()
    _ = try await agentInAColumn(model, in: ms, window: two)
    let host = try #require(model.within(two) { model.macroWindow.selectedSessionID })
    model.select(host)
    model.removeWindow(two)
    await settle()
    #expect(model.viewers.contains { $0.path == "notes.md" }, "window one's row shows it")
  }

  /// Windows on one item share its row (153923; once a column per window, macs-20): each
  /// shows the attached agent with its file beside it. A change of selection lets nothing go
  /// (selecting the host again brings its columns back); the column's ✕ does.
  @Test func windowsOnOneItemShareItsAttachedAgentsColumn() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    let one = model.macroWindow
    let two = model.addWindow()
    await settle()
    let (_, item) = try await agentInAColumn(model, in: ms, window: one)
    let host = try #require(model.within(one) { model.macroWindow.selectedSessionID })
    model.within(two) { model.select(host) }
    await settle()
    #expect(model.within(two) { contents(model) } == [.conversation, column(item)], "the same row")
    for window in [one, two] {
      guard case .fileAgent(_, _, let view) = model.within(window, { model.columnContent(item) }) else {
        Issue.record("not the agent with its file")
        return
      }
      #expect(view.path == "notes.md")
    }
    model.within(one) { model.select(nil) }
    model.within(two) { model.select(nil) }
    await settle()
    #expect(model.viewers.contains { $0.path == "notes.md" }, "a change of selection lets nothing go")
    model.within(one) { model.select(host) }
    await settle()
    #expect(model.within(one) { contents(model) } == [.conversation, column(item)], "back with the host")
    try model.within(one) { try closeColumn(model, item) }
    await settle()
    #expect(!model.viewers.contains { $0.path == "notes.md" }, "the column's ✕ lets it go")
  }

  /// A column in one window doesn't keep the agent from its file's side panel in another
  /// (macs-20): each window goes by its own places.
  @Test func aColumnInOneWindowLeavesTheAgentBesideTheFileInAnother() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    let one = model.macroWindow
    let two = model.addWindow()
    await settle()
    let (id, _) = try await agentInAColumn(model, in: ms, window: one)
    let view = try #require(model.viewers.first { $0.path == "notes.md" })
    #expect(model.within(one) { model.attachedAgent(beside: view) } == nil, "its column shows it here")
    #expect(model.within(two) { model.attachedAgent(beside: view)?.session.id } == id)
  }

  /// An agent re-attached to another file lets go of the old one, opened only for its
  /// column (the review's leak 2), and its column shows the new one.
  @Test func aReattachLetsGoOfTheOldFile() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    let (id, item) = try await agentInAColumn(model, in: ms)
    model.store.recordAttachedFile(id, path: "tool.swift")
    await settle()
    #expect(!model.viewers.contains { $0.path == "notes.md" })
    let key = try #require(AppModel.agentKey(item))
    #expect(model.placements.attached[key]?.path == "tool.swift")
  }

  // MARK: The default view (macs-30)

  /// A code file's attached column shows a viewer, opened for the column alone (macs-9:
  /// every file opens in a viewer first).
  @Test func aCodeFilesAttachedColumnShowsAViewer() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    let (_, item) = try await agentInAColumn(model, in: ms, file: "tool.swift")
    let key = try #require(AppModel.agentKey(item))
    #expect(model.placements.attached[key] == MacsModel.AttachedFile(path: "tool.swift", kind: .viewer))
    #expect(!model.viewers.contains { $0.path == "tool.swift" && $0.kind == .editor }, "no editor")
    let viewer = try #require(model.viewers.first { $0.path == "tool.swift" && $0.kind == .viewer })
    #expect(viewer.columnOnly)
  }

  /// A code file's attached column shows its open viewer: no editor opens beside it.
  @Test func aCodeFilesColumnShowsItsOpenViewer() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    _ = try #require(model.openViewer(path: "tool.swift", in: ms))
    let (_, item) = try await agentInAColumn(model, in: ms, file: "tool.swift")
    guard case .fileAgent(_, _, let view) = model.columnContent(item) else {
      Issue.record("not the agent with its file")
      return
    }
    #expect(view.path == "tool.swift")
    #expect(view.kind == .viewer, "the open viewer")
    #expect(!model.viewers.contains { $0.path == "tool.swift" && $0.kind == .editor })
  }

  /// A markdown file's attached column shows its editor when one is open, not the
  /// viewer its type would give.
  @Test func aFileWithAnEditorOpenShowsTheEditor() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    _ = try #require(model.openEditor(path: "notes.md", in: ms))
    let (_, item) = try await agentInAColumn(model, in: ms)
    let key = try #require(AppModel.agentKey(item))
    #expect(model.placements.attached[key]?.kind == .editor)
  }

  /// The ✕ on a code file's attached column lets go of the view opened for it alone.
  @Test func theCrossLetsGoOfACodeFilesView() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    let (_, item) = try await agentInAColumn(model, in: ms, file: "tool.swift")
    #expect(model.viewers.contains { $0.path == "tool.swift" })
    try closeColumn(model, item)
    #expect(!model.viewers.contains { $0.path == "tool.swift" })
  }

  @Test func theTerminalSwitchIsTheFilesViews() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    let viewer = try #require(model.openViewer(path: "notes.md", in: ms))
    model.showAttachedTerminal(true, of: viewer)
    #expect(viewer.showsTerminal)
    model.showAttachedTerminal(false, of: viewer)
    #expect(!viewer.showsTerminal)
  }

  // MARK: View › Viewer and Editor on its column (macs-10)

  /// View › Editor on an attached agent's column flips the view of its file beside the
  /// transcript to the editor, in the same column; View › Viewer flips it back, and the
  /// editor, shown nowhere and holding nothing, closes.
  @Test func viewerAndEditorFlipTheAgentsFileView() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    let (_, item) = try await agentInAColumn(model, in: ms)
    let key = try #require(AppModel.agentKey(item))
    let row = contents(model)
    try makeActive(model, item)
    #expect(model.fileInFront?.kind == .viewer)
    #expect(model.canShowFileInFront(as: .editor))

    model.flipFileInFront(to: .editor)
    await settle()
    #expect(model.placements.attached[key]?.kind == .editor)
    #expect(contents(model) == row, "the same column")
    #expect(model.fileInFront?.kind == .editor, "Editor ticked")
    let editor = try #require(model.viewers.first { $0.path == "notes.md" && $0.kind == .editor })

    model.flipFileInFront(to: .viewer)
    await settle()
    #expect(model.placements.attached[key]?.kind == .viewer)
    #expect(contents(model) == row)
    #expect(model.fileInFront?.kind == .viewer)
    #expect(model.viewer(editor.id) == nil, "the editor closes")
    #expect(model.fileAgentViewers.isEmpty, "nothing kept once it closes")
  }

  /// A column flipped to the viewer while the file's editor stays open keeps the viewer;
  /// once that editor closes the mark goes, so an editor opened later shows again.
  @Test func theViewerMarkGoesWithTheEditor() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    let editor = try #require(model.openEditor(path: "notes.md", in: ms, selecting: false))
    let (_, item) = try await agentInAColumn(model, in: ms)
    let key = try #require(AppModel.agentKey(item))
    #expect(model.placements.attached[key]?.kind == .editor, "the file's editor, as usual")
    try makeActive(model, item)
    model.flipFileInFront(to: .viewer)
    await settle()
    #expect(model.placements.attached[key]?.kind == .viewer)
    #expect(model.viewer(editor.id) === editor, "the file's own editor stays open")
    #expect(model.fileAgentViewers[key] == "notes.md")

    model.removeViewer(editor.id)
    await settle()
    #expect(model.fileAgentViewers.isEmpty, "the mark goes with the editor")

    _ = try #require(model.openEditor(path: "notes.md", in: ms, selecting: false))
    await settle()
    #expect(model.placements.attached[key]?.kind == .editor, "a new editor shows again")
  }

  /// A code file's attached column offers the editor too, for any text file.
  @Test func aCodeFilesAgentColumnFlipsToItsEditor() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    let (_, item) = try await agentInAColumn(model, in: ms, file: "tool.swift")
    let key = try #require(AppModel.agentKey(item))
    try makeActive(model, item)
    model.flipFileInFront(to: .editor)
    await settle()
    #expect(model.placements.attached[key]?.kind == .editor)
  }
}

// MARK: A file shows only its viewer (103321)

extension AttachedAgentTests {
  /// A file with no attached agent shown has no conversation side, no Start box and no tab
  /// bar of its own: only the viewer, filling the content panel.
  @Test func aFileWithNoAgentShownIsAloneInThePanel() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    let viewer = try #require(model.openViewer(path: "notes.md", in: ms))
    let panels = AgentPanels.file(viewer, files: [viewer])
    #expect(!panels.hasConversation)
    #expect(!panels.tabs.contains(.conversation))
    #expect(!PanelArrangementButton.enabled(panels), "nothing to arrange beside a lone file")
    // Even saved in Tabs, a file alone draws no tab bar.
    panels.setArrangement(.tabs)
    #expect(!panels.drawsTabs, "no conversation to tab to: no tab bar")
  }

  /// The switch is the window's, per file: off until set, and a selection never changes it.
  @Test func theAgentShownSwitchIsPerFileAndKeptAcrossSelections() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    let notes = try #require(model.openViewer(path: "notes.md", in: ms))
    #expect(!model.isAgentShown(beside: notes))
    model.toggleAgentShown(beside: notes)
    #expect(model.isAgentShown(beside: notes))
    // Opening the other file selects it and closes this one; the switch is the file's.
    let tool = try #require(model.openViewer(path: "tool.swift", in: ms))
    #expect(!model.isAgentShown(beside: tool), "another file's switch is its own")
    let again = try #require(model.openViewer(path: "notes.md", in: ms))
    #expect(model.isAgentShown(beside: again), "selecting another row and back keeps it")
    model.toggleAgentShown(beside: again)
    #expect(!model.isAgentShown(beside: again), "the button toggles")
  }

  /// With a live agent attached the file's panels have its conversation, but a plain
  /// click does not turn the switch on.
  @Test func anAttachedAgentDoesNotTurnTheSwitchOnByItself() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    let viewer = try #require(model.openViewer(path: "notes.md", in: ms))
    let id = try #require(model.newSession(in: ms))
    model.store.recordAttachedFile(id, path: "notes.md")
    let pane = try #require(model.filePane(of: viewer))
    #expect(AgentPanels.file(viewer, files: [viewer], pane: pane).hasConversation)
    #expect(!model.isAgentShown(beside: viewer), "a plain click does not turn it on")
  }

  /// Open in Content Panel on the agent turns the switch on for its attached file.
  @Test func openInContentPanelOnTheAgentShowsItBesideItsFile() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    let viewer = try #require(model.openViewer(path: "notes.md", in: ms))
    let id = try #require(model.newSession(in: ms))
    model.store.recordAttachedFile(id, path: "notes.md")
    #expect(!model.isAgentShown(beside: viewer))
    model.openInContentPanel(try #require(model.placed(id)))
    #expect(model.isAgentShown(beside: viewer))
  }

  /// The switch goes when the file's agent stops being live: a later agent starts hidden.
  @Test func theSwitchClearsWhenTheAgentEnds() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    let viewer = try #require(model.openViewer(path: "notes.md", in: ms))
    let place = model.filePlace(of: viewer)
    model.setAgentShown(true, for: place)
    model.liveAttachedFiles = [place]  // it was live; no agent is attached now
    model.closeEditorsOfStoppedAgents()
    #expect(!model.isAgentShown(beside: viewer), "its agent ended")
  }
}

// MARK: Selecting another row closes the viewer (103321)

extension AttachedAgentTests {
  /// Selecting another file's viewer closes the one left behind, when nothing pins it.
  @Test func selectingAnotherFileClosesTheViewerLeftBehind() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    _ = try #require(model.openViewer(path: "notes.md", in: ms))
    let tool = try #require(model.openViewer(path: "tool.swift", in: ms))
    #expect(model.viewers.map(\.path) == ["tool.swift"], "notes.md's viewer closed")
    #expect(model.macroWindow.selectedViewerID == tool.id)
  }

  /// A file with an editor stays open: unsaved text and merges are never dropped.
  @Test func aFileWithAnEditorStaysOpenWhenAnotherIsSelected() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    let notes = try #require(model.openViewer(path: "notes.md", in: ms))
    model.editViewer(notes.id)
    _ = try #require(model.openViewer(path: "tool.swift", in: ms))
    #expect(model.viewers.contains { $0.path == "notes.md" }, "its editor pins it")
  }
}

// MARK: A file alone, and what keeps a viewer open (103321, review round 2)

extension AttachedAgentTests {
  /// A file saved in Tabs but alone has one effective arrangement, Columns, for every
  /// reader; the saved choice stays. Another item's column in the file's row (153923)
  /// leaves it in Columns too: a file's panels have no conversation to tab (coord-macs,
  /// 8 Dec, answer 4's drawing), so Close Column closes that column.
  @Test func aFileSavedInTabsStaysInColumnFormWithAColumnBesideIt() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    let viewer = try #require(model.openViewer(path: "notes.md", in: ms))
    let panels = try #require(model.selectedPanels)
    panels.setArrangement(.tabs)
    #expect(panels.savedArrangement == .tabs, "the saved choice is kept")
    #expect(panels.arrangement == .columns, "a file alone has nothing to tab")
    #expect(!panels.drawsTabs)
    // Another item's column in the file's row.
    let id = try #require(
      model.store.addSession(to: ms, conversation: "2026-12-02-150000+0800", selecting: false)
    ).id
    await settle()
    let item = try #require(model.placed(id))
    model.openInColumn(item)
    await settle()
    #expect(contents(model) == [.conversation, column(item)])
    let again = try #require(model.selectedPanels)
    #expect(again.savedArrangement == .tabs, "the saved choice is still kept")
    #expect(again.arrangement == .columns, "no conversation to tab: Columns")
    #expect(!again.drawsTabs)
    #expect(model.closeActiveColumnTitle == AppModel.closeColumnTitle)
    #expect(model.canCloseActiveColumn, "the agent's column, active")
    model.closeActiveColumn()
    #expect(contents(model) == [.conversation])
    #expect(try #require(model.selectedPanels).arrangement == .columns)
    _ = viewer
  }

  /// With the agent shown beside the file, the selected panels have its conversation, so
  /// Tabs is a real choice again.
  @Test func withTheAgentShownTheSelectedPanelsHaveItsConversation() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    let viewer = try #require(model.openViewer(path: "notes.md", in: ms))
    let id = try #require(model.newSession(in: ms))
    model.store.recordAttachedFile(id, path: "notes.md")
    #expect(try #require(model.selectedPanels).hasConversation == false, "hidden: file alone")
    model.toggleAgentShown(beside: viewer)
    let panels = try #require(model.selectedPanels)
    #expect(panels.hasConversation)
    #expect(PanelArrangementButton.enabled(panels))
    panels.setArrangement(.tabs)
    #expect(panels.arrangement == .tabs)
  }

  /// The greyed arrangement button says why, without a view.
  @Test func theGreyedArrangementButtonSaysThereIsNothingToArrange() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    _ = try #require(model.openViewer(path: "notes.md", in: ms))
    let panels = try #require(model.selectedPanels)
    #expect(!PanelArrangementButton.enabled(panels))
    #expect(PanelArrangementButton.nothingToArrange == "Nothing to arrange: no agent beside this file")
    #expect(PanelArrangementButton.help(.columns) != PanelArrangementButton.nothingToArrange)
  }

  /// Another window selecting the file keeps its viewer open when this window leaves it.
  @Test func anotherWindowShowingAFileKeepsItsViewerOpen() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    let one = model.macroWindow
    let two = model.addWindow()
    await settle()
    let notes = try #require(model.within(one) { model.openViewer(path: "notes.md", in: ms) })
    model.within(two) { model.selectViewer(notes.id) }
    _ = try #require(model.within(one) { model.openViewer(path: "tool.swift", in: ms) })
    #expect(model.viewers.contains { $0.path == "notes.md" }, "window two still shows it")
    #expect(two.selectedViewerID == notes.id)
  }
}
