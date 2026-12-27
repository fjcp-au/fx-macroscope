import AppKit
import Foundation
import MacsSharedCore
import MacsTestSupport
import Testing

@testable import fx_macroscope
import MacsModel

/// The panel's filters (macs-8, fx-agents-arch `docs/2026-12-02-panel-drag-and-filter-design.md`)
/// and its folders and files (backlog `20261113084139-arch-macs-a-files-tab`): the saved
/// filters and the old bar's migration, what each filter lists from maha's levels (read from
/// the scratch disk, `DiskNavLevels`), hidden and ignored files, and the dotted stand-in for
/// a selection the filter doesn't show.
struct AgentFilterSettingsTests {
  /// The old bar's level as the two filters, e.g. `allFiles+hidden`.
  private func migrated(_ value: String) -> String {
    let filters = MacroSpaceSettings.filters(sidebarTab: value)
    return filters.agentFilter.rawValue + (filters.showsHiddenFiles ? "+hidden" : "")
  }

  /// The old bar's All was the files too, so it becomes All Files (item 034051).
  @Test func theOldBarsLevelMigratesToTheTwoFilters() {
    #expect(
      ["selected", "active", "agents", "files", "all", "nonsense"].map(migrated)
        == ["selected", "active", "allFiles", "allFiles", "allFiles+hidden", "allFiles"])
  }

  /// A saved All (before All Agents existed) comes back as All Files, and hidden files stay
  /// on; All Agents and All Files each round-trip (item 034051).
  @Test func aSavedAllBecomesAllFilesAndEachLevelRoundTrips() throws {
    let suite = "agent-filter-all-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let settings = MacroSpaceSettings(defaults: defaults)
    #expect(AgentFilter(saved: "all") == .allFiles)
    for filter in AgentFilter.allCases {
      settings.setSidebar(.init(agentFilter: filter, showsHiddenFiles: true), for: "local:/ms")
      let back = try #require(settings.sidebar(for: "local:/ms"))
      #expect(back.agentFilter == filter && back.showsHiddenFiles, "\(filter)")
    }
  }

  @Test func aStateSavedBeforeTheFiltersIsMigratedAndTheNextSaveDropsTheOldKey() throws {
    let suite = "agent-filter-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let settings = MacroSpaceSettings(defaults: defaults)
    let key = "local:/ms"
    #expect(settings.sidebar(for: key) == nil, "nothing saved")
    defaults.set("all", forKey: MacroSpaceSettings.sidebarTabPrefix + key)
    let old = try #require(settings.sidebar(for: key))
    #expect(old.agentFilter == .allFiles && old.showsHiddenFiles, "Hidden: All Files, hidden shown")
    settings.setSidebar(.init(agentFilter: .active), for: key)
    #expect(defaults.string(forKey: MacroSpaceSettings.sidebarTabPrefix + key) == nil)
    let new = try #require(settings.sidebar(for: key))
    #expect(new.agentFilter == .active && !new.showsHiddenFiles)
  }

  @Test func theAnonymousWindowsOldLevelIsMigratedToo() throws {
    let suite = "agent-filter-anonymous-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let settings = MacroSpaceSettings(defaults: defaults)
    #expect(settings.anonymousSidebar.agentFilter == .standard)
    defaults.set("selected", forKey: MacroSpaceSettings.anonymousSidebarTabKey)
    #expect(settings.anonymousSidebar.agentFilter == .selected)
    settings.anonymousSidebar = .init(agentFilter: .all, showsHiddenFiles: true)
    #expect(defaults.string(forKey: MacroSpaceSettings.anonymousSidebarTabKey) == nil)
    #expect(settings.anonymousSidebar == .init(agentFilter: .all, showsHiddenFiles: true))
  }
}

/// The names the panel hides until Show Hidden Files.
struct SidebarHiddenNamesTests {

  /// Only dot names are hidden by name; a build folder only when git ignores it (macs-9, D7).
  @Test func dotNamesAreHiddenAndBuildFoldersAreNot() {
    #expect(FileEntry(name: ".env", isDirectory: false).isDot)
    #expect(FileEntry(name: ".git", isDirectory: true).isDot)
    #expect(!FileEntry(name: "node_modules", isDirectory: true).isDot)
    #expect(!FileEntry(name: "target", isDirectory: true).isDot)
    #expect(!FileEntry(name: "Sources", isDirectory: true).isDot)
  }
}

@MainActor
struct SidebarFilesTests {
  /// The fake harness connection a test's window made (`open(viewerHarness:)`).
  private final class Made: @unchecked Sendable {
    var last: WindowHarnessTests.FakeConnection?
  }
  private let made = Made()

  let factory = FakeSessionPaneFactory()
  let model: AppModel
  let writes = CollapsedWrites()
  let scratch: ScratchDir
  let root: URL

  /// The macrospace on disk: microspace `a`, a plain folder, dot files, a build folder,
  /// and `build`, which git ignores (`ignored`, tree keys).
  init() throws {
    model = AppModel(factory: factory, validate: { .success($0) })
    scratch = try ScratchDir()
    root = scratch.url.appendingPathComponent("ms").standardizedFileURL
    for folder in ["ms/.git", "ms/a/src", "ms/docs", "ms/node_modules/x", "ms/build"] {
      try scratch.dir(folder)
    }
    for file in ["ms/.hidden", "ms/notes.txt", "ms/a/README.md", "ms/a/.env", "ms/docs/x.md"] {
      try scratch.file(file)
    }
  }

