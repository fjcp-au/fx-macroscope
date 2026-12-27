import AppKit
import Foundation
import MacroHarness
import MacsTestSupport
import Testing

@testable import fx_macroscope
import MacsModel
import MacsTerminal

/// A right-click menu's plan (`AppModel.rowMenuPlan`; fx-agents-arch's
/// `2026-11-30-macroscope-right-click-menus-design.md`): its items come in groups, Open
/// (first, as in the Finder: 073438), New, Run, Settings, Organise, Remove, each in rank
/// order, with no empty group and one
/// entry per command: the selection's actions, and for one row its agent's and its shell's
/// items, its own, its "new" items and its extras. `fillRowMenu` and the path bar render it.
@MainActor
struct RowMenuPlanTests {
  let root = "/tmp/row-menu-plan-ms"
  let model: AppModel

  let first = "2026-11-01-090000+1100-first"
  let second = "2026-11-01-090100+1100-second"

  init() {
    model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    model.openTestMacrospace(
      root, microspaces: [root + "/group/a", root + "/c"],
      conversations: [
        root + "/group/a": [
          Conversation(id: first, lastActive: Date(timeIntervalSince1970: 2), lock: .free),
          Conversation(id: second, lastActive: Date(timeIntervalSince1970: 1), lock: .free),
        ]
      ])
    model.setExpanded("group", true)
    model.setExpanded("group/a", true)
  }

  private func microspaceID(_ name: String) -> MicroSpace.ID {
    model.store.microspaces.first { $0.name == name }!.id
  }

  private var conversations: [Session] { model.store.sessions(in: microspaceID("a")) }

  /// A row of `kind`, as the list makes it.
  private static func row(_ kind: AppModel.SidebarItem.Kind, id: AnyHashable = "row") -> AppModel.SidebarItem {
    AppModel.SidebarItem(kind: kind, depth: 0, id: id)
  }

  private func commands(_ plan: [[RowMenuEntry]]) -> [[RowCommand]] {
    plan.map { $0.map(\.command) }
  }

  /// The plan's groups run in order, none empty, each item in its own group in rank order,
  /// and no command twice.
  private func expectOrdered(_ plan: [[RowMenuEntry]], _ comment: String) {
    let groups = plan.map { $0.first?.command.group }
    #expect(!groups.contains(nil), "no empty group: \(comment)")
    #expect(groups.compactMap(\.self) == groups.compactMap(\.self).sorted(), "groups in order: \(comment)")
    #expect(Set(groups.compactMap(\.self)).count == groups.count, "each group once: \(comment)")
    for group in plan {
      #expect(group.allSatisfy { $0.command.group == group.first?.command.group }, "\(comment)")
      #expect(group.map(\.command) == group.map(\.command).sorted(), "rank order: \(comment)")
    }
    let all = plan.joined().map(\.command)
    #expect(Set(all).count == all.count, "one entry per command: \(comment)")
  }

  // MARK: The commands

  @Test func theRankRunsGroupByGroup() {
    let groups = RowCommand.allCases.map(\.group)
    #expect(groups == groups.sorted(), "a group's commands sit together, in the groups' order")
    #expect(Set(groups) == Set(MenuGroup.allCases), "every group has a command")
  }

  @Test func everySelectionActionHasItsCommandsGroup() {
    for action in SelectionAction.allCases {
      #expect(action.group == action.command(for: []).group)
    }
    #expect(SelectionAction.newSession.group == .new)
    #expect(SelectionAction.openInFinder.group == .item, "Show in Finder is the item's (macs-15)")
    #expect(SelectionAction.stop.group == .run)
    #expect(SelectionAction.delete.group == .removing)
  }

  @Test func putToSleepIsTheMicrospacesPutIdleAgentsToSleep() {
    let microspaces: [SidebarTarget] = [.microspace(microspaceID("a")), .microspace(microspaceID("c"))]
    #expect(SelectionAction.pause.command(for: microspaces) == .putIdleAgentsToSleep)
    #expect(SelectionAction.pause.command(for: [.session(conversations[0].id)]) == .putToSleep)
  }

  // MARK: Several rows

