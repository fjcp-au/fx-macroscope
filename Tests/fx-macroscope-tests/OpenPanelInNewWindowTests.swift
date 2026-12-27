import AppKit
import Foundation
import MacroHarness
import MacsModel
import MacsTerminal
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// Open Panel in New Window (102328; the human: "no interest in popping out single columns"):
/// every ↗ and File's item open the window's whole content panel in a new window, its
/// navigation and favourites hidden. The first window keeps its panel (D2); the two share
/// the item's row (153923), so its columns, front and widths come along. A one-host item
/// moves, drawn once. It is always a new window.
@MainActor
struct OpenPanelInNewWindowTests {
  let model: AppModel
  let wsA = URL(fileURLWithPath: "/tmp/open-panel-in-new-window-ws-a")
  private let seen = PanelSeen()

  init() {
    model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    model.bringWindowForward = { [seen] window in seen.forward.append(window) }
    model.spawnWindow = { [seen] window in seen.spawned.append(window) }
  }

  /// Lets work queued for the main queue's next turn run.
  private func settle() async {
    for _ in 0..<2 {
      await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
    }
  }

  /// A microspace with its live session; the first window, in front, shows it.
  private func rig() async throws -> (one: MacroWindow, live: Session.ID) {
    model.openMicroSpace(at: wsA)
    let live = try #require(model.store.selectedSessionID)
    let one = model.macroWindow
    await settle()
    model.within(one) { model.select(live) }
    model.activate(one)
    return (one, live)
  }

  private func isAlone(_ window: MacroWindow) -> Bool {
    window.navigationHidden && window.favouritesHidden == true
  }

  // MARK: The panel

  /// D2: the first window keeps its panel; the new one shows the same item, alone.
  @Test func theOpenerKeepsItsAgentAndTheNewWindowShowsItAlone() async throws {
    let (one, live) = try await rig()
    model.openPanelInNewWindow(from: one)
    let made = try #require(seen.spawned.first)
    #expect(made !== one)
    #expect(isAlone(made), "navigation and favourites hidden")
    #expect(made.selectedSessionID == live)
    #expect(one.selectedSessionID == live, "the first window keeps its panel")
  }

  /// The design's edge case: it copies a panel, so it is never a window reused.
  @Test func itIsAlwaysANewWindow() async throws {
    let (one, live) = try await rig()
    model.openPanelInNewWindow(from: one)
    model.activate(one)
    model.openPanelInNewWindow(from: one)
    #expect(seen.spawned.count == 2)
    #expect(seen.spawned.allSatisfy { $0.selectedSessionID == live })
  }

  @Test func runWithinAWindowItWaitsForThatToEnd() async throws {
    let (one, live) = try await rig()
    let count = model.macroWindows.count
    let made = model.within(one) { model.openPanelInNewWindow(from: one) }
    #expect(made == nil)
    #expect(model.macroWindows.count == count, "not yet")
    await settle()
    #expect(model.macroWindows.count == count + 1)
    #expect(one.selectedSessionID == live)
  }

  /// File's item is greyed out with nothing to show.
  @Test func withNothingSelectedItOpensNothing() async throws {
    let (one, _) = try await rig()
    model.within(one) { model.select(nil) }
    #expect(model.within(one) { model.canOpenPanelInNewWindow } == false)
    #expect(model.openPanelInNewWindow(from: one) == nil)
    #expect(seen.spawned.isEmpty)
  }

  /// A place of the window's own (Macromail) is a panel too.
  @Test func macromailOpensInTheNewWindowToo() async throws {
    let (one, _) = try await rig()
    model.within(one) { model.selectMacromail() }
    #expect(model.within(one) { model.canOpenPanelInNewWindow })
    model.openPanelInNewWindow(from: one)
    let made = try #require(seen.spawned.first)
    #expect(made.isMacromailSelected)
    #expect(one.isMacromailSelected, "the first window keeps it")
  }

  /// A terminal draws in one window only (`hasOneHost`): it goes to the new window, drawn
  /// once, and the first window goes back to what it showed before.
  @Test func aTerminalGoesToTheNewWindowDrawnOnce() async throws {
    let (one, _) = try await rig()
    let ms = try #require(model.store.microspaces.first)
    let session = try #require(model.store.addSession(to: ms.id, selecting: false))
    let pane = try #require(model.attachPane(to: session, in: ms) as? FakeSessionPane)
    pane.drawsInManyWindows = false
    model.within(one) { model.select(session.id) }
    model.openPanelInNewWindow(from: one)
    let made = try #require(seen.spawned.first)
    #expect(made.selectedSessionID == session.id)
    let key = try #require(model.placed(session.id))
    #expect(model.placements.place(of: key) == .sidePanel(made.id), "drawn in the new window")
    #expect(one.selectedSessionID == session.id, "the first keeps it selected, as a placeholder (085219)")
    #expect(model.within(one) { model.selectionShownElsewhere } === made)
  }

