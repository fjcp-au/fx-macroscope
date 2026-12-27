import AppKit
import Foundation
import MacroHarness
import MacsModel
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// A shell header's right-click Open in New Window (`WindowPanels.onMoveShell`): the shell
/// with its agent, alone in a new window; over real protocol panes that never launch MICA
/// (so the agent has shells). Move to New Window's agent and viewer moves went in 102328:
/// every ↗ opens the whole panel (`OpenPanelInNewWindowTests`).
@MainActor
struct MoveShellToNewWindowTests {
  private let seen = Seen()

  private func model() throws -> (AppModel, Session.ID, ShellPlace) {
    let model = AppModel(
      factory: ProtocolPaneFactory(),
      launch: { _, microspace, _ in
        LaunchCommand(
          executable: "/nonexistent/fx-microharness", arguments: [], environment: [:],
          currentDirectory: microspace.url ?? URL(fileURLWithPath: "/tmp"))
      },
      validate: { .success($0) })
    model.bringWindowForward = { [seen] window in seen.forward.append(window) }
    model.spawnWindow = { [seen] window in seen.spawned.append(window) }
    let ws = URL(fileURLWithPath: "/tmp/move-shell-\(UUID())")
    model.openMicroSpace(at: ws)
    let id = try #require(model.store.sessions(in: ws.path).first?.id)
    let pane = try #require(model.pane(for: id) as? ProtocolPane)
    pane.shells.update(["1", "2"].map { HarnessShell(name: $0) })
    let stamp = "2026-11-01-090000+1100"
    model.store.recordConversation(id, conversation: stamp, stamp: stamp)
    model.select(id)
    model.wirePanels()
    return (model, id, ShellPlace(owner: id, name: "2"))
  }

  /// The right-click Open in New Window of `model`'s window's shell header.
  private func moveShell(_ model: AppModel, _ place: ShellPlace) throws {
    let move = try #require(model.macroWindow.panels.onMoveShell)
    move(place)
  }

  /// The agent's shell column, as its row holds it.
  private func column(_ model: AppModel, _ place: ShellPlace) throws -> RowColumn.Content {
    let microspace = try #require(model.store.session(place.owner)).microspaceID
    return .shell(microspace: microspace, stamp: "2026-11-01-090000+1100", name: place.name)
  }

  /// One layout per item (153923): the agent shows alone in the new window with its row as
  /// laid out, the shell's column in front (in the row, added if it wasn't there).
  @Test func aShellsAgentShowsAloneWithTheShellsColumnInFront() throws {
    let (model, id, place) = try model()
    let one = model.macroWindow
    let shell = try column(model, place)
    try moveShell(model, place)
    let alone = try #require(seen.spawned.first)
    #expect(alone !== one)
    #expect(alone.navigationHidden && alone.favouritesHidden == true)
    let agent = try #require(model.placed(id))
    #expect(model.placements.place(of: agent) == .sidePanel(alone.id), "its agent alone")
    let row = try #require(model.within(alone) { model.selectedRow })
    let index = try #require(row.index(of: shell), "the shell's column is in the agent's row")
    #expect(row.frontIndex == index, "and in front")
    #expect(row.columns.filter { $0.content == shell }.count == 1, "once")
  }

  @Test func theWindowShowingItsAgentAloneIsReused() throws {
    let (model, _, place) = try model()
    let one = model.macroWindow
    let shell = try column(model, place)
    try moveShell(model, place)
    let alone = try #require(seen.spawned.first)
    model.within(alone) { model.selectRowFront(0) }
    let count = model.macroWindows.count
    model.activate(one)
    try moveShell(model, place)
    #expect(model.macroWindows.count == count, "no second window")
    #expect(seen.spawned.count == 1)
    let row = try #require(model.within(alone) { model.selectedRow })
    #expect(row.frontIndex == row.index(of: shell), "the shell in front again")
  }

  /// A shell no longer open moves nothing.
  @Test func aClosedShellOpensNoWindow() throws {
    let (model, id, _) = try model()
    try moveShell(model, ShellPlace(owner: id, name: "9"))
    #expect(seen.spawned.isEmpty)
  }
}

/// References the model's hooks append to.
@MainActor private final class Seen {
  var forward: [MacroWindow] = []
  var spawned: [MacroWindow] = []
}
