import AppKit
import Testing

@testable import fx_macroscope
import MacsModel

/// The menu bar the app builds once at launch: the standard menus in the standard order,
/// with the File menu the owner's own (so its items keep their target and validation).
@MainActor
struct SmokeTests {
  @Test func theMenuBarIsBuiltOnceWithTheOwnersFileMenu() {
    let owner = FileMenuOwner(
      manager: WindowManager(
        notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil)))
    let bar = MainMenu.build(file: owner.menu)
    #expect(bar.items.map(\.title) == [MainMenu.appName, "File", "Edit", "Window", "Help"])
    #expect(bar.items[1].submenu === owner.menu)
    let edit = bar.items[2].submenu?.items.map(\.title) ?? []
    #expect(edit.contains("Copy") && edit.contains("Paste"), "copy and paste need the Edit menu")
    let quit = bar.items[0].submenu?.items.last
    #expect(quit?.action == #selector(NSApplication.terminate(_:)))
    #expect(quit?.keyEquivalent == "q")
  }

  @Test func theWindowMenuAlwaysOffersTheScratchMacrospace() {
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    let owner = WindowMenuOwner(manager: manager)
    let bar = MainMenu.build(file: NSMenu(title: "File"), scratch: owner.scratchItem)
    let window = bar.items.first { $0.title == "Window" }?.submenu
    // Last, below Bring All to Front, where AppKit's window list starts (finding 47).
    let titles = window?.items.filter { !$0.isSeparatorItem }.map(\.title) ?? []
    #expect(titles == ["Minimize", "Zoom", "Bring All to Front", WindowMenuOwner.scratchTitle])
    #expect(window?.delegate === owner)
    #expect(owner.scratchItem.image != nil)
    // Enabled once the manager has a scratch folder, as it does from launch.
    #expect(!owner.validateMenuItem(owner.scratchItem))
    manager.scratchFolder = FileManager.default.temporaryDirectory
    #expect(owner.validateMenuItem(owner.scratchItem))
  }
}