  /// The test's agents have no folder on disk, so Open's items are hidden.
  @Test func inactiveAgentsStartThenDelete() {
    let targets = conversations.map { SidebarTarget.session($0.id) }
    let plan = model.rowMenuPlan(for: targets)
    let entries = plan.joined()
    func entry(_ action: SelectionAction) -> RowMenuEntry? { entries.first { $0.selectionAction == action } }
    #expect(entry(.start)?.disabledReason == nil)
    #expect(entry(.moveToBin)?.disabledReason == nil)
    #expect(entry(.pause) != nil && entry(.pause)?.disabledReason != nil, "listed but greyed")
    expectOrdered(plan, "inactive agents")
  }

  @Test func theEntriesCarryTheActionsTitlesAndTargets() {
    let targets = conversations.map { SidebarTarget.session($0.id) }
    let plan = model.rowMenuPlan(for: targets)
    #expect(!plan.isEmpty)
    for entry in plan.joined() {
      guard let action = entry.selectionAction else {
        Issue.record("\(entry.command) runs no selection action")
        continue
      }
      #expect(entry.title == action.title(for: targets))
      #expect(entry.command == action.command(for: targets))
      #expect(entry.run == .selection(action, targets))
    }
  }

  @Test func severalRowsKeepTheGroupOrder() throws {
    let a = SidebarTarget.microspace(microspaceID("a"))
    let c = SidebarTarget.microspace(microspaceID("c"))
    let sessions = conversations.map { SidebarTarget.session($0.id) }
    expectOrdered(model.rowMenuPlan(for: [a, c]), "microspaces")
    expectOrdered(model.rowMenuPlan(for: [a, sessions[0]]), "a microspace and an agent")
    let live = try #require(conversations.first)
    #expect(model.startConversation(live.id))
    let plan = model.rowMenuPlan(for: [.session(live.id)])
    expectOrdered(plan, "a live agent")
    // No Open item: the test's agents have no folder on disk, and Show in Finder is the item's.
    #expect(plan.first?.first?.command.group == .run, "the Run group comes first")
    expectOrdered(model.rowMenuPlan(for: sessions), "a live and an inactive agent")
  }

  @Test func theMicrospacesNewGroupIsNewAgent() {
    let targets: [SidebarTarget] = [.microspace(microspaceID("a")), .microspace(microspaceID("c"))]
    let new = model.rowMenuPlan(for: targets).first { $0.first?.command.group == .new }
    #expect(new?.map(\.command) == [.newAgent])
  }

  @Test func noCommonActionMakesNoPlan() {
    #expect(model.rowMenuPlan(for: []).isEmpty)
    #expect(model.rowMenuPlan(for: [.microspace(microspaceID("a")), .other]).isEmpty)
  }

  // MARK: One row

  /// The design's "The menus that result": each row's menu holds only its kind's commands,
  /// each where it can act.
  static let agentMenu: Set<RowCommand> = [
    .newShell, .newUnsandboxedShell, .newFolder, .newTextFile,
    .openInContentPanel, .openInNewWindow, .openWith,
    .start, .restart, .putToSleep, .wake, .stopAfterThisTurn, .carryOn, .stopNow,
    .keepAwake, .receiveMicrospaceMail,
    .showInFinder, .rename, .duplicate, .attachToFile, .favourite,
    .moveToBin, .archive,
  ]
  /// A file's and its agent's: the file's Rename… on the file's row alone.
  static let fileAgentMenu: Set<RowCommand> = [
    .newShell, .newUnsandboxedShell, .newFolder, .newTextFile,
    .openInContentPanel, .openInNewWindow, .openWith,
    .start, .restart, .putToSleep, .wake, .stopAfterThisTurn, .carryOn, .stopNow,
    .receiveMicrospaceMail,
    .showInFinder, .showOriginal, .rename, .duplicate, .attachToFile, .detach, .favourite,
    .moveToBin,
  ]

  /// Gone from every row (the menus redesign, macs-15): no menu bar home.
  static let goneTitles: Set<String> = [
    "Edit", "Show Details", "Move Agent to Bin\u{2026}", "Move Agents to Bin\u{2026}",
    "Rename Agent\u{2026}", "Archive Agent", EmergencyStatus.useTitle, "Open",
    "Move to New Window", "Make a New Agent from This Copy",
  ]

