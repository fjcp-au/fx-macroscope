import AppKit
import MacsModel
import MacsSharedCore
import Testing

@testable import fx_macroscope

/// The View menu's structure and titles (macs-12, fx-agents-arch's
/// `docs/2026-12-06-menus-redesign-design.md`): one flat menu, a divider between its groups,
/// then a divider over AppKit's Enter Full Screen. A panel's item says Show or Hide; a mode or
/// an option is ticked; today's keys stay on their items.
@MainActor
struct ViewMenuTests {
  /// The owner holds its manager weakly: the test keeps it.
  let manager = WindowManager(
    notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))

  /// A window with a macrospace, registered with no window: the menus' key model.
  private func model() -> AppModel {
    let model = manager.makeModel()
    model.openTestMacrospace("/tmp/view-menu-\(UUID())", microspaces: [])
    manager.register(model: model, window: nil)
    return model
  }

  /// The menu as text: a title per item, "-" for a separator.
  private func shape(_ menu: NSMenu) -> [String] {
    menu.items.map { $0.isSeparatorItem ? "-" : $0.title }
  }

  /// The item titled `title`, anywhere in `menu`.
  private func item(_ menu: NSMenu, _ title: String) throws -> NSMenuItem {
    try #require(menu.everyItem.first { $0.title == title }, "\(title)")
  }

  /// The items that run a command: AppKit gives a submenu's item `submenuAction:`, so an action alone doesn't tell them apart.
  private func commandItems(_ menu: NSMenu) -> [NSMenuItem] {
    menu.everyItem.filter { $0.action != nil && $0.submenu == nil }
  }

  @Test func theViewMenuHoldsItsGroupsFlatThenADivider() {
    let owner = ViewMenuOwner(manager: manager)
    #expect(
      shape(owner.menu) == [
        "Hide Favourites", "-",
        "Hide Navigation", "Hide Services", "Visible Items", "-",
        "Tab View", "Column View", "-",
        "Split Right", "Split Down", "Close Leaf", "Reset Layout", "-",
        "Viewer", "Open in Viewer", "Editor", "Open in Editor", "-",
        "Hide Conversation", "-",
        "Formatted Transcript", "Plain Text Transcript", "-",
        "Wrap Lines", "-",
      ])
    let submenus = owner.menu.items.filter { $0.submenu != nil }.map(\.title)
    #expect(submenus == ["Visible Items", "Split Right", "Split Down"])
  }

  @Test func splitSubmenusFillWhenOpenedAndCloseLeafNeedsAnItem() throws {
    let model = model()
    let owner = ViewMenuOwner(manager: manager)
    let right = try #require(owner.menu.items.first { $0.title == "Split Right" }?.submenu)
    #expect(right.items.isEmpty, "filled when it opens")
    let leaf = try item(owner.menu, "Close Leaf")
    #expect(!owner.validateMenuItem(leaf), "no item is selected")
    #expect(model.activeLeafAnchor == nil)
  }

  /// With an item selected each Split submenu lists the choices on opening, each carrying its axis
  /// and content, and Close Leaf follows `canCloseLeaf`.
  @Test func splitSubmenusListTheChoicesForAnItem() throws {
    let model = model()
    model.selectMacromail()
    let owner = ViewMenuOwner(manager: manager)
    let anchor = try #require(model.activeLeafAnchor)
    let titles = model.splitChoices.map { RowColumnLook.title(of: $0, in: model) }
    #expect(!titles.isEmpty)
    for (name, axis) in [("Split Right", ContentTree.Axis.row), ("Split Down", .column)] {
      let submenu = try #require(owner.menu.items.first { $0.title == name }?.submenu)
      owner.menuNeedsUpdate(submenu)
      #expect(submenu.items.map(\.title) == titles, "\(name)")
      let requests = submenu.items.compactMap { $0.representedObject as? RowColumnMenuView.SplitRequest }
      #expect(requests.count == titles.count && requests.allSatisfy { $0.axis == axis }, "\(name)")
      #expect(requests.map(\.content) == model.splitChoices, "\(name)")
    }
    let leaf = try item(owner.menu, "Close Leaf")
    #expect(owner.validateMenuItem(leaf) == model.canCloseLeaf(holding: anchor))
    model.splitLeaf(holding: .conversation, along: .row, showing: .toolCalls)
    model.showInTree(.toolCalls)
    let toolCalls = try #require(model.activeLeafAnchor)
    #expect(toolCalls == .toolCalls)
    #expect(model.canCloseLeaf(holding: toolCalls))
    #expect(owner.validateMenuItem(leaf))
  }

  @Test func visibleItemsHoldsTheFiltersThenHiddenFiles() throws {
    let owner = ViewMenuOwner(manager: manager)
    let visible = try #require(owner.menu.items.first { $0.title == "Visible Items" }?.submenu)
    #expect(
      shape(visible) == [
        "Selected", "Attention", "Active", "All Agents", "All Files", "-",
        "Show Hidden Files",
        "Show Idle Agents",
      ])
  }

  /// Viewer and Editor each have their ⌥ alternate, Open in Viewer and Open in Editor.
  @Test func viewerAndEditorHaveTheirOptionAlternates() throws {
    let owner = ViewMenuOwner(manager: manager)
    for (plain, open) in [("Viewer", "Open in Viewer"), ("Editor", "Open in Editor")] {
      let plainItem = try item(owner.menu, plain)
      let openItem = try item(owner.menu, open)
      #expect(!plainItem.isAlternate && openItem.isAlternate, "\(open)")
      #expect(openItem.keyEquivalentModifierMask == .option, "\(open)")
      #expect(ViewMenuOwner.fileKind(of: plainItem) == ViewMenuOwner.fileKind(of: openItem))
    }
  }

  @Test func todaysKeysStayOnTheirItems() {
    let owner = ViewMenuOwner(manager: manager)
    let command: NSEvent.ModifierFlags = .command
    let expected: [String: (String, NSEvent.ModifierFlags)] = [
      "Hide Favourites": ("", []),
      "Hide Navigation": ("s", [.control, .command]),
      "Hide Services": ("", []),
      "Selected": ("0", command), "Active": ("2", command),
      "All Agents": ("3", command), "All Files": ("4", command),
      "Attention": ("1", command),
      // ⇧⌘., spelt by what it types (034812, macs-2).
      "Show Hidden Files": (">", command),
      "Show Idle Agents": ("i", [.command, .shift]),
      "Tab View": ("", []), "Column View": ("", []), "Close Leaf": ("", []), "Reset Layout": ("", []), "Wrap Lines": ("", []),
      "Viewer": ("", []), "Editor": ("", []),
      "Open in Viewer": ("", []), "Open in Editor": ("", []),
      "Hide Conversation": ("", []),
      "Formatted Transcript": ("1", [.command, .option]),
      "Plain Text Transcript": ("2", [.command, .option]),
    ]
    let items = commandItems(owner.menu)
    #expect(Set(items.map(\.title)) == Set(expected.keys))
    for item in items {
      guard let want = expected[item.title] else { continue }
      #expect(item.keyEquivalent == want.0, "\(item.title)")
      if !want.0.isEmpty {
        #expect(item.keyEquivalentModifierMask == want.1, "\(item.title)")
      }
    }
  }

  @Test func everyItemIsAimedAtTheOwner() {
    let owner = ViewMenuOwner(manager: manager)
    let items = commandItems(owner.menu)
    #expect(!items.isEmpty)
    #expect(items.allSatisfy { $0.target === owner })
  }

  /// Panels say Show or Hide by whether they are shown now, as Finder's do.
  @Test func aPanelsTitleSaysShowOrHide() {
    #expect(ViewMenuOwner.favouritesTitle(hidden: false) == "Hide Favourites")
    #expect(ViewMenuOwner.favouritesTitle(hidden: true) == "Show Favourites")
    #expect(ViewMenuOwner.navigationTitle(hidden: false) == "Hide Navigation")
    #expect(ViewMenuOwner.navigationTitle(hidden: true) == "Show Navigation")
    #expect(ViewMenuOwner.servicesTitle(shown: true) == "Hide Services")
    #expect(ViewMenuOwner.servicesTitle(shown: false) == "Show Services")
    #expect(ViewMenuOwner.hiddenFilesTitle(shown: true) == "Hide Hidden Files")
    #expect(ViewMenuOwner.hiddenFilesTitle(shown: false) == "Show Hidden Files")
    #expect(FileSessionLayout.menuTitle(shown: true) == "Hide Conversation")
    #expect(FileSessionLayout.menuTitle(shown: false) == "Show Conversation")
  }

  /// Services and Hidden Files flip their titles with the window, never a tick; off with no
  /// macrospace.
  @Test func servicesAndHiddenFilesFlipTheirTitles() throws {
    let owner = ViewMenuOwner(manager: manager)
    let services = try item(owner.menu, "Hide Services")
    let hidden = try item(owner.menu, "Show Hidden Files")
    #expect(!owner.validateMenuItem(services) && !owner.validateMenuItem(hidden))
    let model = model()
    #expect(owner.validateMenuItem(services) && services.title == "Hide Services")
    owner.toggleServices(services)
    #expect(!model.macroWindow.showsServices)
    #expect(owner.validateMenuItem(services) && services.title == "Show Services")
    #expect(owner.validateMenuItem(hidden) && hidden.title == "Show Hidden Files")
    owner.toggleHiddenFiles(hidden)
    #expect(model.macroWindow.showsHiddenFiles)
    #expect(owner.validateMenuItem(hidden) && hidden.title == "Hide Hidden Files")
    #expect(services.state == .off && hidden.state == .off, "titles, not ticks")
  }

  /// With nothing on screen the content and conversation items are there, disabled and
  /// unticked; the panels' toggles are off with no macrospace window key.
  @Test func withNothingShownTheItemsAreOff() throws {
    let owner = ViewMenuOwner(manager: manager)
    for title in [
      "Hide Favourites", "Hide Navigation", "Tab View", "Column View", "Wrap Lines",
      "Viewer", "Editor", "Open in Viewer", "Open in Editor",
      "Hide Conversation", "Formatted Transcript", "Plain Text Transcript",
    ] {
      let found = try item(owner.menu, title)
      #expect(!owner.validateMenuItem(found), "\(title)")
      #expect(found.state == .off, "\(title)")
    }
  }
}

extension NSMenu {
  /// Every item of the menu and of its submenus, depth first.
  var everyItem: [NSMenuItem] {
    items.flatMap { [$0] + ($0.submenu?.everyItem ?? []) }
  }
}
