import AppKit
import Foundation
import MacsModel
import MacsTestSupport
import MicroProtocol
import Testing

@testable import fx_macroscope

/// One agent open in two real windows, by Open in New Window (fx-agents-arch backlog 002410,
/// as the human hit it in 1.262.3): the transcript's view stays where it is, whichever window is
/// active and whichever one lays out or updates. The side panel built its deck in a
/// `GeometryReader`, whose content runs after the body that set `within(window)`: so it read
/// the active window's selection and id, and the decks took the view away from each other,
/// and back, over and over.
///
/// Since 085219 an agent is shown in one window at a time, so the test keeps that shape: the
/// new window holds the agent's one view, the first window holds none (its placeholder), and
/// neither changes however the windows are activated or the agent streams (211250: the test
/// once expected a view in each window, which the app no longer draws).
@MainActor
@Suite(
  .enabled(if: outsideTestsEnabled, "needs real windows; run via swift-test-outside"))
struct OutsideTwoWindowsFlickerTests {
  let manager: WindowManager
  let model: AppModel
  private let spawned = Spawned()

  init() {
    _ = NSApplication.shared
    manager = WindowManager(
      notifier: nil, factory: ProtocolPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.settings = MacroSpaceSettings(
      defaults: UserDefaults(suiteName: "two-windows-flicker-\(UUID())")!)
    model = AppModel(
      factory: ProtocolPaneFactory(),
      launch: { _, microspace, _ in
        LaunchCommand(
          executable: "/nonexistent/fx-microharness", arguments: [], environment: [:],
          currentDirectory: microspace.url ?? URL(fileURLWithPath: "/tmp"))
      },
      validate: { .success($0) })
    model.settings = manager.settings
    model.spawnWindow = { [spawned] window in spawned.windows.append(window) }
  }

  private func settle(_ windows: [NSWindow]) async {
    for _ in 0..<4 {
      await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
      for window in windows { window.contentView?.layoutSubtreeIfNeeded() }
    }
  }

  @Test func theAgentsOneViewStaysInTheWindowThatShowsIt() async throws {
    model.openMicroSpace(at: URL(fileURLWithPath: "/tmp/two-windows-flicker-\(UUID())"))
    let id = try #require(model.store.selectedSessionID)
    let pane = try #require(model.pane(for: id) as? ProtocolPane)
    let one = model.macroWindow
    model.within(one) { model.select(id) }
    let (windowOne, _) = MainWindowColumnsTests.window(model: model, manager: manager, part: one)
    defer { windowOne.close() }

    // Open in New Window, as the row menu does: window one stays the active one.
    let opened = model.openInNewMacroWindow(.session(id), from: one)
    let two = try #require(opened)
    #expect(spawned.windows.first === two)
    if one.selectedSessionID != id { model.within(one) { model.select(id) } }
    #expect(one.selectedSessionID == id && two.selectedSessionID == id, "both windows show it")
    let (windowTwo, _) = MainWindowColumnsTests.window(model: model, manager: manager, part: two)
    defer { windowTwo.close() }
    let windows: [NSWindow] = [windowOne, windowTwo]

    func check(_ when: String) {
      let heldByOne = model.within(one) { model.deckHolds(id) }
      let heldByTwo = model.within(two) { model.deckHolds(id) }
      #expect(!heldByOne, "window one's deck holds nothing of it (\(when))")
      #expect(heldByTwo, "window two's deck holds it (\(when))")
      #expect(pane.view(in: two.id).window === windowTwo, "its view stays in window two (\(when))")
      #expect(pane.view(in: one.id) === pane.view(in: two.id), "one view, never a copy (\(when))")
    }

    for active in [one, two, one] {
      model.activate(active)
      await settle(windows)
      check("window \(active === one ? "one" : "two") active")
      // The agent streams: its transcript and state change while both windows are open.
      pane.transcript.apply(.message(.title(activity: .working)))
      pane.transcript.apply(.message(.answer(text: "Streaming \(UUID())")))
      await settle(windows)
      check("after an update, window \(active === one ? "one" : "two") active")
    }
  }
}

@MainActor private final class Spawned {
  var windows: [MacroWindow] = []
}
