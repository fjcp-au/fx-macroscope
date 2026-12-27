import AppKit
import Foundation
import MacroHarness
import MacsModel
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// The guard for the menus' one rule (tour finding 44; fx-agents-arch's
/// `docs/2026-11-30-macroscope-agent-menus-design.md`, decision 1): every right-click item
/// is also in the menu bar, but for the design's exceptions.
///
/// - **The title test** (the menus redesign, macs-16): every row menu's item has a menu-bar
///   item of the same title, but the design's exceptions (`rowExceptions`).
/// - **In the content** (macs-17): a link's menu, in a transcript or a viewer, and a path bar
///   name's are their rows' plans, so the same rule holds for them.
/// - **The catalogue** (`homes`) lists every right-click item's title, and its menu-bar
///   item's where the design names it otherwise.
/// - **The menu bar** is built as `AppDelegate` builds it; an item counts though hidden (an
///   item shown only in some windows, as Remove from Window).
/// - **The source scan** keeps the catalogue whole: a right-click menu in a new file, or a
///   literal title in a right-click menu that is neither catalogued nor an exception, fails.
/// - **The group order** (fx-agents-arch's `docs/2026-11-30-macroscope-right-click-menus-design.md`,
///   step 7): the menus built from a row's plan (`fillRowMenu`), and the Agent menu, run
///   their groups (`MenuGroup`) in order, a divider between two, with no empty group.
@MainActor
struct RightClickMenuBarGuardTests {
  /// A right-click item's title, and the menu-bar titles that are its home: any one of them
  /// will do (an item titled by what is active, as Close Column or Close Tab). No homes: the
  /// menu bar has an item of the same title (decision 7).
  struct Home {
    let rightClick: String
    let homes: [String]

    init(_ rightClick: String, _ homes: String...) {
      self.rightClick = rightClick
      self.homes = homes.isEmpty ? [rightClick] : homes
    }
  }

  /// Every right-click item but the agent items (`AgentItem`, checked by case) and the
  /// selection's (`SelectionAction`, by title), with its home (the design's table).
  static let homes: [Home] = [
    Home(NavbarView.newAgentHereTitle, "New Agent"),
    Home(SlotHeader.newShellTitle),
    Home(SlotHeader.newUnsandboxedShellTitle),
    Home(NavbarView.newTextFileTitle),
    Home(NavbarView.newFolderTitle),
    Home("New Microspace\u{2026}"),
    Home(NavbarView.addFavouriteTitle, NavbarView.addFavouriteTitle, NavbarView.removeFavouriteTitle),
    Home(NavbarView.removeFavouriteTitle, NavbarView.addFavouriteTitle, NavbarView.removeFavouriteTitle),
    Home("Duplicate"),
    Home("Move to Bin"),
    Home(RevealItems.showInFinderTitle),
    // File › Open With ▸ (macs-6): the apps are the item's own, so the item is the home.
    Home(AppModel.openWithTitle),
    // The rows' Open in Navigation Panel and Open in Content Panel are File's (macs-16), and
    // a shell header's too (macs-23).
    Home(AppModel.openInNavigationPanelTitle),
    Home(ShellCommandLook.openTitle, AppModel.openInContentPanelTitle),
    Home(SlotHeader.showTitle, AppModel.openInContentPanelTitle),
    Home(AppModel.openInContentPanelTitle),
    // File › Open Panel in New Window (102328) is the panel's; the row menu's Open in New
    // Window, one item alone, is an exception (`exceptions`, `rowExceptions`).
    // File › Close Column, or Close Tab (macs-8): what closes a viewer's or a shell's
    // column; a header's Close Other Columns is Close Column's, on each other column.
    Home(SlotHeader.closeShellTitle, AppModel.closeColumnTitle, AppModel.closeTabTitle),
    Home(AppModel.closeColumnTitle, AppModel.closeColumnTitle, AppModel.closeTabTitle),
    Home(AppModel.closeOtherColumnsTitle, AppModel.closeColumnTitle),
    // The pop-out button's title is File's item's (102328).
    Home(SlotHeader.popOutTitle),
    Home(ShellCommandLook.stopTitle),
    Home(ShellCommandLook.copyTitle, "Copy"),
    Home("Remove from Window"),
    Home("Attach Agent"),
    Home("Rename\u{2026}"),
  ]

