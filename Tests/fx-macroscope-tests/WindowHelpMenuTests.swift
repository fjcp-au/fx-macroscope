import AppKit
import Testing

@testable import fx_macroscope
import MacsModel

/// The Window menu's Scratch Macrospace item heading AppKit's window list (the tour's
/// finding 47), and the Help menu's items (finding 48). AppKit's window items are stood in
/// for by items with its action, `makeKeyAndOrderFront:`, as it adds them.
@MainActor
struct WindowHelpMenuTests {
  /// The owner holds its manager weakly: the test keeps it.
  let manager = WindowManager(
    notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
  let owner: WindowMenuOwner

  init() { owner = WindowMenuOwner(manager: manager) }

  private func windowMenu() throws -> NSMenu {
    let bar = MainMenu.build(file: NSMenu(title: "File"), scratch: owner.scratchItem)
    return try #require(bar.items.first { $0.title == "Window" }?.submenu)
  }

  /// The menu as text: a title per item, "-" for a separator.
  private func shape(_ menu: NSMenu) -> [String] {
    menu.items.map { $0.isSeparatorItem ? "-" : $0.title }
  }

  /// What AppKit does as the first window opens: its separator, then the window's item.
  @discardableResult
  private func appKitLists(_ title: String, in menu: NSMenu, first: Bool) -> NSMenuItem? {
    let separator = first ? NSMenuItem.separator() : nil
    if let separator { menu.addItem(separator) }
    menu.addItem(
      NSMenuItem(
        title: title, action: #selector(NSWindow.makeKeyAndOrderFront(_:)), keyEquivalent: ""))
    return separator
  }

  /// What AppKit does as the last window closes: its items and its own separator go.
  private func appKitClearsItsList(in menu: NSMenu, separator: NSMenuItem) {
    let action = #selector(NSWindow.makeKeyAndOrderFront(_:))
    for item in menu.items.reversed() where item.action == action { menu.removeItem(item) }
    menu.removeItem(separator)
  }

  @Test func noWindowsThenOneThenNoneLeaveOneSeparatorAboveTheItem() throws {
    let menu = try windowMenu()
    let head = ["Minimize", "Zoom", "-", "Bring All to Front", "-"]
    #expect(shape(menu) == head + [WindowMenuOwner.scratchTitle])
    let separator = try #require(appKitLists("FXAgents", in: menu, first: true))
    owner.menuNeedsUpdate(menu)
    // Ours goes, and the item moves under AppKit's separator, before its first window.
    #expect(shape(menu) == head + [WindowMenuOwner.scratchTitle, "FXAgents"])
    appKitLists("FXAgents — fx-macroscope", in: menu, first: false)
    owner.menuNeedsUpdate(menu)
    #expect(
      shape(menu) == head + [WindowMenuOwner.scratchTitle, "FXAgents", "FXAgents — fx-macroscope"])
    appKitClearsItsList(in: menu, separator: separator)
    owner.menuNeedsUpdate(menu)
    #expect(shape(menu) == head + [WindowMenuOwner.scratchTitle])
  }

  /// Show Next Tab and Show Previous Tab sit after Zoom (umacs-4), the scratch item still
  /// below Bring All to Front.
  @Test func theTabItemsFollowZoom() throws {
    let view = ViewMenuOwner(manager: manager)
    let bar = MainMenu.build(
      file: NSMenu(title: "File"), tabs: view.windowTabItems, scratch: owner.scratchItem)
    let menu = try #require(bar.items.first { $0.title == "Window" }?.submenu)
    #expect(
      shape(menu) == [
        "Minimize", "Zoom", "-", "Show Next Tab", "Show Previous Tab", "-", "Bring All to Front",
        "-", WindowMenuOwner.scratchTitle,
      ])
    let next = try #require(menu.items.first { $0.title == "Show Next Tab" })
    #expect(next.target === view && next.keyEquivalent == "}")
  }

  @Test func theItemHasItsIconAndIsDisabledWithNoScratchFolder() {
    #expect(owner.scratchItem.image != nil)
    #expect(!owner.validateMenuItem(owner.scratchItem))
  }

  @Test func theHelpMenuHasHelpThenReleaseNotes() throws {
    let bar = MainMenu.build(file: NSMenu(title: "File"))
    let help = try #require(bar.items.last?.submenu)
    #expect(help.title == "Help")
    #expect(help.items.map(\.title) == [HelpMenuOwner.helpTitle, HelpMenuOwner.releaseNotesTitle])
    // No keys: ⌘? stays with macOS's menu search.
    #expect(help.items.allSatisfy { $0.keyEquivalent.isEmpty && $0.target != nil })
  }

  @Test func eachHelpItemOpensItsPageThroughTheOpener() {
    var opened: [URL] = []
    let owner = HelpMenuOwner(open: { opened.append($0) }, version: "1.2.3")
    owner.showHelp(nil)
    owner.showReleaseNotes(nil)
    #expect(
      opened.map(\.absoluteString) == [
        "https://github.com/fjcp-au/fx-macroscope/blob/main/docs/functional-design.md",
        "https://github.com/fjcp-au/fx-macroscope/releases/tag/v1.2.3",
      ])
  }

  @Test func releaseNotesWithoutAVersionOpenTheReleasesPage() {
    var opened: [URL] = []
    let owner = HelpMenuOwner(open: { opened.append($0) }, version: nil)
    owner.showReleaseNotes(nil)
    #expect(opened.map(\.absoluteString) == ["https://github.com/fjcp-au/fx-macroscope/releases"])
  }
}
