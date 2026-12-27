import AppKit
import Foundation
import MacroHarness
import MacsModel
import MacsTerminal
import MicroProtocol
import SwiftUI
import Testing

@testable import fx_macroscope

/// The shell view's tour fixes (item 135232): the composer as tall as its line, under a
/// terminal that takes the rest (finding 97); the composer dressed as the agent's (98);
/// a shell's cog in its row, header and tabs (90, 99); its cog spun by its output (91).
@MainActor
@Suite("Shell view tour fixes")
struct ShellViewTourTests {
  private let size = CGSize(width: 800, height: 600)

  // MARK: The composer

  /// Finding 97: the composer's AppKit view stretched, and took half the column.
  @Test func theComposerIsAsTallAsItsLineAndTheTerminalTakesTheRest() throws {
    let pane = ProtocolPane(activityInterval: 3600)
    let host = NSHostingView(
      rootView: VStack(spacing: 0) {
        Color.clear
        ShellComposer(pane: pane, name: "1")
      })
    host.frame = NSRect(origin: .zero, size: size)
    host.layoutSubtreeIfNeeded()
    let composer = try #require(Self.first(ShellComposerNSView.self, in: host))
    #expect(abs(composer.frame.height - composer.intrinsicContentSize.height) < 1)
    #expect(composer.frame.height < 40, "a line, not half the column")
  }

  /// Finding 98: no blue focus ring of its own; the card around it is its look.
  @Test func theFieldDrawsNoBezelRingOrBackgroundOfItsOwn() {
    let field = ShellComposerNSView().field
    #expect(!field.isBezeled)
    #expect(!field.isBordered)
    #expect(!field.drawsBackground)
    #expect(field.focusRingType == .none)
    #expect(field.font?.pointSize == NSFont.systemFontSize, "the agent composer's body size")
  }

  @Test func theFieldSaysWhenItLosesTheFocus() {
    let view = ShellComposerNSView()
    var focus: [Bool] = []
    view.onFocus = { focus.append($0) }
    #expect(view.field.onFocus != nil, "it says when it takes it too")
    view.controlTextDidEndEditing(Notification(name: NSControl.textDidEndEditingNotification))
    #expect(focus == [false])
  }

  // MARK: The cog

  /// Findings 90 and 99: a shell is a worker, so its tabs wear the cog, not a terminal.
  /// The row's shell columns (153923) are the row's tabs (`RowColumnLook.tab`), drawn by
  /// the row, not the pane's own tab strip.
  @Test func aShellsTabsWearTheCog() throws {
    let model = AppModel(
      factory: ProtocolPaneFactory(),
      launch: { _, microspace, _ in
        LaunchCommand(
          executable: "/nonexistent/fx-microharness", arguments: [], environment: [:],
          currentDirectory: microspace.url ?? URL(fileURLWithPath: "/tmp"))
      },
      validate: { .success($0) })
    let ws = URL(fileURLWithPath: "/tmp/shell-tour-cog-\(UUID())")
    model.openMicroSpace(at: ws)
    let id = try #require(model.store.sessions(in: ws.path).first?.id)
    let pane = try #require(model.pane(for: id) as? ProtocolPane)
    let stamp = "2026-11-01-090000+1100"
    model.store.recordConversation(id, conversation: stamp, stamp: stamp)
    model.select(id)
    pane.shells.update([
      HarnessShell(name: "1"), HarnessShell(name: "2"),
      HarnessShell(name: HarnessShell.unsandboxedName, sandboxed: false),
    ])
    let microspace = try #require(model.store.session(id)).microspaceID
    let shells = ["1", "2", HarnessShell.unsandboxedName].map {
      RowColumn.Content.shell(microspace: microspace, stamp: stamp, name: $0)
    }
    for shell in shells { model.showInRow(shell) }
    let row = try #require(model.selectedRow)
    let tabs = row.columns.map {
      RowColumnLook.tab($0.content, in: model, isSelected: false, close: nil, select: {})
    }
    #expect(tabs.count == 4, "the conversation's tab and three shells'")
    #expect(tabs.first?.symbol == nil, "the conversation's wears none")
    #expect(tabs.dropFirst().map(\.symbol) == [SidebarSymbols.shell, SidebarSymbols.shell, SidebarSymbols.shell])
    #expect(SidebarSymbols.shell == "gearshape")
    // The unsandboxed shell's tab keeps the cog, with the yellow triangle after its name,
    // as in column 1 (macs-16); the shield is the Audit trail's alone.
    #expect(SidebarSymbols.unsandboxedShell == "exclamationmark.triangle.fill")
    #expect(!SidebarSymbols.unsandboxedShell.contains("shield"))
    #expect(tabs.dropFirst().map(\.mark) == [nil, nil, UnsandboxedMark.symbol])
  }

  /// 110710: bytes that show nothing (marks, title, cursor sequences) don't kick the cog; a
  /// progress-bar redraw does.
  @Test func controlOnlyOutputDoesNotKickTheCog() {
    let shells = FolderShells()
    let now = Date(timeIntervalSinceReferenceDate: 400.01)
    for text in [
      "\u{1B}]MARK;kind=stderr\u{07}", "\u{1B}]7;file:///tmp\u{1B}\\", "\u{1B}[2K\u{1B}[1A", "\r",
    ] {
      shells.receive(.output(shell: "1", data: Data(text.utf8)), at: now)
      #expect(shells.outputAt["1"] == nil, "\(text.debugDescription) shows nothing")
    }
    shells.receive(.output(shell: "1", data: Data("\u{1B}[2K\r50%".utf8)), at: now)
    #expect(shells.outputAt["1"] == now, "a redraw shows something")
  }

  /// Finding 91: each piece of a running shell's output kicks its cog, at most once per
  /// redraw step; at its prompt it doesn't spin.
  @Test func aRunningShellsOutputKicksItsCog() {
    let shells = FolderShells()
    let start = Date(timeIntervalSinceReferenceDate: 300.01)
    let text = ShellEvent.output(shell: "1", data: Data("a".utf8))
    #expect(shells.outputAt["1"] == nil)
    shells.receive(text, at: start)
    #expect(shells.outputAt["1"] == start)
    shells.receive(text, at: start + 0.01)
    #expect(shells.outputAt["1"] == start, "the same step: no new look")
    shells.receive(text, at: start + 0.2)
    #expect(shells.outputAt["1"] == start + 0.2)
    let running = HarnessShell(name: "1", busy: true)
    let idle = HarnessShell(name: "1")
    #expect(AppModel.shellKick(running, outputAt: start) == SessionRowPresentation.cogKick(start))
    #expect(AppModel.shellKick(idle, outputAt: start) == nil)
    #expect(AppModel.shellKick(running, outputAt: nil) == nil)
  }

  private static func first<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
    if let view = view as? T { return view }
    for subview in view.subviews {
      if let found = first(type, in: subview) { return found }
    }
    return nil
  }
}