  /// Literal titles kept to right-click menus (decision 1's exceptions): the Macromail row's
  /// (its pane has the same controls), what is under the pointer (a link, its Open Link a web
  /// or mail address's, and a transcript row), Open in New Window (one item alone, a row's
  /// or a shell header's: File's item opens the whole panel, 102328),
  /// and a lost or orphaned package's repairs (the agent's pane shows the same buttons). The
  /// Pacer's policies and the column chooser are built from data, so have no literal here.
  static let exceptions: Set<String> = [
    "Deliver Now", "Restart", AppModel.openInNewWindowTitle,
    "Copy", "Copy Link", "Open Link", "Copy Summary", "Copy from Here",
    "Look Again", "Looks Like\u{2026}", "Relink to File\u{2026}", "Keep the Relinked Agent",
    "Go to Shell",
  ]

  /// A multiple selection's menu heads with a greyed-out count, and says so when its rows
  /// share no action: labels, not commands (the count's title, interpolated, is skipped).
  static let labels: Set<String> = ["No Common Action"]

  /// The files that hold a right-click menu: a new one is a menu the catalogue hasn't seen.
  /// ItemRowView's is a row column header's Close Column and Close Other Columns (153923).
  static let menuFiles: Set<String> = [
    "AgentPaneBody.swift", "AppModel+LinkMenu.swift", "AppModel+RowMenuPlan.swift", "ColumnDragHandle.swift",
    "FavouritesColumnView.swift", "ItemRowView.swift", "LinkPointer.swift",
    "ListFootView.swift", "ListNavigatorController.swift", "MarkdownDocumentView.swift",
    "RowMenuBuilder.swift", "ShellViews.swift", "StaticTranscriptController.swift", "TranscriptScrollView.swift",
  ]

  /// What marks a file as holding a right-click menu: SwiftUI's, or an AppKit one (popped
  /// up, a row's and its plan, a link's plan, a text view's, or a view's own).
  static let menuMarkers = [
    ".contextMenu {", "popUpContextMenu", "func fillRowMenu(", "func rowMenuPlan(",
    "func linkMenuPlan(",
    "textView(_ view: NSTextView, menu:", "override func menu(for", "func menu(at",
  ]

  /// What starts a right-click menu's code: the menu's own block, and the builders it calls
  /// (a builder's whole declaration is scanned).
  static let blockMarkers = [".contextMenu {"]
  static let builders = [
    "struct MacromailActions", "textView(_ view: NSTextView, menu:", "func menu(at",
    "func fillRowMenu(", "func rowMenuPlan(", "func agentEntries(",
    "func newShellEntries(", "func shellEntries(", "func ownEntries(", "func makingEntries(",
    "func extraEntries(", "func linkMenuPlan(",
  ]