  /// A terminal in an `.item` column of the selected agent's row: the two windows share the
  /// row, but the terminal draws in one of them only: the first window, which showed it
  /// (144003). The new window's strip leaves it out, and its writes keep it in the row.
  @Test func aTerminalInARowColumnIsDrawnInOneWindowOnly() async throws {
    let (one, live) = try await rig()
    let stamp = "2026-11-01-090000+1100"
    model.store.recordConversation(live, conversation: stamp, stamp: stamp)
    let ms = try #require(model.store.microspaces.first)
    let session = try #require(model.store.addSession(to: ms.id, selecting: false))
    let pane = try #require(model.attachPane(to: session, in: ms) as? FakeSessionPane)
    pane.drawsInManyWindows = false
    let term = try #require(model.placed(session.id))
    let item = try #require(model.within(one) { model.selectedItemKey })
    model.layouts.setRow(ItemRow(columns: [RowColumn(.conversation), RowColumn(.item(term))]), for: item)
    model.within(one) { model.loadStrip(of: item, in: one) }
    #expect(model.placements.window(one.id).columns.map(\.item) == [term])
    model.openPanelInNewWindow(from: one)
    let made = try #require(seen.spawned.first)
    model.within(made) { model.syncItemLayout() }
    let drawing = model.macroWindows.filter { window in
      model.placements.window(window.id).columns.contains { $0.item == term }
    }
    #expect(drawing.count == 1, "one window draws it: \(drawing.map(\.id))")
    #expect(drawing.first === one, "the first window keeps it")
    model.writeStripToRow(of: made)
    #expect(model.layouts.row(for: item).index(of: .item(term)) == 1, "the row keeps its column, in its place")
    // Closed in the window that draws it, it leaves the row, so both windows.
    var next = model.placements
    next.setColumns([], in: one.id)
    model.placements = next
    model.writeStripToRow(of: one)
    #expect(model.layouts.row(for: item).index(of: .item(term)) == nil, "closed, it leaves the row")
  }

  /// The row menu's Open in New Window stays one item alone (a right-click-only exception):
  /// the agent leaves the first window for the new one.
  @Test func theRowMenusOpenInNewWindowStillOpensOneItemAlone() async throws {
    let (one, live) = try await rig()
    let row = AppModel.SidebarItem(kind: .session(live), depth: 0, id: "agent")
    let entry = try #require(
      model.within(one) { model.rowMenuPlan(for: [.session(live)], row: row) }.joined()
        .first { $0.command == .openInNewWindow })
    #expect(entry.title == AppModel.openInNewWindowTitle)
    model.within(one) { model.perform(entry) }
    await settle()
    let made = try #require(seen.spawned.first)
    #expect(isAlone(made))
    #expect(made.selectedSessionID == live)
    #expect(seen.spawned.count == 1)
  }

  // MARK: The shared row

  /// The two windows share the agent's row (153923): its columns come along, and a column
  /// closed in one is closed in both.
  @Test func bothWindowsShareTheAgentsRow() async throws {
    let (one, ms, column, scratch) = try await rowRig()
    defer { _ = scratch }
    _ = ms
    model.openPanelInNewWindow(from: one)
    let made = try #require(seen.spawned.first)
    #expect(model.within(made) { model.selectedRow?.columns.map(\.content) } == [.conversation, column])
    #expect(model.within(one) { model.selectedRow?.columns.map(\.content) } == [.conversation, column])
    model.within(made) { model.closeRowColumn(at: 1) }
    #expect(model.within(one) { model.selectedRow?.columns.map(\.content) } == [.conversation])
  }

  /// A file column's ↗ opens the whole panel (the human: no single columns): the column stays
  /// in the row, which the new window shows too.
  @Test func aFileColumnsPopOutOpensThePanel() async throws {
    let (one, _, column, scratch) = try await rowRig()
    defer { _ = scratch }
    let agent = one.selectedSessionID
    let side = try #require(model.within(one) { model.sideViewer(for: column) })
    let view = ViewerPaneNSView(model: model, viewer: side.session, window: one)
    view.show(viewer: side.session, isSelected: false, onClose: {}, onPopOut: nil, inTab: false)
    let popOut = try #require(view.popOutAction)
    popOut()
    await settle()
    let made = try #require(seen.spawned.first)
    #expect(made.selectedSessionID == agent)
    #expect(model.within(one) { model.selectedRow?.columns.map(\.content) } == [.conversation, column])
    #expect(model.within(made) { model.selectedRow?.columns.map(\.content) } == [.conversation, column])
  }

  /// The new window is a window like any other: its record brings its panel back at a
  /// relaunch, the row from the shared book.
  @Test func theNewWindowsPanelComesBackFromItsRecord() async throws {
    let (one, _, column, scratch) = try await rowRig()
    defer { _ = scratch }
    let agent = one.selectedSessionID
    model.openPanelInNewWindow(from: one)
    let made = try #require(seen.spawned.first)
    let record = model.within(made) { model.windowRecord }
    #expect(record.navigationHidden)
    let again = model.addWindow(from: one)
    model.within(again) { model.apply(record) }
    #expect(again.selectedSessionID == agent)
    #expect(model.within(again) { model.selectedRow?.columns.map(\.content) } == [.conversation, column])
  }

  /// A window whose harness starts viewers, its microspace `ms/a` holding `notes.md`, and an
  /// agent selected in it whose row shows the file in a column.
  private func rowRig() async throws -> (
    one: MacroWindow, ms: MicroSpace.ID, column: RowColumn.Content, scratch: ScratchDir
  ) {
    let scratch = try ScratchDir()
    let root = scratch.url.appendingPathComponent("ms").standardizedFileURL
    try scratch.dir("ms/a")
    try scratch.file("ms/a/notes.md")
    let made = PanelMade()
    model.makeHarness = { root in
      WindowHarness(root: root) { _, deliver in
        let connection = WindowHarnessTests.FakeConnection(deliver: deliver)
        made.value.append(connection)
        return connection
      }
    }
    model.openTestMacrospace(root.path, microspaces: [root.appendingPathComponent("a").path])
    try #require(model.windowHarness).start()
    try #require(made.value.last).feed(
      #"{"type":"hello","protocol":1,"version":"0.9.0","kinds":["agent","mover","terminal","viewer"],"root":"\#(root.path)","client":1}"#
    )
    for _ in 0..<3 { await settle() }
    let ms = try #require(model.store.microspaces.first?.id)
    let one = model.macroWindow
    model.activate(one)
    let stamp = "2026-11-01-090000+1100"
    let agent = try #require(model.store.addSession(to: ms, conversation: stamp, selecting: false)).id
    model.store.recordConversation(agent, conversation: stamp, stamp: stamp)
    model.within(one) { model.select(agent) }
    let column = RowColumn.Content.viewer(microspace: ms, path: "notes.md")
    model.within(one) { model.showInRow(column) }
    #expect(model.within(one) { model.selectedRow?.columns.map(\.content) } == [.conversation, column])
    return (one, ms, column, scratch)
  }

  // MARK: The titles

  /// D3: every ↗, File's item and `/view-window` say Open Panel in New Window.
  @Test func theButtonsFilesItemAndTheCommandSayOpenPanelInNewWindow() throws {
    #expect(AppModel.openPanelInNewWindowTitle == "Open Panel in New Window")
    #expect(ColumnHeaderLook.popOutTitle == AppModel.openPanelInNewWindowTitle)
    #expect(SlotHeader.popOutTitle == AppModel.openPanelInNewWindowTitle)
    guard case .menu(_, let item)? = ScopeCommand.parse("/view-window") else {
      Issue.record("/view-window is no menu command")
      return
    }
    #expect(item.match == .title(AppModel.openPanelInNewWindowTitle))
  }
}

