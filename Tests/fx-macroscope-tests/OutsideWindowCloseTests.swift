import AppKit
import Foundation
import MacsModel
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// Closing a macrospace's last window with an idle agent, in a real window (item 133305):
/// the close guard puts Close's question up as a real sheet (`askEndSheet`), and the sheet's
/// button is clicked as the human clicks it. `MacroWindowsTests` covers the flow with a fake
/// `ask` and a `closeAgain` that comes straight back, which can't see AppKit refuse the close.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow and its sheet; run via swift-test-outside"))
struct OutsideWindowCloseTests {
  let factory = FakeSessionPaneFactory()
  let manager: WindowManager

  init() {
    manager = WindowManager(notifier: nil, factory: factory, hosts: HostStore(fileURL: nil))
    // The rig's folder is no microspace: without this the real validator refuses it, and
    // no agent (no pane) is made.
    manager.validate = { .success($0) }
    manager.settings = MacroSpaceSettings(
      defaults: UserDefaults(suiteName: "outside-window-close-\(UUID())")!)
  }

  /// A macrospace's one window, real and under its close guard, running one idle agent.
  private func rig() throws -> (AppModel, QuietWindow, FakeSessionPane) {
    let model = manager.makeModel()
    let window = QuietWindow(
      contentRect: NSRect(x: 0, y: 0, width: 700, height: 500), styleMask: [.titled, .closable],
      backing: .buffered, defer: false)
    window.orderFront(nil)
    manager.register(model: model, window: window)
    model.openAnonymous()
    model.openMicroSpace(at: URL(fileURLWithPath: "/tmp/macs-window-close-ws"))
    let pane = try #require(factory.made.first)
    #expect(model.activeAgentCount() == 1, "one agent, idle")
    #expect(model.midTurnAgentNames().isEmpty)
    return (model, window, pane)
  }

  /// The sheet's button titled `title`, clicked.
  private func click(_ title: String, on window: NSWindow) async throws {
    await settleMainQueue()
    let sheet = try #require(window.attachedSheet, "the question is up")
    let button = try #require(Self.button(title, in: sheet.contentView), "its \(title) button")
    button.performClick(nil)
  }

  private static func button(_ title: String, in view: NSView?) -> NSButton? {
    guard let view else { return nil }
    if let button = view as? NSButton, button.title == title { return button }
    for child in view.subviews {
      if let found = button(title, in: child) { return found }
    }
    return nil
  }

  /// Waits up to `limit` for `done`, the main queue turning meanwhile.
  private func wait(_ limit: Duration = .seconds(2), until done: () -> Bool) async -> Bool {
    let clock = ContinuousClock()
    let end = clock.now + limit
    while !done() {
      guard clock.now < end else { return false }
      await settleMainQueue()
    }
    return true
  }

  @Test func closeOnTheSheetClosesTheWindowWithAnIdleAgent() async throws {
    let (_, window, pane) = try rig()
    defer { window.close() }
    window.performClose(nil)
    #expect(window.isVisible, "held while the sheet asks")
    try await click(EndQuestion.closeTitle, on: window)
    #expect(await wait { !window.isVisible }, "Close closes it, within 2 seconds")
    #expect(window.attachedSheet == nil)
    #expect(manager.entries.isEmpty, "the window is gone from the list")
    #expect(pane.terminateCount >= 1, "its agent stops")
  }

  @Test func cancelOnTheSheetKeepsTheWindowAndTheNextCloseAsksAgain() async throws {
    let (_, window, pane) = try rig()
    defer { window.close() }
    window.performClose(nil)
    try await click(EndQuestion.cancelTitle, on: window)
    await settleMainQueue()
    #expect(window.isVisible, "Cancel keeps it")
    #expect(window.attachedSheet == nil)
    #expect(pane.terminateCount == 0)
    window.performClose(nil)
    try await click(EndQuestion.closeTitle, on: window)
    #expect(await wait { !window.isVisible }, "the next close asks again, and Close closes it")
    #expect(pane.terminateCount >= 1)
  }
}
