import EditorCore
import Foundation
import MacroHarness
import MacsModel
import MacsTerminal
import MacsTestSupport
import MicroProtocol
import Testing

@testable import fx_macroscope

/// The selected item's row of columns (153923): the API the views build against.
@MainActor
struct SelectedRowTests {
  private func model(factory: any SessionPaneFactory = FakeSessionPaneFactory()) -> AppModel {
    let manager = WindowManager(notifier: nil, factory: factory, hosts: HostStore(fileURL: nil))
    manager.validate = { .success($0) }
    return manager.makeModel()
  }

  @Test func nothingSelectedHasNoRow() {
    let model = model()
    #expect(model.selectedItemKey == nil)
    #expect(model.selectedRow == nil)
  }

  @Test func anItemStartsWithItsConversationAlone() {
    let model = model()
    model.selectMacromail()
    #expect(model.selectedItemKey == .macromail)
    #expect(model.selectedRow == .conversationOnly)
  }

  @Test func editsReachTheSelectedItemsRowOnly() {
    let model = model()
    model.selectMacromail()
    model.showInRow(.toolCalls)
    model.setRowColumnWidth(300, at: 0)
    model.moveRowColumn(from: 0, to: 1)
    let row = model.selectedRow
    #expect(row?.columns.map(\.content) == [.toolCalls, .conversation])
    #expect(row?.columns[1].width == 300)
    model.selectAudit()
    #expect(model.selectedRow == .conversationOnly, "another item keeps its own")
    model.selectMacromail()
    #expect(model.selectedRow == row, "and the first comes back as it was")
  }

  private final class Made { var value: [WindowHarnessTests.FakeConnection] = [] }
  /// The rig's connections, the latest last.
  private let made = Made()

  /// A window whose harness starts viewers, its microspace `ms/a` holding two files, with
  /// Macromail selected.
  private func rig(
    factory: any SessionPaneFactory = FakeSessionPaneFactory()
  ) async throws -> (AppModel, String, ScratchDir) {
    let scratch = try ScratchDir()
    let root = scratch.url.appendingPathComponent("ms").standardizedFileURL
    try scratch.dir("ms/a")
    for file in ["ms/a/notes.md", "ms/a/plan.md"] { try scratch.file(file) }
    let model = model(factory: factory)
    let made = self.made
    model.makeHarness = { root in
      WindowHarness(root: root) { _, deliver in
        let connection = WindowHarnessTests.FakeConnection(deliver: deliver)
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
    model.selectMacromail()
    return (model, id, scratch)
  }

  private func slotFiles(_ model: AppModel) -> [String?] {
    model.macroWindow.panels.slots.map { $0?.viewer?.place.path }
  }

  @Test func aViewerShownInTheRowOpensInTheSlotsAndClosesWithIt() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    model.showInRow(.viewer(microspace: ms, path: "notes.md"))
    #expect(slotFiles(model) == ["notes.md", nil])
    model.showInRow(.viewer(microspace: ms, path: "plan.md"))
    #expect(slotFiles(model) == ["notes.md", "plan.md"])
    #expect(model.liveContent(of: .viewer(microspace: ms, path: "plan.md"))?.viewer?.place.path == "plan.md")
    #expect(model.liveContent(of: .conversation) == nil)
    let at = try #require(model.selectedRow?.index(of: .viewer(microspace: ms, path: "notes.md")))
    model.closeRowColumn(at: at)
    #expect(slotFiles(model) == [nil, "plan.md"])
    #expect(model.selectedRow?.columns.map(\.content) == [.conversation, .viewer(microspace: ms, path: "plan.md")])
  }

  @Test func aFilesColumnFlipsInPlace() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    let notes = RowColumn.Content.viewer(microspace: ms, path: "notes.md")
    let plan = RowColumn.Content.viewer(microspace: ms, path: "plan.md")
    model.showInRow(notes)
    model.showInRow(plan)
    model.setRowColumnWidth(320, at: 1)
    model.flipRowColumn(at: 1, to: .editor)
    let editor = RowColumn.Content.item(.editor(microspace: ms, path: "notes.md"))
    #expect(model.selectedRow?.columns.map(\.content) == [.conversation, editor, plan])
    #expect(model.selectedRow?.columns[1].width == 320, "its width stays")
    #expect(model.stripColumns.map(\.item) == [.editor(microspace: ms, path: "notes.md")])
    #expect(slotFiles(model).contains("notes.md") == false, "the viewer's slot closed")
    model.flipRowColumn(at: 1, to: .viewer)
    #expect(model.selectedRow?.columns.map(\.content) == [.conversation, notes, plan])
    #expect(model.stripColumns.isEmpty)
  }

