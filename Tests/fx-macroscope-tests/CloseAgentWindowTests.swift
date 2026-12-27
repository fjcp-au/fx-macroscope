import Foundation
import MacroHarness
import MacsModel
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// Closing an agent's own window leaves the other window's panels as they were (085219).
/// The macrospace window shows an agent with a markdown file's column. Open in New Window
/// shows the agent alone in a second window, and the first a placeholder. Closing that
/// window must leave the first one showing the agent, its row and the file's live viewer.
@MainActor
struct CloseAgentWindowTests {
  typealias FakeConnection = WindowHarnessTests.FakeConnection

  private final class Made { var value: [FakeConnection] = [] }

  private static let stamp = "2026-12-09-160000+0800"

  private func settle() async {
    for _ in 0..<3 {
      await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
    }
  }

  /// A model with a connected fake harness over a scratch macrospace holding `notes.md`.
  private func rig() async throws -> (AppModel, MicroSpace.ID, ScratchDir) {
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
    return (model, id, scratch)
  }

  /// What `window` shows: its selected agent, its row's columns, and whether the file's
  /// column has a live viewer there.
  private struct Shown: Equatable {
    var agent: Session.ID?
    var columns: [RowColumn.Content]?
    var liveViewer: Bool
  }

  private func shown(
    _ model: AppModel, in window: MacroWindow, column: RowColumn.Content
  ) -> Shown {
    model.within(window) {
      Shown(
        agent: model.store.selectedSessionID,
        columns: model.selectedRow?.columns.map(\.content),
        liveViewer: model.sideViewer(for: column).map { !$0.handle.isClosed } ?? false)
    }
  }

  @Test func closingTheAgentsOwnWindowLeavesTheMacrospaceWindowsPanels() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    let agent = try #require(model.newSession(in: ms, conversation: Self.stamp))
    let one = model.macroWindow
    model.activate(one)
    let column = RowColumn.Content.viewer(microspace: ms, path: "notes.md")
    model.within(one) {
      model.select(agent)
      model.syncItemLayout()
      model.showInRow(column)
    }
    await settle()
    let before = shown(model, in: one, column: column)
    #expect(before.agent == agent)
    #expect(before.columns?.contains(column) == true, "the file is a column of the agent's row")
    #expect(before.liveViewer, "the file's viewer is live in the macrospace window")

    // Open in New Window, from the navigation's row menu: the new window comes in front.
    let two = try #require(model.openInNewMacroWindow(.session(agent), from: one))
    model.activate(two)
    await settle()
    #expect(
      model.within(one) { model.showsAgentPlaceholder },
      "while the agent's window is open, the macrospace window shows the placeholder")

    model.removeWindow(two)
    await settle()
    model.activate(one)
    await settle()
    #expect(
      shown(model, in: one, column: column) == before,
      "closing the agent's window changes nothing here")
  }
}
