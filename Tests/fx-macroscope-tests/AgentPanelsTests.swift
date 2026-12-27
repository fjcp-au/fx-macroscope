import AppKit
import Foundation
import MacroHarness
import MacsModel
import Testing

@testable import fx_macroscope

/// `AgentPanels`: an agent's tabs, the one in front, its arrangement, and the View menu's
/// panel items (S9 part B step 4). Since 153923 the tabs past the conversation's are the
/// columns of the item's row (`PanelTab.row(i)`, an index into it), not the window's slots.
@MainActor
@Suite("Agent panels")
struct AgentPanelsTests {
  let book = LayoutBook()
  let key = AgentLayoutKey(microspace: "/Users/x/proj", stamp: "2026-11-22-125422+0800")

  private func panels(_ pane: ProtocolPane, window: WindowPanels? = nil) -> AgentPanels {
    var panels = AgentPanels.folder(pane, window: window)
    panels.layouts = book
    return panels
  }

  private func paneWithShells(_ names: [String] = ["1", "2"]) -> ProtocolPane {
    let pane = ProtocolPane(activityInterval: 3600)
    pane.agentID = UUID()
    pane.shells.update(names.map { HarnessShell(name: $0) })
    return pane
  }

  /// `pane` with the agent's layout key.
  private func keyed(_ pane: ProtocolPane) -> ProtocolPane {
    pane.layoutKey = { [key] in key }
    return pane
  }

  /// This agent's shell `name` as a row column.
  private func shell(_ name: String) -> RowColumn.Content {
    .shell(microspace: key.microspace, stamp: key.stamp, name: name)
  }

  /// Saves the agent's row: its conversation, then `contents`.
  private func saveRow(_ contents: [RowColumn.Content], front: Int? = nil) {
    book.setRow(
      ItemRow(columns: [RowColumn(.conversation)] + contents.map { RowColumn($0) }, front: front),
      for: key.item)
  }

  @Test func anItemWithOnlyItsConversationHasOneTab() {
    let p = panels(keyed(paneWithShells()), window: WindowPanels())
    #expect(p.tabs == [.conversation], "shells not in the row are no tabs: they are rows")
    #expect(p.front == .conversation)
  }

  @Test func theRowsColumnsAreTabs() {
    let pane = keyed(paneWithShells())
    saveRow([shell("2")])
    let p = panels(pane, window: WindowPanels())
    #expect(p.tabs == [.conversation, .row(1)])
    saveRow([shell("2"), .shell(microspace: "/Users/x/other", stamp: "2026-11-01-090000+1100", name: "1")])
    #expect(p.tabs == [.conversation, .row(1), .row(2)], "any agent's shell")
  }

  @Test func theConversationsColumnIsTheConversationsTabWhereverItIs() {
    let pane = keyed(paneWithShells())
    book.setRow(ItemRow(columns: [RowColumn(shell("1")), RowColumn(.conversation)]), for: key.item)
    let p = panels(pane, window: WindowPanels())
    #expect(p.tabs == [.row(0), .conversation], "moved: its tab moves with it")
  }

  @Test func panelsWithNoKeyHaveNoRowTabs() {
    saveRow([shell("1")])
    #expect(panels(paneWithShells()).tabs == [.conversation], "no key, no row")
  }

  @Test func choosingARowTabBringsItToTheFront() {
    let pane = keyed(paneWithShells())
    saveRow([shell("1"), shell("2")])
    let p = panels(pane, window: WindowPanels())
    p.setArrangement(.tabs)
    p.select(.row(2))
    #expect(p.front == .row(2))
    #expect(book.row(for: key.item).front == 2, "the front is the item's, kept in its row")
    p.select(.conversation)
    #expect(p.front == .conversation)
    #expect(book.row(for: key.item).frontIndex == 0)
  }

  @Test func aClosedColumnsTabFallsBack() {
    let pane = keyed(paneWithShells())
    saveRow([shell("1"), shell("2")], front: 2)
    let p = panels(pane, window: WindowPanels())
    p.setArrangement(.tabs)
    #expect(p.front == .row(2))
    var row = book.row(for: key.item)
    row.close(at: 2)
    book.setRow(row, for: key.item)
    #expect(p.front == .row(1), "its left neighbour comes forward")
  }

  @Test func theMainShellIsTheSelectedShellRowOfThisAgentNotInTheRow() {
    let pane = keyed(paneWithShells())
    let window = WindowPanels()
    let p = panels(pane, window: window)
    #expect(p.mainShell == nil)
    let place = ShellPlace(owner: pane.agentID!, name: "2")
    window.selectedShell = place
    #expect(p.mainShell == "2")
    window.selectedShell = ShellPlace(owner: UUID(), name: "2")
    #expect(p.mainShell == nil, "another agent's")
    window.selectedShell = place
    saveRow([shell("2")])
    #expect(p.mainShell == nil, "a column of the row: one place per shell")
  }

