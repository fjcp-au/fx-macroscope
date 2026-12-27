import AppKit
import Foundation
import MacsModel
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// The menu items' symbols (062014, `docs/designs/menu-item-icons.md`): every one resolves,
/// every action the table names is on the menu bar, an action on a row's menu and the menu
/// bar has the same symbol in both, and an item AppKit draws an icon for keeps it.
/// `OutsideMenuSymbolsSnapshotTests` draws them for the check by eye.
@MainActor
struct MenuSymbolsTests {
  /// The owners hold their manager weakly: the test keeps it.
  let manager = WindowManager(
    notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))

  /// The menu bar as the app builds it.
  static func bar(_ manager: WindowManager) -> NSMenu {
    let view = ViewMenuOwner(manager: manager)
    return MainMenu.build(
      file: FileMenuOwner(manager: manager).menu, view: view.menu, go: view.goMenu,
      agent: AgentMenuOwner(manager: manager).menu, tabs: view.windowTabItems,
      scratch: WindowMenuOwner(manager: manager).scratchItem)
  }

  /// Every item of `menu` and its submenus, separators left out.
  static func items(_ menu: NSMenu) -> [NSMenuItem] {
    menu.items.filter { !$0.isSeparatorItem }.flatMap { [$0] + ($0.submenu.map(items) ?? []) }
  }

  private static func actionName(_ item: NSMenuItem) -> String? {
    item.action.map { NSStringFromSelector($0).replacingOccurrences(of: ":", with: "") }
  }

  @Test func everySymbolResolves() {
    let symbols =
      RowCommand.allCases.compactMap(\.symbol) + Array(MenuSymbols.menuBarOnly.values) + [
        MenuSymbols.removeFavourite, MenuSymbols.visibleItems,
      ]
    for symbol in Set(symbols) {
      #expect(MenuSymbols.image(symbol) != nil, "no SF Symbol named \(symbol)")
    }
  }

  /// A name in the tables that no item has is a typo, or an item that has gone.
  @Test func everyActionInTheTablesIsOnTheMenuBar() {
    let names = Set(Self.items(Self.bar(manager)).compactMap(Self.actionName))
    for name in Array(MenuSymbols.menuBarOnly.keys) + Array(MenuSymbols.menuBarCommands.keys) {
      #expect(names.contains(name), "no menu bar item runs \(name)")
    }
  }

  /// One action, one icon: the menu bar's item and a row's entry for the same command.
  @Test func anActionOnARowsMenuAndTheMenuBarHasOneSymbol() {
    let shared = Self.items(Self.bar(manager)).compactMap { item in
      MenuSymbols.command(of: item).map { (item, $0) }
    }
    #expect(shared.count >= MenuSymbols.menuBarCommands.count)
    for (item, command) in shared {
      let entry = RowMenuEntry(command: command, title: item.title, run: .copy(""))
      #expect(
        MenuSymbols.symbol(for: item) == MenuSymbols.symbol(for: entry),
        "\(item.title): the menu bar and a row differ")
    }
  }

  /// Every item the table gives a symbol to has an image on the built bar.
  @Test func theBuiltBarCarriesTheSymbols() {
    for item in Self.items(Self.bar(manager)) where MenuSymbols.symbol(for: item) != nil {
      #expect(item.image != nil, "\(item.title) has no image")
    }
  }

  /// View › Viewer and Editor are a ticked mode, so they stay plain, their ⌥ alternates
  /// (Open in Viewer, Open in Editor) too, so the swap shows no icon appearing.
  @Test func theViewerAndEditorModeItemsArePlain() throws {
    let modes = Self.items(Self.bar(manager)).filter { ViewMenuOwner.fileKind(of: $0) != nil }
    try #require(modes.count >= 2)
    for item in modes {
      #expect(MenuSymbols.symbol(for: item) == nil && item.image == nil, "\(item.title) has an icon")
    }
  }

  /// Add to Favourites gets a star, Remove from Favourites a struck one.
  @Test func theFavouriteItemsSymbolFollowsItsTitle() {
    #expect(MenuSymbols.favouriteSymbol(title: NavbarView.removeFavouriteTitle) == "star.slash")
    #expect(MenuSymbols.favouriteSymbol(title: "Add to Favourites") == "star")
  }

  /// Open With ▸'s apps draw their own icons, not the submenu's symbol.
  @Test func anOpenWithAppHasNoSymbol() {
    let url = URL(fileURLWithPath: "/ms/notes.md")
    let app = RowMenuEntry(command: .openWith, title: "TextEdit", run: .openWithApp([url], app: nil))
    #expect(MenuSymbols.symbol(for: app) == nil)
  }

  /// Help is the system's to draw (`showHelp:` on macOS 26 and later): the table gives it
  /// nothing, and `decorate` leaves an item AppKit decorates alone, while it sets a plain
  /// one's image.
  @Test func anItemTheSystemDrawsKeepsItsIcon() throws {
    let bar = Self.bar(manager)
    let help = try #require(Self.items(bar).first { $0.title == HelpMenuOwner.helpTitle })
    #expect(MenuSymbols.symbol(for: help) == nil)

    let system = RecordingItem(
      title: HelpMenuOwner.helpTitle, action: #selector(HelpMenuOwner.showHelp(_:)),
      keyEquivalent: "")
    try #require(MenuSymbols.hasSystemImage(system), "AppKit gave Help no icon on this Mac")
    MenuSymbols.decorate(system, symbol: "star")
    #expect(system.imagesSet == 0)

    let plain = RecordingItem(title: "Refresh", action: nil, keyEquivalent: "")
    MenuSymbols.decorate(plain, symbol: "arrow.clockwise")
    #expect(plain.imagesSet == 1 && plain.image != nil)
  }

  /// Counts the images set on it.
  final class RecordingItem: NSMenuItem {
    var imagesSet = 0
    override var image: NSImage? {
      get { super.image }
      set {
        imagesSet += 1
        super.image = newValue
      }
    }
  }
}
