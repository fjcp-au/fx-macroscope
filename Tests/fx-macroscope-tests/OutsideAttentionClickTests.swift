import AppKit
import Testing
import MacsTestSupport

@testable import fx_macroscope
import MacsModel

/// How a macrospace window's state steers notifications, in a real window: a click for an
/// agent that has gone says so in the window, and `frontView(of:)` is the key window's
/// while the app is active. Restored from the sub windows' suite (fx-agents-arch backlog
/// 163906); `WindowManagerTests` covers the windowless branch inside the sandbox.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-unsandboxed"))
struct OutsideAttentionClickTests {
  /// A real macrospace window over fake panes, with one microspace.
  private func window() throws -> (WindowManager, AppModel, NSWindow) {
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.settings = MacroSpaceSettings(defaults: UserDefaults(suiteName: "ac-\(UUID())")!)
    manager.validate = { .success($0) }
    manager.installRealSpawn()
    manager.makeQuiet()
    let entry = try #require(manager.newWindow())
    let model = entry.model
    model.openTestMacrospace("/tmp/macs-attention", microspaces: ["/tmp/macs-attention/a"])
    return (manager, model, try #require(entry.window))
  }

  @Test func aClickForAnAgentThatHasGoneSaysSoInTheWindowOnceAndOverNothing() throws {
    let (manager, model, main) = try window()
    defer { main.close() }
    var windowless = 0
    manager.presentWindowlessAlert = { _ in windowless += 1 }

    // With a window to say it in, the window says it; a burst of clicks leaves the one.
    manager.activate(AttentionClick(session: UUID(), isApproval: true))
    let said = try #require(model.alert)
    #expect(said.title == "That approval has gone")
    manager.activate(AttentionClick(session: UUID(), isApproval: true))
    #expect(model.alert?.id == said.id, "not dismissed and presented again")

    // Never over an alert the window already shows.
    let standing = AppAlert(title: "Already here", message: "It may offer something.")
    model.alert = standing
    manager.activate(AttentionClick(session: UUID()))
    #expect(model.alert?.id == standing.id)
    #expect(windowless == 0)
  }

  @Test func theFrontViewIsTheKeyWindowsWhileTheAppIsActive() throws {
    let (manager, model, main) = try window()
    defer { main.close() }
    let other = QuietWindow(
      contentRect: NSRect(x: 120, y: 120, width: 300, height: 200),
      styleMask: [.titled, .closable], backing: .buffered, defer: false)
    other.isReleasedWhenClosed = false
    defer { other.close() }
    final class State: @unchecked Sendable {
      var key: NSWindow?
      var active = true
    }
    let state = State()
    state.key = main
    manager.currentKeyWindow = { state.key }
    manager.isAppActive = { state.active }
    #expect(model.frontView() == .window)
    state.key = other
    #expect(model.frontView() == nil, "another window is key")
    state.key = main
    state.active = false
    #expect(model.frontView() == nil, "the app in the background")
    state.active = true
    state.key = nil
    #expect(model.frontView() == nil, "no key window")
  }
}
