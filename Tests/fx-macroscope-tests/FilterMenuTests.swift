import AppKit
import MacsModel
import MacsSharedCore
import Testing

@testable import fx_macroscope

/// The agent filter's menus (macs-8, item 034051): View › Visible Items (Filter
/// until item 140632), with ⌘0 to ⌘4 and Show or Hide Hidden Files on ⌘⇧., and the title
/// bar's overflow menu (`filterMenuItem`), the filters ticked and the toggles' titles set
/// from the key window's model, and off with no macrospace. Show or Hide Services (item
/// 133730) precedes Visible Items in Navigation and follows Hidden Files in the overflow.
@MainActor
struct FilterMenuTests {
  /// The owner holds its manager weakly: the test keeps it.
  let manager = WindowManager(
    notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))

  /// A window with a macrospace, registered with no window: the menus' key model.
  private func model() -> AppModel {
    let model = manager.makeModel()
    model.openTestMacrospace("/tmp/filter-menu-\(UUID())", microspaces: [])
    manager.register(model: model, window: nil)
    return model
  }

  /// The menu as text: a title per item, "-" for a separator.
  private func shape(_ items: [NSMenuItem]) -> [String] {
    items.map { $0.isSeparatorItem ? "-" : $0.title }
  }

  private let expected = [
    "Selected", "Attention", "Active", "All Agents", "All Files", "-",
    ViewMenuOwner.hiddenFilesTitle(shown: false), ViewMenuOwner.idleAgentsTitle(shown: false),
  ]

  private func filterItems(_ owner: ViewMenuOwner) throws -> [NSMenuItem] {
    try #require(
      owner.menu.items.first { $0.title == ViewMenuOwner.visibleItemsTitle }?.submenu
    ).items
  }

  @Test func viewFilterHoldsTheFiltersOnTheirKeysThenHiddenFiles() throws {
    let owner = ViewMenuOwner(manager: manager)
    let items = try filterItems(owner)
    #expect(shape(items) == expected)
    #expect(items.prefix(5).map(\.keyEquivalent) == ["0", "1", "2", "3", "4"])
    #expect(items.prefix(5).allSatisfy { $0.keyEquivalentModifierMask == .command })
    // ⇧⌘. is spelt by what it types, ">" with ⌘ alone in the mask (034812).
    #expect(items[6].keyEquivalent == ">" && items[6].keyEquivalentModifierMask == .command)
    // Show Idle Agents is ⇧⌘I (003050).
    #expect(items[7].keyEquivalent == "i")
    #expect(items[7].keyEquivalentModifierMask == [.command, .shift])
    #expect(items.filter { !$0.isSeparatorItem }.allSatisfy { $0.target === owner })
  }

  @Test func viewFilterIsOffWithNoMacrospace() throws {
    let owner = ViewMenuOwner(manager: manager)
    for item in try filterItems(owner) where !item.isSeparatorItem {
      #expect(!owner.validateMenuItem(item))
      #expect(item.state == .off)
    }
  }

  @Test func viewFiltersCheckmarksFollowTheModelAndAChoiceSetsIt() throws {
    let model = model()
    let owner = ViewMenuOwner(manager: manager)
    let items = try filterItems(owner)
    let filters = Array(items.prefix(5))
    let hidden = items[6]
    model.setAgentFilter(.active)
    #expect(filters.allSatisfy { owner.validateMenuItem($0) })
    #expect(filters.map(\.state) == [.off, .off, .on, .off, .off])
    #expect(owner.validateMenuItem(hidden) && hidden.title == "Show Hidden Files")
    owner.showAgentFilter(filters[3])
    #expect(model.macroWindow.agentFilter == .all)
    owner.showAgentFilter(filters[4])
    #expect(model.macroWindow.agentFilter == .allFiles)
    owner.showAgentFilter(filters[1])
    #expect(model.macroWindow.agentFilter == .attention)
    for item in filters { _ = owner.validateMenuItem(item) }
    #expect(filters.map(\.state) == [.off, .on, .off, .off, .off])
    owner.toggleHiddenFiles(hidden)
    #expect(model.macroWindow.showsHiddenFiles)
    _ = owner.validateMenuItem(hidden)
    #expect(hidden.title == "Hide Hidden Files" && hidden.state == .off)
    let idle = items[7]
    #expect(owner.validateMenuItem(idle) && idle.title == "Show Idle Agents")
    owner.toggleIdleAgents(idle)
    #expect(model.macroWindow.showsIdleAgents)
    _ = owner.validateMenuItem(idle)
    #expect(idle.title == "Hide Idle Agents")
  }

  /// D5: when the window is too narrow, the filter's item overflows as a Visible Items
  /// submenu, with no keys (View › Visible Items has them), aimed at the
  /// toolbar.
  @Test func theToolbarsOverflowItemIsTheFilterMenu() throws {
    let model = model()
    let toolbar = MainWindowToolbar(model: model)
    let item = try #require(
      toolbar.toolbar(
        NSToolbar(identifier: "test"), itemForItemIdentifier: MainWindowToolbar.listBar,
        willBeInsertedIntoToolbar: true))
    let form = try #require(item.menuFormRepresentation)
    #expect(form.title == ViewMenuOwner.visibleItemsTitle)
    #expect(item.label == ViewMenuOwner.visibleItemsTitle)
    let items = try #require(form.submenu).items
    #expect(shape(items) == expected + [ViewMenuOwner.servicesTitle(shown: true)])
    #expect(
      items.filter { !$0.isSeparatorItem }.allSatisfy {
        $0.target === toolbar && $0.keyEquivalent.isEmpty
      })
  }

  @Test func theOverflowsCheckmarksFollowTheModelAndAChoiceSetsIt() throws {
    let model = model()
    let toolbar = MainWindowToolbar(model: model)
    let items = try #require(toolbar.filterMenuItem().submenu).items
    let filters = Array(items.prefix(5))
    let hidden = items[6]
    model.setAgentFilter(.active)
    #expect(filters.allSatisfy { toolbar.validateMenuItem($0) })
    #expect(filters.map(\.state) == [.off, .off, .on, .off, .off])
    #expect(toolbar.validateMenuItem(hidden) && hidden.title == "Show Hidden Files")
    toolbar.chooseAgentFilter(filters[4])
    #expect(model.macroWindow.agentFilter == .allFiles)
    for item in filters { _ = toolbar.validateMenuItem(item) }
    #expect(filters.map(\.state) == [.off, .off, .off, .off, .on])
    toolbar.toggleHiddenFiles(hidden)
    #expect(model.macroWindow.showsHiddenFiles)
    _ = toolbar.validateMenuItem(hidden)
    #expect(hidden.title == "Hide Hidden Files")
    let idle = items[7]
    #expect(toolbar.validateMenuItem(idle) && idle.title == "Show Idle Agents")
    toolbar.toggleIdleAgents(idle)
    #expect(model.macroWindow.showsIdleAgents)
    _ = toolbar.validateMenuItem(idle)
    #expect(idle.title == "Hide Idle Agents")
    let services = items[8]
    #expect(toolbar.validateMenuItem(services) && services.title == "Hide Services")
    toolbar.toggleServices(services)
    #expect(!model.macroWindow.showsServices)
    _ = toolbar.validateMenuItem(services)
    #expect(services.title == "Show Services" && services.state == .off)
  }

  /// Show or Hide Services sits just before Visible Items in the View menu, its title from the
  /// model, off with no macrospace, and a choice flips it (item 133730).
  @Test func viewShowServicesFollowsTheModelAndAChoiceFlipsIt() throws {
    let owner = ViewMenuOwner(manager: manager)
    let items = owner.menu.items
    let titles = items.map(\.title)
    let filter = try #require(titles.firstIndex(of: ViewMenuOwner.visibleItemsTitle))
    let services = items[filter - 1]
    #expect(services.action == #selector(ViewMenuOwner.toggleServices(_:)))
    #expect(services.target === owner && services.keyEquivalent.isEmpty)
    #expect(!owner.validateMenuItem(services))
    let model = model()
    #expect(owner.validateMenuItem(services) && services.title == "Hide Services")
    owner.toggleServices(services)
    #expect(!model.macroWindow.showsServices)
    _ = owner.validateMenuItem(services)
    #expect(services.title == "Show Services")
    owner.toggleServices(services)
    #expect(model.macroWindow.showsServices)
  }

  @Test func theOverflowIsOffWithNoMacrospace() throws {
    let toolbar = MainWindowToolbar(model: manager.makeModel())
    for item in try #require(toolbar.filterMenuItem().submenu).items where !item.isSeparatorItem {
      #expect(!toolbar.validateMenuItem(item))
    }
  }
}