  @Test func anInactiveAgentsRowStartsOnce() throws {
    let id = try #require(conversations.first?.id)
    let plan = model.rowMenuPlan(for: [.session(id)], row: Self.row(.session(id)))
    expectOrdered(plan, "an inactive agent's row")
    let entries = Array(plan.joined())
    #expect(Set(entries.map(\.command)).isSubset(of: Self.agentMenu))
    let start = try #require(entries.first { $0.command == .start })
    #expect(start.selectionAction == .start, "the selection's Start, not the Agent menu's too")
  }

  @Test func severalRowsGetNoAgentItems() {
    let targets = conversations.map { SidebarTarget.session($0.id) }
    let plan = model.rowMenuPlan(for: targets, row: Self.row(.session(conversations[0].id)))
    #expect(plan.joined().allSatisfy { $0.selectionAction != nil })
  }

  /// A model whose agent is a real protocol pane that never launches MICA, with shells 1
  /// (its own), 2 and ! (unsandboxed).
  /// An agent with shells `1`, `2` and `!` (`RightClickMenuBarGuardTests` builds its menus too).
  static func liveAgent() throws -> (AppModel, Session.ID) {
    let model = AppModel(
      factory: ProtocolPaneFactory(),
      launch: { _, microspace, _ in
        LaunchCommand(
          executable: "/nonexistent/fx-microharness", arguments: [], environment: [:],
          currentDirectory: microspace.url ?? URL(fileURLWithPath: "/tmp"))
      },
      validate: { .success($0) })
    let ws = URL(fileURLWithPath: "/tmp/row-menu-plan-\(UUID())")
    model.openMicroSpace(at: ws)
    let id = try #require(model.store.sessions(in: ws.path).first?.id)
    let pane = try #require(model.pane(for: id) as? ProtocolPane)
    pane.shells.update(["1", "2", "!"].map { HarnessShell(name: $0, sandboxed: $0 != "!") })
    return (model, id)
  }

  @Test func anAgentsRowMatchesTheAgentMenu() throws {
    let (model, id) = try Self.liveAgent()
    let plan = model.rowMenuPlan(for: [.session(id)], row: Self.row(.session(id)))
    expectOrdered(plan, "an agent's row")
    let commands = Set(plan.joined().map(\.command))
    #expect(commands.isSubset(of: Self.agentMenu), "\(commands.subtracting(Self.agentMenu))")
    let entries = Array(plan.joined())
    let stop = try #require(entries.first { $0.command == .stopNow })
    #expect(stop.selectionAction == .stop, "the selection's Stop Now, not the Agent menu's too")
    let newShell = try #require(entries.first { $0.command == .newShell })
    #expect(newShell.run == .newShell(owner: id, sandboxed: true))
    #expect(newShell.title == SlotHeader.newShellTitle)
    let gone = entries.map(\.title).filter(Self.goneTitles.contains)
    #expect(gone.isEmpty, "\(gone)")
  }

  @Test func aShellsRowOpensThenCloses() throws {
    let (model, id) = try Self.liveAgent()
    func plan(_ name: String) -> [[RowMenuEntry]] {
      let row = Self.row(.shell(ShellPlace(owner: id, name: name)), id: name)
      return model.rowMenuPlan(for: [model.target(of: row)], row: row)
    }
    let second = plan("2")
    expectOrdered(second, "a shell's row")
    #expect(commands(second) == [[.openInContentPanel], [.closeShell]], "no command runs: no Stop, no Copy")
    #expect(second.joined().allSatisfy { $0.disabledReason == nil })
    let first = try #require(plan("1").last?.first)
    #expect(first.command == .closeShell)
    #expect(first.disabledReason == AppModel.firstShellNote, "the agent's own shell can't close")
    #expect(plan("9").isEmpty, "no such shell")
  }

