import AppKit
import Foundation
import MacsModel
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// A real window's monitor, kept in its record and put back from it (macs-23): the wiring
/// from the window's notifications and `restoreMacroWindows` to `WindowPlacement`.
@MainActor
@Suite(
  .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs real NSWindows; run via swift-test-outside"))
struct OutsideWindowMonitorTests {
  @Test(.enabled(if: !QuietWindow.staysOnScreen, "off-screen run only"))
  func aWindowsMonitorIsKeptAndPutBack() async throws {
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.validate = { .success($0) }
    manager.settings = MacroSpaceSettings(
      defaults: UserDefaults(suiteName: "fx-macroscope-test-\(UUID().uuidString)")!)
    manager.installRealSpawn()
    manager.makeQuiet()
    // Two off-screen "monitors" side by side; quiet windows open on A, at its origin.
    let screenA = MacsModel.WindowPlacement.Screen(
      display: "A", name: "Built-in", visible: CGRect(x: -30_000, y: -30_000, width: 2000, height: 1200))
    let screenB = MacsModel.WindowPlacement.Screen(
      display: "B", name: "Studio Display", visible: CGRect(x: -28_000, y: -30_000, width: 2500, height: 1400))
    manager.screens = { [screenA, screenB] }
    let model = manager.openAnonymousMacroSpace()
    let window = try #require(manager.entries.first { $0.model === model }?.window)
    let part = model.macroWindows[0]
    try await Task.sleep(for: .milliseconds(300))
    #expect(
      part.display == "A",
      "registering keeps the monitor it opened on: window \(window.frame), key \(String(describing: NSApp.keyWindow?.frame))"
    )

    window.setFrame(CGRect(x: -27_900, y: -29_950, width: 800, height: 600), display: false)
    try await Task.sleep(for: .milliseconds(100))
    #expect(part.display == "B", "a move keeps the new monitor")
    #expect(part.relativeFrame == NSStringFromRect(CGRect(x: 100, y: 50, width: 800, height: 600)))

    var saved = WindowRecord(id: "w")
    saved.display = "B"
    saved.relativeFrame = NSStringFromRect(CGRect(x: 300, y: 200, width: 900, height: 700))
    model.layouts.windows = [saved]
    #expect(manager.restoreMacroWindows(of: model))
    #expect(
      window.frame == CGRect(x: -27_700, y: -29_800, width: 900, height: 700),
      "at B's origin plus the relative frame")
    #expect(part.display == "B" && part.relativeFrame == saved.relativeFrame)

    // A failed full-screen entry reaches the part through the window's delegate.
    part.fullScreen = true
    window.delegate?.windowDidFailToEnterFullScreen?(window)
    #expect(!part.fullScreen, "the delegate's failed-entry call clears the flag")
    for entry in manager.entries { entry.window?.close() }
  }
}