  private func open(
    conversations: [Conversation] = [], ignored: Set<String> = ["build", "node_modules"],
    viewerHarness: Bool = false
  ) {
    let a = root.appendingPathComponent("a").path
    let made = self.made
    if viewerHarness {
      // A harness over a fake connection, so a viewer can start (141211).
      model.makeHarness = { root in
        WindowHarness(root: root) { _, deliver in
          let connection = WindowHarnessTests.FakeConnection(deliver: deliver)
          made.last = connection
          return connection
        }
      }
    }
    model.openTestMacrospace(
      root.path, microspaces: [a], conversations: [a: conversations],
      collapsedWrites: writes)
    model.useDiskLevels(ignored: ignored)
    if viewerHarness {
      do { try model.windowHarness?.start() } catch { Issue.record("the harness didn't start: \(error)") }
      made.last?.feed(
        #"{"type":"hello","protocol":1,"version":"0.9.0","kinds":["agent","mover","terminal","viewer"],"root":"\#(root.path)","client":1}"#
      )
    }
  }

  /// Waits (up to a few seconds) for the rows to land.
  private func settle(until done: () -> Bool) async {
    for _ in 0..<300 where !done() {
      try? await Task.sleep(for: .milliseconds(10))
    }
  }

  /// The rows as `depth:label`: `items`, else the old tree's (`sidebarItems`).
  private func rows(_ items: [AppModel.SidebarItem]? = nil) -> [String] {
    (items ?? model.sidebarItems).map { item in
      let label: String =
        switch item.kind {
        case .root: "root"
        case .macromail: "macromail"
        case .pacer: "pacer"
        case .audit: "audit"
        case .resuming: "resuming"
        case .favourites: "favourites"
        case .favourite(let favourite): "favourite:" + favourite.key
        case .mailNotMoved: "mail-not-moved"
        case .providers: "providers"
        case .location: "location"
        case .defaultProvider: "default-provider"
        case .services: "services"
        case .mcpServers: "mcp-servers"
        case .folder(let node): node.name + "/"
        case .microspace(_, let node): node.name + "*"
        case .directory(let node): node.name + "/"
        case .file(let file): "file:" + file.name
        case .orphan(let orphan): "orphan:" + orphan.name
        case .shell(let place): "shell:" + place.name
        case .notes: "notes"
        case .session(let id): model.store.session(id)?.savedConversation ?? "session"
        case .viewer(let id): "view:" + (model.viewer(id)?.name ?? "?")
        case .fileAgent(let place): "agent:" + AppModel.fileAgentName(place)
        case .reminder: "reminder"
        case .process(let place): "process:" + place.name
        case .more(let count): "more \(count)"
        }
      return "\(item.depth):" + label
    }
  }

  /// What column 1 draws (`listItems`), labelled as `rows()`.
  private func listRows() -> [String] { rows(model.listItems) }

  private func ignoredLoaded() async {
    _ = rows()
    await settle { !rows().contains("1:build/") }
  }

