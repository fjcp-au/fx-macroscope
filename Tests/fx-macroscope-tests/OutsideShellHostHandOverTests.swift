import AppKit
import MacsTerminal
import MacsTestSupport
import SwiftUI
import Testing

@testable import fx_macroscope

/// Two shown hosts of one shell in one window (a side slot and the main column, 094904): the
/// newer takes the view once, the older never takes it back, and when the holder goes the
/// other shows the terminal with no other update. Outside the sandbox: it needs a real window.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideShellHostHandOverTests {
  @MainActor
  @Observable
  final class Switch {
    var showsFirst = true
  }

  struct Root: View {
    let terminal: ShellTerminal
    let window: UUID
    let switchOver: Switch

    var body: some View {
      VStack {
        if switchOver.showsFirst {
          ShellTerminalHost(terminal: terminal, window: window).id("first")
        }
        ShellTerminalHost(terminal: terminal, window: window).id("second")
      }
    }
  }

  @Test func theOtherHostShowsTheTerminalWhenTheHolderGoes() async throws {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let shell = ShellTerminal(name: "1") { _ in }
    let id = UUID()
    let switchOver = Switch()
    let host = NSHostingView(rootView: Root(terminal: shell, window: id, switchOver: switchOver))
    let window = QuietWindow(
      contentRect: NSRect(x: 120, y: 120, width: 640, height: 420),
      styleMask: [.titled, .closable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.tabbingMode = .disallowed
    window.contentView = host
    window.orderFront(nil)
    defer {
      window.close()
      shell.dropHostViews()
    }
    try await Task.sleep(for: .milliseconds(400))

    let view = shell.hostView(in: id).view
    #expect(view.window === window, "one host holds the terminal in the window")
    let holder = try #require(view.superview)

    // The first host, now gone, was either the holder or refused: either way the terminal
    // ends up shown by the one left, without any other update.
    switchOver.showsFirst = false
    try await Task.sleep(for: .milliseconds(400))
    #expect(view.window === window)
    #expect(view.superview != nil)
    #expect(ShellTerminalHost.isShowing(try #require(view.superview)))
    _ = holder
  }
}
