import Foundation
import MacroHarness
import MacsModel
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// An agent is shown in one window at a time (085219, the human 2026-12-09; back to 222005): while
/// it is open in its own window, a window that selects it shows a placeholder with a button
/// that brings that window forward, and never jumps there. Closing the agent's window leaves
/// the other window's panels as they were, and the agent can be shown there again.
///
/// Failing first: both windows showed the agent and shared its row, and closing the new
/// window took the first window's file column with it.
@MainActor
struct AgentInOneWindowTests {
  typealias FakeConnection = WindowHarnessTests.FakeConnection

  private final class Made { var value: [FakeConnection] = [] }
  private final class Forwarded { var windows: [MacroWindow] = [] }

  private static let stamp = "2026-12-02-150000+0800"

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

  /// A stamped agent with a `notes.md` column, shown in window one; then opened in a window of
  /// its own, as the navigation panel's Open in New Window does.
  private func opened(_ model: AppModel, in ms: MicroSpace.ID) async throws -> (
    one: MacroWindow, two: MacroWindow, agent: Session.ID, column: RowColumn.Content
  ) {
    let agent = try #require(model.newSession(in: ms, conversation: Self.stamp))
    let one = model.macroWindow
    model.activate(one)
    model.within(one) { model.select(agent) }
    let column = RowColumn.Content.viewer(microspace: ms, path: "notes.md")
    model.within(one) {
      model.syncItemLayout()
      model.showInRow(column)
    }
    await settle()
    let two = try #require(model.openInNewMacroWindow(.session(agent), from: one))
    await settle()
    return (one, two, agent, column)
  }

  private func row(_ model: AppModel, in window: MacroWindow) -> [RowColumn.Content]? {
    model.within(window) { model.selectedRow?.columns.map(\.content) }
  }

  @Test func theWindowThatDidNotOpenTheAgentShowsAPlaceholder() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    let (one, two, agent, _) = try await opened(model, in: ms)
    #expect(one.selectedSessionID == agent, "still selected in the first window")
    #expect(model.within(one) { model.selectionShownElsewhere } === two)
    #expect(model.within(two) { model.selectionShownElsewhere } == nil)
    #expect(model.within(one) { model.showsAgentPlaceholder }, "the panel is the placeholder")
    #expect(!model.within(two) { model.showsAgentPlaceholder }, "the window with the agent draws it")
  }

  @Test func aScreenInTheWindowCoversThePlaceholder() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    let (one, _, _, _) = try await opened(model, in: ms)
    model.within(one) { model.selectMacromail() }
    #expect(!model.within(one) { model.showsAgentPlaceholder }, "Macromail shows, not the placeholder")
  }

  @Test func aClickInAnotherWindowShowsThePlaceholderAndNeverJumps() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    let forwarded = Forwarded()
    model.bringWindowForward = { forwarded.windows.append($0) }
    let (one, two, agent, _) = try await opened(model, in: ms)
    let other = try #require(model.newSession(in: ms, conversation: "2026-12-02-150001+0800"))
    model.within(one) { model.select(other) }
    forwarded.windows.removeAll()
    model.within(one) { model.select(agent) }
    #expect(one.selectedSessionID == agent, "selected here")
    #expect(model.within(one) { model.selectionShownElsewhere } === two)
    #expect(forwarded.windows.isEmpty, "no jump to the other window")
  }

  @Test func theButtonBringsTheAgentsWindowForward() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    let forwarded = Forwarded()
    model.bringWindowForward = { forwarded.windows.append($0) }
    let (one, two, _, _) = try await opened(model, in: ms)
    forwarded.windows.removeAll()
    model.within(one) { model.revealSelection() }
    #expect(forwarded.windows.map(ObjectIdentifier.init) == [ObjectIdentifier(two)])
    #expect(model.macroWindow === two)
  }

  @Test func closingTheAgentsWindowLeavesTheOtherWindowsPanelsAsTheyWere() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    let (one, two, agent, column) = try await opened(model, in: ms)
    let before = row(model, in: one)
    #expect(before?.contains(column) == true)
    model.removeWindow(two)
    await settle()
    #expect(row(model, in: one) == before, "the first window's columns stay")
    #expect(one.selectedSessionID == agent)
    #expect(model.within(one) { model.selectionShownElsewhere } == nil, "shown here again")
    let held = model.macroWindows.flatMap { window in
      window.panels.slots.compactMap { $0?.viewer }
        .filter { $0.place.path == "notes.md" && !$0.handle.isClosed }
    }
    #expect(held.count == 1, "the file's viewer is still open")
    #expect(model.within(one) { model.sideViewer(for: column) } != nil, "and in the first window")
  }

  /// 132831: selecting something else in the first window, which shows the placeholder, must
  /// not touch the file the agent's own window shows.
  @Test func selectingElsewhereInTheFirstWindowLeavesTheAgentsWindowsFileOpen() async throws {
    let (model, ms, scratch) = try await rig()
    _ = scratch
    let (one, two, _, column) = try await opened(model, in: ms)
    let other = try #require(model.newSession(in: ms, conversation: "2026-12-02-150001+0800"))
    let beforeRow = row(model, in: two)
    for _ in 0..<3 {
      model.within(one) { model.select(other) }
      await settle()
      model.within(one) { model.selectMacromail() }
      await settle()
    }
    // The agent's window never came to the front: it still gets the file's one viewer.
    await settle()
    let held = model.within(two) { model.sideViewer(for: column) }
    #expect(held != nil, "the agent's window shows the file")
    #expect(held?.handle.isClosed == false, "and it is open")
    #expect(row(model, in: two) == beforeRow, "its row keeps the column")
  }
}
