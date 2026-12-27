import Foundation
import MacroHarness
import MacsModel
import MacsTerminal
import MacsTestSupport
import MicroProtocol
import Testing

@testable import fx_macroscope

/// A row tab's click, and the keyboard for a shell column in front of the row (153923):
/// whichever agent owns the shell, its own or another's (the human 17:58; reviewer-3, 103925).
@MainActor
struct RowShellFocusTests {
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

  /// A new microspace's agent, keyed, with shells "1" and "2".
  private func openAgent(in model: AppModel) throws -> (Session.ID, AgentLayoutKey) {
    let ws = URL(fileURLWithPath: "/tmp/row-shell-focus-\(UUID())")
    model.openMicroSpace(at: ws)
    let id = try #require(model.store.sessions(in: ws.path).first?.id)
    let stamp = "2026-12-08-1100\(String(format: "%02d", model.store.microspaces.count))+1100"
    model.store.recordConversation(id, conversation: "\(stamp)-focus", stamp: stamp)
    let pane = try #require(model.pane(for: id) as? ProtocolPane)
    pane.shells.update(["1", "2"].map { HarnessShell(name: $0) })
    return (id, try #require(model.layoutKey(of: id)))
  }

  /// A row tab clicked in Tabs comes to the front of the row and the panels both.
  @Test func aRowTabClickedComesToTheFront() throws {
    let model = agentModel()
    let (a, _) = try openAgent(in: model)
    model.select(a)
    model.setArrangement(.tabs)
    try #require(model.selectedPanels?.arrangement == .tabs)
    model.showToolCalls(of: a)
    model.selectRowFront(0)
    try #require(model.selectedRow?.columns.map(\.content) == [.conversation, .toolCalls])
    try #require(model.selectedRow?.frontIndex == 0)
    RowColumnLook.selectTab(
      1, tabs: true, in: model, window: model.macroWindow, spill: { _ in })
    #expect(model.selectedRow?.frontIndex == 1)
    #expect(model.selectedPanels?.front == .row(1))
  }

  @Test func aSpilledTabTakesItsHostsPlaceInColumns() throws {
    let model = agentModel()
    let (a, _) = try openAgent(in: model)
    model.select(a)
    var spilled: Int?
    RowColumnLook.selectTab(
      2, tabs: false, in: model, window: model.macroWindow,
      spill: { spilled = $0 })
    #expect(spilled == 2)
  }

  @Test func theFrontShellIsItsOwnAgentsShell() throws {
    let model = agentModel()
    let (a, keyA) = try openAgent(in: model)
    model.select(a)
    model.showInSideColumn(ShellPlace(owner: a, name: "2"))
    let column = RowColumn.Content.shell(microspace: keyA.microspace, stamp: keyA.stamp, name: "2")
    let terminal = try #require(model.shellTerminal(for: column))
    let panels = try #require(model.selectedPanels)
    #expect(panels.rowShellTerminal(microspace: keyA.microspace, stamp: keyA.stamp, name: "2") === terminal)
  }

  @Test func anotherAgentsShellInTheRowGetsTheKeyboard() throws {
    let model = agentModel()
    let (a, _) = try openAgent(in: model)
    let (b, keyB) = try openAgent(in: model)
    model.select(a)
    model.showInSideColumn(ShellPlace(owner: b, name: "2"))
    let column = RowColumn.Content.shell(microspace: keyB.microspace, stamp: keyB.stamp, name: "2")
    try #require(model.selectedRow?.columns.map(\.content).contains(column) == true, "b's shell in a's row")
    let terminal = try #require(model.shellTerminal(for: column))
    let panels = try #require(model.selectedPanels)
    #expect(panels.rowShellTerminal(microspace: keyB.microspace, stamp: keyB.stamp, name: "2") === terminal)
    #expect(
      panels.rowShellTerminal(microspace: keyB.microspace, stamp: keyB.stamp, name: "1") == nil,
      "b's shell 1 is in no column")
  }

  /// An agent with no key has no row: `selectShell` falls back to the slots, and a shell in
  /// a shown slot isn't the main column's as well (engineer-3, 105650; 0fe72d90 lost it).
  @Test func aNoKeyShellInASlotIsNotAlsoTheMainColumns() {
    let a = UUID()
    let two = ShellPlace(owner: a, name: "2")
    let window = WindowPanels(slots: [.shell(two), nil])
    window.selectedShell = two
    let pane = ProtocolPane(activityInterval: 3600)
    pane.agentID = a
    #expect(AgentPanels.folder(pane, window: window).mainShell == nil, "in its slot, not the main column too")
    window.slots[0] = nil
    #expect(AgentPanels.folder(pane, window: window).mainShell == "2", "in no slot: the main column's")
  }
}