  @Test func filesListsTheDiskWithoutHiddenOrIgnoredNamesInFindersOrder() async {
    open()
    await ignoredLoaded()
    #expect(
      rows() == [
        "0:root", "1:macromail", "1:a*", "2:file:README.md", "2:src/", "1:docs/",
        "1:file:notes.txt",
      ], "a plain folder starts closed; the microspace open; files and folders intermixed")
  }

  /// Files and folders intermix in Finder's order, numbers by value (arch, 27 Nov).
  @Test func filesAndFoldersIntermixInFindersOrder() async throws {
    try scratch.dir("ms/docs/a2")
    for file in ["ms/docs/b.md", "ms/docs/a10.md"] { try scratch.file(file) }
    open()
    await ignoredLoaded()
    model.setExpanded("docs", true)
    await settle { rows().contains("2:file:b.md") }
    let docs = rows().filter { $0.hasPrefix("2:") && !$0.contains("README") && $0 != "2:src/" }
    #expect(docs == ["2:a2/", "2:file:a10.md", "2:file:b.md", "2:file:x.md"])
  }

  /// A build folder git doesn't ignore shows like any other (macs-9, D7).
  @Test func aBuildFolderGitDoesntIgnoreShows() async {
    open(ignored: ["build"])
    await ignoredLoaded()
    #expect(rows().contains("1:node_modules/"))
  }

  /// An agent's package in an ignored folder: under All Files and All Agents its folders
  /// show, dimmed, with Show Hidden Files off (D12); under Active they go while the agent
  /// isn't listed.
  @Test func anAgentInAnIgnoredFolderShowsItsFoldersWhereTheAgentIsListed() async throws {
    // The package itself isn't made: the sandbox refuses a `*.agent` path, and the row
    // comes from the listed conversation, not the disk.
    try scratch.dir("ms/a/out")
    let id = "2026-11-01-090000+1100-x"
    open(
      conversations: [
        Conversation(
          id: id, lastActive: .now, lock: .free, workdir: ".", home: ".", package: "out/x.agent")
      ], ignored: ["build", "node_modules", "a/out"])
    await ignoredLoaded()
    model.setAgentFilter(.allFiles)
    model.setExpanded("a/out", true)
    #expect(rows().contains("2:out/"), "kept: it holds an agent's package")
    #expect(rows().contains("3:" + id))
    let out = try #require(model.sidebarItems.first { $0.id == AnyHashable("a/out") })
    #expect(out.isHidden, "dimmed")
    model.setAgentFilter(.all)
    #expect(rows().contains("2:out/") && rows().contains("3:" + id), "All Agents too")
    model.setAgentFilter(.active)
    #expect(!rows().contains("2:out/"), "Active lists no inactive agent, so not its folder")
  }

  /// Under Active, a hidden folder of the frame on the selected path stays, dimmed.
  @Test func underActiveAHiddenFolderOnTheSelectedPathStays() async throws {
    try scratch.dir("ms/a/out")
    let id = "2026-11-01-090000+1100-x"
    open(
      conversations: [
        Conversation(
          id: id, lastActive: .now, lock: .free, workdir: ".", home: ".", package: "out/x.agent")
      ], ignored: ["build", "node_modules", "a/out"])
    await ignoredLoaded()
    model.setAgentFilter(.allFiles)
    #expect(rows().contains("2:out/"))
    model.selectTreeRow("a/out")
    model.setAgentFilter(.active)
    #expect(rows().contains("2:out/"), "selected: kept under Active")
    let out = try #require(model.sidebarItems.first { $0.id == AnyHashable("a/out") })
    #expect(out.isHidden, "dimmed")
  }

  @Test func showHiddenFilesShowsEverythingAndMarksTheHiddenOnes() async throws {
    open()
    await ignoredLoaded()
    model.setShowsHiddenFiles(true)
    let shown = rows()
    for row in ["1:.git/", "1:build/", "1:node_modules/", "1:file:.hidden", "2:file:.env"] {
      #expect(shown.contains(row), "\(row)")
    }
    let items = model.sidebarItems
    let build = try #require(items.first { $0.id == AnyHashable("build") })
    #expect(build.isHidden)
    let docs = try #require(items.first { $0.id == AnyHashable("docs") })
    #expect(!docs.isHidden)
  }

  // MARK: Agents

  /// At rest an agent sits at its package's folder, not where it last worked (macs-54;
  /// fx-agents-arch `docs/2026-11-30-agent-once-in-tree-design.md`, "The rule").
  @Test func anInactiveAgentSitsAtItsPackagesFolderWithHiddenFilesOffOrOn() async {
    let id = "2026-11-01-090000+1100-x"
    open(conversations: [
      Conversation(
        id: id, lastActive: .now, lock: .free, workdir: ".", home: ".", package: "src/x.agent")
    ])
    await ignoredLoaded()
    model.setExpanded("a/src", true)
    for tab in [false, true] {
      model.setShowsHiddenFiles(tab)
      let shown = rows()
      #expect(shown.contains("3:" + id), "\(tab): under a/src, its package's folder")
      #expect(!shown.contains("2:" + id), "\(tab): not at the root, where it last worked")
      #expect(shown.filter { $0.hasSuffix(":" + id) }.count == 1, "\(tab): one row")
    }
  }

  // MARK: Selected (item 042437)

  @Test func selectedWithNothingSelectedListsNoTreeRowButTheRoot() async {
    open()
    await ignoredLoaded()
    model.setAgentFilter(.selected)
    #expect(model.selectedRowIDs.isEmpty)
    #expect(rows() == ["0:root", "1:macromail"], "no microspace, folder or file")
  }

  /// Column 1, the list drawn: the macrospace's row alone, with no Services group (review
  /// F1).
  @Test func selectedWithNothingSelectedDrawsTheRootAlone() async {
    open()
    await ignoredLoaded()
    model.setAgentFilter(.selected)
    #expect(listRows() == ["0:root"])
  }

  /// Becoming Selected opens the rows above the selection (review F3).
  @Test func selectedOpensTheFoldersAboveTheSelection() async {
    open()
    await ignoredLoaded()
    #expect(!model.isExpanded("docs"))
    model.selectTreeRow("docs/x.md")
    model.setAgentFilter(.selected)
    #expect(model.isExpanded("docs"))
    await settle { listRows().contains("2:file:x.md") }
    #expect(listRows() == ["0:root", "1:docs/", "2:file:x.md"])
  }

  /// A selected orphan shows under its microspace, and nothing else of it (review F2).
  @Test func selectedListsASelectedOrphanUnderItsMicrospace() async throws {
    open(conversations: [
      Conversation(
        id: "2026-11-13-100000+1100", lastActive: .now, lock: .free,
        about: Conversation.About(path: "gone/old.md", orphaned: true))
    ])
    await ignoredLoaded()
    let microspace = try #require(model.store.microspaces.first?.id)
    let orphan = try #require(model.orphans(in: microspace, folder: nil).first)
    model.selectOrphan(orphan)
    model.setAgentFilter(.selected)
    #expect(model.isOnSelectedPath(AnyHashable(orphan)))
    #expect(!model.isOnSelectedPath(AnyHashable("docs")))
    #expect(listRows() == ["0:root", "1:a*", "2:orphan:old.md"])
  }

  @Test func selectedListsASelectedFileWithTheFoldersAboveIt() async {
    open()
    await ignoredLoaded()
    model.setExpanded("docs", true)
    await settle { rows().contains("2:file:x.md") }
    model.selectTreeRow("docs/x.md")
    model.setAgentFilter(.selected)
    #expect(rows() == ["0:root", "1:macromail", "1:docs/", "2:file:x.md"])
  }

  /// Selected shows a selected hidden row whatever Show Hidden Files says: a selected dot
  /// file is never lost.
  @Test func selectedListsASelectedHiddenFile() async {
    open()
    await ignoredLoaded()
    model.setShowsHiddenFiles(true)
    await settle { rows().contains("2:file:.env") }
    model.selectTreeRow("a/.env")
    model.setShowsHiddenFiles(false)
    model.setAgentFilter(.selected)
    await settle { rows().contains("2:file:.env") }
    #expect(rows() == ["0:root", "1:macromail", "1:a*", "2:file:.env"])
  }

  /// A selected folder shows, open or not, but nothing in it.
  @Test func selectedListsASelectedFolderWithoutItsContents() async {
    open()
    await ignoredLoaded()
    model.setExpanded("docs", true)
    await settle { rows().contains("2:file:x.md") }
    model.selectTreeRow("docs")
    model.setAgentFilter(.selected)
    #expect(rows() == ["0:root", "1:macromail", "1:docs/"])
  }

  @Test func selectedListsASelectedSessionUnderItsMicrospace() async throws {
    open()
    let microspace = try #require(model.store.microspaces.first?.id)
    // A row comes only from the listing (142506): the agent has a run and a package at the
    // microspace's top, so the tree draws it.
    let agent = try running(in: microspace)
    model.store.recordPackageIn(agent, folder: ".")
    await ignoredLoaded()
    model.select(agent)
    model.setAgentFilter(.selected)
    #expect(model.isListed(try #require(model.store.session(agent))))
    #expect(rows() == ["0:root", "1:macromail", "1:a*", "2:session"], "no src/, no README")
  }

  @Test func selectedListsEverySelectedRow() async {
    open()
    await ignoredLoaded()
    model.selectTreeRow("docs")
    model.macroWindow.multiSelection = MultiSelection(ids: ["docs", "a/README.md"], primary: "docs")
    model.setAgentFilter(.selected)
    #expect(rows() == ["0:root", "1:macromail", "1:a*", "2:file:README.md", "1:docs/"])
  }

  /// A favourite shows in Selected: it becomes the selection, so the filter stays.
  @Test func revealingAFavouriteKeepsSelected() async {
    open()
    await ignoredLoaded()
    model.setAgentFilter(.selected)
    model.revealFavourite("docs/x.md")
    await settle { rows().contains("2:file:x.md") }
    #expect(model.macroWindow.agentFilter == .selected && !model.macroWindow.showsHiddenFiles)
    #expect(rows() == ["0:root", "1:macromail", "1:docs/", "2:file:x.md"])
  }

  // MARK: The Audit trail at the very top (the human, 22 Nov; the one row since UX wave 3)

  @Test func theAuditTrailSitsAboveTheRootUnderEveryFilterAndStaysWhenItCollapses() throws {
    open()
    model.offersAudit = true
    for tab in AgentFilter.allCases {
      model.setAgentFilter(tab)
      #expect(rows().prefix(3) == ["0:audit", "0:root", "1:macromail"], "\(tab)")
    }
    model.setExpanded(MacroSpaceTree.rootKey, false)
    #expect(rows() == ["0:audit", "0:root"], "a collapsed root never hides it")
    #expect(!rows().contains { $0.contains("reports") }, "no Reports row is left")
  }

  // MARK: Favourites (the human, 22 Nov)

  @Test func favouritesSitAboveTheRootAndAClickShowsTheFoldersOwnRow() throws {
    open()
    let suite = "favourites-test-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    model.favourites = FavouriteFolders(defaults: defaults)
    #expect(!rows().contains("0:favourites"), "no section while there are none")
    let src = root.appendingPathComponent("a/src")
    let docsNode = MacroSpaceTree.Node(path: "docs", name: "docs", kind: .folder)
    #expect(model.favouriteURL(for: .folder(docsNode)) == root.appendingPathComponent("docs"))
    let rootNode = MacroSpaceTree.Node(path: MacroSpaceTree.rootKey, name: "root", kind: .folder)
    #expect(model.favouriteURL(for: .folder(rootNode)) == nil, "never the root")
    model.toggleFavourite(src)
    model.toggleFavourite(root.appendingPathComponent("docs"))
    model.favourites.add(URL(fileURLWithPath: "/elsewhere/not-this-window"))
    let section = ["0:favourites", "1:favourite:a/src", "1:favourite:docs", "0:root"]
    #expect(Array(rows().prefix(4)) == section, "another window's favourite isn't listed")
    model.setExpanded(MacroSpaceTree.rootKey, false)
    #expect(rows() == section, "a collapsed root never hides them")
    model.setAgentFilter(.active)
    model.revealFavourite("a/src")
    #expect(model.sidebarSelection == AnyHashable("a/src"))
    #expect(model.isExpanded(MacroSpaceTree.rootKey) && model.isExpanded("a"), "the rows above open")
    #expect(model.macroWindow.agentFilter == .active, "Active lists folders (D3): no switch")
    #expect(FavouriteFolders(defaults: defaults).paths.count == 3, "kept in the settings")
    model.toggleFavourite(src)
    #expect(!rows().contains("1:favourite:a/src"))
    model.favourites.add(root.appendingPathComponent("gone"))
    #expect(rows().contains("1:favourite:gone"), "a folder not on disk keeps its row")
    #expect(model.windowFavourites.first { $0.key == "gone" }?.exists == false)
    #expect(model.windowFavourites.first { $0.key == "docs" }?.exists == true)
    #expect(AppModel.keysAbove("a/b/c") == [MacroSpaceTree.rootKey, "a", "a/b"])
    #expect(AppModel.keysAbove("/x/y") == [MacroSpaceTree.rootKey, "/x"])
  }

  /// Bug 032702: a click on a favourite folder does what a click on its row in column 1
  /// does. The agent selected before leaves the side panel, and the folder's favourite is
  /// the highlighted one; both stayed on the agent.
  @Test func aClickOnAFavouriteFolderLeavesNoAgentSelected() throws {
    open()
    let suite = "favourite-folder-click-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    model.favourites = FavouriteFolders(defaults: defaults)
    let microspace = try #require(model.store.microspaces.first?.id)
    let agent = try #require(model.newSession(in: microspace))
    model.store.recordConversation(
      agent, conversation: "2026-12-04-120000+0800-x", stamp: "2026-12-04-120000+0800")
    model.favourites.add(try #require(model.agentFavouriteEntry(agent)))
    model.favourites.add(root.appendingPathComponent("a/src"))
    model.select(agent)
    let shown = try #require(model.placed(agent))
    #expect(model.placements.shown(at: .sidePanel(model.macroWindow.id)) == shown, "the agent shows")
    let folder = try #require(
      model.windowFavouriteRows.first {
        if case .folder(let favourite) = $0.kind { favourite.key == "a/src" } else { false }
      })
    model.chooseFavourite(folder)
    #expect(model.macroWindow.selectedTreeKey == "a/src")
    #expect(model.store.selectedSessionID == nil, "the agent is no longer selected")
    #expect(model.placements.shown(at: .sidePanel(model.macroWindow.id)) != shown, "nor in the side panel")
    #expect(FavouritesColumnView.highlighted(model) == FavouritesColumnView.tag(folder))
  }

  /// A file is a favourite as a folder is (item 20261205091433; 084230 was never merged):
  /// a file row's menu and File › Add to Favourites add it; it is listed as there, with
  /// Finder's file icon; a click selects its row in the list.
  @Test func aFileIsAddedToFavouritesEachWay() async throws {
    open()
    let suite = "favourite-files-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    model.favourites = FavouriteFolders(defaults: defaults)
    model.setAgentFilter(.allFiles)
    model.setExpanded("docs", true)
    await settle { model.sidebarItems.contains { $0.id == AnyHashable("docs/x.md") } }
    let item = try #require(model.sidebarItems.first { $0.id == AnyHashable("docs/x.md") }, "the file is listed")
    let x = root.appendingPathComponent("docs/x.md")
    let entry = FavouriteFolders.entry(x)
    #expect(model.favouriteEntry(for: item.kind) == entry, "the file's menu has Add to Favourites")
    let elsewhere = AppModel.SidebarFile(
      key: "x", name: "x.md", url: URL(fileURLWithPath: "/elsewhere/x.md"), opens: true)
    #expect(model.favouriteEntry(for: .file(elsewhere)) == nil, "a file outside the window isn't offered")
    model.selectTreeRow("docs/x.md")
    #expect(model.selectedFavouriteEntry == entry, "File › Add to Favourites adds the selected file")

    model.toggleFavourite(entry: entry)
    let favourite = try #require(model.windowFavourites.first { $0.key == "docs/x.md" })
    #expect(favourite.exists, "a file on disk isn't dimmed as gone")
    #expect(!favourite.isFolder)
    let row = try #require(model.windowFavouriteRows.first { $0.entry == entry }, "it is listed")
    #expect(row.icon == .finder(favourite.url, isFolder: false), "Finder's file icon")
    model.selectTreeRow("a")
    model.chooseFavourite(row)
    #expect(model.sidebarSelection == AnyHashable("docs/x.md"), "a click selects its row")

    model.favourites.add(root.appendingPathComponent("docs/gone.md"))
    let gone = try #require(model.windowFavourites.first { $0.key == "docs/gone.md" })
    #expect(!gone.exists && !gone.isFolder, "a missing name with an extension is taken for a file")
    model.favourites.add(root.appendingPathComponent("gone"))
    #expect(model.windowFavourites.first { $0.key == "gone" }?.isFolder == true, "one without is a folder")
  }

  /// Item 141211: a favourited file's click lists its row (the least filter that does), so
  /// no stand-in parent is drawn selected, and opens the file in the content area.
  @Test func aClickOnAFavouritedFileListsItsRowAndOpensIt() async throws {
    open(viewerHarness: true)
    await settle { model.windowHarness?.offersViewers == true }  // the hello is taken
    try #require(model.windowHarness?.offersViewers == true, "the harness offers viewers")
    let suite = "favourite-file-opens-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    model.favourites = FavouriteFolders(defaults: defaults)
    model.offersViewers = true
    model.setAgentFilter(.active)
    model.favourites.add(root.appendingPathComponent("a/README.md"))
    let row = try #require(
      model.windowFavouriteRows.first {
        if case .folder(let favourite) = $0.kind { favourite.key == "a/README.md" } else { false }
      })
    model.chooseFavourite(row)
    await settle { model.viewers.contains { $0.path == "README.md" } }
    #expect(model.macroWindow.agentFilter == .allFiles, "the least filter that lists a file")
    // Once open, the file's row is its viewer's row.
    let listed = model.sidebarItems.contains {
      switch $0.kind {
      case .file(let file): file.key == "a/README.md"
      case .viewer(let id): model.viewer(id)?.path == "README.md"
      default: false
      }
    }
    #expect(listed, "its own row is listed")
    #expect(model.viewers.contains { $0.path == "README.md" }, "the file opens")
    #expect(model.macroWindow.selectedViewerID != nil, "and is what the content area shows")
    #expect(model.sidebarStandIn(in: model.sidebarItems) == nil, "no parent drawn selected")
  }

  /// Item 141211 (the gate test's finding): with a favourited agent selected before, and the
  /// file shown, the column highlights the file's own favourite. In this fake window the
  /// agent no longer counts as selected by then, so the failing case is the macrospace
  /// row; in the real window it is the agent's row (`OutsideFavouriteClickTests`).
  @Test func aFavouritedFileIsHighlightedOverTheAgentSelectedUnderIt() async throws {
    open(viewerHarness: true)
    await settle { model.windowHarness?.offersViewers == true }
    try #require(model.windowHarness?.offersViewers == true, "the harness offers viewers")
    let suite = "favourite-file-highlight-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    model.favourites = FavouriteFolders(defaults: defaults)
    model.offersViewers = true
    let microspace = try #require(model.store.microspaces.first?.id)
    let agent = try #require(model.newSession(in: microspace))
    model.store.recordConversation(
      agent, conversation: "2026-12-04-120000+0800-x", stamp: "2026-12-04-120000+0800")
    model.favourites.add(try #require(model.agentFavouriteEntry(agent)))
    model.favourites.add(root.appendingPathComponent("a/README.md"))
    model.select(agent)
    let row = try #require(
      model.windowFavouriteRows.first {
        if case .folder(let favourite) = $0.kind { favourite.key == "a/README.md" } else { false }
      })
    model.chooseFavourite(row)
    await settle { model.viewers.contains { $0.path == "README.md" } }
    #expect(model.macroWindow.selectedViewerID != nil, "the file is shown")
    #expect(FavouritesColumnView.highlighted(model) == FavouritesColumnView.tag(row))
  }

  /// Item 141211: with no harness to open it, the click steps the filter up until the
  /// favourite's row is listed, selects it, and shows its file placeholder.
  @Test func aFavouritedFilesRowIsListedAndSelectedUnderAnyFilter() async throws {
    open()
    let suite = "favourite-file-row-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    model.favourites = FavouriteFolders(defaults: defaults)
    model.setAgentFilter(.selected)
    model.favourites.add(root.appendingPathComponent("a/README.md"))
    let row = try #require(
      model.windowFavouriteRows.first {
        if case .folder(let favourite) = $0.kind { favourite.key == "a/README.md" } else { false }
      })
    model.chooseFavourite(row)
    await settle { model.sidebarSelection == AnyHashable("a/README.md") }
    #expect(model.sidebarSelection == AnyHashable("a/README.md"))
    #expect(model.sidebarItems.contains { $0.id == AnyHashable("a/README.md") }, "listed")
    #expect(model.sidebarStandIn(in: model.sidebarItems) == nil)
    #expect(model.selectedPlaceholder == .file("README.md"))
  }

  /// Bug 032702: a top-level folder is a row like any other, since no section header has been
  /// drawn (1.247.0). A favourite's reveal selects it, and Left from a row in it goes to it;
  /// both treated it as a header, which can't be selected.
  @Test func aTopLevelFolderIsSelectedLikeAnyOtherRow() async throws {
    try scratch.dir("ms/docs/sub")
    open()
    model.setAgentFilter(.allFiles)
    await ignoredLoaded()
    model.selectTreeRow("a")
    model.revealFavourite("docs")
    #expect(model.sidebarSelection == AnyHashable("docs"), "the reveal selects it")
    model.revealFavourite("docs/sub")
    await settle { model.sidebarSelection == AnyHashable("docs/sub") }
    try #require(model.sidebarSelection == AnyHashable("docs/sub"))
    #expect(model.sidebarArrow(.left, deep: false))
    #expect(model.sidebarSelection == AnyHashable("docs"), "Left goes up to it")
  }

  /// Active lists active agents and the folders down to them: no file, no plain folder,
  /// no idle microspace (item 034051; D3 had it list every file).
  @Test func activeListsNoFileOrFolderWithNoAgentRunning() async {
    open()
    await ignoredLoaded()
    model.setAgentFilter(.active)
    #expect(rows() == ["0:root", "1:macromail"], "no agent running: nothing below the root")
  }

  @Test func activeListsARunningAgentAndItsFoldersButNoFiles() async throws {
    open()
    let microspace = try #require(model.store.microspaces.first?.id)
    let agent = try running(in: microspace)
    model.store.recordPackageIn(agent, folder: "src")
    model.select(nil)
    await ignoredLoaded()
    model.setAgentFilter(.active)
    #expect(rows() == ["0:root", "1:macromail", "1:a*", "2:src/", "3:session"])
  }

  /// All Agents lists every agent, inactive ones too, every microspace and the folders down
  /// to them, but no file and no other folder (item 034051).
  @Test func allAgentsListsInactiveAgentsButNoFiles() async {
    let id = "2026-11-01-090000+1100-x"
    open(conversations: [
      Conversation(
        id: id, lastActive: .now, lock: .free, workdir: ".", home: ".", package: "src/x.agent")
    ])
    await ignoredLoaded()
    model.setExpanded("a/src", true)
    model.setAgentFilter(.all)
    #expect(rows() == ["0:root", "1:macromail", "1:a*", "2:src/", "3:" + id])
    model.setAgentFilter(.allFiles)
    for row in ["2:file:README.md", "1:docs/", "1:file:notes.txt", "3:" + id] {
      #expect(rows().contains(row), "All Files: \(row)")
    }
    #expect(!rows().contains("1:.git/") && !rows().contains("1:file:.hidden"), "not hidden")
  }

  /// A new agent in `microspace`, started and named, so the tree places it.
  private func running(in microspace: MicroSpace.ID) throws -> Session.ID {
    let session = try #require(model.newSession(in: microspace))
    model.store.markStarting(session)
    model.store.recordConversation(session, conversation: "run-" + UUID().uuidString)
    return session
  }

  /// A viewer of `path` in microspace `a`, as the window would hold it.
  private func addViewer(_ path: String) throws -> ViewerSession {
    let microspace = root.appendingPathComponent("a")
    let id = try #require(model.store.microspaces.first?.id)
    let handle = HarnessFileSession(
      harness: WindowHarness(root: microspace) { _, deliver in
        WindowHarnessTests.FakeConnection(deliver: deliver)
      },
      kind: "viewer", location: microspace.path, path: path, payload: "{}", attachingTo: nil)
    let viewer = ViewerSession(microspaceID: id, path: path, rootURL: microspace, handle: handle)
    model.viewers.append(viewer)
    return viewer
  }

  /// Under Active and All Agents a file shows by its agent (review L1, item 034051): an
  /// asleep agent's file under All Agents only, a live one's under Active too; an open
  /// viewer with no agent only under All Files; an orphan under All Agents, and under Active
  /// only when selected.
  @Test func activeAndAllAgentsListAFileByItsAgent() async throws {
    try scratch.file("ms/a/plan.md")
    open(conversations: [
      Conversation(
        id: "2026-11-01-090000+1100-readme", lastActive: .now, lock: .free,
        about: .init(path: "README.md")),
      Conversation(
        id: "2026-11-13-100000+1100", lastActive: .now, lock: .free,
        about: Conversation.About(path: "gone/old.md", orphaned: true)),
    ])
    await ignoredLoaded()
    let microspace = try #require(model.store.microspaces.first?.id)
    let orphan = try #require(model.orphans(in: microspace, folder: nil).first)
    model.select(nil)

    model.setAgentFilter(.all)
    for row in ["2:file:README.md", "3:agent:Agent", "2:orphan:old.md"] {
      #expect(rows().contains(row), "All Agents: \(row)")
    }
    #expect(!rows().contains("2:file:plan.md"), "All Agents: no file without an agent")

    model.setAgentFilter(.active)
    for row in ["2:file:README.md", "3:agent:Agent", "2:orphan:old.md"] {
      #expect(!rows().contains(row), "Active, asleep: \(row)")
    }
    model.selectTreeRow("a/README.md")
    #expect(rows().contains("2:file:README.md"), "Active: the selected file")
    model.selectOrphan(orphan)
    #expect(rows().contains("2:orphan:old.md"), "Active: the selected orphan")
    model.select(nil)

    let readme = try addViewer("README.md")
    let agent = try #require(model.store.addSession(to: microspace, selecting: false))
    model.store.recordAttachedFile(agent.id, path: readme.path)
    model.setAgentFilter(.all)
    model.setAgentFilter(.active)
    #expect(rows().contains("2:view:README.md"), "Active: a live agent's file")
    #expect(rows().contains("3:agent:Agent"), "Active: the live agent")

    _ = try addViewer("plan.md")
    model.setAgentFilter(.all)
    #expect(!rows().contains("2:view:plan.md"), "All Agents: a viewer with no agent")
    model.setAgentFilter(.active)
    #expect(!rows().contains("2:view:plan.md"), "Active: a viewer with no agent")
    model.setAgentFilter(.allFiles)
    #expect(rows().contains("2:view:plan.md"), "All Files: every open file")
  }

  /// An agent in a dot-folder shows under Active and All Agents with Show Hidden Files off,
  /// its folder dimmed; a dot-folder with no agent stays out (item 034051).
  @Test func anAgentInADotFolderShowsWithHiddenFilesOff() async throws {
    try scratch.dir("ms/a/.tools")
    try scratch.dir("ms/a/.cache")
    let id = "2026-11-01-090000+1100-x"
    open(conversations: [
      Conversation(
        id: id, lastActive: .now, lock: .free, workdir: ".", home: ".",
        package: ".tools/x.agent")
    ])
    await ignoredLoaded()
    model.setExpanded("a/.tools", true)
    model.setAgentFilter(.all)
    #expect(!model.macroWindow.showsHiddenFiles)
    #expect(rows().contains("2:.tools/") && rows().contains("3:" + id), "All Agents")
    #expect(!rows().contains("2:.cache/"), "a dot-folder with no agent")
    let tools = try #require(model.sidebarItems.first { $0.id == AnyHashable("a/.tools") })
    #expect(tools.isHidden, "dimmed")
    model.setAgentFilter(.active)
    #expect(!rows().contains("2:.tools/"), "Active: its agent isn't running")
    let microspace = try #require(model.store.microspaces.first?.id)
    let agent = try running(in: microspace)
    model.store.recordPackageIn(agent, folder: ".tools")
    model.select(nil)
    #expect(rows().contains("2:.tools/") && rows().contains("3:session"), "Active")
    #expect(!rows().contains("2:.cache/"))
  }

  @Test func openingAFolderIsSavedAndListsIt() async {
    open()
    await ignoredLoaded()
    model.setExpanded("docs", true)
    #expect(model.macroWindow.expandedFolders == ["docs"])
    #expect(writes.states.last?.expanded == ["docs"])
    #expect(rows().contains("2:file:x.md"))
    model.setExpanded("docs", false)
    #expect(model.macroWindow.expandedFolders.isEmpty)
    #expect(!rows().contains("2:file:x.md"))
  }

  @Test func anInactiveConversationWithoutAPackageSitsAtItsMicrospaceNotItsWorkFolder() async {
    open(conversations: [
      Conversation(id: "2026-11-01-090000+1100-x", lastActive: .now, lock: .free, workdir: "src")
    ])
    await ignoredLoaded()
    #expect(rows().prefix(5) == ["0:root", "1:macromail", "1:a*", "2:file:README.md", "2:src/"],
      "a work folder is no place: src/ holds no row")
    model.setExpanded("a/src", true)
    // A package-less row sits at the microspace, not in its work folder: the place is the
    // package folder alone (142506).
    #expect(
      rows().prefix(6) == [
        "0:root", "1:macromail", "1:a*", "2:file:README.md", "2:src/",
        "2:2026-11-01-090000+1100-x",
      ])
    model.setAgentFilter(.active)
    #expect(!rows().contains { $0.hasSuffix("2026-11-01-090000+1100-x") }, "Active lists no inactive one")
    #expect(!rows().contains("2:src/"), "nor its folder (034051)")
  }

  /// A file's agent is a child row under its file (084222), shown while the file has a
  /// conversation; the file's chevron opens and closes it.
  @Test func aFilesAgentIsAChildRowOfItsFileAndItsChevronHidesIt() async throws {
    open(conversations: [
      Conversation(
        id: "2026-11-01-090000+1100-readme", lastActive: .now, lock: .free,
        about: .init(path: "README.md"))
    ])
    await ignoredLoaded()
    #expect(
      rows().prefix(6) == [
        "0:root", "1:macromail", "1:a*", "2:file:README.md", "3:agent:Agent", "2:src/",
      ])
    let place = try #require(
      model.sidebarItems.lazy.compactMap { item -> AppModel.FileAgentPlace? in
        if case .fileAgent(let place) = item.kind { place } else { nil }
      }.first)
    #expect(place.path == "README.md")
    #expect(place.viewer == nil, "nothing open")
    #expect(place.conversation == "2026-11-01-090000+1100-readme")
    model.setFileAgentExpanded(place.fileKey, false)
    #expect(!rows().contains("3:agent:Agent"), "the file's chevron closes its agent's row")
    #expect(rows().contains("2:file:README.md"))
    model.setFileAgentExpanded(place.fileKey, true)
    #expect(rows().contains("3:agent:Agent"))
  }

  /// The agent's row shows MICA's title for its conversation, else "Agent": never the
  /// package's slug, which is the file's own name, nor a title that only repeats it.
  @Test func aFilesAgentRowShowsItsTitleElseAgent() {
    func place(_ title: String?) -> AppModel.FileAgentPlace {
      AppModel.FileAgentPlace(
        fileKey: "a/notes.md", microspaceID: MicroSpace.ID(), path: "notes.md", url: nil,
        viewer: nil, conversation: "2026-11-01-090000+1100-notes.md", title: title)
    }
    #expect(AppModel.fileAgentName(place("Tidy the notes")) == "Tidy the notes")
    #expect(AppModel.fileAgentName(place(nil)) == "Agent")
    #expect(AppModel.fileAgentName(place("  ")) == "Agent")
    #expect(AppModel.fileAgentName(place("notes.md")) == "Agent")
  }

  /// A file with no conversation and nothing open has no agent row.
  @Test func aFileWithoutAnAgentHasNoAgentRow() async {
    open()
    await ignoredLoaded()
    #expect(!rows().contains { $0.contains(":agent:") })
  }

  @Test func aFileOutsideAMicrospaceSaysWhyItDoesntOpen() throws {
    open()
    let items = model.sidebarItems
    let notes = try #require(
      items.compactMap { if case .file(let file) = $0.kind { file } else { nil } }
        .first { $0.name == "notes.txt" })
    #expect(!notes.opens)
    #expect(model.fileNote(notes) == "Only the files of a microspace open here")
    let readme = try #require(
      items.compactMap { if case .file(let file) = $0.kind { file } else { nil } }
        .first { $0.name == "README.md" })
    #expect(model.fileNote(readme) == "This window's harness doesn't open files")
    model.openSidebarFile(readme, other: false)
    #expect(model.viewers.isEmpty, "no harness: nothing opens")
  }

  /// A directory's or an unopened file's row shows its placeholder, never the agent shown
  /// before (004233).
  @Test func aDirectoryOrFileRowShowsItsPlaceholder() throws {
    open(conversations: [
      Conversation(
        id: "2026-11-01-090000+1100-x", lastActive: Date(timeIntervalSince1970: 2), lock: .free)
    ])
    model.setAgentFilter(.allFiles)
    let id = try #require(model.store.microspaces.first?.id)
    let agent = try #require(model.store.sessions(in: id).first)

    model.select(agent.id)
    model.clickTreeRow("a/src")
    #expect(model.store.selectedSessionID == nil, "never the agent shown before")
    #expect(model.selectedPlaceholder == .folder("src"))

    model.select(agent.id)
    model.clickTreeRow("a/README.md")
    #expect(model.store.selectedSessionID == nil)
    #expect(model.selectedPlaceholder == .file("README.md"))
    #expect(model.selectedPlaceholder?.symbol == "doc")
    #expect(model.selectedPlaceholder?.caption == "A file: double-click to open it")
  }

  /// A selected hidden file stays listed, dimmed, under every tab (scki's `listsFile`: a
  /// selected file always lists), so nothing stands in for it (macs-13: from the disk when
  /// maha's level leaves it out).
  @Test func aSelectedHiddenFileStaysListedDimmed() async throws {
    open()
    await ignoredLoaded()
    model.setShowsHiddenFiles(true)
    model.selectTreeRow("a/.env")
    #expect(model.sidebarStandIn(in: model.sidebarItems) == nil, "hidden files shown: it is too")
    model.setShowsHiddenFiles(false)
    let env = try #require(model.sidebarItems.first { $0.id == AnyHashable("a/.env") })
    #expect(env.isHidden, "dimmed")
    #expect(model.sidebarStandIn(in: model.sidebarItems) == nil, "listed, hidden or not")
    model.setAgentFilter(.active)
    #expect(
      model.sidebarStandIn(in: model.sidebarItems) == nil, "Active lists the selected file, hidden or not")
    model.setAgentFilter(.allFiles)
    model.setShowsHiddenFiles(true)
    #expect(model.sidebarSelection == AnyHashable("a/.env"), "the selection survived")
    #expect(model.sidebarStandIn(in: model.sidebarItems) == nil)
  }

  @Test func theFiltersAndOpenFoldersAreSaved() {
    open()
    model.setAgentFilter(.active)
    #expect(writes.states.last?.agentFilter == .active)
    model.setShowsHiddenFiles(true)
    #expect(writes.states.last?.showsHiddenFiles == true)
    let settings = MacroSpaceSettings(
      defaults: UserDefaults(suiteName: "sidebar-files-\(UUID())")!)
    settings.setSidebar(
      .init(collapsed: [], expanded: ["docs"], agentFilter: .active, showsHiddenFiles: true),
      for: "local:/ms")
    #expect(settings.sidebar(for: "local:/ms")?.agentFilter == .active)
    #expect(settings.sidebar(for: "local:/ms")?.showsHiddenFiles == true)
    #expect(settings.sidebar(for: "local:/ms")?.expanded == ["docs"])
  }
}
