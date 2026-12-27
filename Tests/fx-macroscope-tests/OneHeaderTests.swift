import AppKit
import Foundation
import MacroHarness
import MacsModel
import MacsTerminal
import Testing

@testable import fx_macroscope

/// Item 044915: a row column's content header takes the column's chrome (its close and
/// its title drag), and the column draws a header of its own only over what has none.
/// The window's view of it is `OutsideOneHeaderTests`.
@MainActor
struct OneHeaderTests {
  typealias FakeConnection = WindowHarnessTests.FakeConnection
  let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
  let showing = Showing(item: .item(.newAgent(session: "one-header")))

  var chrome: ColumnChrome { ColumnChrome(showing: showing, model: model, window: model.macroWindow) }

  @Test func theColumnDrawsAHeaderOnlyOverWhatHasNone() {
    #expect(RowColumnLook.ownsHeader(.gone))
    #expect(RowColumnLook.ownsHeader(.opening("a.md")))
    let pane = ProtocolPane(activityInterval: 3600)
    #expect(!RowColumnLook.ownsHeader(.agent(session(), pane)), "a running agent has its own")
    #expect(RowColumnLook.ownsHeader(.agent(session(), nil)), "one not running has none")
  }

  // The review's three: an agent in Tabs, a shell over an agent, a file agent in Tabs.

  @Test func anAgentInTabsHasTheColumnsHeader() {
    let pane = ProtocolPane(activityInterval: 3600)
    let panels = AgentPanels.folder(pane, window: WindowPanels())
    #expect(!RowColumnLook.ownsHeader(.agent(session(), pane), panels: panels))
    panels.setArrangement(.tabs)
    #expect(RowColumnLook.ownsHeader(.agent(session(), pane), panels: panels), "its tab bar has no close")
  }

  /// An agent with no row yet (no key): its selected shell shows in the main column, as
  /// `selectShell` falls back to (153923); with a row, the shell is a column of it instead.
  @Test func anAgentUnderAShellHasTheColumnsHeader() {
    let pane = ProtocolPane(activityInterval: 3600)
    pane.agentID = UUID()
    pane.shells.update([HarnessShell(name: "1")])
    let window = WindowPanels()
    let panels = AgentPanels.folder(pane, window: window)
    #expect(!RowColumnLook.ownsHeader(.agent(session(), pane), panels: panels))
    window.selectedShell = ShellPlace(owner: pane.agentID!, name: "1")
    #expect(panels.mainShell == "1")
    #expect(RowColumnLook.ownsHeader(.agent(session(), pane), panels: panels), "the shell hides the agent's header")
  }

  @Test func aFileAgentInTabsHasTheColumnsHeader() {
    let pane = ProtocolPane(activityInterval: 3600)
    let root = URL(fileURLWithPath: "/ms")
    let handle = HarnessFileSession(
      harness: WindowHarness(root: root) { _, deliver in FakeConnection(deliver: deliver) },
      kind: "viewer", location: root.path, path: "plan.md", payload: "{}", attachingTo: nil)
    let viewer = ViewerSession(microspaceID: root.path, path: "plan.md", rootURL: root, handle: handle)
    let content = ColumnContent.fileAgent(session(), pane, viewer)
    let panels = AgentPanels.file(viewer, files: [viewer], pane: pane)
    #expect(!RowColumnLook.ownsHeader(content, panels: panels), "the conversation's header has the chrome")
    panels.setArrangement(.tabs)
    #expect(RowColumnLook.ownsHeader(content, panels: panels), "in Tabs, its tab bar has no close")
    #expect(!RowColumnLook.ownsHeader(.file(viewer), panels: nil), "a file's own header always shows")
  }

  private func session() -> Session {
    Session(id: UUID(), microspaceID: "/ms", ordinal: 1, createdAt: Date())
  }

  @Test func aFileHeaderTakesTheColumnsDrag() {
    let header = FileColumnHeaderView(symbol: "doc")
    header.show(title: "a.md", help: "/ms/a.md", detail: nil)
    header.place(inTab: false, popOut: nil, close: nil)
    #expect(header.dragHandle == nil, "no chrome, no drag")
    header.place(inTab: false, popOut: nil, close: nil, chrome: chrome)
    let handle = header.dragHandle
    #expect(handle?.showing == showing)
    #expect(handle?.title == "a.md")
    #expect(handle?.toolTip == "/ms/a.md", "its help is the file's path, as the name's")
  }

  @Test func aFileHeaderInATabHasNoDrag() {
    let header = FileColumnHeaderView(symbol: "doc")
    header.show(title: "a.md", help: "/ms/a.md", detail: nil)
    header.place(inTab: true, popOut: nil, close: nil, chrome: chrome)
    #expect(header.dragHandle == nil)
  }

  @Test func anAgentHeaderTakesTheColumnsCloseAndDrag() {
    let header = PaneHeaderView { PaneHeaderView.Content(title: "agent", symbol: "person") }
    #expect(header.closeSlot.isHidden)
    #expect(header.dragHandle == nil)
    header.chrome = chrome
    #expect(!header.closeSlot.isHidden)
    #expect(header.dragHandle?.showing == showing)
    header.chrome = nil
    #expect(header.closeSlot.isHidden)
    #expect(header.dragHandle == nil)
    header.tearDown()
  }

  @Test func aColumnHandsItsChromeToTheAgentsViewAndTakesItBack() {
    let pane = ProtocolPane(activityInterval: 3600) { FolderPaneView(pane: $0) }
    let container = ColumnPaneContainer()
    container.adopt(pane, shown: false, chrome: chrome)
    let view = pane.view(in: nil) as? FolderPaneView
    #expect(view?.columnChrome?.showing == showing)
    container.release()
    #expect(view?.columnChrome == nil)
    view?.tearDown()
  }
}