  let manager = WindowManager(
    notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))

  // MARK: The menu bar

  /// The menu bar as `AppDelegate` builds it, with its owners (kept alive by the caller).
  private func bar() -> (NSMenu, [AnyObject]) {
    let file = FileMenuOwner(manager: manager)
    let view = ViewMenuOwner(manager: manager)
    let agent = AgentMenuOwner(manager: manager)
    let window = WindowMenuOwner(manager: manager)
    let bar = MainMenu.build(
      file: file.menu, view: view.menu, go: view.goMenu, agent: agent.menu,
      scratch: window.scratchItem)
    return (bar, [file, view, agent, window])
  }

  /// Every item of `menu` and its submenus, hidden ones and alternates included.
  private func items(of menu: NSMenu) -> [NSMenuItem] {
    menu.items.flatMap { item in [item] + (item.submenu.map(items(of:)) ?? []) }
  }

  /// The menu bar's titles for the title test: File's Add to Favourites retitles itself
  /// Remove from Favourites on a favourite (`favouriteTitle`), so it has both.
  private func sameTitles(of bar: NSMenu) -> Set<String> {
    var titles = Set(items(of: bar).map(\.title))
    if titles.contains(NavbarView.addFavouriteTitle) { titles.insert(NavbarView.removeFavouriteTitle) }
    return titles
  }

  @Test func everyCataloguedRightClickItemHasAMenuBarHome() {
    let (bar, owners) = bar()
    let titles = Set(items(of: bar).map(\.title))
    for home in Self.homes {
      #expect(
        home.homes.contains(where: titles.contains),
        "\(home.rightClick) has no menu-bar item (\(home.homes.joined(separator: " or ")))")
    }
    withExtendedLifetime(owners) {}
  }

  /// The selection's actions, by the titles a right-click on one row or several shows.
  @Test func everySelectionActionHasAMenuBarHome() {
    let (bar, owners) = bar()
    let titles = Set(items(of: bar).map(\.title))
    let catalogue = Dictionary(Self.homes.map { ($0.rightClick, $0.homes) }, uniquingKeysWith: +)
    for action in SelectionAction.allCases {
      for targets in [[SidebarTarget](), [.other]] {
        let title = action.title(for: targets)
        let homes = catalogue[title] ?? [title]
        #expect(
          homes.contains(where: titles.contains),
          "\(action) (\(title)) has no menu-bar item (\(homes.joined(separator: " or ")))")
      }
    }
    withExtendedLifetime(owners) {}
  }

  /// An agent row's items are `AgentItem`s, and the menu bar has each by its one title:
  /// Move to Bin and Archive in the File menu, the rest in the Agent menu (the menus
  /// redesign, macs-15). No exemptions.
  @Test func everyAgentItemIsInTheMenuBar() {
    let (bar, owners) = bar()
    let titles = Set(items(of: bar).map(\.title))
    for item in AgentItem.allCases {
      let title = AppModel.title(of: item)
      #expect(titles.contains(title), "\(item) (\(title)) has no menu-bar item")
    }
    withExtendedLifetime(owners) {}
  }

  // MARK: The title test (the menus redesign, macs-16)

  /// The row commands with no menu-bar item of the same title: the design's exceptions
  /// (Close Shell, Copy Command, Open Link, Copy Link, and Open in New Window since
  /// 102328). The Services
  /// rows' own items are in menus of their own (`MacromailActions`, the Pace items).
  static let rowExceptions: Set<RowCommand> = [
    .closeShell, .copyCommand, .openLink, .copyLink, .openInNewWindow,
  ]

  /// The plan of every kind of row the guard builds: the root, a microspace, folders, a file,
  /// several rows, an agent, its shells, an open file and a file agent.
  static func everyRowsPlan() async throws -> [(name: String, plan: [[RowMenuEntry]])] {
    var plans: [(name: String, plan: [[RowMenuEntry]])] = []
    func add(_ model: AppModel, _ rows: [AppModel.SidebarItem], _ name: String) {
      let plan = model.rowMenuPlan(for: rows.map(model.target(of:)), row: rows.count == 1 ? rows.first : nil)
      plans.append((name, plan))
    }
    let (model, scratch) = try await RowMenuPlanTests.diskModel()
    defer { _ = scratch }
    func row(_ key: String) throws -> AppModel.SidebarItem {
      try #require(model.sidebarItems.first { $0.id == AnyHashable(key) }, "\(key)")
    }
    add(model, [AppModel.SidebarItem(kind: .root, depth: 0, id: AnyHashable(MacroSpaceTree.rootKey))], "the root")
    for key in ["a", "docs", "a/src", "a/README.md"] { add(model, [try row(key)], key) }
    add(model, [try row("docs"), try row("a/README.md")], "two rows")
    add(model, [try row("a"), try row("docs")], "a microspace and a folder")
    // Links (macs-22): to a file, and to a folder, as maha's nodes give them.
    model.offersViewers = true
    model.offersEditors = true
    let root = try #require(model.macrospace?.root)
    func link(_ name: String, to key: String, folder: Bool) -> AppModel.SidebarItem {
      let to = NavLink(
        to: root.appendingPathComponent(key).path, key: folder ? key : "file:" + key, folder: folder)
      let file = AppModel.SidebarFile(
        key: "a/" + name, name: name, url: root.appendingPathComponent("a/" + name), opens: false, link: to)
      return AppModel.SidebarItem(kind: .file(file), depth: 1, id: AnyHashable("a/" + name))
    }
    add(model, [link("to-readme.md", to: "a/README.md", folder: false)], "a link to a file")
    add(model, [link("to-docs", to: "docs", folder: true)], "a link to a folder")

    let (agentModel, id) = try RowMenuPlanTests.liveAgent()
    add(agentModel, [AppModel.SidebarItem(kind: .session(id), depth: 0, id: "agent")], "an agent")
    for name in ["1", "2", "!"] {
      let shell = AppModel.SidebarItem(kind: .shell(ShellPlace(owner: id, name: name)), depth: 1, id: name)
      add(agentModel, [shell], "shell \(name)")
    }

    let (fileModel, viewer) = try await RowMenuPlanTests.fileAgent()
    add(fileModel, [AppModel.SidebarItem(kind: .viewer(viewer.id), depth: 0, id: "file")], "an open file")
    let place = AppModel.FileAgentPlace(
      fileKey: "docs/plan.md", microspaceID: viewer.microspaceID, path: viewer.path,
      url: viewer.fileURL, viewer: viewer.id, conversation: nil)
    add(fileModel, [AppModel.SidebarItem(kind: .fileAgent(place), depth: 1, id: "file agent")], "a file agent")
    return plans
  }

  /// Every row menu's item has a menu-bar item of the same title (the design's one list),
  /// but the exceptions; and an exception has none, so the list of them is exact.
  @Test func everyRowMenuItemHasAMenuBarItemOfTheSameTitle() async throws {
    let (bar, owners) = bar()
    let titles = sameTitles(of: bar)
    let plans = try await Self.everyRowsPlan()
    var seen = Set<RowCommand>()
    for (name, plan) in plans {
      for entry in plan.joined() {
        seen.insert(entry.command)
        let exception = Self.rowExceptions.contains(entry.command)
        let found = titles.contains(entry.title)
        #expect(
          found != exception,
          "\(name): \(entry.title) \(exception ? "is an exception, but" : "has no") menu-bar item of the same title")
      }
    }
    #expect(seen.count > 10, "the guard's rows show most commands: \(seen)")
    withExtendedLifetime(owners) {}
  }

  /// Right-click in the content (macs-17): a link's menu (`linkMenuPlan`, the transcript's and
  /// the viewer's) and each path bar name's (`fillPathMenu`) hold only items with a
  /// menu-bar item of the same title, but Open Link and Copy Link.
  @Test func everyContentMenuItemHasAMenuBarItemOfTheSameTitle() async throws {
    let (bar, owners) = bar()
    let titles = sameTitles(of: bar)
    let (model, scratch) = try await RowMenuPlanTests.diskModel()
    defer { _ = scratch }
    let root = scratch.url.appendingPathComponent("ms").standardizedFileURL
    // A harness over a fake connection, and viewers: a column can show the macrospace's
    // files, so a file's link offers Open in Content Panel.
    model.makeHarness = { root in
      WindowHarness(root: root) { _, deliver in WindowHarnessTests.FakeConnection(deliver: deliver) }
    }
    model.harnessRootChanged(to: root)
    model.offersViewers = true
    try scratch.file("elsewhere.md")
    let elsewhere = scratch.url.appendingPathComponent("elsewhere.md").standardizedFileURL
    var links: [(name: String, plan: [[RowMenuEntry]])] = [
      ("the root", model.linkMenuPlan(to: root, copyText: "ms")),
      ("a file outside the window", model.linkMenuPlan(to: elsewhere, copyText: elsewhere.path)),
      ("an anchor", model.linkMenuPlan(to: nil, copyText: "#part")),
    ]
    for path in ["a", "docs", "a/src", "a/README.md", "a/gone.md"] {
      links.append((path, model.linkMenuPlan(to: root.appendingPathComponent(path), copyText: path)))
    }
    for address in ["https://example.com", "mailto:someone@example.com"] {
      links.append((address, model.linkMenuPlan(to: URL(string: address), copyText: address)))
    }
    var seen = Set<RowCommand>()
    for (name, plan) in links {
      for entry in plan.joined() {
        seen.insert(entry.command)
        let exception = Self.rowExceptions.contains(entry.command)
        #expect(
          titles.contains(entry.title) != exception,
          "a link to \(name): \(entry.title) \(exception ? "is an exception, but" : "has no") menu-bar item of the same title")
      }
    }
    let expected: Set<RowCommand> = [
      .openLink, .copyLink, .openInContentPanel, .openInNavigationPanel, .showInFinder, .openWith,
    ]
    #expect(seen.isSuperset(of: expected), "the links show \(expected.subtracting(seen)) nowhere")

    let list = ListNavigatorController(model: model, manager: manager)
    model.selectTreeRow("a/README.md")
    let parts = model.listPath
    #expect(parts.count > 1, "the path bar names the root and the folders above")
    for part in parts {
      let menu = NSMenu()
      list.fillPathMenu(menu, part)
      let shown = menu.items.filter { !$0.isSeparatorItem && !$0.isHidden }
      #expect(!shown.isEmpty, "\(part.key)")
      // The path bar draws a row's menu, so a row's exception (Open in New Window) is one here.
      for item in shown where !titles.contains(item.title) && !Self.exceptions.contains(item.title) {
        Issue.record("the path bar's \(part.key): \(item.title) has no menu-bar item of the same title")
      }
    }
    withExtendedLifetime((owners, list)) {}
  }

  /// Every exception is a row command the design names, and the menu bar has none of them.
  @Test func theExceptionsHaveNoMenuBarItem() {
    let (bar, owners) = bar()
    let titles = Set(items(of: bar).map(\.title))
    for title in [
      SlotHeader.closeShellTitle, ShellCommandLook.copyTitle, "Open Link", "Copy Link",
      AppModel.openInNewWindowTitle,
    ] {
      #expect(!titles.contains(title), "\(title) is an exception: no menu-bar item")
    }
    withExtendedLifetime(owners) {}
  }

  // MARK: The group order

  /// `menu`'s shown items (not hidden, not ⌥ alternates), in runs between its shown
  /// dividers; an empty run is a divider at an end, or two together.
  static func runs(of menu: NSMenu) -> [[NSMenuItem]] {
    var runs: [[NSMenuItem]] = [[]]
    for item in menu.items where !item.isHidden && !item.isAlternate {
      if item.isSeparatorItem { runs.append([]) } else { runs[runs.count - 1].append(item) }
    }
    return runs
  }

  /// The runs are groups in `order` (`MenuGroup`'s own, Open first, by default): none
  /// empty, each item in one known group (`group`), one group per run, each group once.
  static func expectGroupsInOrder(
    _ runs: [[NSMenuItem]], _ menu: String, order: [MenuGroup] = MenuGroup.allCases,
    group: (NSMenuItem) -> MenuGroup?
  ) {
    #expect(runs.allSatisfy { !$0.isEmpty }, "\(menu): no empty group")
    var groups: [MenuGroup] = []
    for run in runs where !run.isEmpty {
      let found = run.map { item in (item.title, group(item)) }
      for (title, known) in found where known == nil {
        Issue.record("\(menu): \(title) is in no group the guard knows")
      }
      let kinds = Set(found.compactMap(\.1))
      #expect(kinds.count <= 1, "\(menu): one group between two dividers, not \(found)")
      if let first = found.compactMap(\.1).first { groups.append(first) }
    }
    let ranks = groups.map { order.firstIndex(of: $0) ?? order.count }
    #expect(ranks == ranks.sorted() && Set(groups).count == groups.count, "\(menu): \(groups)")
  }

  /// A row's right-click menu, as `fillRowMenu` builds it offscreen, and each title's group
  /// by the plan it renders.
  static func expectRowMenuInOrder(
    _ list: ListNavigatorController, _ model: AppModel, rows: [AppModel.SidebarItem], _ name: String
  ) {
    let menu = NSMenu()
    list.fillRowMenu(menu, rows: rows, canRename: true)
    #expect(!menu.items.isEmpty, "\(name) has a menu")
    let plan = model.rowMenuPlan(
      for: rows.map(model.target(of:)), row: rows.count == 1 ? rows.first : nil)
    let groups = Dictionary(
      plan.joined().map { ($0.title, $0.command.group) }, uniquingKeysWith: { first, _ in first })
    // Several rows: the greyed count line (D8) and its divider are no plan group.
    let lines = [
      RowMenuBuilder.countLine(rows.count), RowMenuBuilder.nothingInCommonLine(rows.count),
    ]
    let planned = runs(of: menu).map { $0.filter { !lines.contains($0.title) } }.filter { !$0.isEmpty }
    expectGroupsInOrder(planned, name) { groups[$0.title] }
  }

  /// Every kind of row the plan builds a menu for: the root, a microspace, folders, a file,
  /// several rows, an agent, its shells and a file agent.
  @Test func thePlanBuiltMenusRunTheirGroupsInOrder() async throws {
    let (model, scratch) = try await RowMenuPlanTests.diskModel()
    defer { _ = scratch }
    let list = ListNavigatorController(model: model, manager: manager)
    let root = AppModel.SidebarItem(kind: .root, depth: 0, id: AnyHashable(MacroSpaceTree.rootKey))
    Self.expectRowMenuInOrder(list, model, rows: [root], "the root")
    func row(_ key: String) throws -> AppModel.SidebarItem {
      try #require(model.sidebarItems.first { $0.id == AnyHashable(key) }, "\(key)")
    }
    for key in ["a", "docs", "a/src", "a/README.md"] {
      let one = try row(key)
      Self.expectRowMenuInOrder(list, model, rows: [one], key)
    }
    let two = [try row("docs"), try row("a/README.md")]
    Self.expectRowMenuInOrder(list, model, rows: two, "two rows")

    let (agentModel, id) = try RowMenuPlanTests.liveAgent()
    let agentList = ListNavigatorController(model: agentModel, manager: manager)
    let agent = AppModel.SidebarItem(kind: .session(id), depth: 0, id: "agent")
    Self.expectRowMenuInOrder(agentList, agentModel, rows: [agent], "an agent")
    for name in ["1", "2", "!"] {
      let shell = AppModel.SidebarItem(kind: .shell(ShellPlace(owner: id, name: name)), depth: 1, id: name)
      Self.expectRowMenuInOrder(agentList, agentModel, rows: [shell], "shell \(name)")
    }

    let (fileModel, viewer) = try await RowMenuPlanTests.fileAgent()
    let fileList = ListNavigatorController(model: fileModel, manager: manager)
    let file = AppModel.SidebarItem(kind: .viewer(viewer.id), depth: 0, id: "file")
    Self.expectRowMenuInOrder(fileList, fileModel, rows: [file], "an open file")
    let place = AppModel.FileAgentPlace(
      fileKey: "docs/plan.md", microspaceID: viewer.microspaceID, path: viewer.path,
      url: viewer.fileURL, viewer: viewer.id, conversation: nil)
    let fileAgent = AppModel.SidebarItem(kind: .fileAgent(place), depth: 1, id: "file agent")
    Self.expectRowMenuInOrder(fileList, fileModel, rows: [fileAgent], "a file agent")
  }

  /// The Agent menu, as built and as shown with nothing in front, in the human's order (the
  /// menus redesign, macs-14): its New items, the run line, Sleep Idle Agents alone, the
  /// ticks, then Attach to File…, Attach Agent ▸ and Detach from File; no empty run.
  @Test func theAgentMenuRunsItsLinesInOrder() {
    let owner = AgentMenuOwner(manager: manager)
    func check(_ name: String) {
      let runs = Self.runs(of: owner.menu)
      #expect(runs.allSatisfy { !$0.isEmpty }, "\(name): no empty run")
      #expect(runs.first?.first?.title == "New Agent", "\(name): New first")
      #expect(
        runs.contains { $0.map(\.title) == [AgentMenuOwner.pauseIdleTitle] },
        "\(name): Sleep Idle Agents alone")
      #expect(
        runs.last?.contains { $0.title == AgentMenuOwner.adoptTitle } == true,
        "\(name): Attach Agent last, never hidden")
      let shown = runs.map { $0.compactMap { $0.representedObject as? AgentItem } }
      let expected = AgentMenuOwner.lines.map { line in
        line.filter { item in shown.joined().contains(item) }
      }
      #expect(shown.filter { !$0.isEmpty } == expected.filter { !$0.isEmpty }, "\(name)")
    }
    check("the Agent menu as built")
    owner.menuNeedsUpdate(owner.menu)
    check("the Agent menu with nothing in front")
  }

  // MARK: The source scan

  static let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("Sources/fx-macroscope")

  /// Every Swift file under `Sources/fx-macroscope`, by name, with its text.
  static func sourceFiles() throws -> [(name: String, text: String)] {
    let found = FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)
    var files: [(String, String)] = []
    while let url = found?.nextObject() as? URL {
      guard url.pathExtension == "swift" else { continue }
      files.append((url.lastPathComponent, try String(contentsOf: url, encoding: .utf8)))
    }
    return files
  }

  /// A file holds a right-click menu.
  static func holdsMenu(_ text: String) -> Bool {
    menuMarkers.contains { text.contains($0) }
  }

  /// The braced body that follows `start` in `text` (from its first `{` to the one that
  /// closes it); nil without one. Braces in strings and comments count too, which the
  /// sources' menus don't have unbalanced.
  static func block(in text: String, from start: String.Index) -> Substring? {
    guard let open = text[start...].firstIndex(of: "{") else { return nil }
    var depth = 0
    var index = open
    while index < text.endIndex {
      switch text[index] {
      case "{": depth += 1
      case "}":
        depth -= 1
        if depth == 0 { return text[open...index] }
      default: break
      }
      index = text.index(after: index)
    }
    return nil
  }

  /// Every block of right-click menu code in `text`: each marker's and each builder's.
  static func menuBlocks(in text: String) -> [Substring] {
    (blockMarkers + builders).flatMap { marker in
      text.ranges(of: marker).compactMap { block(in: text, from: $0.lowerBound) }
    }
  }

  /// The literal titles of a block's items, `\u{2026}` written as the ellipsis; a title
  /// with an interpolation is a label, so is skipped.
  static func literalTitles(in block: Substring) -> [String] {
    let item =
      #/(?:Button|Menu|Toggle|menuItem|NSMenuItem\(\s*title:|addItem\(\s*withTitle:|StaticMenuAction\.item|RowMenuEntry\(\s*command:\s*\.\w+,\s*title:)\(?\s*"([^"]+)"/#
    return block.matches(of: item).map { $0.output.1 }.filter { !$0.contains("\\(") }.map {
      String($0).replacingOccurrences(of: "\\u{2026}", with: "\u{2026}")
    }
  }

  @Test func everyRightClickMenuIsInAKnownFile() throws {
    let files = try Self.sourceFiles()
    #expect(!files.isEmpty, "no sources at \(Self.sources.path)")
    for (name, text) in files where Self.holdsMenu(text) {
      #expect(
        Self.menuFiles.contains(name),
        "\(name) has a right-click menu: catalogue its items with their menu-bar homes")
    }
  }

  @Test func everyMenuBuilderIsStillThere() throws {
    let all = try Self.sourceFiles().map(\.text).joined(separator: "\n")
    for builder in Self.builders {
      #expect(all.contains(builder), "\(builder) is gone: update the guard's builders")
    }
  }

  @Test func everyLiteralRightClickTitleIsCataloguedOrAnException() throws {
    let known = Set(Self.homes.map(\.rightClick)).union(Self.exceptions).union(Self.labels)
    var seen = 0
    for (name, text) in try Self.sourceFiles() {
      for block in Self.menuBlocks(in: text) {
        for title in Self.literalTitles(in: block) {
          seen += 1
          #expect(
            known.contains(title),
            "\(name): right-click item \(title) is neither catalogued with a menu-bar home nor an exception")
        }
      }
    }
    #expect(seen > 0, "the scan found no right-click titles at all")
  }

  /// A catalogued title no source has any more (a right-click item renamed, its old entry
  /// left behind) fails, so the catalogue doesn't keep stale entries.
  @Test func everyCataloguedTitleIsStillInTheSources() throws {
    let all = try Self.sourceFiles().map(\.text).joined(separator: "\n")
      .replacingOccurrences(of: "\\u{2026}", with: "\u{2026}")
    for title in Set(Self.homes.map(\.rightClick)).union(Self.exceptions) {
      #expect(all.contains("\"\(title)\""), "\(title) is in no source: drop or rename its entry")
    }
  }

  // MARK: The scan's own parts

  @Test func aBlockEndsAtItsMatchingBrace() {
    let text = "x.contextMenu { Button(\"A\") { a() }; if b { Button(\"B\") {} } } Button(\"C\") {}"
    #expect(Self.menuBlocks(in: text).flatMap(Self.literalTitles) == ["A", "B"])
  }

  @Test func titlesAreReadFromEachKindOfItem() {
    let text: Substring = """
      { Button("One") {}; Menu("Two") {}; NSMenuItem(title: "Three", action: nil, keyEquivalent: "")
      StaticMenuAction.item("Four") {}; Button("Five\\u{2026}") {}; Button(Self.title) {}
      Button("\\(count) selected") {}; menuItem("Six", #selector(f), x); Toggle("Seven", isOn: $on)
      menu.addItem(withTitle: "Eight", action: nil, keyEquivalent: "")
      RowMenuEntry(command: .rename, title: "Nine", run: .rename(id)) }
      """
    #expect(
      Self.literalTitles(in: text)
        == ["One", "Two", "Three", "Four", "Five\u{2026}", "Six", "Seven", "Eight", "Nine"])
  }
}
