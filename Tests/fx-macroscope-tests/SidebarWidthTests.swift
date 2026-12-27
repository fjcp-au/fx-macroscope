import AppKit
import Foundation
import Testing
import MacsTestSupport

@testable import fx_macroscope
import MacsModel

/// The sidebar's width, kept per macrospace in this Mac's settings (v1.95.1, the human).
@MainActor
struct SidebarWidthTests {
  private func settings() -> MacroSpaceSettings {
    MacroSpaceSettings(defaults: UserDefaults(suiteName: "fx-macroscope-test-\(UUID().uuidString)")!)
  }

  @Test func theWidthRoundTripsPerMacrospace() {
    let settings = settings()
    #expect(settings.sidebarWidth(for: "local:/a") == nil, "nothing until it's dragged")
    settings.setSidebarWidth(312, for: "local:/a")
    settings.setSidebarWidth(250, for: "local:/b")
    #expect(settings.sidebarWidth(for: "local:/a") == 312)
    #expect(settings.sidebarWidth(for: "local:/b") == 250)
  }

  /// A split view like the one AppKit draws a `NavigationSplitView` with.
  private func split() -> (NSWindow, NSSplitView) {
    let window = QuietWindow(
      contentRect: NSRect(x: 0, y: 0, width: 900, height: 500), styleMask: [.titled, .resizable],
      backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let split = NSSplitView(frame: NSRect(x: 0, y: 0, width: 900, height: 500))
    split.isVertical = true
    split.addArrangedSubview(NSView(frame: NSRect(x: 0, y: 0, width: 260, height: 500)))
    split.addArrangedSubview(NSView(frame: NSRect(x: 261, y: 0, width: 639, height: 500)))
    let content = NSView(frame: split.frame)
    content.addSubview(split)
    window.contentView = content
    return (window, split)
  }

  @Test func theKeeperRestoresAndRecordsTheDivider() {
    let settings = settings()
    settings.setSidebarWidth(330, for: "k")
    let (window, split) = split()
    let keeper = SidebarWidthKeeper(key: "k", settings: settings)
    keeper.attach(to: window)
    #expect(keeper.splitView === split)
    #expect(abs((keeper.width ?? 0) - 330) < 1, "the saved width is put back")
    #expect(settings.sidebarWidth(for: "k") == 330)

    split.setPosition(280, ofDividerAt: 0)
    #expect(settings.sidebarWidth(for: "k") == 280, "a drag is recorded")

    split.setPosition(40, ofDividerAt: 0)
    #expect(settings.sidebarWidth(for: "k") == 280, "a squeezed sidebar isn't kept")
    window.close()
  }
}

/// The same, in a real window of the app: the split view is SwiftUI's.
@MainActor
@Suite(
  .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs real NSWindows; run via swift-test-outside"))
struct OutsideSidebarWidthTests {
  @Test func aMacrospaceReopensWithItsSidebarWidth() async throws {
    let defaults = UserDefaults(suiteName: "fx-macroscope-test-\(UUID().uuidString)")!
    func manager() -> WindowManager {
      let manager = WindowManager(
        notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
      manager.validate = { .success($0) }
      manager.settings = MacroSpaceSettings(defaults: defaults)
      manager.installRealSpawn()
      manager.makeQuiet()
      return manager
    }
    let first = manager()
    let model = first.openAnonymousMacroSpace()
    let window = try #require(first.entries.first { $0.model === model }?.window)
    try await Task.sleep(for: .milliseconds(300))
    let keeper = try #require(first.sidebarKeepers[ObjectIdentifier(window)])
    let split = try #require(keeper.splitView, "the NavigationSplitView's split view is found")
    // The width kept is the list's, column 1, after Favourites (column 0).
    let index = try #require(SidebarWidthKeeper.keptIndex(in: split))
    split.setPosition(SidebarWidthKeeper.listStart(in: split) + 333, ofDividerAt: index)
    try await Task.sleep(for: .milliseconds(200))
    let key = AnonymousMacroSpace.settingsKey
    let saved = try #require(first.settings.sidebarWidth(for: key))
    #expect(abs(saved - 333) <= 1)
    window.close()

    let second = manager()
    let again = second.openAnonymousMacroSpace()
    let reopened = try #require(second.entries.first { $0.model === again }?.window)
    try await Task.sleep(for: .milliseconds(300))
    let width = try #require(second.sidebarKeepers[ObjectIdentifier(reopened)]?.width)
    #expect(abs(width - saved) <= 1, "reopened at \(width), saved \(saved)")
    reopened.close()
  }

  /// A later window on the macrospace keeps its own width too, in its record (macs-22,
  /// reviewer-4): `spawnWindow` gives it a keeper, as `adoptFrame` gives the first.
  @Test func aLaterWindowsWidthLandsInItsRecord() async throws {
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.validate = { .success($0) }
    manager.settings = MacroSpaceSettings(
      defaults: UserDefaults(suiteName: "fx-macroscope-test-\(UUID().uuidString)")!)
    manager.installRealSpawn()
    manager.makeQuiet()
    let model = manager.openAnonymousMacroSpace()
    let part = model.addWindow()
    manager.spawnWindow(model: model, part: part, isKey: false)
    let window = try #require(manager.entries.first { $0.macroWindow === part }?.window)
    try await Task.sleep(for: .milliseconds(300))
    let keeper = try #require(manager.sidebarKeepers[ObjectIdentifier(window)], "a keeper of its own")
    let split = try #require(keeper.splitView)
    let index = try #require(SidebarWidthKeeper.keptIndex(in: split))
    split.setPosition(SidebarWidthKeeper.listStart(in: split) + 321, ofDividerAt: index)
    try await Task.sleep(for: .milliseconds(200))
    let width = try #require(part.navigationWidth)
    #expect(abs(width - 321) <= 1)
    #expect(model.within(part) { model.windowRecord.navigationWidth } == width)
    for entry in manager.entries { entry.window?.close() }
  }
}
