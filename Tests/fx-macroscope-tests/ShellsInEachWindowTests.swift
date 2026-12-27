import AppKit
import Foundation
import MacroHarness
import MacsTerminal
import Testing

@testable import fx_macroscope

/// A shell in several windows (macs-21): each window has a terminal view of its own,
/// which shows what the shell printed before it came; a closed window's views go, and a
/// closed shell's go from every window. The sizing between windows needs a real window:
/// `OutsideFolderTerminalTests`.
@MainActor
struct ShellsInEachWindowTests {
  let one = UUID()
  let two = UUID()

  private func paneWithShells(_ names: [String] = ["1", "2"]) -> ProtocolPane {
    let pane = ProtocolPane(activityInterval: 3600)
    pane.agentID = UUID()
    pane.shells.update(names.map { HarnessShell(name: $0) })
    return pane
  }

  @Test func eachWindowGetsAViewOfItsOwn() {
    let shell = paneWithShells().shells.terminal("1")
    #expect(shell.hostView(in: one) === shell.hostView(in: one))
    #expect(shell.hostView(in: one) !== shell.hostView(in: two))
    #expect(shell.hostViewCount == 2)
  }

  /// A file agent's column passes no panels: its host takes the view of the window it is
  /// drawn in, so two windows' columns never share one (macs-21 review).
  @Test func aHostWithNoPanelsTakesItsWindowsView() {
    let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    let window = model.macroWindow
    let other = WindowPanels()
    #expect(MainShellView.hostWindow(panels: nil, in: window) == window.panels.id)
    #expect(MainShellView.hostWindow(panels: other, in: window) == other.id)
    #expect(MainShellView.hostWindow(panels: nil, in: nil) == nil)
  }

  @Test func aSecondWindowsViewShowsWhatTheShellPrinted() {
    let shell = paneWithShells().shells.terminal("1")
    _ = shell.hostView(in: one)
    shell.receive(.output(shell: "1", data: Data("$ echo hi\r\nhi\r\n$ ".utf8)))
    #expect(shell.hostView(in: two).screenText().contains("echo hi"))
  }

  @Test func aClosedWindowsViewsGoAndTheOthersStay() {
    let shells = paneWithShells().shells
    let (first, second) = (shells.terminal("1"), shells.terminal("2"))
    let kept = first.hostView(in: two)
    for shell in [first, second] { _ = shell.hostView(in: one) }
    shells.dropViews(in: one)
    #expect(first.hostViewCount == 1)
    #expect(second.hostViewCount == 0)
    #expect(first.hostView(in: two) === kept)
  }

  @Test func aClosedShellsViewsGoFromEveryWindow() {
    let shells = paneWithShells().shells
    let second = shells.terminal("2")
    for window in [one, two] { _ = second.hostView(in: window) }
    shells.update([HarnessShell(name: "1")])
    #expect(second.hostViewCount == 0)
  }
}
