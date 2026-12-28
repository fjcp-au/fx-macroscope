import AppKit
import Foundation
import MacroHarness
import MacsTerminal
import Testing

@testable import fx_macroscope

/// A window drops its view of a shell when no host of it there is shown (225958), and
/// rebuilds it from the replay log when a shown host asks. `Shown.release` is the check the
/// next main-queue turn runs. The hosts' real window drawing is `OutsideShellHostHandOverTests`.
@MainActor
struct UnshownShellViewTests {
  let window = UUID()
  let other = UUID()

  private func shell() -> ShellTerminal {
    let pane = ProtocolPane(activityInterval: 3600)
    pane.agentID = UUID()
    pane.shells.update([HarnessShell(name: "1")])
    return pane.shells.terminal("1")
  }

  private func host(_ terminal: ShellTerminal, shown: Bool, in id: UUID? = nil) -> NSView {
    let container = NSView()
    ShellTerminalHost.Shown.set(container, terminal: terminal, window: id ?? window, shown: shown)
    return container
  }

  @Test func aHiddenHostAloneDropsTheView() {
    let terminal = shell()
    _ = terminal.hostView(in: window)
    let hidden = host(terminal, shown: false)
    withExtendedLifetime(hidden) {
      ShellTerminalHost.Shown.release(terminal, in: window)
      #expect(terminal.hostViewCount == 0)
    }
  }

  @Test func aHostHandedAnotherShellFreesTheOldShellsView() {
    let (old, new) = (shell(), shell())
    _ = old.hostView(in: window)
    _ = new.hostView(in: window)
    let container = host(old, shown: true)
    ShellTerminalHost.Shown.set(container, terminal: new, window: window, shown: true)
    withExtendedLifetime(container) {
      ShellTerminalHost.Shown.release(old, in: window)
      #expect(old.hostViewCount == 0)
      ShellTerminalHost.Shown.release(new, in: window)
      #expect(new.hostViewCount == 1)
    }
  }

  @Test func aRefusedShownHostKeepsTheView() {
    let terminal = shell()
    let view = terminal.hostView(in: window)
    let holder = host(terminal, shown: false)
    let refused = host(terminal, shown: true)
    ShellTerminalHost.Refused.add(view.view, container: refused, shown: true) { _ in }
    withExtendedLifetime((holder, refused)) {
      ShellTerminalHost.Shown.release(terminal, in: window)
      #expect(terminal.hostViewCount == 1)
    }
  }

  @Test func aHostThatTurnsHiddenDropsTheViewButOneShownKeepsIt() {
    let terminal = shell()
    _ = terminal.hostView(in: window)
    let first = host(terminal, shown: true)
    let second = host(terminal, shown: true)
    ShellTerminalHost.Shown.set(first, terminal: terminal, window: window, shown: false)
    ShellTerminalHost.Shown.release(terminal, in: window)
    #expect(terminal.hostViewCount == 1, "the second host still shows it")
    ShellTerminalHost.Shown.set(second, terminal: terminal, window: window, shown: false)
    ShellTerminalHost.Shown.release(terminal, in: window)
    #expect(terminal.hostViewCount == 0)
  }

  @Test func hideThenShowBeforeTheCheckKeepsTheView() {
    let terminal = shell()
    _ = terminal.hostView(in: window)
    let container = host(terminal, shown: true)
    ShellTerminalHost.Shown.set(container, terminal: terminal, window: window, shown: false)
    ShellTerminalHost.Shown.set(container, terminal: terminal, window: window, shown: true)
    ShellTerminalHost.Shown.release(terminal, in: window)
    #expect(terminal.hostViewCount == 1)
  }

  @Test func aGoneHostCountsAsNotShowing() {
    let terminal = shell()
    _ = terminal.hostView(in: window)
    var container: NSView? = host(terminal, shown: true)
    ShellTerminalHost.Shown.release(terminal, in: window)
    #expect(terminal.hostViewCount == 1)
    ShellTerminalHost.Shown.remove(try! #require(container))
    container = nil
    ShellTerminalHost.Shown.release(terminal, in: window)
    #expect(terminal.hostViewCount == 0)
  }

  @Test func anotherWindowsViewIsLeftAlone() {
    let terminal = shell()
    _ = terminal.hostView(in: window)
    _ = terminal.hostView(in: other)
    _ = host(terminal, shown: true, in: other)
    ShellTerminalHost.Shown.release(terminal, in: window)
    #expect(terminal.hostViewCount == 1)
    #expect(terminal.hostedView(in: other) != nil)
  }

  @Test func aHiddenHostNeverMakesAViewAndAShownOneRebuildsItFromTheLog() {
    let terminal = shell()
    terminal.receive(.output(shell: "1", data: Data("$ echo hi\r\nhi\r\n$ ".utf8)))
    #expect(terminal.hostedView(in: window) == nil)
    #expect(terminal.hostViewCount == 0)
    #expect(terminal.hostView(in: window).screenText().contains("echo hi"))
    let hidden = host(terminal, shown: false)
    withExtendedLifetime(hidden) {
      ShellTerminalHost.Shown.release(terminal, in: window)
      #expect(terminal.hostedView(in: window) == nil)
    }
    #expect(terminal.hostView(in: window).screenText().contains("echo hi"))
  }
}
