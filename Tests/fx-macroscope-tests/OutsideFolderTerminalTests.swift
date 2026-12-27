import AppKit
import MacroHarness
import MacsModel
import MicroProtocol
import SwiftUI
import Testing
import MacsTestSupport

@testable import fx_macroscope
import MacsTerminal

/// A folder session's terminal in a real window (v1.105.0): a shell's bytes drawn, the
/// Mac sizing the terminal while it controls it, and following another watcher's size
/// (with Take Control) while it doesn't; a shell in two windows, the first sizing it and
/// the next taking over when it closes, unless the phone sizes it (macs-21); a shell row's
/// shell in the main column. Outside the sandbox: it needs a real window.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideFolderTerminalTests {
  private func window(_ content: NSView, size: NSSize = NSSize(width: 640, height: 420)) async throws
    -> NSWindow
  {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let window = QuietWindow(
      contentRect: NSRect(origin: NSPoint(x: 120, y: 120), size: size),
      styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    // As the app's windows (`allowsAutomaticWindowTabbing = false`): a second window would
    // otherwise join the first as a tab and take its size.
    window.tabbingMode = .disallowed
    window.contentView = content
    window.orderFront(nil)
    try await Task.sleep(for: .milliseconds(400))
    return window
  }

  @Test func theMacSizesTheTerminalItControlsAndDrawsItsBytes() async throws {
    var sent: [ShellInput] = []
    let shell = ShellTerminal(name: "1") { sent.append($0) }
    shell.receive(.size(shell: "1", rows: 24, cols: 80, control: true))
    shell.receive(.output(shell: "1", data: Data("$ echo hi\r\nhi\r\n$ ".utf8)))
    let view = ShellTerminalView(shell: shell)
    view.attach()
    let window = try await window(view.view)
    defer { window.close() }
    try await Task.sleep(for: .milliseconds(200))
    #expect(view.screenText().contains("echo hi"), "what it printed before the view came")
    let resize = sent.last { if case .resize = $0 { true } else { false } }
    guard case .resize("1", let rows, let cols) = resize else {
      Issue.record("no resize sent: \(sent)")
      return
    }
    #expect(rows != 24 || cols != 80, "sized to its panel, not the start's 24×80")
    #expect(shell.grid?.rows == rows)
    view.detach()
  }

  @Test func anotherWatchersSizeIsFollowedUntilTakeControl() async throws {
    var sent: [ShellInput] = []
    let shell = ShellTerminal(name: "2") { sent.append($0) }
    shell.receive(.size(shell: "2", rows: 10, cols: 40, control: false))
    let view = ShellTerminalView(shell: shell)
    view.attach()
    let window = try await window(view.view)
    defer { window.close() }
    #expect(view.letterbox.fixedGrid?.cols == 40, "drawn at the other watcher's size")
    #expect(view.letterbox.note.contains("40×10"))
    #expect(!sent.contains { if case .resize = $0 { true } else { false } }, "not the Mac's to size")
    shell.takeControl(from: view)
    guard case .takeControl("2", let rows?, let cols?) = sent.last else {
      Issue.record("no take-control sent: \(sent)")
      return
    }
    #expect(cols > 40 && rows > 10, "fitted to its panel")
    shell.receive(.size(shell: "2", rows: rows, cols: cols, control: true))
    #expect(view.letterbox.fixedSize == nil, "it fills its panel now")
    view.detach()
  }

  /// The last resize the Mac sent.
  private func lastResize(_ sent: [ShellInput]) -> (rows: Int, cols: Int)? {
    for input in sent.reversed() {
      if case .resize(_, let rows, let cols) = input { return (rows, cols) }
    }
    return nil
  }

  /// macs-21: a shell in two windows, each with a view of its own. The first window to
  /// show it sizes it, and the second letterboxes it; when the first closes, the second
  /// sizes it.
  @Test func theFirstWindowSizesAShellAndTheNextTakesOverWhenItCloses() async throws {
    var sent: [ShellInput] = []
    let shell = ShellTerminal(name: "1") { sent.append($0) }
    shell.receive(.size(shell: "1", rows: 24, cols: 80, control: true))
    let (one, two) = (UUID(), UUID())
    let first = shell.hostView(in: one)
    let windowOne = try await window(first.view, size: NSSize(width: 520, height: 360))
    defer { windowOne.close() }
    let second = shell.hostView(in: two)
    let windowTwo = try await window(second.view, size: NSSize(width: 900, height: 560))
    defer { windowTwo.close() }
    let sized = try #require(lastResize(sent), "the first window sized it")
    #expect(second.letterbox.fixedGrid?.cols == sized.cols, "drawn at the first window's size")
    #expect(second.letterbox.note.contains("the other window"))

    shell.dropHostView(in: one)
    try await Task.sleep(for: .milliseconds(200))
    let handedOn = try #require(lastResize(sent))
    let frames =
      "window \(windowTwo.contentLayoutRect.size), letterbox \(second.view.frame), terminal \(second.letterbox.terminal.frame), in a window \(second.view.window != nil)"
    #expect(
      handedOn.cols > sized.cols,
      "the second, wider window sizes it now; \(frames); sent \(sent)")
    #expect(second.letterbox.fixedSize == nil, "it fills its panel; \(frames)")
    #expect(shell.hostViewCount == 1)
    shell.dropHostViews()
  }

  /// macs-21: while the phone sizes the shell, closing a window hands nothing on: every
  /// window left still follows the phone's size.
  @Test func thePhoneKeepsControlWhenAWindowCloses() async throws {
    var sent: [ShellInput] = []
    let shell = ShellTerminal(name: "2") { sent.append($0) }
    shell.receive(.size(shell: "2", rows: 10, cols: 40, control: false))
    let (one, two) = (UUID(), UUID())
    let windowOne = try await window(shell.hostView(in: one).view)
    defer { windowOne.close() }
    let second = shell.hostView(in: two)
    let windowTwo = try await window(second.view)
    defer { windowTwo.close() }

    shell.dropHostView(in: one)
    try await Task.sleep(for: .milliseconds(200))
    #expect(lastResize(sent) == nil, "not the Mac's to size")
    #expect(second.letterbox.fixedGrid?.cols == 40, "drawn at the phone's size")
    #expect(second.letterbox.note.contains("another watcher"))
    shell.dropHostViews()
  }

  /// The pane is the app's (`PaneFactory`): a `FolderPaneView`, which keeps its window's
  /// panels itself (002410). A chosen shell is a column of the selected item's row (153923),
  /// drawn by the row, never in the pane's main column: the pane shows no terminal before
  /// or after. The agent has its key and its window's layouts, as the app's has: an agent
  /// with no key yet has no row, and its chosen shell does show in the main column
  /// (`AgentPanels.mainShell`, `AgentPanelsTests`).
  @Test func theAgentPaneShowsNoTerminalEvenWithAShellChosen() async throws {
    let pane = ProtocolPane { FolderPaneView(pane: $0) }
    pane.agentID = UUID()
    let key = AgentLayoutKey(microspace: "/Users/x/proj", stamp: "2026-11-22-125422+0800")
    pane.layoutKey = { key }
    let book = LayoutBook()
    let panels = WindowPanels()
    panels.layouts = book
    pane.windowPanels = panels
    pane.receive(.shells([HarnessShell(name: "1"), HarnessShell(name: "!", sandboxed: false)]))
    pane.receive(.shell(.output(shell: "1", data: Data("$ ".utf8))))
    let window = try await window(pane.view, size: NSSize(width: 1000, height: 500))
    defer { window.close() }
    func terminals() -> [TerminalLetterbox] {
      Self.descendants(of: pane.view).compactMap { $0 as? TerminalLetterbox }
    }
    #expect(terminals().isEmpty, "no default shell beside the transcript (macs-9)")

    // `selectShell` shows the shell in the row (`showInRow`), then keeps the sidebar's mark
    // (`selectedShell`); the pane has no main shell to draw it twice.
    book.setRow(
      ItemRow(columns: [
        RowColumn(.conversation),
        RowColumn(.shell(microspace: key.microspace, stamp: key.stamp, name: "!")),
      ]),
      for: key.item)
    panels.selectedShell = ShellPlace(owner: try #require(pane.agentID), name: "!")
    try await Task.sleep(for: .milliseconds(400))
    #expect(terminals().isEmpty, "the shell is the row's column, not the pane's main column")
  }

  static func descendants(of view: NSView) -> [NSView] {
    view.subviews.flatMap { [$0] + descendants(of: $0) }
  }
}