  @Test func nextAndPreviousNeedATabToStepTo() {
    let bare = panels(ProtocolPane(activityInterval: 3600))
    #expect(!bare.canStep, "Columns, a folder agent: nothing to step through")
    bare.setArrangement(.tabs)
    #expect(bare.canStep, "Tabs: the conversation's tab")
  }

  @Test func nextAndPreviousWalkTheRowAndWrap() {
    let pane = keyed(paneWithShells())
    saveRow([shell("1"), shell("2")])
    let p = panels(pane, window: WindowPanels())
    p.setArrangement(.tabs)
    p.step(1)
    #expect(p.front == .row(1))
    p.step(1)
    #expect(p.front == .row(2))
    p.step(1)
    #expect(p.front == .conversation, "wraps")
    p.step(-1)
    #expect(p.front == .row(2), "and back")
  }

  @Test func aChoiceBeforeTheKeyIsKeptThenSaved() {
    let pane = paneWithShells()
    let p = panels(pane)
    p.setArrangement(.tabs)
    #expect(p.arrangement == .tabs, "kept on the pane")
    #expect(book.arrangement(for: key) == .columns, "nothing saved without a key")
    pane.layoutKey = { [key] in key }
    p.saveUnsavedArrangement()
    #expect(book.arrangement(for: key) == .tabs)
    #expect(pane.panelFront.unsavedArrangement == nil)
    #expect(book.layout(for: key.item).view == .tabs, "in the item's layout")
  }

  @Test func aChoiceWithTheKeyIsSavedAtOnce() {
    let pane = paneWithShells()
    pane.layoutKey = { [key] in key }
    let p = panels(pane)
    p.setArrangement(.tabs)
    #expect(book.arrangement(for: key) == .tabs)
    #expect(pane.panelFront.unsavedArrangement == nil)
    p.setArrangement(.columns)
    #expect(p.arrangement == .columns)
  }

  @Test func theGoAndTabItemsKeysAndTheArrangementItems() {
    let go = ViewMenuOwner.goItems()
    #expect(go.map(\.keyEquivalent) == ["[", "]"], "Back and Forward alone (macs-12)")
    #expect(go.allSatisfy { $0.keyEquivalentModifierMask == .command })
    // The tabs, in the Window menu since umacs-4: ⇧⌘] and ⇧⌘[ as `}` and `{` with ⌘.
    let tabs = ViewMenuOwner.tabItems()
    #expect(tabs.map(\.title) == ["Show Next Tab", "Show Previous Tab"])
    #expect(tabs.map(\.keyEquivalent) == ["}", "{"])
    #expect(tabs.allSatisfy { $0.keyEquivalentModifierMask == .command })
    // The View menu's arrangements: fixed titles, no key, each the arrangement it chooses.
    let arrangements = ViewMenuOwner.arrangementItems()
    #expect(arrangements.map(\.title) == ["Tab View", "Column View"])
    #expect(arrangements.allSatisfy { $0.keyEquivalent.isEmpty })
    #expect(arrangements.map { ViewMenuOwner.arrangement(of: $0) } == [.tabs, .columns])
  }

  @Test func theButtonSaysWhatItSwitchesTo() {
    #expect(PanelArrangementButton.symbol(.columns) == "rectangle.stack")
    #expect(PanelArrangementButton.help(.columns) == "Tab View")
    #expect(PanelArrangementButton.symbol(.tabs) == "rectangle.split.3x1")
    #expect(PanelArrangementButton.help(.tabs) == "Column View")
  }

  /// macs-14: the switch in one window's header sets the item's one arrangement, another
  /// window's too; and both windows show the item's one row, its front tab included.
  @Test func oneWindowsSwitchSetsTheItemsArrangementAndBothShowItsRow() {
    let pane = keyed(paneWithShells())
    saveRow([shell("1")])
    let inOther = panels(pane, window: WindowPanels())
    let inMain = panels(pane, window: WindowPanels())
    #expect(PanelArrangementButton.enabled(inOther))
    inOther.setArrangement(.tabs)
    #expect(inMain.arrangement == .tabs, "one choice per item, wherever it's made")
    #expect(inOther.tabs == [.conversation, .row(1)])
    #expect(inMain.tabs == inOther.tabs, "one row per item, not per window")
    inOther.select(.row(1))
    #expect(inMain.front == .row(1), "the front is the item's too")
    let shown = PanelFront.visible(arrangement: inOther.arrangement, front: inOther.front)
    #expect(!shown.conversation && !shown.right, "the conversation is under the shell's tab")
    inOther.setArrangement(.columns)
    #expect(inMain.arrangement == .columns)
    let columns = PanelFront.visible(arrangement: inMain.arrangement, front: inMain.front)
    #expect(columns.conversation, "in Columns the conversation shows beside the shell's column")
    #expect(inMain.tabs == [.conversation, .row(1)], "the shell is still a column of the row")
  }

  /// The toolbar's switch (design 5, D6) greys out with nothing selected to arrange.
  @Test func theToolbarSwitchNeedsAnItemToArrange() {
    #expect(!PanelArrangementButton.enabled(nil))
    #expect(PanelArrangementButton.enabled(panels(paneWithShells(), window: WindowPanels())))
  }

