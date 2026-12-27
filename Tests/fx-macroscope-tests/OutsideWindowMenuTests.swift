import AppKit
import MacsTestSupport
import Testing

@testable import fx_macroscope
import MacsModel

/// Window › Scratch Macrospace against real windows (the tour's finding 47): the scratch
/// window leaves AppKit's window list, and the item is ticked only while it is main.
/// Outside: it needs real NSWindows, never shown.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideWindowMenuTests {
  let manager: WindowManager
  let scratch: ScratchDir
  let root: URL

  init() throws {
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.validate = { .success($0) }
    manager.settings = MacroSpaceSettings(defaults: UserDefaults(suiteName: "wm-menu-\(UUID())")!)
    // Each model gets a real window, made but never put on screen.
    manager.spawn = { [weak manager] model, _ in
      let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled],
        backing: .buffered, defer: true)
      window.isReleasedWhenClosed = false
      manager?.register(model: model, window: window)
    }
    let scratch = try ScratchDir()
    try scratch.dir("ms/.macrospace")
    try Data("format = \"fx-macrospace-config\"\nversion = 2\n".utf8)
      .write(to: scratch.url.appendingPathComponent("ms/.macrospace/config.toml"))
    manager.scratchFolder = scratch.url.appendingPathComponent("state/scratch")
    self.manager = manager
    self.scratch = scratch
    root = scratch.url.appendingPathComponent("ms").standardizedFileURL.resolvingSymlinksInPath()
  }

  private func window(_ model: AppModel) -> NSWindow? {
    manager.entries.first { $0.model === model }?.window
  }

  @Test func theScratchWindowLeavesAppKitsWindowListAndAnotherStays() throws {
    let other = try #require(manager.openMacroSpace(at: root))
    let model = try #require(manager.openScratchMacroSpace())
    #expect(model !== other)
    #expect(window(model)?.isExcludedFromWindowsMenu == true)
    #expect(window(other)?.isExcludedFromWindowsMenu == false)
  }

  @Test func scratchMacrospaceIsTickedOnlyWhileTheScratchWindowIsMain() throws {
    let other = try #require(manager.openMacroSpace(at: root))
    let model = try #require(manager.openScratchMacroSpace())
    let owner = WindowMenuOwner(manager: manager)
    owner.mainWindow = { self.window(model) }
    #expect(owner.validateMenuItem(owner.scratchItem))
    #expect(owner.scratchItem.state == .on)
    owner.mainWindow = { self.window(other) }
    _ = owner.validateMenuItem(owner.scratchItem)
    #expect(owner.scratchItem.state == .off)
    owner.mainWindow = { nil }
    _ = owner.validateMenuItem(owner.scratchItem)
    #expect(owner.scratchItem.state == .off)
  }
}
