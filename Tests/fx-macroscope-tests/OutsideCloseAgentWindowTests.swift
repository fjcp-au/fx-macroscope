import AppKit
import Foundation
import MacroHarness
import MacsModel
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// Closing an agent's own window, a real one, leaves the macrospace window's panels as they
/// were (085219). The human's steps: the macrospace window shows an agent and a markdown file's
/// column; Open in New Window shows the agent in a second window, and the first a
/// placeholder; closing that window took panels from the first. `CloseAgentWindowTests` checks the model alone; this one closes a
/// real window, so its notification and its views going are in it too.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs real NSWindows; run via swift-test-outside"))
struct OutsideCloseAgentWindowTests {
  typealias FakeConnection = WindowHarnessTests.FakeConnection

  private final class Made { var value: [FakeConnection] = [] }

  private static let stamp = "2026-12-09-161500+0800"

  /// Lets the main actor's work and the main run loop run for `seconds`: the harness
  /// delivers on the main actor, so a synchronous wait never sees its hello.
  private static func settle(_ seconds: TimeInterval) async {
    let end = Date(timeIntervalSinceNow: seconds)
    repeat {
      await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
      spin()
    } while end.timeIntervalSinceNow > 0
  }

  /// A short turn of the main run loop, for AppKit's own work (a window's notifications).
  private static func spin() {
    CFRunLoopRunInMode(.defaultMode, 0.02, false)
  }

  /// Answers every start the window has sent and not had answered: a mover's, a viewer's.
  /// An unanswered one holds back the rest (084757).
  private static func answerStarts(_ c: FakeConnection, answered: inout Set<String>) async {
    for start in c.requests where start["type"] as? String == "start" {
      guard let req = start["req"] as? String, !answered.contains(req) else { continue }
      answered.insert(req)
      let kind = start["kind"] as? String ?? "viewer"
      let location = kind == "mover" ? "." : "a"
      c.feed(
        #"{"type":"started","req":"\#(req)","session":"s\#(answered.count)","kind":"\#(kind)","location":"\#(location)"}"#
      )
      await settle(0.1)
    }
  }

  /// What a window shows: its agent, its row's columns, whether the file's column has a live
  /// viewer, and, in the real window, whether the agent's view and a file view are drawn.
  private struct Shown: Equatable {
    var agent: Session.ID?
    var columns: [RowColumn.Content]?
    var liveViewer: Bool
    var agentViewDrawn: Bool
    var fileViewsDrawn: Int
  }

  private func shown(
    _ model: AppModel, _ part: MacroWindow, in window: NSWindow, agent: Session.ID,
    column: RowColumn.Content
  ) -> Shown {
    var fileViews = 0
    func walk(_ view: NSView) {
      if !view.isHidden, view is ViewerPaneNSView || view is EditorPaneNSView { fileViews += 1 }
      view.subviews.forEach(walk)
    }
    if let content = window.contentView { walk(content) }
    let agentView = model.pane(for: agent)?.view(in: part.id)
    return model.within(part) {
      Shown(
        agent: model.store.selectedSessionID,
        columns: model.selectedRow?.columns.map(\.content),
        liveViewer: model.sideViewer(for: column).map { !$0.handle.isClosed } ?? false,
        agentViewDrawn: agentView.map { $0.window === window && !$0.isHiddenOrHasHiddenAncestor }
          ?? false,
        fileViewsDrawn: fileViews)
    }
  }

  @Test func closingTheAgentsOwnWindowLeavesTheMacrospaceWindowsPanels() async throws {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let scratch = try ScratchDir()
    let root = scratch.url.appendingPathComponent("ms").standardizedFileURL
    try scratch.dir("ms/a")
    try scratch.file("ms/a/notes.md")
    let manager = WindowManager(
      notifier: nil, factory: ProtocolPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.validate = { .success($0) }
    let defaults = try #require(UserDefaults(suiteName: "close-agent-window-\(UUID())"))
    manager.settings = MacroSpaceSettings(defaults: defaults)
    manager.installRealSpawn()
    manager.makeQuiet()
    let model = manager.makeModel()
    let made = Made()
    model.makeHarness = { root in
      WindowHarness(root: root) { _, deliver in
        let connection = FakeConnection(deliver: deliver)
        made.value.append(connection)
        return connection
      }
    }
    manager.spawnWindow(model: model)
    model.openTestMacrospace(root.path, microspaces: [root.appendingPathComponent("a").path])
    try #require(model.windowHarness).start()
    // Every connection the window makes (a real window may replace its harness) says
    // hello, and has its starts answered.
    var helloed: [ObjectIdentifier] = []
    var answered: Set<String> = []
    func pump(_ seconds: TimeInterval = 0.3) async {
      await Self.settle(0.1)
      for c in made.value where !helloed.contains(ObjectIdentifier(c)) {
        helloed.append(ObjectIdentifier(c))
        c.feed(
          #"{"type":"hello","protocol":1,"version":"0.9.0","kinds":["agent","mover","terminal","viewer","editor"],"root":"\#(root.path)","client":1}"#
        )
        await Self.settle(0.1)
      }
      for c in made.value { await Self.answerStarts(c, answered: &answered) }
      await Self.settle(seconds)
    }
    await pump()
    let ms = try #require(model.store.microspaces.first?.id)
    let one = model.macroWindow
    let oneWindow = try #require(manager.entries.first { $0.macroWindow === one }?.window)
    defer { oneWindow.close() }

    let agent = try #require(model.newSession(in: ms, conversation: Self.stamp))
    let column = RowColumn.Content.viewer(microspace: ms, path: "notes.md")
    model.activate(one)
    model.within(one) { model.select(agent) }
    await pump()
    model.within(one) {
      model.syncItemLayout()
      model.showInRow(column)
    }
    await pump(0.5)
    // What the window waits on, for a rig that brings no viewer up.
    func state() -> String {
      let panels = one.panels
      return "slots \(panels.slots.map { String(describing: $0) }); pending \(panels.pending); "
        + "connections \(made.value.count); offers viewers \(model.offersViewers)"
    }
    let before = shown(model, one, in: oneWindow, agent: agent, column: column)
    #expect(before.agent == agent)
    #expect(before.columns?.contains(column) == true, "the file is a column of the agent's row")
    #expect(before.liveViewer, "the file's viewer is live in the macrospace window: \(state())")
    #expect(before.fileViewsDrawn == 1, "the macrospace window draws the file")

    // Open in New Window, from the navigation's row menu: a real second window, in front.
    _ = model.openInNewMacroWindow(.session(agent), from: one)
    await pump()
    let two = try #require(model.macroWindows.first { $0 !== one })
    let twoWindow = try #require(manager.entries.first { $0.macroWindow === two }?.window)
    // In front, as a new window is: it takes the file's viewer (a quiet window never
    // becomes key, so its `didBecomeKey` is played here).
    model.activate(two)
    await pump()
    let inTwo = shown(model, two, in: twoWindow, agent: agent, column: column)
    #expect(
      inTwo.liveViewer && inTwo.fileViewsDrawn == 1, "the new window draws the file: \(inTwo)")
    #expect(
      model.within(one) { model.showsAgentPlaceholder },
      "while the agent's window is open, the macrospace window shows the placeholder")

    twoWindow.close()  // As its close button does, past `windowShouldClose`.
    await pump()
    #expect(model.macroWindows.count == 1, "the agent's window has gone")
    model.activate(one)  // The window left comes to the front.
    await pump()
    #expect(
      shown(model, one, in: oneWindow, agent: agent, column: column) == before,
      "closing the agent's window changes nothing in the macrospace window")
  }
}