  @Test func aSlotClosedTheOldWayLeavesTheRow() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    model.showInRow(.viewer(microspace: ms, path: "notes.md"))
    model.closeSlot(0)
    #expect(model.selectedRow == .conversationOnly)
  }

  /// Open in Content Panel on a file is the row's viewer column, its own side viewer: no
  /// list session opens for it (engineer-3, 103614).
  @Test func aFileOpenedInTheContentPanelIsTheRowsViewerAlone() async throws {
    let (model, ms, scratch) = try await rig()
    let url = scratch.url.appendingPathComponent("ms/a/notes.md")
    model.openFileInContentPanel(url: url)
    #expect(
      model.selectedRow?.columns.map(\.content) == [.conversation, .viewer(microspace: ms, path: "notes.md")])
    #expect(model.stripColumns.isEmpty)
    #expect(model.viewers.allSatisfy { !$0.columnOnly }, "no column-only list session")
    #expect(slotFiles(model).contains("notes.md"), "its slot shows it")
  }

  // MARK: Shells (A3c)

  /// A selected agent with a layout key and shells `1` and `2`; the shell `name`'s column.
  private func shellRig() throws -> (AppModel, Session.ID, ProtocolPane, (String) -> RowColumn.Content) {
    let model = agentModel()
    let id = try openAgent(in: model, keyed: true)
    model.select(id)
    let pane = try #require(model.pane(for: id) as? ProtocolPane)
    pane.shells.update(["1", "2"].map { HarnessShell(name: $0) })
    let key = try #require(model.layoutKey(of: id))
    try #require(model.selectedItemKey == key.item)
    return (model, id, pane, { .shell(microspace: key.microspace, stamp: key.stamp, name: $0) })
  }

  /// A model whose agents get protocol panes (their harness never starts).
  private func agentModel() -> AppModel {
    AppModel(
      factory: ProtocolPaneFactory(),
      launch: { _, microspace, _ in
        LaunchCommand(
          executable: "/nonexistent/fx-microharness", arguments: [], environment: [:],
          currentDirectory: microspace.url ?? URL(fileURLWithPath: "/tmp"))
      },
      validate: { .success($0) })
  }

  /// A new microspace's agent, with a layout key when `keyed`.
  private func openAgent(in model: AppModel, keyed: Bool) throws -> Session.ID {
    let ws = URL(fileURLWithPath: "/tmp/selected-row-\(UUID())")
    model.openMicroSpace(at: ws)
    let id = try #require(model.store.sessions(in: ws.path).first?.id)
    if keyed { record(id, in: model) }
    return id
  }

  private func record(_ id: Session.ID, in model: AppModel) {
    let stamp = "2026-12-08-1000\(String(format: "%02d", model.store.microspaces.count))+1100"
    model.store.recordConversation(id, conversation: "\(stamp)-row", stamp: stamp)
  }

  @Test func aShellShownInASideColumnJoinsTheRowInFront() throws {
    let (model, id, _, shell) = try shellRig()
    let place = ShellPlace(owner: id, name: "2")
    model.showInSideColumn(place)
    let row = try #require(model.selectedRow)
    #expect(row.columns.map(\.content) == [.conversation, shell("2")])
    #expect(row.frontIndex == 1)
    #expect(model.macroWindow.panels.slot(of: place) != nil, "its slot shows it")
    let item = try #require(model.selectedItemKey)
    #expect(model.macroWindow.activeColumn == .row(item, shell("2")))
    #expect(model.shellTerminal(for: shell("2")) != nil)
  }

  @Test func openingOrRevealingAShellAgainAddsNoSecondColumn() throws {
    let (model, id, _, shell) = try shellRig()
    let place = ShellPlace(owner: id, name: "2")
    model.openInNewColumn(place)
    model.openInNewColumn(ShellPlace(owner: id, name: "1"))
    model.openInNewColumn(place)
    model.revealShell(place)
    let row = try #require(model.selectedRow)
    #expect(row.columns.map(\.content) == [.conversation, shell("2"), shell("1")])
    #expect(row.frontIndex == 1, "brought back to the front")
  }

  @Test func aShellRowSelectedIsAColumnAndStaysSelected() throws {
    let (model, id, _, shell) = try shellRig()
    let place = ShellPlace(owner: id, name: "2")
    model.selectShell(place)
    #expect(model.selectedRow?.columns.map(\.content) == [.conversation, shell("2")])
    #expect(model.macroWindow.panels.selectedShell == place, "the sidebar keeps its row")
    #expect(model.selectedPanels?.mainShell == nil, "not in the main column too")
  }

  /// 042429: the selected shell is saved with the selection, and a restart puts it back.
  @Test func theSelectedShellIsSavedAndRestored() throws {
    let (model, id, _, shell) = try shellRig()
    let place = ShellPlace(owner: id, name: "2")
    model.selectSidebarRow(AnyHashable(place))
    let saved = try #require(model.selectionToSave)
    #expect(saved.shell == "2")
    #expect(saved.conversation != nil)
    model.selectMacromail()
    try #require(model.macroWindow.panels.selectedShell == nil)
    model.restoreSelection(saved)
    #expect(model.macroWindow.panels.selectedShell == place)
    #expect(model.sidebarSelection == AnyHashable(place))
    let row = try #require(model.selectedRow)
    #expect(row.columns[row.frontIndex].content == shell("2"))
  }

  /// An agent selected (not its shell) saves no shell.
  @Test func anAgentClickSavesNoShell() throws {
    let (model, id, _, _) = try shellRig()
    model.selectSidebarRow(AnyHashable(ShellPlace(owner: id, name: "2")))
    model.selectSidebarRow(AnyHashable(id))
    #expect(model.selectionToSave?.shell == nil)
  }

  /// A shell not listed yet at launch is put back when the harness lists it.
  @Test func aSavedShellWaitsForTheListing() throws {
    let (model, id, pane, _) = try shellRig()
    let place = ShellPlace(owner: id, name: "2")
    model.selectSidebarRow(AnyHashable(place))
    let saved = try #require(model.selectionToSave)
    model.selectMacromail()
    pane.shells.update([])
    model.restoreSelection(saved)
    #expect(model.macroWindow.panels.selectedShell == nil, "no shell yet")
    #expect(model.sidebarSelection == AnyHashable(id), "the agent stands in")
    pane.shells.update(["2"].map { HarnessShell(name: $0) })
    #expect(model.macroWindow.panels.selectedShell == place)
  }

  /// A saved shell that no longer exists leaves the agent selected.
  @Test func aSavedShellThatIsGoneLeavesTheAgent() throws {
    let (model, id, pane, _) = try shellRig()
    model.selectSidebarRow(AnyHashable(ShellPlace(owner: id, name: "2")))
    let saved = try #require(model.selectionToSave)
    model.selectMacromail()
    pane.shells.update(["1"].map { HarnessShell(name: $0) })
    model.restoreSelection(saved)
    pane.shells.update(["1"].map { HarnessShell(name: $0) })
    #expect(model.macroWindow.panels.selectedShell == nil)
    #expect(model.sidebarSelection == AnyHashable(id))
  }

  /// 110708: a click on a console, then a click on its agent: the agent shows, not the console.
  @Test func clickingAnAgentAfterItsConsoleShowsTheAgent() throws {
    let (model, id, _, shell) = try shellRig()
    let place = ShellPlace(owner: id, name: "2")
    model.selectSidebarRow(AnyHashable(place))
    try #require(model.selectedRow?.frontIndex == 1, "the console is in front")
    model.selectSidebarRow(AnyHashable(id))
    let row = try #require(model.selectedRow)
    #expect(row.columns[row.frontIndex].content == .conversation, "the agent is in front")
    #expect(row.index(of: shell("2")) != nil, "the console stays a column")
    #expect(model.macroWindow.panels.selectedShell == nil)
    #expect(model.sidebarSelection == AnyHashable(id))
  }

  /// And the console again fronts the console.
  @Test func clickingTheConsoleAgainShowsTheConsole() throws {
    let (model, id, _, shell) = try shellRig()
    let place = ShellPlace(owner: id, name: "2")
    model.selectSidebarRow(AnyHashable(place))
    model.selectSidebarRow(AnyHashable(id))
    model.selectSidebarRow(AnyHashable(place))
    let row = try #require(model.selectedRow)
    #expect(row.columns[row.frontIndex].content == shell("2"))
    #expect(model.sidebarSelection == AnyHashable(place))
  }

  /// A notification click selects the agent without taking the front from a console.
  @Test func selectingAnAgentWithoutAClickLeavesTheFront() throws {
    let (model, id, _, shell) = try shellRig()
    model.selectSidebarRow(AnyHashable(ShellPlace(owner: id, name: "2")))
    model.select(id)
    let row = try #require(model.selectedRow)
    #expect(row.columns[row.frontIndex].content == shell("2"))
  }

  @Test func aShellItsRunningAgentClosesLeavesTheRow() throws {
    let (model, id, pane, shell) = try shellRig()
    model.showInSideColumn(ShellPlace(owner: id, name: "2"))
    pane.shells.update([HarnessShell(name: "1")])
    #expect(model.selectedRow == .conversationOnly)
    #expect(model.liveContent(of: shell("2")) == nil)
  }

  @Test func aShellClosedLeavesEveryRowInTheBook() throws {
    let (model, id, pane, shell) = try shellRig()
    var other = model.layouts.row(for: .audit)
    other.show(shell("2"))
    model.layouts.setRow(other, for: .audit)
    model.showInSideColumn(ShellPlace(owner: id, name: "2"))
    pane.shells.update([HarnessShell(name: "1")])
    #expect(model.layouts.row(for: .audit) == .conversationOnly, "a row neither shown nor parked")
    #expect(model.selectedRow == .conversationOnly)
  }

  /// The reviewer's case on 07c52c2b: a shell in a second window's slots, closed by its
  /// agent, leaves that window's slot and its pending list, as the active window's.
  @Test func aShellClosedLeavesTheSlotsOfEveryWindow() throws {
    let (model, id, pane, _) = try shellRig()
    let place = ShellPlace(owner: id, name: "2")
    let one = model.macroWindow
    model.showInSideColumn(place)
    let two = model.addWindow()
    model.within(two) {
      model.select(id)
      model.syncFocus()
      model.showInSideColumn(place)
    }
    try #require(two.panels.slot(of: place) != nil, "the second window shows it")
    model.activate(one)
    pane.shells.update([HarnessShell(name: "1")])
    for window in [one, two] {
      #expect(window.panels.slot(of: place) == nil, "its slot empty")
      let waiting = window.panels.pending.contains {
        if case .shell(_, _, let name) = $0 { name == "2" } else { false }
      }
      #expect(!waiting, "not waiting either")
    }
  }

  @Test func aLiveShellColumnShowsItsShell() throws {
    let (model, id, _, shell) = try shellRig()
    let place = ShellPlace(owner: id, name: "2")
    model.showInSideColumn(place)
    #expect(model.liveContent(of: shell("2"))?.shell == place)
    #expect(model.rowShell(shell("2")) == place)
    #expect(model.liveContent(of: shell("1")) == nil, "a shell not in the row")
  }

  @Test func aStoppedAgentsShellKeepsItsColumn() throws {
    let (model, id, pane, shell) = try shellRig()
    model.showInSideColumn(ShellPlace(owner: id, name: "2"))
    pane.shells.sessionEnded()
    #expect(model.selectedRow?.columns.map(\.content) == [.conversation, shell("2")])
  }

  @Test func showToolCallsAddsItOnceInFront() throws {
    let (model, id, _, _) = try shellRig()
    model.showToolCalls(of: id)
    model.selectRowFront(0)
    model.showToolCalls(of: id)
    let row = try #require(model.selectedRow)
    #expect(row.columns.filter { $0.content == .toolCalls }.count == 1)
    #expect(row.columns[row.frontIndex].content == .toolCalls)
  }

  @Test func macromailHasNoTabs() {
    let model = model()
    model.selectMacromail()
    model.setArrangement(.tabs)
    #expect(model.layouts.layout(for: .macromail).view == .columns, "no conversation to tab to")
  }

  @Test func theArrangementIsEachAgentsOwn() throws {
    let model = agentModel()
    let a = try openAgent(in: model, keyed: true)
    let b = try openAgent(in: model, keyed: true)
    model.select(a)
    model.setArrangement(.tabs)
    #expect(model.selectedPanels?.arrangement == .tabs)
    let keyA = try #require(model.layoutKey(of: a))
    #expect(model.layouts.layout(for: keyA.item).view == .tabs)
    model.select(b)
    #expect(model.selectedPanels?.arrangement == .columns)
    let keyB = try #require(model.layoutKey(of: b))
    #expect(keyB != keyA)
    #expect(model.layouts.layout(for: keyB.item).view == .columns)
  }

  @Test func aViewerWithNoHarnessWaitsInTheRow() throws {
    let scratch = try ScratchDir()
    try scratch.dir("ws")
    let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    model.openMicroSpace(at: scratch.url.appendingPathComponent("ws"))
    let ms = try #require(model.store.microspaces.first?.id)
    #expect(!model.canOpenInSideColumn(FilePlace(microspaceID: ms, path: "x.md")))
    model.selectMacromail()
    let column = RowColumn.Content.viewer(microspace: ms, path: "x.md")
    model.showInRow(column)
    #expect(model.sideViewer(for: column) == nil, "not started")
    #expect(model.selectedRow?.columns.map(\.content) == [.conversation, column], "but kept")
  }

  @Test func aFilesArrangementIsItsAgentsBesideIt() async throws {
    let (model, ms, scratch) = try await rig(factory: ProtocolPaneFactory())
    _ = scratch
    let viewer = try #require(model.openViewer(path: "notes.md", in: ms))
    let id = try #require(model.newSession(in: ms))
    model.store.recordAttachedFile(id, path: "notes.md")
    model.store.recordConversation(
      id, conversation: "2026-12-08-100000+1100-file", stamp: "2026-12-08-100000+1100")
    model.toggleAgentShown(beside: viewer)
    let agentKey = try #require(model.layoutKey(of: id))
    try #require(model.selectedPanels?.hasConversation == true)
    model.setArrangement(.tabs)
    #expect(model.selectedPanels?.savedArrangement == .tabs)
    #expect(model.layouts.layout(for: agentKey.item).view == .tabs, "the agent's layout")
    #expect(model.layouts.layout(for: .viewer(microspace: ms, path: "notes.md")).view == .columns)
    model.setArrangement(.columns)
    #expect(model.selectedPanels?.savedArrangement == .columns)
  }

  /// A file with its agent beside it reads one key (coord-macs, 103817): the agent's, for
  /// the row, the arrangement and Tool Calls; the file alone, its own, and always Columns.
  @Test func aFileWithItsAgentBesideHasTheAgentsRow() async throws {
    let (model, ms, scratch) = try await rig(factory: ProtocolPaneFactory())
    _ = scratch
    let viewer = try #require(model.openViewer(path: "notes.md", in: ms))
    let id = try #require(model.newSession(in: ms))
    model.store.recordAttachedFile(id, path: "notes.md")
    model.store.recordConversation(
      id, conversation: "2026-12-08-100000+1100-file", stamp: "2026-12-08-100000+1100")
    let fileKey = ItemKey.viewer(microspace: ms, path: "notes.md")
    #expect(model.selectedItemKey == fileKey, "the file alone: its own key")
    let plan = RowColumn.Content.viewer(microspace: ms, path: "plan.md")
    model.showInRow(plan)
    model.toggleAgentShown(beside: viewer)
    let agentKey = try #require(model.layoutKey(of: id))
    #expect(model.selectedItemKey == agentKey.item, "its agent beside: the agent's")
    #expect(model.macroWindow.panels.owner == .agent(id), "the slots swapped to it")
    model.setArrangement(.tabs)
    #expect(model.selectedRowLayout.tabs, "the row has a tab bar")
    model.showToolCalls(of: viewer.id)
    #expect(model.layouts.row(for: agentKey.item).columns.map(\.content) == [.conversation, .toolCalls])
    #expect(model.layouts.row(for: fileKey).columns.map(\.content) == [.conversation, plan], "the file's own row, kept")
    #expect(slotFiles(model).contains("plan.md") == false, "not the agent's row's")
    #expect(model.selectedRowLayout.row.columns[model.selectedRowLayout.row.frontIndex].content == .toolCalls)
    model.toggleAgentShown(beside: viewer)
    #expect(model.selectedItemKey == fileKey)
    #expect(model.selectedRowLayout.row.columns.map(\.content) == [.conversation, plan], "its own row back")
    #expect(slotFiles(model).contains("plan.md"))
    #expect(model.selectedRowLayout.tabs == false, "a file alone is always Columns")
  }

  @Test func anArrangementLeftUnsavedGivesWayToTheOneSet() throws {
    let (model, _, _, _) = try shellRig()
    let panels = try #require(model.selectedPanels)
    panels.holder?.unsavedArrangement = .tabs
    model.setArrangement(.columns)
    #expect(panels.arrangement == .columns)
    #expect(panels.holder?.unsavedArrangement == nil)
  }

  @Test func anArrangementSetBeforeTheKeyIsSavedWhenItComes() throws {
    let model = agentModel()
    let id = try openAgent(in: model, keyed: false)
    model.select(id)
    try #require(model.selectedItemKey == nil)
    model.setArrangement(.tabs)
    #expect(model.selectedPanels?.arrangement == .tabs)
    model.store.recordConversation(
      id, conversation: "2026-12-08-100000+1100-row", stamp: "2026-12-08-100000+1100")
    let key = try #require(model.layoutKey(of: id))
    model.selectedPanels?.saveUnsavedArrangement()
    #expect(model.layouts.layout(for: key.item).view == .tabs)
  }

  @Test func anotherItemsActiveColumnClosesNothing() {
    let model = model()
    model.selectAudit()
    model.showInRow(.toolCalls)
    model.selectRowFront(0)
    model.selectMacromail()
    model.showInRow(.toolCalls)
    model.selectAudit()
    #expect(model.activeRowColumn == nil)
    #expect(model.columnToClose == nil)
    model.closeActiveColumn { _ in true }
    #expect(model.selectedRow?.columns.map(\.content) == [.conversation, .toolCalls])
  }

  @Test func closingAColumnToItsLeftKeepsTheActiveOne() {
    let model = model()
    model.selectMacromail()
    model.showInRow(.toolCalls)
    let notes = RowColumn.Content.viewer(microspace: "m", path: "notes.md")
    model.showInRow(notes)
    model.closeRowColumn(at: 1)
    #expect(model.selectedRow?.columns.map(\.content) == [.conversation, notes])
    #expect(model.activeRowColumn == 1, "still the column shown last")
  }

  // MARK: The strip folded into the rows (the human, 8 Dec: the strip goes)

  /// Two keyed agents, A selected: A's id, B's id, and B's item.
  private func twoAgents(_ model: AppModel) throws -> (Session.ID, Session.ID, Placed) {
    let a = try openAgent(in: model, keyed: true)
    let b = try openAgent(in: model, keyed: true)
    model.select(a)
    model.syncFocus()
    try #require(model.selectedItemKey != nil)
    return (a, b, try #require(model.placed(b)))
  }

  @Test func anAgentOpenedInAColumnIsAColumnOfTheSelectedRow() throws {
    let model = agentModel()
    let (a, b, agentB) = try twoAgents(model)
    model.openInColumn(agentB)
    #expect(model.selectedRow?.columns.map(\.content) == [.conversation, .item(agentB)])
    #expect(model.stripColumns.map(\.item) == [agentB])
    model.select(b)
    model.syncFocus()
    #expect(model.stripColumns.isEmpty, "B's row has no columns of its own")
    model.select(a)
    model.syncFocus()
    #expect(model.stripColumns.map(\.item) == [agentB], "A's comes back with A")
  }

  @Test func nothingSelectedOpensNoColumn() {
    let model = model()
    model.openInColumn(.item(.audit))
    #expect(model.stripColumns.isEmpty)
    model.selectMacromail()
    model.openInColumn(.item(.newAgent(session: UUID().uuidString)))
    #expect(model.stripColumns.isEmpty, "a new agent with no stamp gets no column")
    #expect(model.selectedRow == .conversationOnly)
    model.openInColumn(.item(.macromail))
    #expect(model.selectedRow == .conversationOnly, "nor the item itself")
  }

  @Test func aViewerOpenedInAColumnIsTheRowsViewer() {
    let model = model()
    model.selectMacromail()
    model.openInColumn(.item(.viewer(microspace: "m", path: "notes.md")))
    #expect(model.stripColumns.isEmpty)
    #expect(
      model.selectedRow?.columns.map(\.content) == [.conversation, .viewer(microspace: "m", path: "notes.md")])
  }

  @Test func aColumnClosedEitherWayLeavesTheRowAndTheStrip() throws {
    let model = agentModel()
    let (_, _, agentB) = try twoAgents(model)
    model.openInColumn(agentB)
    model.closeColumn(try #require(model.stripColumns.first))
    #expect(model.selectedRow == .conversationOnly, "the strip's ✕")
    model.openInColumn(agentB)
    model.closeRowColumn(at: 1)
    #expect(model.selectedRow == .conversationOnly, "the row's close")
    #expect(model.stripColumns.isEmpty)
  }

  /// Engineer-2's findings on the fold (153923): a column opened is the row's active one and
  /// its front; Close Other Columns keeping it leaves it; closing the active window leaves the
  /// row's columns for the next window to select the item.
  @Test func anOpenedColumnIsActiveAndOutlivesClosingTheOthersAndItsWindow() throws {
    let model = agentModel()
    let one = model.macroWindow
    _ = model.addWindow()
    model.activate(one)
    let (a, _, agentB) = try twoAgents(model)
    #expect(model.macroWindow === one)
    let key = try #require(model.selectedItemKey)
    model.openInColumn(agentB)
    #expect(model.macroWindow.activeColumn == .row(key, .item(agentB)))
    #expect(model.selectedRow?.front == 1)
    model.closeOtherColumns(than: .row(1), in: one)
    #expect(model.selectedRow?.columns.map(\.content) == [.conversation, .item(agentB)])
    #expect(model.stripColumns.map(\.item) == [agentB])
    model.removeWindow(one)
    #expect(model.layouts.row(for: key).columns.map(\.content) == [.conversation, .item(agentB)])
    model.select(a)
    model.syncFocus()
    #expect(model.stripColumns.map(\.item) == [agentB], "the other window selecting A shows it")
  }

  @Test func aColumnsWidthAndFrontAreItsItems() throws {
    let model = agentModel()
    let (a, b, agentB) = try twoAgents(model)
    model.openInColumn(agentB)
    let column = try #require(model.stripColumns.first)
    model.macroWindow.stripWidths[column.id] = 250
    model.macroWindow.stripFront = column.id
    model.select(b)
    model.syncFocus()
    #expect(model.macroWindow.stripWidths.isEmpty)
    #expect(model.macroWindow.stripFront == nil)
    model.select(a)
    model.syncFocus()
    let row = try #require(model.selectedRow)
    #expect(row.columns.last?.width == 250)
    #expect(row.front == 1)
    let back = try #require(model.stripColumns.first)
    #expect(model.macroWindow.stripWidths[back.id] == 250)
    #expect(model.macroWindow.stripFront == back.id)
  }

  @Test func theRowsOwnEditsReachTheStrip() throws {
    let model = agentModel()
    let (a, _, agentB) = try twoAgents(model)
    let third = try openAgent(in: model, keyed: true)
    let agentC = try #require(model.placed(third))
    model.select(a)
    model.syncFocus()
    model.openInColumn(agentB)
    model.openInColumn(agentC)
    model.moveRowColumn(from: 2, to: 1)
    #expect(model.stripColumns.map(\.item) == [agentC, agentB])
    model.selectRowFront(2)
    #expect(model.macroWindow.stripFront == model.stripColumns.last?.id)
  }

  @Test func attachingFoldsTheSavedStripIntoTheRows() throws {
    let scratch = try ScratchDir()
    let store = LayoutFileStore(url: try scratch.dir("layouts").appending(path: "m.json"))
    let agent = Placed.item(.agent(microspace: "/m", stamp: "2026-12-01-090000+1100"))
    var record = WindowRecord(id: "w1", selection: .init(place: .macromail))
    record.columns = [.init(item: agent)]
    try store.save(LayoutFile(macrospace: "/m", windows: [record]))
    let book = LayoutBook()
    _ = book.attach(store, macrospace: "/m")
    #expect(book.row(for: .macromail).columns.map(\.content) == [.conversation, .item(agent)])
    #expect(book.file.windows.first?.columns.isEmpty == true)
    #expect(FileManager.default.fileExists(atPath: store.backupURL("153923").path))
  }

  // MARK: Leaving an editor in front of the row saves it (153923, coord-macs 105459)

  /// Answers the latest start of `kind` as session `session`.
  private func answerStart(kind: String, session: String) async throws {
    await settleMainQueue()
    let c = try #require(made.value.last)
    let start = c.requests.last { $0["type"] as? String == "start" && $0["kind"] as? String == kind }
    let req = start?["req"] as? String ?? "?"
    c.feed(#"{"type":"started","req":"\#(req)","session":"\#(session)","kind":"\#(kind)","location":"a"}"#)
    await settleMainQueue()
  }

  /// `path`'s editor, opened behind the selection as `e1`, the writer, with an edit unsaved.
  private func unsavedEditor(_ model: AppModel, _ ms: String, path: String) async throws -> Placed {
    _ = try #require(model.openEditor(path: path, in: ms, selecting: false))
    try await answerStart(kind: "editor", session: "e1")
    let c = try #require(made.value.last)
    for payload in [
      #"{"type":"editor-role","role":"writer"}"#,
      #"{"type":"editor-state","state":"ok","rev":1,"saved_rev":1}"#,
      ##"{"type":"editor-content","rev":1,"path":"\##(path)","media_type":"text/markdown","length":8,"size":8,"sha256":"aa","modified":"2026-11-12T23:40:00+11:00","chunk":0,"chunks":1,"data":"# Notes\n"}"##,
    ] {
      c.feed(#"{"type":"event","session":"e1","payload":\#(payload)}"#)
      await settleMainQueue()
    }
    let editor = Placed.editor(microspace: ms, path: path)
    let document = try #require(model.viewer(placed: editor)?.editor)
    #expect(document.edit([EditorChange(from: 8, to: 8, text: "More\n")]))
    try #require(document.isUnsaved)
    return editor
  }

  /// How many `editor-save` frames have gone up.
  private func saves() throws -> Int {
    try #require(made.value.last).requests.filter {
      $0["type"] as? String == "input"
        && ($0["payload"] as? [String: Any])?["type"] as? String == "editor-save"
    }.count
  }

  /// Macromail's row with `notes.md`'s unsaved editor in front of it.
  private func editorInFront() async throws -> (AppModel, ScratchDir) {
    let (model, ms, scratch) = try await rig()
    let editor = try await unsavedEditor(model, ms, path: "notes.md")
    model.openInColumn(editor)
    try #require(model.rowFrontEditor == editor, "the editor's tab in front")
    return (model, scratch)
  }

  @Test func anotherTabInFrontSavesTheEditorLeft() async throws {
    let (model, scratch) = try await editorInFront()
    _ = scratch
    let before = try saves()
    model.selectRowFront(try #require(model.selectedRow?.index(of: .conversation)))
    await settleMainQueue()
    #expect(model.rowFrontEditor == nil)
    #expect(try saves() == before + 1, "saved at once")
    model.selectRowFront(try #require(model.selectedRow?.index(of: .conversation)))
    #expect(try saves() == before + 1, "once")
  }

  @Test func anotherItemSelectedSavesTheEditorInFrontOfTheRowLeft() async throws {
    let (model, scratch) = try await editorInFront()
    _ = scratch
    let before = try saves()
    model.selectAudit()
    model.syncFocus()
    await settleMainQueue()
    #expect(try saves() == before + 1, "saved at once")
  }

  /// Turning a file's agent on or off swaps the file's row for the agent's: leaving it too
  /// (reviewer-3, 105826).
  @Test func turningTheAgentOnBesideItsFileSavesTheEditorInFrontOfTheFilesRow() async throws {
    let (model, ms, scratch) = try await rig(factory: ProtocolPaneFactory())
    _ = scratch
    let editor = try await unsavedEditor(model, ms, path: "plan.md")
    let viewer = try #require(model.openViewer(path: "notes.md", in: ms))
    try await answerStart(kind: "viewer", session: "v1")
    let id = try #require(model.newSession(in: ms))
    model.store.recordAttachedFile(id, path: "notes.md")
    model.store.recordConversation(
      id, conversation: "2026-12-08-100000+1100-file", stamp: "2026-12-08-100000+1100")
    model.openInColumn(editor)
    try #require(model.selectedItemKey == .viewer(microspace: ms, path: "notes.md"))
    try #require(model.rowFrontEditor == editor)
    let before = try saves()
    model.toggleAgentShown(beside: viewer)
    await settleMainQueue()
    #expect(model.selectedItemKey != .viewer(microspace: ms, path: "notes.md"), "the agent's row")
    #expect(try saves() == before + 1, "saved at once")
  }

  /// The editor in front of two items' rows, one per window, flipped to its viewer in the
  /// first: the flip saves it once, and the second window, the editor still in front there,
  /// saves it when it leaves (reviewer, 113809).
  @Test func aFlipInOneItemsRowLeavesAnotherWindowsRowToSaveOnLeave() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    let editor = try await unsavedEditor(model, ms, path: "notes.md")
    model.openInColumn(editor)
    try #require(model.rowFrontEditor == editor, "in front of Macromail's row")
    let one = model.macroWindow
    let two = model.addWindow()
    model.within(two) { _ = model.openViewer(path: "plan.md", in: ms) }
    try await answerStart(kind: "viewer", session: "v1")
    model.within(two) {
      model.syncFocus()
      model.openInColumn(editor)
    }
    try #require(model.within(two) { model.selectedItemKey } == .viewer(microspace: ms, path: "plan.md"))
    try #require(two.rowFrontEditor == editor, "in front of plan.md's row there")
    try #require(model.macroWindow === one)
    let atFlip = try saves()
    model.flipRowColumn(at: try #require(model.selectedRow?.index(of: .item(editor))), to: .viewer)
    await settleMainQueue()
    #expect(try saves() == atFlip + 1, "the flip saves it once")
    #expect(two.rowFrontEditor == editor, "still in front in the other window")
    let document = try #require(model.viewer(placed: editor)?.editor)
    #expect(document.edit([EditorChange(from: 13, to: 13, text: "Again\n")]))
    let atLeave = try saves()
    model.within(two) {
      model.selectMacromail()
      model.syncFocus()
    }
    await settleMainQueue()
    #expect(try saves() == atLeave + 1, "leaving it in the other window saves")
  }

  /// A writer editor with a merge waiting, in a row column with no agent and nothing keeping
  /// it, flipped to its viewer: it stays open, hidden, for the merge (reviewer-3, 114142).
  @Test func aFlipToTheViewerLeavesAnEditorWithAMergeWaitingOpen() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    let notes = RowColumn.Content.viewer(microspace: ms, path: "notes.md")
    model.openInColumn(.item(.viewer(microspace: ms, path: "notes.md")))
    try await answerStart(kind: "viewer", session: "v1")
    model.flipRowColumn(at: try #require(model.selectedRow?.index(of: notes)), to: .editor)
    try await answerStart(kind: "editor", session: "e1")
    let c = try #require(made.value.last)
    for payload in [
      #"{"type":"editor-role","role":"writer"}"#,
      #"{"type":"editor-state","state":"ok","rev":1,"saved_rev":1}"#,
      ##"{"type":"editor-content","rev":1,"path":"notes.md","media_type":"text/markdown","length":8,"size":8,"sha256":"aa","modified":"2026-11-12T23:40:00+11:00","chunk":0,"chunks":1,"data":"# Notes\n"}"##,
      ##"{"type":"editor-changes","rev":2,"base_rev":1,"changes":[{"from":0,"to":7,"text":"# My notes"}],"origin":"writer"}"##,
      #"{"type":"editor-state","state":"merging","detail":{"message":"Changed on disk while your edits waited"},"rev":2,"saved_rev":1}"#,
      ##"{"type":"editor-merge","yours_rev":2,"sha256":"85f8","modified":"2026-11-12T23:41:00+11:00","length":20,"differences":[{"yours":{"from":0,"to":11},"disk":{"from":0,"to":8}},{"yours":{"from":11,"to":11},"disk":{"from":8,"to":20}}],"chunk":0,"chunks":1,"data":"# Notes\nAgent line.\n"}"##,
    ] {
      c.feed(#"{"type":"event","session":"e1","payload":\#(payload)}"#)
      await settleMainQueue()
    }
    let placed = Placed.editor(microspace: ms, path: "notes.md")
    let editor = try #require(model.viewer(placed: placed))
    try #require(editor.editor?.merge != nil, "a merge waits on the writer")
    try #require(!model.keepsEditor(editor), "nothing else keeps it")
    model.flipRowColumn(at: try #require(model.selectedRow?.index(of: .item(placed))), to: .viewer)
    await settleMainQueue()
    #expect(model.selectedRow?.index(of: notes) != nil, "the column flipped")
    #expect(model.viewer(editor.id) === editor, "the editor stays open for its merge")
    #expect(model.isHidden(editor))
    #expect(
      !c.requests.contains {
        ["stop", "detach"].contains($0["type"] as? String ?? "") && $0["session"] as? String == "e1"
      }, "neither stopped nor detached")
  }

  // MARK: An agent beside its file stopping; a file kept open by a row (153923, reviewer)

  /// Every window showing the agent beside its file goes back to the file's row as it stops,
  /// the active one and another.
  @Test func anAgentBesideItsFileStoppingGivesEachWindowTheFilesRowBack() async throws {
    let (model, ms, scratch) = try await rig(factory: ProtocolPaneFactory())
    _ = scratch
    let viewer = try #require(model.openViewer(path: "notes.md", in: ms))
    let id = try #require(model.newSession(in: ms))
    model.store.recordAttachedFile(id, path: "notes.md")
    model.store.recordConversation(
      id, conversation: "2026-12-08-100000+1100-file", stamp: "2026-12-08-100000+1100")
    let place = model.filePlace(of: viewer)
    model.toggleAgentShown(beside: viewer)
    let one = model.macroWindow
    try #require(one.panels.owner == .agent(id))
    let two = model.addWindow()
    model.within(two) {
      model.setSelectedViewer(viewer.id)
      model.setAgentShown(true, for: place)
    }
    try #require(two.panels.owner == .agent(id))
    model.store.recordAttachedFile(id, path: nil)
    model.liveAttachedFiles = [place]
    model.closeEditorsOfStoppedAgents()
    #expect(one.panels.owner == .agent(viewer.id), "the file's own")
    #expect(two.panels.owner == .agent(viewer.id), "in the other window too")
  }

  /// A file shown as a column of an unselected item's row needn't stay open (reviewer,
  /// 110254): the row's `.viewer` column has a viewer of its own, which shows again when
  /// the item comes back, whatever became of the file's list viewer meanwhile.
  @Test func aFileInAnUnselectedRowsColumnOpensAgainWithItsRow() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    let notes = RowColumn.Content.viewer(microspace: ms, path: "notes.md")
    model.openInColumn(.item(.viewer(microspace: ms, path: "notes.md")))
    try #require(model.selectedRow?.index(of: notes) != nil, "a column of Macromail's row")
    try #require(slotFiles(model).contains("notes.md"))
    _ = try #require(model.openViewer(path: "notes.md", in: ms))
    model.syncFocus()
    _ = try #require(model.openViewer(path: "plan.md", in: ms))
    model.syncFocus()
    model.selectMacromail()
    model.syncFocus()
    #expect(model.selectedRow?.index(of: notes) != nil, "still a column of the row")
    #expect(slotFiles(model).contains("notes.md"), "its own viewer shows it again")
  }
}