  /// A model with one file agent open (a viewer of `docs/plan.md`); the menus' group-order
  /// guard (`RightClickMenuBarGuardTests`) uses it too.
  static func fileAgent() async throws -> (AppModel, ViewerSession) {
    let root = URL(fileURLWithPath: "/tmp/row-menu-plan-viewer")
    let path = root.path + "/ms"
    let made = Made()
    let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    model.makeHarness = { root in
      WindowHarness(root: root) { _, deliver in
        let connection = WindowHarnessTests.FakeConnection(deliver: deliver)
        made.value.append(connection)
        return connection
      }
    }
    model.openTestMacrospace(root.path, microspaces: [path])
    try #require(model.windowHarness).start()
    try #require(made.value.last).feed(
      #"{"type":"hello","protocol":1,"version":"0.9.0","kinds":["agent","mover","terminal","viewer"],"root":"/tmp/row-menu-plan-viewer","client":1}"#
    )
    await settleMainQueue()
    let viewer = try #require(model.openViewer(path: "docs/plan.md", in: MicroSpace(url: URL(fileURLWithPath: path)).id))
    return (model, viewer)
  }

  /// 084222: the file's row is its view's, so its menu has no agent items; the agent's row
  /// under it has them (the one agent menu is macs-15's).
  @Test func aFileAgentsRowMatchesTheFileAgentMenu() async throws {
    let (model, viewer) = try await Self.fileAgent()
    let file = model.rowMenuPlan(for: [.viewer(viewer.id)], row: Self.row(.viewer(viewer.id)))
    expectOrdered(file, "a file's row")
    let fileCommands = Set(file.joined().map(\.command))
    #expect(
      fileCommands.isSubset(of: Self.fileAgentMenu), "\(fileCommands.subtracting(Self.fileAgentMenu))")
    let agentItems = file.joined().filter { if case .agent = $0.run { true } else { false } }
    #expect(agentItems.isEmpty, "no agent items on the file's row: \(agentItems.map(\.command))")
    #expect(!fileCommands.contains(.moveToBin), "a viewer's row has no Move to Bin (macs-15)")
    let rename = try #require(file.joined().first { $0.command == .rename }, "its file's Rename…")
    #expect(rename.title == "Rename…")
    let open = try #require(file.joined().first { $0.command == .openInContentPanel })
    #expect(open.title == AppModel.openInContentPanelTitle, "D6: the shell's open title, and File's")
    let place = AppModel.FileAgentPlace(
      fileKey: "docs/plan.md", microspaceID: viewer.microspaceID, path: viewer.path,
      url: viewer.fileURL, viewer: viewer.id, conversation: nil)
    let plan = model.rowMenuPlan(for: [.other], row: Self.row(.fileAgent(place)))
    expectOrdered(plan, "a file agent's row")
    let commands = Set(plan.joined().map(\.command))
    #expect(!commands.isEmpty)
    #expect(commands.isSubset(of: Self.fileAgentMenu), "\(commands.subtracting(Self.fileAgentMenu))")
    #expect(!commands.contains(.keepAwake))
    #expect(!commands.contains(.rename), "no Rename…: a file agent is named for its file")
    let entries = Array(file.joined()) + Array(plan.joined())
    let gone = entries.map(\.title).filter(Self.goneTitles.contains)
    #expect(gone.isEmpty, "\(gone)")
  }

  /// The fake connections the window's harness made.
  final class Made { var value: [WindowHarnessTests.FakeConnection] = [] }

  @Test func thePlanHoldsWhatTheRightClickShows() {
    let targets = conversations.map { SidebarTarget.session($0.id) }
    // Open With ▸ is left out of the plan when nothing on this Mac can open the rows.
    let noOpenWith = model.openWithItems(of: targets).isEmpty
    let shown = model.rowMenuActions(for: targets).filter { !(noOpenWith && $0 == .openInDefaultApp) }
    let planned = model.rowMenuPlan(for: targets).joined().compactMap(\.selectionAction)
    #expect(Set(planned) == Set(shown))
    #expect(planned.count == shown.count)
  }

  // MARK: Titles (the design's step 4)

  /// An agent's bin is File › Move to Bin's title, on one row or several (the menus
  /// redesign, macs-15; was Move Agent to Bin… and Move Agents to Bin…).
  @Test func anAgentsBinIsMoveToBin() {
    let targets = conversations.map { SidebarTarget.session($0.id) }
    func binTitle(_ targets: [SidebarTarget]) -> String? {
      model.rowMenuPlan(for: targets).joined().first { $0.command == .moveToBin }?.title
    }
    #expect(binTitle([targets[0]]) == AppModel.moveToBinTitle)
    #expect(binTitle([targets[0]]) == AppModel.title(of: .delete), "the agent item's title")
    #expect(binTitle(targets) == AppModel.moveToBinTitle)
  }

  /// D3: a shell's stop is Stop Now, the Agent menu's word for the same stop.
  @Test func aShellsStopIsStopNow() {
    #expect(ShellCommandLook.stopTitle == "Stop Now")
    #expect(ShellCommandLook.stopTitle == AppModel.title(of: .stop))
  }

  /// D4: New Folder comes before New Text File, as in the File menu.
  @Test func newFolderComesBeforeNewTextFile() async throws {
    let (model, scratch) = try await Self.diskModel()
    defer { _ = scratch }
    let docs = try #require(model.sidebarItems.first { $0.id == AnyHashable("docs") })
    let titles = model.rowMenuPlan(for: [model.target(of: docs)], row: docs).joined().map(\.title)
    let folder = try #require(titles.firstIndex(of: NavbarView.newFolderTitle))
    let file = try #require(titles.firstIndex(of: NavbarView.newTextFileTitle))
    #expect(folder < file)
  }

  // MARK: Every row kind, on disk

  /// The design's other menus: the root's, a microspace's, a folder's (a subdirectory's
  /// too) and a file's.
  static let rootMenu: Set<RowCommand> = [
    .newMicrospace, .newFolder, .newTextFile, .showInFinder, .favourite,
  ]
  static let microspaceMenu: Set<RowCommand> = [
    .openInNavigationPanel, .newAgent, .newFolder, .newTextFile, .openInNewWindow, .openWith, .showInFinder,
    .putIdleAgentsToSleep, .favourite, .removeFromWindow,
  ]
  static let folderMenu: Set<RowCommand> = [
    .openInNavigationPanel, .newAgent, .newMicrospace, .newFolder, .newTextFile, .openInNewWindow, .openWith,
    .showInFinder, .rename, .duplicate, .favourite, .moveToBin,
  ]
  static let fileMenu: Set<RowCommand> = [
    .adoptIntoAgent, .newFolder, .newTextFile, .openInContentPanel, .openInNewWindow,
    .openWith,
    .showInFinder, .rename, .duplicate, .favourite, .moveToBin,
  ]

  /// A macrospace on disk: microspace `a` (expanded) with a folder and a file, and a plain
  /// folder; its rows listed (`RightClickMenuBarGuardTests` builds their menus too).
  static func diskModel() async throws -> (AppModel, ScratchDir) {
    let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    let scratch = try ScratchDir()
    let root = scratch.url.appendingPathComponent("ms").standardizedFileURL
    for folder in ["ms/a/src", "ms/docs"] { try scratch.dir(folder) }
    try scratch.file("ms/a/README.md")
    model.openTestMacrospace(root.path, microspaces: [root.appendingPathComponent("a").path])
    model.favourites = FavouriteFolders(defaults: UserDefaults(suiteName: "row-menu-plan-\(UUID())")!)
    model.useDiskLevels()
    model.setExpanded("a", true)
    func listed() -> Bool {
      ["a/README.md", "a/src", "docs"].allSatisfy { key in model.sidebarItems.contains { $0.id == AnyHashable(key) } }
    }
    for _ in 0..<300 where !listed() { try? await Task.sleep(for: .milliseconds(10)) }
    return (model, scratch)
  }

  private static let rootRow = row(.root, id: AnyHashable(MacroSpaceTree.rootKey))

  @Test func everyRowKindMatchesItsMenu() async throws {
    let (model, scratch) = try await Self.diskModel()
    defer { _ = scratch }
    func check(_ row: AppModel.SidebarItem, _ menu: Set<RowCommand>, has: Set<RowCommand>) {
      let plan = model.rowMenuPlan(for: [model.target(of: row)], row: row)
      expectOrdered(plan, "\(row.id)")
      let commands = Set(plan.joined().map(\.command))
      #expect(commands.isSubset(of: menu), "\(row.id): \(commands.subtracting(menu))")
      #expect(has.isSubset(of: commands), "\(row.id) lacks \(has.subtracting(commands))")
    }
    func row(_ key: String) throws -> AppModel.SidebarItem {
      try #require(model.sidebarItems.first { $0.id == AnyHashable(key) }, "\(key)")
    }
    check(Self.rootRow, Self.rootMenu, has: [.newFolder, .newTextFile, .showInFinder, .favourite])
    check(
      try row("a"), Self.microspaceMenu,
      has: [.openInNavigationPanel, .newAgent, .newFolder, .newTextFile, .openInNewWindow, .favourite])
    check(
      try row("docs"), Self.folderMenu,
      has: [.openInNavigationPanel, .newFolder, .newTextFile, .openInNewWindow, .rename, .duplicate, .favourite])
    check(
      try row("a/src"), Self.folderMenu,
      has: [
        .openInNavigationPanel, .newAgent, .newFolder, .newTextFile, .openInNewWindow, .rename, .duplicate,
        .favourite,
      ])
    check(
      try row("a/README.md"), Self.fileMenu,
      has: [.newFolder, .newTextFile, .rename, .duplicate, .favourite])
  }

  // MARK: The Finder's order (073438)

  /// The Open group leads a file's, a folder's, a microspace's and an agent's menu, as in
  /// the Finder.
  @Test func theOpenGroupComesFirst() async throws {
    let (model, scratch) = try await Self.diskModel()
    defer { _ = scratch }
    for key in ["a/README.md", "docs", "a"] {
      let row = try #require(model.sidebarItems.first { $0.id == AnyHashable(key) }, "\(key)")
      let plan = model.rowMenuPlan(for: [model.target(of: row)], row: row)
      #expect(plan.first?.first?.command.group == .open, "\(key): \(commands(plan))")
      #expect(plan.dropFirst().contains { $0.first?.command.group == .new }, "\(key): New follows")
    }
    let (agentModel, id) = try Self.liveAgent()
    let agent = Self.row(.session(id))
    let plan = agentModel.rowMenuPlan(for: [.session(id)], row: agent)
    #expect(plan.first?.first?.command.group == .open, "an agent: \(commands(plan))")
  }

  /// Quick Look is gone completely (153440, macs-5): no row's menu has it.
  @Test func noRowOffersQuickLook() async throws {
    let (model, scratch) = try await Self.diskModel()
    defer { _ = scratch }
    var rows = [Self.rootRow]
    for key in ["a/README.md", "docs", "a/src", "a"] {
      rows.append(try #require(model.sidebarItems.first { $0.id == AnyHashable(key) }, "\(key)"))
    }
    for row in rows {
      let titles = model.rowMenuPlan(for: [model.target(of: row)], row: row).joined().map(\.title)
      #expect(!titles.contains("Quick Look"), "\(row.id)")
    }
  }

  /// The plan's own entries carry what they act on; Rename… only with `canRename`.
  @Test func aRowsOwnEntriesCarryWhatTheyActOn() async throws {
    let (model, scratch) = try await Self.diskModel()
    defer { _ = scratch }
    let file = try #require(model.sidebarItems.first { $0.id == AnyHashable("a/README.md") })
    let entries = Array(model.rowMenuPlan(for: [model.target(of: file)], row: file).joined())
    let url = try #require(model.binnableURL(for: file.kind))
    #expect(entries.first { $0.command == .duplicate }?.run == .url(url))
    #expect(entries.first { $0.command == .newFolder }?.run == .url(url.deletingLastPathComponent()))
    #expect(entries.first { $0.command == .rename }?.run == .rename(file.id))
    let unrenamable = model.rowMenuPlan(for: [model.target(of: file)], row: file, canRename: false)
    #expect(!unrenamable.joined().contains { $0.command == .rename }, "the path bar's name above the list")
    let src = try #require(model.sidebarItems.first { $0.id == AnyHashable("a/src") })
    let newAgent = try #require(
      model.rowMenuPlan(for: [model.target(of: src)], row: src).joined().first { $0.command == .newAgent })
    guard case .newAgentHere = newAgent.run else {
      Issue.record("a folder's New Agent starts one there: \(newAgent.run)")
      return
    }
    let root = Array(model.rowMenuPlan(for: [.other], row: Self.rootRow).joined())
    #expect(root.first { $0.command == .showInFinder }?.run == .url(try #require(model.macrospaceRootFolder)))
    let favourite = try #require(root.first { $0.command == .favourite })
    #expect(favourite.run == .favourite(AppModel.GoPlace.macrospace.favouriteEntry))
    #expect(favourite.title == model.favouriteTitle(AppModel.GoPlace.macrospace.favouriteEntry))
  }

  /// Running an entry does what it says: Rename… starts the row's rename, New Folder makes
  /// one, the favourite toggles, and Open in Navigation Panel shows the folder.
  @Test func runningAnEntryActs() async throws {
    let (model, scratch) = try await Self.diskModel()
    defer { _ = scratch }
    let file = try #require(model.sidebarItems.first { $0.id == AnyHashable("a/README.md") })
    let entries = Array(model.rowMenuPlan(for: [model.target(of: file)], row: file).joined())
    model.perform(try #require(entries.first { $0.command == .rename }))
    #expect(model.renamingRowID == file.id)
    let folder = try #require(model.macrospaceRootFolder)
    let before = try FileManager.default.contentsOfDirectory(atPath: folder.path).count
    let root = Array(model.rowMenuPlan(for: [.other], row: Self.rootRow).joined())
    model.perform(try #require(root.first { $0.command == .newFolder }))
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == before + 1)
    let entry = AppModel.GoPlace.macrospace.favouriteEntry
    let wasFavourite = model.favourites.contains(entry)
    model.perform(try #require(root.first { $0.command == .favourite }))
    #expect(model.favourites.contains(entry) != wasFavourite)
    // Open in Navigation Panel (macs-16): the folder becomes the list's root, and the root
    // shown has none (a plain folder as the root settles since 184425).
    let src = try #require(model.sidebarItems.first { $0.id == AnyHashable("a/src") })
    let open = try #require(
      model.rowMenuPlan(for: [model.target(of: src)], row: src).joined().first {
        $0.command == .openInNavigationPanel
      })
    #expect(open.title == AppModel.openInNavigationPanelTitle)
    #expect(open.run == .listRoot("a/src"))
    model.perform(open)
    #expect(model.shownListRoot == "a/src")
    #expect(model.navigationPanelKey(of: src) == nil, "the root already shown")
  }

  /// The menu `fillRowMenu` builds, offscreen, is the plan: its titles in order, a divider
  /// between two groups, each item's mark and greying.
  @Test func theRowMenuIsThePlan() async throws {
    let (model, scratch) = try await Self.diskModel()
    defer { _ = scratch }
    let list = ListNavigatorController(
      model: model,
      manager: WindowManager(notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil)))
    for key in ["a", "docs", "a/src", "a/README.md"] {
      let row = try #require(model.sidebarItems.first { $0.id == AnyHashable(key) })
      let plan = model.rowMenuPlan(for: [model.target(of: row)], row: row)
      let menu = NSMenu()
      list.fillRowMenu(menu, rows: [row], canRename: true)
      let expected = plan.map { $0.map(\.title) }.joined(separator: ["-"])
      #expect(menu.items.map { $0.isSeparatorItem ? "-" : $0.title } == Array(expected), "\(key)")
      #expect(menu.items.allSatisfy { $0.isSeparatorItem || $0.target != nil || $0.submenu != nil }, "\(key)")
    }
  }

  /// 105349 (D7, D8): several rows start with a greyed count line; with no common action
  /// the menu is that line and a greyed "Nothing applies" line.
  @Test func severalRowsGetACountLineAndANothingInCommonLine() async throws {
    let (model, scratch) = try await Self.diskModel()
    defer { _ = scratch }
    let list = ListNavigatorController(
      model: model,
      manager: WindowManager(notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil)))
    let docs = try #require(model.sidebarItems.first { $0.id == AnyHashable("docs") })
    let readme = try #require(model.sidebarItems.first { $0.id == AnyHashable("a/README.md") })
    let menu = NSMenu()
    list.fillRowMenu(menu, rows: [docs, readme], canRename: true)
    #expect(menu.items.first?.title == "2 rows selected")
    #expect(menu.items.first?.isEnabled == false)
    #expect(menu.items.dropFirst().first?.isSeparatorItem == true)
    let none = NSMenu()
    list.fillRowMenu(none, rows: [Self.rootRow, readme], canRename: true)
    #expect(none.items.map(\.title) == ["2 rows selected", "Nothing applies to all 2 rows"])
    #expect(none.items.allSatisfy { !$0.isEnabled })
  }

  /// 105349 (F3): a single document agent row's plan has no selection action of the added
  /// items, so its own menu is unchanged.
  @Test func aSingleDocumentAgentRowKeepsItsOwnMenu() {
    let place = AppModel.FileAgentPlace(
      fileKey: "notes", microspaceID: microspaceID("a"), path: "notes.md", url: nil, viewer: nil,
      conversation: "2026-11-29-220000+1100")
    let row = Self.row(.fileAgent(place), id: AnyHashable("notes.md.agent"))
    let plan = model.rowMenuPlan(for: [.dormant(place)], row: row)
    let added = plan.joined().compactMap(\.selectionAction).filter(\.isAddedItem)
    #expect(added.isEmpty)
  }

  /// 105349: Favourites on several rows adds each, then removes each when all are in.
  @Test func favouriteOnSeveralRowsAddsThenRemovesAll() async throws {
    let (model, scratch) = try await Self.diskModel()
    defer { _ = scratch }
    let rows = try ["docs", "a/src"].map { key in
      try #require(model.sidebarItems.first { $0.id == AnyHashable(key) })
    }
    let targets = rows.map { model.target(of: $0) }
    let entries = targets.compactMap { model.favouriteURL(of: $0) }.map(FavouriteFolders.entry)
    #expect(entries.count == 2)
    model.performSelection(.favourite, on: targets)
    for entry in entries { #expect(model.favourites.contains(entry)) }
    model.performSelection(.favourite, on: targets)
    for entry in entries { #expect(!model.favourites.contains(entry)) }
  }

  /// 105349: Duplicate on several rows copies each one.
  @Test func duplicateOnSeveralRowsCopiesEachRow() async throws {
    let (model, scratch) = try await Self.diskModel()
    defer { _ = scratch }
    let rows = try ["docs", "a/src"].map { key in
      try #require(model.sidebarItems.first { $0.id == AnyHashable(key) })
    }
    let targets = rows.map { model.target(of: $0) }
    let urls = targets.compactMap { model.duplicableURL(of: $0) }
    #expect(urls.count == 2)
    let before = try urls.map { try FileManager.default.contentsOfDirectory(atPath: $0.deletingLastPathComponent().path).count }
    model.performSelection(.duplicate, on: targets)
    let after = try urls.map { try FileManager.default.contentsOfDirectory(atPath: $0.deletingLastPathComponent().path).count }
    #expect(after[0] == before[0] + 1)
    #expect(after[1] == before[1] + 1)
  }

  /// 105349 (F3): two inactive document agents have a menu, and one keeps its own.
  @Test func twoStoredDocumentAgentsOfferStartAndMoveToBin() {
    let place = AppModel.FileAgentPlace(
      fileKey: "notes", microspaceID: microspaceID("a"), path: "notes.md", url: nil, viewer: nil,
      conversation: "2026-11-29-220000+1100")
    let other = AppModel.FileAgentPlace(
      fileKey: "todo", microspaceID: microspaceID("a"), path: "todo.md", url: nil, viewer: nil,
      conversation: "2026-11-29-220001+1100")
    let common = model.commonActions(for: [.dormant(place), .dormant(other)])
    #expect(common.contains(.start) && common.contains(.moveToBin) && common.contains(.archive))
    #expect(!common.contains(.openInFinder), "a dormant agent has no folder")
  }

  /// A path bar name's menu is its row's in the tree: the list's rows with Rename…, the
  /// root above them without.
  @Test func aPathBarNamesMenuIsItsTreeRows() async throws {
    let (model, scratch) = try await Self.diskModel()
    defer { _ = scratch }
    let list = ListNavigatorController(
      model: model,
      manager: WindowManager(notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil)))
    model.selectTreeRow("a/README.md")
    func titles(_ fill: (NSMenu) -> Void) -> [String] {
      let menu = NSMenu()
      fill(menu)
      return menu.items.map { $0.isSeparatorItem ? "-" : $0.title }
    }
    let parts = model.listPath
    #expect(parts.contains { $0.isListed })
    for part in parts {
      let path = titles { list.fillPathMenu($0, part) }
      if part.isListed {
        let row = try #require(model.listItems.first { $0.id == part.key })
        #expect(path == titles { list.fillRowMenu($0, rows: [row], canRename: true) }, "\(part.key)")
      } else if part.key == AnyHashable(MacroSpaceTree.rootKey) {
        #expect(path == titles { list.fillRowMenu($0, rows: [Self.rootRow], canRename: false) })
      }
      #expect(!path.isEmpty, "\(part.key)")
    }
  }
}