/// The ↗ of an agent's header and of its shell's, over real protocol panes that never
/// launch MICA (so the agent has shells and Tool Calls).
@MainActor
struct OpenPanelFromAPaneTests {
  private let seen = PanelSeen()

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
    let ws = URL(fileURLWithPath: "/tmp/open-panel-\(UUID())")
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

  /// The agent header's ↗ (and its tab's): the panel of the window it is drawn in.
  @Test func theAgentsPopOutOpensThePanel() throws {
    let (model, id, _) = try model()
    let one = model.macroWindow
    let pane = try #require(model.pane(for: id) as? ProtocolPane)
    let popOut = try #require(pane.panelPopOut?(one.panels) ?? nil)
    popOut()
    let made = try #require(seen.spawned.first)
    #expect(made.navigationHidden && made.favouritesHidden == true)
    #expect(made.selectedSessionID == id)
    #expect(one.selectedSessionID == id, "the first window keeps its panel")
  }

  /// The agent's Tool Calls tab (design 133730) is kept with the agent: both windows show it.
  @Test func theAgentsToolCallsTabShowsInBoth() throws {
    let (model, id, _) = try model()
    let one = model.macroWindow
    model.within(one) { model.showToolCalls(of: id) }
    model.openPanelInNewWindow(from: one)
    let made = try #require(seen.spawned.first)
    #expect(model.within(made) { model.selectedPanels?.toolCallsShown } == true)
    #expect(model.within(one) { model.selectedPanels?.toolCallsShown } == true)
  }

  /// A shell header's ↗ opens the panel too; the first window keeps its agent.
  @Test func theShellsPopOutOpensThePanel() throws {
    let (model, id, place) = try model()
    let one = model.macroWindow
    let popOut = try #require(one.panels.onPopOutShell)
    popOut(place)
    let made = try #require(seen.spawned.first)
    #expect(made.selectedSessionID == id)
    #expect(one.selectedSessionID == id, "the first window keeps its panel")
  }
}

/// The fake harness connections a rig made.
private final class PanelMade {
  var value: [WindowHarnessTests.FakeConnection] = []
}

/// References the model's hooks append to.
@MainActor private final class PanelSeen {
  var forward: [MacroWindow] = []
  var spawned: [MacroWindow] = []
}
