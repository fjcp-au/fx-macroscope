import Foundation
import MacroHarness
import MacsSharedCore
import MacsTestSupport
import Testing

@testable import fx_macroscope
import MacsModel

/// A click on a file in the explorer whose viewer is already open (fx-agents-arch's report,
/// 15 Nov: "clicking the file does nothing"): the row was selected already, so the list sent
/// no change and nothing showed. The click now selects the viewer and brings its window of
/// its own forward.
@MainActor
struct ViewerRowClickTests {
  typealias FakeConnection = WindowHarnessTests.FakeConnection

  private final class Made { var value: [FakeConnection] = [] }

  private func rig() async throws -> (AppModel, ScratchDir) {
    let scratch = try ScratchDir()
    let root = scratch.url.appendingPathComponent("ms").standardizedFileURL
    try scratch.dir("ms/a")
    for file in ["ms/a/plan.html", "ms/a/notes.md"] { try scratch.file(file) }
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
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
    for _ in 0..<3 {
      await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
    }
    return (model, scratch)
  }

  @Test func aClickOnAnOpenViewersRowSelectsIt() async throws {
    let (model, scratch) = try await rig()
    _ = scratch
    let root = try #require(model.store.microspaces.first?.url)
    let plan = try #require(model.openViewer(of: root.appendingPathComponent("plan.html")) ? model.viewers.first : nil)
    #expect(model.macroWindow.selectedViewerID == plan.id)
    // Already selected: it stays so.
    model.clickViewerRow(plan.id)
    #expect(model.macroWindow.selectedViewerID == plan.id)
    // Another row took the selection: the click brings the viewer back. A second window
    // showing the file keeps it open meanwhile (leaving a viewer closes it, 103321). A
    // row's viewer column would not: it is its own viewer, not the file's session (153923).
    let one = model.macroWindow
    let two = model.addWindow()
    await settleMainQueue()
    model.within(two) { model.clickViewerRow(plan.id) }
    #expect(model.within(two) { model.macroWindow.selectedViewerID } == plan.id)
    model.within(one) { model.select(nil) }
    try #require(model.viewer(plan.id) != nil, "the other window keeps it open")
    model.within(one) { model.clickViewerRow(plan.id) }
    #expect(model.within(one) { model.macroWindow.selectedViewerID } == plan.id)
  }

  /// A column of the file in another item's row draws a viewer of its own (153923), so it
  /// doesn't hold the file's viewer open: leaving that viewer closes it (103321), the
  /// column draws on, and a click on the file's row opens it again.
  @Test func aRowsColumnOfTheFileKeepsDrawingWhenItsViewerIsLeft() async throws {
    let (model, scratch) = try await rig()
    _ = scratch
    let root = try #require(model.store.microspaces.first?.url)
    let url = root.appendingPathComponent("plan.html")
    model.selectMacromail()
    model.openFileInColumn(url: url)
    let row = try #require(model.selectedRow?.columns.map(\.content))
    try #require(row.count == 2)
    let column = row[1]
    try #require(model.rowViewer(column) != nil)
    try #require(model.openViewer(of: url))
    // The file's list viewer, by the selection: not the row's own side viewer.
    let plan = try #require(model.macroWindow.selectedViewerID.flatMap { model.viewer($0) })
    #expect(plan.id != model.rowViewer(column)?.id, "the list viewer is a session of its own")
    model.selectMacromail()
    #expect(model.viewer(plan.id) == nil, "left, the file's viewer closes")
    #expect(model.selectedRow?.columns.map(\.content) == row, "the column stays")
    #expect(model.rowViewer(column) != nil, "and draws its own viewer")
    #expect(model.openViewer(of: url), "a click on the file's row opens it again")
  }
}
