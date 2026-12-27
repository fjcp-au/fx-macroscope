import AppKit
import Foundation
import MacroHarness
import MacsModel
import MacsSharedCore
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// The toolbar's button and the View menu set the selected item's arrangement through one
/// path, `AppModel.setArrangement` (101616, 153923); the button through its thin toggle,
/// `toggleArrangement`. Both read back through the same `selectedPanels`, whichever route set
/// it.
@MainActor
struct ArrangementPathTests {
  typealias FakeConnection = WindowHarnessTests.FakeConnection

  private final class Made { var value: [FakeConnection] = [] }

  private static let stamp = "2026-12-02-150000+0800"

  private func settle() async {
    for _ in 0..<3 {
      await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
    }
  }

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

  /// The model's one path sets the arrangement the toolbar and the menu both read back.
  @Test func theSelectedAgentTakesTheArrangementTheOnePathSets() async throws {
    let (model, ms, scratch, _) = try await rig()
    _ = scratch
    let agent = try #require(model.newSession(in: ms, conversation: Self.stamp))
    model.select(agent)
    #expect(model.selectedPanels?.arrangement == .columns)
    model.setArrangement(.tabs)
    #expect(model.selectedPanels?.arrangement == .tabs, "what draws, not only the book")
    #expect(model.toggleArrangement(), "the toolbar's button flips it")
    #expect(model.selectedPanels?.arrangement == .columns)
    #expect(model.toggleArrangement())
    #expect(model.selectedPanels?.arrangement == .tabs, "and back")
  }

  /// The View menu's route: Tab View, then Column View, set the selected agent's
  /// arrangement. With no key window (a test process), the menu takes the last window's
  /// model (`WindowManager.keyModel`).
  @Test func theViewMenuSetsTheSelectedAgentsArrangement() async throws {
    let (model, ms, scratch, manager) = try await rig()
    _ = scratch
    manager.register(model: model, window: nil)
    let agent = try #require(model.newSession(in: ms, conversation: Self.stamp))
    model.select(agent)
    let owner = ViewMenuOwner(manager: manager)
    let items = ViewMenuOwner.arrangementItems()
    let tabs = try #require(items.first { ViewMenuOwner.arrangement(of: $0) == .tabs })
    let columns = try #require(items.first { ViewMenuOwner.arrangement(of: $0) == .columns })
    owner.showPanelArrangement(tabs)
    #expect(model.selectedPanels?.arrangement == .tabs)
    owner.showPanelArrangement(columns)
    #expect(model.selectedPanels?.arrangement == .columns)
  }

  /// A file selected with its attached agent shown beside it (reviewer-3, 4a): the toolbar's
  /// item action and the View menu each flip the arrangement the window reads back, Tabs and
  /// back. The writer and the reader take one key.
  @Test func aFileWithItsAgentBesideFlipsThroughBothRoutes() async throws {
    let (model, ms, scratch, manager) = try await rig()
    _ = scratch
    manager.register(model: model, window: nil)
    let agent = try #require(model.newSession(in: ms, conversation: Self.stamp))
    model.store.recordAttachedFile(agent, path: "notes.md")
    model.setAgentShown(true, for: FilePlace(microspaceID: ms, path: "notes.md"))
    let viewer = try #require(model.openViewer(path: "notes.md", in: ms, selecting: true))
    _ = viewer
    await settle()
    let state = {
      "arrangement \(String(describing: model.selectedPanels?.arrangement)), "
        + "conversation \(String(describing: model.selectedPanels?.hasConversation)), "
        + "item \(String(describing: model.selectedItemKey))"
    }
    try #require(model.selectedPanels?.hasConversation == true, "the agent beside: \(state())")
    try #require(model.selectedPanels?.arrangement == .columns, "\(state())")

    let toolbar = MainWindowToolbar(model: model)
    let item = try #require(
      toolbar.toolbar(
        NSToolbar(identifier: "test"), itemForItemIdentifier: MainWindowToolbar.arrangement,
        willBeInsertedIntoToolbar: true))
    let target = try #require(item.target as? NSObject)
    let action = try #require(item.action)
    target.perform(action, with: item)
    #expect(model.selectedPanels?.arrangement == .tabs, "the toolbar: \(state())")
    target.perform(action, with: item)
    #expect(model.selectedPanels?.arrangement == .columns, "the toolbar, back: \(state())")

    let owner = ViewMenuOwner(manager: manager)
    let items = ViewMenuOwner.arrangementItems()
    let tabs = try #require(items.first { ViewMenuOwner.arrangement(of: $0) == .tabs })
    let columns = try #require(items.first { ViewMenuOwner.arrangement(of: $0) == .columns })
    owner.showPanelArrangement(tabs)
    #expect(model.selectedPanels?.arrangement == .tabs, "the menu: \(state())")
    owner.showPanelArrangement(columns)
    #expect(model.selectedPanels?.arrangement == .columns, "the menu, back: \(state())")
  }

  /// Nothing selected, or a row with no conversation to tab to: no layout is set.
  @Test func aRowWithNoConversationTakesNoArrangement() async throws {
    let (model, ms, scratch, _) = try await rig()
    _ = scratch
    #expect(!model.toggleArrangement(), "no selection")
    let viewer = try #require(model.openViewer(path: "notes.md", in: ms, selecting: true))
    _ = viewer
    #expect(model.selectedPanels?.hasConversation == false, "a file alone")
    #expect(!model.toggleArrangement(), "the button writes nothing for a file alone (103321)")
    #expect(model.selectedPanels?.arrangement == .columns, "a file alone is always Columns")
  }
}
