import Foundation
import MacroHarness
import MacsModel
import MacsSharedCore
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// Two windows on one agent keep one layout (153923, step 4; design "Two windows showing one
/// agent" and "One arrangement path"). The row is the agent's, under its key, not the
/// window's:
///
/// - both windows read the agent's row, and a column opened or closed in one is opened or
///   closed in the other
/// - the toolbar's button and the View menu set the one arrangement both windows read
///
/// Ported to the row from engineer-2's strip tests (e2a00850), whose strip the fold removed.
/// What 4b's `ViewerOneWindowTests` covers (the column kept in both windows as each comes to
/// the front, one viewer for the file) is left to it.
@MainActor
struct TwoWindowsOneLayoutTests {
  typealias FakeConnection = WindowHarnessTests.FakeConnection

  private final class Made { var value: [FakeConnection] = [] }

  private static let stamp = "2026-12-02-150000+0800"

  private func settle() async {
    for _ in 0..<3 {
      await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
    }
  }

  /// A model with a connected fake harness over a scratch macrospace holding `notes.md`.
  private func rig() async throws -> (AppModel, MicroSpace.ID, ScratchDir, WindowManager) {
    let scratch = try ScratchDir()
    let root = scratch.url.appendingPathComponent("ms").standardizedFileURL
    try scratch.dir("ms/a")
    try scratch.file("ms/a/notes.md")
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
    await settle()
    let id = try #require(model.store.microspaces.first?.id)
    return (model, id, scratch, manager)
  }

  /// A stamped agent shown in two windows, window one in front.
  private func twoWindowsOnOneAgent(_ model: AppModel, in ms: MicroSpace.ID) async throws -> (
    one: MacroWindow, two: MacroWindow, agent: Session.ID
  ) {
    let agent = try #require(model.newSession(in: ms, conversation: Self.stamp))
    let one = model.macroWindow
    model.activate(one)
    model.within(one) {
      model.select(agent)
      model.syncItemLayout()
    }
    let two = model.addWindow()
    await settle()
    model.within(two) {
      model.select(agent)
      model.syncItemLayout()
    }
    model.activate(one)
    await settle()
    return (one, two, agent)
  }

  private func row(_ model: AppModel, in window: MacroWindow) -> [RowColumn.Content]? {
    model.within(window) { model.selectedRow?.columns.map(\.content) }
  }

  /// Every live viewer of `notes.md` a row's `.viewer` column holds, in any window: the
  /// windows' slots stay the row's live store once the strip's views are gone (153923,
  /// `sideViewer(for:)`). The test finds one before the close, so none after means something.
  private func liveViewers(_ model: AppModel) -> [SideViewer] {
    model.macroWindows.flatMap { window in
      window.panels.slots.compactMap { $0?.viewer }
        .filter { $0.place.path == "notes.md" && !$0.handle.isClosed }
    }
  }

  /// The agent's key is its stamp, the same whichever window asks: the row's and the
  /// arrangement's.
  @Test func bothWindowsReadTheAgentsRowUnderOneKey() async throws {
    let (model, ms, scratch, _) = try await rig()
    _ = scratch
    let (one, two, agent) = try await twoWindowsOnOneAgent(model, in: ms)
    let key = try #require(model.layoutKey(of: agent))
    #expect(key == AgentLayoutKey(microspace: ms, conversation: Self.stamp))
    #expect(model.within(one) { model.selectedItemKey } == key.item)
    #expect(model.within(two) { model.selectedItemKey } == key.item)
    #expect(model.within(one) { model.selectedPanels?.layoutKey } == key)
    #expect(model.within(two) { model.selectedPanels?.layoutKey } == key)
  }

  /// A file opened in the content panel in one window is a column of the agent's row: the
  /// window behind shows it too.
  @Test func aFileOpenedInOneWindowIsAColumnInTheOther() async throws {
    let (model, ms, scratch, _) = try await rig()
    let (one, two, _) = try await twoWindowsOnOneAgent(model, in: ms)
    let url = scratch.url.appendingPathComponent("ms/a/notes.md")
    model.within(one) { model.openFileInContentPanel(url: url) }
    await settle()
    let column = RowColumn.Content.viewer(microspace: ms, path: "notes.md")
    #expect(row(model, in: one) == [.conversation, column])
    #expect(row(model, in: two) == [.conversation, column], "the row is the agent's")
  }

  /// A column closed in the window in front is closed for the agent: the other window's row
  /// loses it, and bringing that window to the front brings nothing back.
  @Test func aColumnClosedInOneWindowIsGoneFromTheOther() async throws {
    let (model, ms, scratch, _) = try await rig()
    let (one, two, _) = try await twoWindowsOnOneAgent(model, in: ms)
    let url = scratch.url.appendingPathComponent("ms/a/notes.md")
    model.within(one) { model.openFileInContentPanel(url: url) }
    await settle()
    let column = RowColumn.Content.viewer(microspace: ms, path: "notes.md")
    try #require(row(model, in: two)?.contains(column) == true, "shown in both first")
    try #require(!liveViewers(model).isEmpty, "a live viewer for the column first")
    let at = try #require(model.within(one) { model.selectedRow?.index(of: column) })
    model.within(one) { model.closeRowColumn(at: at) }
    await settle()
    #expect(row(model, in: one) == [.conversation])
    #expect(row(model, in: two) == [.conversation], "the row is the agent's")
    model.activate(two)
    await settle()
    #expect(row(model, in: two) == [.conversation], "the window brought forward has none")
    #expect(row(model, in: one) == [.conversation])
    #expect(liveViewers(model).isEmpty, "no window holds a viewer for the closed column")
  }

  /// The toolbar's button, in window one, and the View menu, with window two in front, set
  /// the one arrangement of the agent; both windows read each back, from one record.
  @Test func theToolbarAndTheMenuSetOneArrangementBothWindowsRead() async throws {
    let (model, ms, scratch, manager) = try await rig()
    _ = scratch
    manager.register(model: model, window: nil)
    let (one, two, agent) = try await twoWindowsOnOneAgent(model, in: ms)
    try #require(model.within(one) { model.selectedPanels?.hasConversation } == true)

    // The toolbar's button, in window one.
    #expect(model.within(one) { model.toggleArrangement() })
    #expect(model.within(one) { model.selectedPanels?.arrangement } == .tabs)
    #expect(model.within(two) { model.selectedPanels?.arrangement } == .tabs)

    // The View menu, with window two in front.
    model.activate(two)
    await settle()
    let owner = ViewMenuOwner(manager: manager)
    let items = ViewMenuOwner.arrangementItems()
    let columns = try #require(items.first { ViewMenuOwner.arrangement(of: $0) == .columns })
    owner.showPanelArrangement(columns)
    #expect(model.within(two) { model.selectedPanels?.arrangement } == .columns)
    #expect(model.within(one) { model.selectedPanels?.arrangement } == .columns)

    // One record: the agent's key in the one book, nothing per window.
    let key = try #require(model.layoutKey(of: agent))
    #expect(one.panels.layouts === model.layouts)
    #expect(two.panels.layouts === model.layouts)
    #expect(model.layouts.arrangement(for: key) == .columns)
  }
}
