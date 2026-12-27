import AppKit
import Foundation
import MacroHarness
import MacsModel
import MacsSharedCore
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// The human's steps for 101616 (select a folder agent, open an SVG in the content panel, flip the
/// arrangement), through the two real entry points: the toolbar item's own target and action
/// (`switchArrangement`), and the View menu's `ViewMenuOwner.showPanelArrangement`. The
/// analysis's S2 says the two routes name different panels with a file open; these tests say
/// whether they do. Built only on entry points that predate the one path, so they run on the
/// shared branch before it as after it.
@MainActor
struct ArrangementSVGRouteTests {
  typealias FakeConnection = WindowHarnessTests.FakeConnection

  private final class Made { var value: [FakeConnection] = [] }

  private static let stamp = "2026-12-08-100000+1100"

  private func settle() async {
    for _ in 0..<3 {
      await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
    }
  }

  private struct Rig {
    let model: AppModel
    let manager: WindowManager
    let ms: MicroSpace.ID
    let scratch: ScratchDir
    let holder: PanelFront?
  }

  /// A folder agent selected, with `picture.svg` open in its content panel.
  private func rig() async throws -> Rig {
    let scratch = try ScratchDir()
    let root = scratch.url.appendingPathComponent("ms").standardizedFileURL
    try scratch.dir("ms/a")
    try scratch.file("ms/a/picture.svg")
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
    manager.register(model: model, window: nil)
    let ms = try #require(model.store.microspaces.first?.id)
    let agent = try #require(model.newSession(in: ms, conversation: Self.stamp))
    model.select(agent)
    let holder = (model.pane(for: agent) as? ProtocolPane)?.panelFront
    try #require(holder != nil, "the agent has a holder")
    model.openSideViewer(FilePlace(microspaceID: ms, path: "picture.svg"), at: 0, focusing: true)
    await settle()
    return Rig(model: model, manager: manager, ms: ms, scratch: scratch, holder: holder)
  }

  /// What the window names, for a failure's message.
  private func state(_ rig: Rig) -> String {
    let panels = rig.model.selectedPanels
    return "arrangement \(String(describing: panels?.arrangement)), "
      + "conversation \(String(describing: panels?.hasConversation)), "
      + "agent's holder \(panels?.holder === rig.holder), "
      + "selected viewer \(String(describing: rig.model.macroWindow.selectedViewerID)), "
      + "side viewers \(sideViewers(rig.model))"
  }

  /// The viewers open in the window's side slots: the SVG, once it is open.
  private func sideViewers(_ model: AppModel) -> Int {
    model.macroWindow.panels.slots.filter { $0?.viewer != nil }.count
  }

  /// The toolbar's button, through its item's own target and action: the SVG open, it
  /// flips the agent's arrangement both ways, and the window still names the agent's holder.
  @Test func theToolbarFlipsTheAgentWithAnSVGOpen() async throws {
    let rig = try await rig()
    _ = rig.scratch
    let model = rig.model
    try #require(sideViewers(model) == 1, "the SVG is open: \(state(rig))")
    #expect(model.selectedPanels?.holder === rig.holder, "the agent's holder: \(state(rig))")
    try #require(model.selectedPanels?.arrangement == .columns, "\(state(rig))")
    let toolbar = MainWindowToolbar(model: model)
    let item = try #require(
      toolbar.toolbar(
        NSToolbar(identifier: "test"), itemForItemIdentifier: MainWindowToolbar.arrangement,
        willBeInsertedIntoToolbar: true))
    let target = try #require(item.target as? NSObject)
    let action = try #require(item.action)
    target.perform(action, with: item)
    #expect(model.selectedPanels?.arrangement == .tabs, "the toolbar: \(state(rig))")
    target.perform(action, with: item)
    #expect(model.selectedPanels?.arrangement == .columns, "and back: \(state(rig))")
    #expect(model.selectedPanels?.holder === rig.holder, "still the agent's: \(state(rig))")
  }

  /// The View menu's Tab View and Column View: the SVG open, they set the same agent's
  /// arrangement the toolbar reads back.
  @Test func theViewMenuFlipsTheAgentWithAnSVGOpen() async throws {
    let rig = try await rig()
    _ = rig.scratch
    let model = rig.model
    try #require(sideViewers(model) == 1, "the SVG is open: \(state(rig))")
    try #require(model.selectedPanels?.arrangement == .columns, "\(state(rig))")
    let owner = ViewMenuOwner(manager: rig.manager)
    let items = ViewMenuOwner.arrangementItems()
    let tabs = try #require(items.first { ViewMenuOwner.arrangement(of: $0) == .tabs })
    let columns = try #require(items.first { ViewMenuOwner.arrangement(of: $0) == .columns })
    owner.showPanelArrangement(tabs)
    #expect(model.selectedPanels?.arrangement == .tabs, "the menu: \(state(rig))")
    owner.showPanelArrangement(columns)
    #expect(model.selectedPanels?.arrangement == .columns, "and back: \(state(rig))")
    #expect(model.selectedPanels?.holder === rig.holder, "still the agent's: \(state(rig))")
  }
}