  // MARK: Tool Calls (design 133730)

  /// Tool Calls shown before the key arrived is kept on the pane, then saved with the key,
  /// as a column of the item's row.
  @Test func toolCallsShownBeforeTheKeyIsSavedWhenItComes() {
    let pane = paneWithShells()
    let p = panels(pane)
    p.showToolCalls()
    #expect(p.toolCallsShown, "kept on the pane")
    #expect(book.row(for: key.item).index(of: .toolCalls) == nil, "nothing saved without a key")
    pane.layoutKey = { [key] in key }
    p.saveUnsavedArrangement()
    #expect(book.row(for: key.item).columns.map(\.content) == [.conversation, .toolCalls])
    #expect(pane.panelFront.unsavedToolCalls == nil)
  }

  /// The button opens Tool Calls just right of the conversation, ahead of a shell and a
  /// viewer; hiding and showing it again puts it back there (124023).
  @Test func toolCallsOpensJustRightOfTheConversation() {
    saveRow([
      .shell(microspace: "m", stamp: "s", name: "1"), .viewer(microspace: "m", path: "a.md"),
    ])
    let p = panels(keyed(paneWithShells()), window: WindowPanels())
    p.showToolCalls()
    #expect(book.row(for: key.item).index(of: .toolCalls) == 1)
    #expect(p.front == p.toolCallsTab, "the button brings it to the front")
    p.hideToolCalls()
    #expect(book.row(for: key.item).index(of: .toolCalls) == nil)
    p.showToolCalls()
    #expect(book.row(for: key.item).index(of: .toolCalls) == 1)
  }

  /// A saved front keeps its column when Tool Calls opens ahead of it (the pre-key catch-up).
  @Test func toolCallsOpeningAheadKeepsTheFrontOnItsColumn() {
    saveRow([.viewer(microspace: "m", path: "a.md")], front: 1)
    let pane = paneWithShells()
    let p = panels(pane)
    p.showToolCalls()
    pane.layoutKey = { [key] in key }
    p.saveUnsavedArrangement()
    let row = book.row(for: key.item)
    #expect(row.columns.map(\.content).first == .conversation)
    #expect(row.index(of: .toolCalls) == 1)
    #expect(row.columns[row.frontIndex].content == .viewer(microspace: "m", path: "a.md"))
  }

  /// Tool Calls is a column of the row: shown, it is a tab; a saved front on it comes back
  /// when the key does. Before the key there is no row, so the conversation is the only tab
  /// to pick: no pick can be lost.
  @Test func toolCallsIsARowColumnAndItsSavedFrontComesBack() {
    book.set(.tabs, for: key)
    saveRow([.toolCalls], front: 1)
    let pane = paneWithShells()
    let p = panels(pane)
    #expect(p.tabs == [.conversation], "no key yet: no row")
    #expect(p.front == .conversation)
    pane.layoutKey = { [key] in key }
    p.saveUnsavedArrangement()
    #expect(p.toolCallsShown)
    #expect(p.tabs == [.conversation, .row(1)])
    #expect(p.front == .row(1))
    p.select(.conversation)
    p.saveUnsavedArrangement()
    #expect(p.front == .conversation, "a pick after the key isn't undone by a second save")
    p.hideToolCalls()
    #expect(book.row(for: key.item).columns.map(\.content) == [.conversation])
    #expect(p.front == .conversation)
  }

  /// The right side of a file with its attached agent beside it (103935): Tool Calls comes
  /// in front of the file when picked, the file's tab gives it back, and hiding Tool Calls
  /// falls back to the file.
  @Test func aFilesRightSideTakesToolCallsAndGivesItBack() throws {
    let pane = paneWithShells()
    pane.layoutKey = { [key] in key }
    let viewer = fileViewer()
    var p = AgentPanels.file(viewer, files: [viewer], pane: pane)
    p.layouts = book
    #expect(p.rightFront == .file(.viewer), "the file, while Tool Calls is hidden")
    p.showToolCalls()
    let toolCalls = PanelTab.row(try #require(book.row(for: key.item).index(of: .toolCalls)))
    #expect(p.rightFront == toolCalls)
    p.select(.file(.viewer))
    #expect(p.rightFront == .file(.viewer), "the file's tab gives the right side back")
    p.select(toolCalls)
    #expect(p.rightFront == toolCalls)
    p.hideToolCalls()
    #expect(p.rightFront == .file(.viewer), "hiding falls back to the file")
    #expect(p.front != toolCalls)
  }

  /// A file's viewer whose harness never connects.
  private func fileViewer() -> ViewerSession {
    let root = URL(fileURLWithPath: "/tmp/agent-panels-file")
    let harness = WindowHarness(root: root) { _, deliver in
      WindowHarnessTests.FakeConnection(deliver: deliver)
    }
    let handle = HarnessFileSession(
      harness: harness, kind: "viewer", location: root.path, path: "plan.md",
      payload: "{}", attachingTo: nil)
    return ViewerSession(microspaceID: root.path, path: "plan.md", rootURL: root, handle: handle)
  }
}
