import AppKit
import Foundation
import MacroHarness
import MacsModel
import MacsTerminal
import MicroProtocol
import Testing

@testable import fx_macroscope

/// File › Close Column / Close Tab and a column header's closing items (macs-8,
/// `AppModel+CloseColumn.swift`): what is active, what closes, and when a shell asks first.
@MainActor
struct CloseColumnTests {
  // MARK: Other items' columns (153923: once the strip)

  /// A macrospace of three agents with stamps, `a` selected, `b` then `c` shown in a's row.
  /// Protocol panes: Tabs needs the selected agent's conversation (`setArrangement`).
  private func itemsModel() async throws -> (
    AppModel, ids: [Session.ID], b: RowColumn.Content, c: RowColumn.Content
  ) {
    let model = Self.agentModel()
    model.openMicroSpace(at: URL(fileURLWithPath: "/tmp/close-column-macro-\(UUID())"))
    let ms = try #require(model.store.microspaces.first?.id)
    let ids = try ["2026-12-02-150000+0800", "2026-12-02-150100+0800", "2026-12-02-150200+0800"].map {
      try #require(model.newSession(in: ms, conversation: $0))
    }
    model.select(ids[0])
    _ = try #require(model.pane(for: ids[0]) as? ProtocolPane)
    await settle()
    let (b, c) = try (
      RowColumn.Content(placed: #require(model.placed(ids[1]))),
      RowColumn.Content(placed: #require(model.placed(ids[2])))
    )
    model.showInRow(b)
    model.showInRow(c)
    return (model, ids, b, c)
  }

  private func settle() async {
    for _ in 0..<2 {
      await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
    }
  }

  private func contents(_ model: AppModel) -> [RowColumn.Content]? {
    model.selectedRow?.columns.map(\.content)
  }

  /// The selected item's column at `at`, as the window's active column names it.
  private func rowColumn(_ model: AppModel, _ at: Int) throws -> ActiveColumn {
    let row = try #require(model.selectedRow)
    return .row(try #require(model.selectedItemKey), row.columns[at].content)
  }

  /// The reviewer's finding A (macs-8), on the row: a selection shows the item's row but
  /// makes none of its columns active, so Close Column stays greyed.
  @Test func aSelectionShowsItsRowButLeavesNoColumnActive() async throws {
    let (model, ids, b, c) = try await itemsModel()
    #expect(model.canCloseActiveColumn, "the column shown last is active")
    model.select(ids[1])
    await settle()
    #expect(model.macroWindow.activeColumn == nil, "a's column is no column of b's row")
    #expect(!model.canCloseActiveColumn)
    model.select(ids[0])
    await settle()
    #expect(contents(model) == [.conversation, b, c], "a's row comes back whole")
  }

  @Test func greyedWithNoActiveColumn() async throws {
    let (model, _, b, c) = try await itemsModel()
    model.macroWindow.activeColumn = nil
    #expect(!model.canCloseActiveColumn)
    #expect(model.closeActiveColumnTitle == AppModel.closeColumnTitle)
    model.closeActiveColumn()
    #expect(contents(model) == [.conversation, b, c], "nothing closes")
  }

  /// An agent's column closes; the agent runs on, as the strip's ✕ left it.
  @Test func theColumnShownLastIsActiveAndCloses() async throws {
    let (model, ids, b, c) = try await itemsModel()
    let at = try #require(model.selectedRow?.index(of: c))
    #expect(model.macroWindow.activeColumn == (try rowColumn(model, at)))
    #expect(model.activeRowColumn == at)
    #expect(model.canCloseActiveColumn)
    model.closeActiveColumn()
    #expect(contents(model) == [.conversation, b])
    #expect(!model.canCloseActiveColumn, "a closed column is active no more")
    #expect(model.store.session(ids[2]) != nil, "only its column closes: the agent runs on")
  }

  @Test func aClickedColumnIsTheOneThatCloses() async throws {
    let (model, _, b, c) = try await itemsModel()
    model.macroWindow.activeColumn = try rowColumn(model, #require(model.selectedRow?.index(of: b)))
    model.closeActiveColumn()
    #expect(contents(model) == [.conversation, c])
  }

  // MARK: Other items' columns in Tabs (macs-24)

  /// Close Tab closes the front tab; the tab to its left comes forward, at last the
  /// conversation's, which never closes.
  @Test func closeTabBringsTheTabToItsLeft() async throws {
    let (model, _, b, c) = try await itemsModel()
    model.setArrangement(.tabs)
    let at = try #require(model.selectedRow?.index(of: c))
    model.selectRowFront(at)
    #expect(model.columnToClose == .row(at))
    model.closeActiveColumn()
    #expect(contents(model) == [.conversation, b])
    #expect(model.selectedRow?.frontIndex == model.selectedRow?.index(of: b), "the tab to its left")
    model.closeActiveColumn()
    #expect(contents(model) == [.conversation])
    #expect(model.selectedRow?.frontIndex == 0)
    #expect(!model.canCloseActiveColumn, "the conversation's tab never closes")
  }

  /// A front item column closed by its own ✕ (`closeColumn`, not the row's Close Column)
  /// leaves the front on the column to its left, as `closeRowColumn` does; not on the
  /// conversation (reviewer, 121350).
  @Test func aFrontItemColumnClosedByItsCrossLeavesTheFrontOnItsLeft() async throws {
    let (model, _, b, c) = try await itemsModel()
    let at = try #require(model.selectedRow?.index(of: c))
    model.selectRowFront(at)
    #expect(model.selectedRow?.frontIndex == at)
    guard case .item(let placed) = c else { Issue.record("c is an item column"); return }
    model.closeColumn(try #require(model.columnShowing(placed)))
    #expect(contents(model) == [.conversation, b])
    #expect(model.selectedRow?.frontIndex == model.selectedRow?.index(of: b), "the column to its left")
  }

  /// Tabs: Close Tab follows the front tab, not a column made active before.
  @Test func tabViewClosesTheFrontTabNotTheActiveColumn() async throws {
    let (model, _, _, c) = try await itemsModel()
    model.setArrangement(.tabs)
    model.selectRowFront(0)
    model.macroWindow.activeColumn = try rowColumn(model, #require(model.selectedRow?.index(of: c)))
    #expect(!model.canCloseActiveColumn, "the front tab is the conversation's")
  }

  /// Open in Content Panel, in Tabs: the agent joins the selected item's row, its tab in front.
  @Test func openingAColumnInTabViewBringsItsTabForward() async throws {
    let (model, _, b, c) = try await itemsModel()
    model.setArrangement(.tabs)
    model.selectRowFront(0)
    let ms = try #require(model.store.microspaces.first?.id)
    let extra = try #require(
      model.store.addSession(to: ms, conversation: "2026-12-02-150300+0800", selecting: false))
    let placed = try #require(model.placed(extra.id))
    model.openInColumn(placed)
    let d = RowColumn.Content(placed: placed)
    #expect(contents(model) == [.conversation, b, c, d], "at the end of the selected item's row")
    #expect(model.selectedRow?.frontIndex == 3)
  }

  @Test func closeOtherColumnsLeavesTheOneAndTheConversation() async throws {
    let (model, _, b, _) = try await itemsModel()
    let window = model.macroWindow
    let at = try #require(model.selectedRow?.index(of: b))
    #expect(model.canCloseOtherColumns(than: .row(at), in: window))
    model.closeOtherColumns(than: .row(at), in: window)
    #expect(contents(model) == [.conversation, b])
    #expect(!model.canCloseOtherColumns(than: .row(at), in: window), "the only column")
  }

  // MARK: The item's row (153923: once the side slots)

  private static let stamp = "2026-12-02-150000+0800"

  /// A model whose agents get protocol panes (their harness never starts).
  private static func agentModel() -> AppModel {
    AppModel(
      factory: ProtocolPaneFactory(),
      launch: { _, microspace, _ in
        LaunchCommand(
          executable: "/nonexistent/fx-microharness", arguments: [], environment: [:],
          currentDirectory: microspace.url ?? URL(fileURLWithPath: "/tmp"))
      },
      validate: { .success($0) })
  }

  /// A microspace whose agent, selected, has shells `1`, `2` and `!`.
  private func slotModel() throws -> (AppModel, Session.ID, ProtocolPane) {
    let model = Self.agentModel()
    let ws = URL(fileURLWithPath: "/tmp/close-column-\(UUID())")
    model.openMicroSpace(at: ws)
    let ms = try #require(model.store.microspaces.first?.id)
    let id = try #require(model.newSession(in: ms, conversation: Self.stamp))
    model.select(id)
    let pane = try #require(model.pane(for: id) as? ProtocolPane)
    pane.shells.update(["1", "2", "!"].map { HarnessShell(name: $0, sandboxed: $0 != "!") })
    return (model, id, pane)
  }

  /// The index of shell `name`'s column in the selected item's row.
  private func shellColumn(_ model: AppModel, _ name: String) -> Int? {
    model.selectedRow?.columns.firstIndex {
      if case .shell(_, _, let shell) = $0.content { shell == name } else { false }
    }
  }

  @Test func aShellColumnPlacedIsActiveAndItsShellCloses() throws {
    let (model, id, pane) = try slotModel()
    var sent: [ShellInput] = []
    pane.shells.send = { sent.append($0) }
    model.openInNewColumn(ShellPlace(owner: id, name: "2"))
    let at = try #require(shellColumn(model, "2"), "the shell is a column of the agent's row")
    #expect(model.macroWindow.activeColumn == (try rowColumn(model, at)))
    #expect(model.columnToClose == .row(at))
    model.closeActiveColumn(confirm: { _ in Issue.record("an idle shell asks nothing"); return true })
    #expect(shellColumn(model, "2") == nil)
    #expect(sent == [.close(shell: "2")], "the shell closes")
  }

  @Test func aBusyShellAsksAndCancelKeepsIt() throws {
    let (model, id, pane) = try slotModel()
    var sent: [ShellInput] = []
    pane.shells.send = { sent.append($0) }
    pane.shells.update([HarnessShell(name: "1"), HarnessShell(name: "2", busy: true)])
    model.openInNewColumn(ShellPlace(owner: id, name: "2"))
    var asked: [ShellCloseQuestion] = []
    model.closeActiveColumn(confirm: { asked.append($0); return false })
    #expect(asked == [.shell("2")])
    #expect(shellColumn(model, "2") != nil, "cancelled: it stays")
    #expect(sent.isEmpty)
  }

  @Test func theFirstShellOnlyLeavesTheRow() throws {
    let (model, id, pane) = try slotModel()
    var sent: [ShellInput] = []
    pane.shells.send = { sent.append($0) }
    model.openInNewColumn(ShellPlace(owner: id, name: "1"))
    model.closeActiveColumn(confirm: { _ in Issue.record("never asked"); return false })
    #expect(shellColumn(model, "1") == nil)
    #expect(sent.isEmpty, "the agent's own shell runs on")
  }

  /// Tab view: Close Tab, by the content panel's mode; it closes the front tab when it is a
  /// column's other than the conversation, even after a click in the navigation.
  @Test func tabViewIsCloseTabOnTheFrontColumnsTab() throws {
    let (model, id, _) = try slotModel()
    model.openInNewColumn(ShellPlace(owner: id, name: "2"))
    #expect(model.closeActiveColumnTitle == AppModel.closeColumnTitle)
    model.setArrangement(.tabs)
    #expect(model.closeActiveColumnTitle == AppModel.closeTabTitle)
    let at = try #require(shellColumn(model, "2"))
    model.selectRowFront(at)
    model.macroWindow.activeColumn = nil
    #expect(model.columnToClose == .row(at))
    model.closeActiveColumn(confirm: { _ in true })
    #expect(shellColumn(model, "2") == nil)
    #expect(model.selectedRow?.frontIndex == 0, "the conversation's tab comes forward")
    #expect(!model.canCloseActiveColumn, "the conversation's tab never closes")
  }

  /// Close Other Columns closes every other column but the conversation, and leaves a shell
  /// running a command, with no asking.
  @Test func closeOtherColumnsLeavesTheConversationAndABusyShell() throws {
    let (model, id, pane) = try slotModel()
    pane.shells.update([HarnessShell(name: "1"), HarnessShell(name: "2", busy: true), HarnessShell(name: "!")])
    model.openInNewColumn(ShellPlace(owner: id, name: "2"))
    model.openInNewColumn(ShellPlace(owner: id, name: "!"))
    let window = model.macroWindow
    let busy = try #require(shellColumn(model, "2"))
    let idle = try #require(shellColumn(model, "!"))
    #expect(model.canCloseOtherColumns(than: .row(busy), in: window))
    #expect(!model.canCloseOtherColumns(than: .row(idle), in: window), "the only other is busy")
    model.closeOtherColumns(than: .row(busy), in: window)
    #expect(shellColumn(model, "2") != nil)
    #expect(shellColumn(model, "!") == nil)
    #expect(model.selectedRow?.columns.first?.content == .conversation, "never closed")
  }

  @Test func aColumnsTabBroughtForwardIsActive() throws {
    let (model, id, _) = try slotModel()
    model.openInNewColumn(ShellPlace(owner: id, name: "2"))
    model.openInNewColumn(ShellPlace(owner: id, name: "!"))
    model.setArrangement(.tabs)
    model.macroWindow.activeColumn = nil
    let at = try #require(shellColumn(model, "2"))
    model.selectRowFront(at)
    #expect(model.macroWindow.activeColumn == (try rowColumn(model, at)))
  }

  /// The active column is a place in the row: a close to its left must not move it onto
  /// another column.
  @Test func theActiveColumnStaysWhenOneToItsLeftCloses() throws {
    let (model, id, _) = try slotModel()
    model.openInNewColumn(ShellPlace(owner: id, name: "2"))
    model.openInNewColumn(ShellPlace(owner: id, name: "!"))
    let right = try #require(shellColumn(model, "!"))
    let left = try #require(shellColumn(model, "2"))
    #expect(left < right)
    model.macroWindow.activeColumn = try rowColumn(model, right)
    model.closeRowColumn(at: left)
    let now = try #require(shellColumn(model, "!"))
    #expect(model.macroWindow.activeColumn == (try rowColumn(model, now)))
    #expect(model.activeRowColumn == now, "the same column, not its old index")
  }

  // MARK: Clicks

  /// A click in a column's marker makes it active; a click in none clears the window's.
  @Test func aClickRoutesToTheColumnUnderIt() {
    var said: [String] = []
    func marker(_ name: String, x: CGFloat) -> ActiveColumnMarkerView {
      let view = ActiveColumnMarkerView(frame: NSRect(x: x, y: 0, width: 100, height: 100))
      view.activate = { said.append(name) }
      view.deactivate = { said.append("none") }
      return view
    }
    let left = marker("left", x: 0)
    let right = marker("right", x: 100)
    ActiveColumnClicks.route([left, right], at: NSPoint(x: 150, y: 50))
    ActiveColumnClicks.route([left, right], at: NSPoint(x: 300, y: 50))
    right.shown = false
    ActiveColumnClicks.route([left, right], at: NSPoint(x: 150, y: 50))
    #expect(said == ["right", "none", "none"], "a tab behind another is never hit")
  }

  /// The row (153923) marks each of its columns but the conversation, as the strip's and the
  /// slots' views did: a click in one makes it the active column, so Close Column closes
  /// it; a click in none makes none active. Reproduces engineer-5's 122419: after the
  /// deletion the row drew no marker, so Close Column closed whatever was active before.
  @Test func aClickInARowColumnMakesItTheActiveOne() async throws {
    let (model, ids, b, c) = try await itemsModel()
    let pane = try #require(model.pane(for: ids[0]) as? ProtocolPane)
    pane.shells.update(["1", "2"].map { HarnessShell(name: $0) })
    model.openInNewColumn(ShellPlace(owner: ids[0], name: "2"))
    let shell = try #require(shellColumn(model, "2"))
    let row = try #require(model.selectedRow)
    let others = row.columns.map(\.content).filter { $0 != .conversation }
    #expect(others.count == 3, "b, c and the shell")
    let (host, markers) = hostedRowMarkers(model)
    _ = host
    #expect(markers.count == others.count, "a marker on every column but the conversation")
    var activated: [RowColumn.Content] = []
    for marker in markers {
      model.macroWindow.activeColumn = nil
      marker.activate()
      guard case .row(let item, let content)? = model.macroWindow.activeColumn else {
        Issue.record("a click in a column left none active")
        continue
      }
      #expect(item == model.selectedItemKey)
      activated.append(content)
    }
    #expect(activated == others, "each marker makes its own column active, left to right")
    // Close Column follows the click: c after b was active.
    model.macroWindow.activeColumn = try rowColumn(model, try #require(row.index(of: b)))
    try #require(markers.count == others.count)
    markers[try #require(others.firstIndex(of: c))].activate()
    #expect(model.columnToClose == .row(try #require(row.index(of: c))))
    markers[try #require(others.firstIndex(of: row.columns[shell].content))].activate()
    #expect(model.columnToClose == .row(shell), "a shell's column too")
    markers.first?.deactivate()
    #expect(model.macroWindow.activeColumn == nil, "a click in no column makes none active")
  }

  /// 045514 on the row: a ⇧⌘-clicked link's column (`columnToFocus`, the row column's
  /// content) takes the focus once drawn; no other column does. After the deletion nothing read
  /// `columnToFocus` (engineer-5's 122419).
  @Test func theRowsColumnNamedToFocusTakesTheFocus() async throws {
    let (model, _, b, _) = try await itemsModel()
    model.macroWindow.columnToFocus = b
    #expect(rowColumnsTakingFocus(model) == [b], "b's column only, c's not")
    // A request for a column the row doesn't have is taken by none (reviewer-3's 123540).
    model.macroWindow.columnToFocus = .viewer(microspace: "elsewhere", path: "none.md")
    #expect(rowColumnsTakingFocus(model).isEmpty)
  }
}
