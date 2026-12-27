import AppKit
import Foundation
import MacroHarness
import MacsSharedCore
import MacsTerminal
import MicroProtocol
import Testing

@testable import fx_macroscope
import MacsModel

/// The sidebar's tree nodes and the sidebar state saved per macrospace. The tree's shape
/// is the harness's (macs-12); `SidebarModelTests` feed it one (`FakeNavTree`).
struct MacroSpaceTreeTests {
  @Test func aNodesFolderNameIsItsPathsLastComponentWhateverItIsCalled() {
    let renamed = MacroSpaceTree.Node(
      path: "group/2026-11-15-scratch-171111", name: "news", kind: .folder)
    #expect(renamed.folderName == "2026-11-15-scratch-171111")
    #expect(MacroSpaceTree.Node(path: "x", name: "y", kind: .folder).folderName == "x")
  }

  @Test func theSidebarStateRoundTripsThroughThisMacsSettings() {
    let settings = MacroSpaceSettings(
      defaults: UserDefaults(suiteName: "sidebar-state-\(UUID())")!)
    #expect(settings.sidebar(for: "local:/ms") == nil, "nothing saved: the defaults")
    let state = MacroSpaceFolder.SidebarState(
      collapsed: [".", "scopes", "it's here", #"both ' and ""#], expanded: ["docs"],
      agentFilter: .active, showsHiddenFiles: true)
    settings.setSidebar(state, for: "local:/ms")
    #expect(settings.sidebar(for: "local:/ms") == state, "any path, quotes and all")
    #expect(settings.sidebar(for: "local:/other") == nil, "each macrospace its own")
  }

}

@MainActor
struct SidebarModelTests {
  let factory = FakeSessionPaneFactory()
  let model: AppModel
  let writes = CollapsedWrites()
  let root = "/tmp/sidebar-ms"

  init() {
    model = AppModel(factory: factory, validate: { .success($0) })
  }

  private func open(collapsed: Set<String> = []) {
    model.openTestMacrospace(
      root, microspaces: [root + "/group/a", root + "/group/b", root + "/c"],
      collapsed: collapsed, collapsedWrites: writes)
  }

  private func id(_ path: String) -> MicroSpace.ID {
    MicroSpace(url: URL(fileURLWithPath: root + "/" + path)).id
  }

  /// The frame is the harness's tree, in its order: Finder's, folders and microspaces mixed
  /// (macs-12; the store's order before).
  @Test func theFrameFollowsTheTreesOrder() throws {
    open()
    #expect(model.sidebarTree.map(\.path) == ["c", "group"])
    #expect(try top("group").children.map(\.path) == ["group/a", "group/b"])
  }

  /// The frame's top-level row at `path`.
  private func top(_ path: String) throws -> MacroSpaceTree.Node {
    try #require(model.sidebarTree.first { $0.path == path })
  }

  @Test func everythingStartsExpandedAndTheSavedCollapsedSetComesBack() {
    open(collapsed: ["group"])
    #expect(!model.isExpanded("group"))
    #expect(model.isExpanded(MacroSpaceTree.rootKey))
    #expect(model.isExpanded("c"))
  }

  @Test func collapsingSavesAndARepeatDoesNot() {
    open()
    model.setExpanded("group", false)
    model.setExpanded("group", false)
    model.setExpanded(MacroSpaceTree.rootKey, false)
    model.setExpanded("group", true)
    #expect(writes.sets == [["group"], ["group", "."], ["."]])
  }

  @Test func aFolderNeedsAttentionWhenMailWaitsBelowIt() throws {
    open()
    let group = try top("group")
    #expect(!model.needsAttention(group))
    #expect(!model.macrospaceNeedsAttention)
    model.mail.waitingCounts = [.init(microspace: id("group/b"), target: .newConversation): 1]
    #expect(model.needsAttention(group))
    #expect(!model.needsAttention(try top("c")), "c has none")
    #expect(model.macrospaceNeedsAttention)
  }

  @Test func aFolderNeedsAttentionWhenASessionBelowItAsks() throws {
    open()
    let session = try #require(model.newSession(in: id("group/a")))
    model.store.markNeedsAttention(session)
    #expect(model.store.session(session)?.needsAttention == true, "precondition: a live session")
    #expect(model.needsAttention(try top("group")))
    #expect(model.microspaceNeedsAttention(id("group/a")))
    #expect(!model.microspaceNeedsAttention(id("c")))
  }

  /// An agent held by a usage limit (macs-7) marks its collapsed rows as an ask does,
  /// and the mark lifts with the limit; it never asks, so nothing is badged.
  @Test func aLimitedAgentMarksTheRowsAboveIt() throws {
    open()
    let session = try #require(model.newSession(in: id("group/a")))
    model.store.recordActivity(session, stated: .idle)
    #expect(!model.microspaceNeedsAttention(id("group/a")))
    model.store.recordLimit(session, LimitStatus(kind: .credit))
    #expect(model.store.session(session)?.isLimited == true, "precondition: at its prompt")
    #expect(model.store.session(session)?.needsAttention == false, "not an ask")
    #expect(model.microspaceNeedsAttention(id("group/a")))
    #expect(!model.microspaceNeedsAttention(id("c")))
    #expect(model.needsAttention(try top("group")))
    #expect(model.macrospaceNeedsAttention)
    model.store.recordLimit(session, nil)
    #expect(!model.microspaceNeedsAttention(id("group/a")))
    #expect(!model.macrospaceNeedsAttention)
  }

  /// The window over a fake harness, so the Pacer row shows (macs-5).
  private func openWithHarness() {
    model.makeHarness = { root in
      WindowHarness(root: root) { _, deliver in WindowHarnessTests.FakeConnection(deliver: deliver) }
    }
    open()
  }

  private func pacing(speed: String) -> Pacing {
    let json = #"{"policy":"finish","speed":"\#(speed)","slots":0,"in_use":0,"windows":[]}"#
    let object = try? JSONSerialization.jsonObject(with: Data(json.utf8))
    return Pacing(object: object as? [String: Any] ?? [:])
  }

  /// The Pacer row sits under the root right after Macromail, with a harness only.
  @Test func thePacerRowFollowsMacromail() {
    openWithHarness()
    #expect(Array(rows().prefix(3)) == ["0:root", "1:macromail", "1:pacer"])
  }

  /// A Stopped pacer marks the collapsed root, and the mark lifts as it goes on.
  @Test func aStoppedPacerMarksTheRoot() {
    openWithHarness()
    #expect(!model.macrospaceNeedsAttention)
    model.usage.keep(pacing: pacing(speed: "stopped")) { _ in }
    #expect(model.pacerIsStopped, "precondition: scopekit reads it as Stopped")
    #expect(model.macrospaceNeedsAttention)
    model.usage.keep(pacing: pacing(speed: "on-course")) { _ in }
    #expect(!model.macrospaceNeedsAttention)
  }

  // MARK: Revealing the shown session

  @Test func aSessionShownOpensEveryRowAboveItInOneSave() throws {
    open(collapsed: [".", "group", "group/a", "c"])
    let before = model.revealCount
    _ = try #require(model.newSession(in: id("group/a")))
    #expect(model.macroWindow.collapsedFolders == ["c"], "the root, the folder and the microspace opened")
    #expect(writes.sets == [["c"]], "saved once")
    #expect(model.revealCount > before, "the sidebar is told to scroll")
  }

  @Test func reShowingTheSelectedSessionScrollsAgainWithoutSaving() throws {
    open()
    let session = try #require(model.newSession(in: id("c")))
    let before = model.revealCount
    model.select(session)
    #expect(model.revealCount == before + 1)
    #expect(writes.sets.isEmpty, "nothing was collapsed")
  }

  @Test func showingMacromailOpensTheRoot() {
    open(collapsed: [".", "group"])
    model.selectMacromail()
    #expect(model.macroWindow.collapsedFolders == ["group"])
  }

  @Test func theKeysDownToAMicrospaceAreTheRootEachFolderAndItself() {
    open()
    #expect(model.treeKeys(down: id("group/a")) == [".", "group", "group/a"])
    #expect(model.treeKeys(down: id("c")) == [".", "c"])
  }

  // MARK: The rows, flattened

  /// The rows as `depth:label`, for readable expectations.
  private func rows() -> [String] {
    model.sidebarItems.map { item in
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

  private func conversation(_ id: String, lock: Conversation.Lock = .free) -> Conversation {
    Conversation(id: id, lastActive: .now, lock: lock)
  }

  @Test func theRowsAreTheTreeInOrderWithTheirDepths() {
    model.openTestMacrospace(
      root, microspaces: [root + "/group/a", root + "/c"],
      conversations: [root + "/c": [conversation("2026-11-01-090000+1100-x")]],
      collapsedWrites: writes)
    // Files, by default: each level in Finder's order.
    #expect(
      rows() == [
        "0:root", "1:macromail", "1:c*", "2:2026-11-01-090000+1100-x", "1:group/", "2:a*",
      ])
  }

  // MARK: Every row its own (the human, 30 Nov, backlog 20261129233029)

  private func openCompactable(collapsed: Set<String> = []) {
    model.openTestMacrospace(
      root, microspaces: [root + "/group/a", root + "/tools/sub/x", root + "/c"],
      conversations: [root + "/c": [conversation("2026-11-01-090000+1100-x")]],
      collapsed: collapsed, collapsedWrites: writes)
  }

  /// A folder holding one folder, and a microspace holding one agent: each item on its own
  /// row (it was `tools / sub` and `c / 2026-…` until 30 Nov).
  @Test func eachFolderMicrospaceAndAgentHasItsOwnRow() throws {
    openCompactable()
    #expect(
      rows() == [
        "0:root", "1:macromail", "1:c*", "2:2026-11-01-090000+1100-x", "1:group/", "2:a*",
        "1:tools/", "2:sub/", "3:x*",
      ])
    let tools = try #require(model.sidebarItems.first { $0.id == AnyHashable("tools") })
    #expect(AppModel.disclosureKey(tools.kind) == "tools", "its chevron is its own")
  }

  /// Column 1 lists the same rows, under the macrospace's (backlog 20261129233505).
  @Test func columnOneGivesEachItemItsOwnRowToo() {
    openCompactable()
    let labels = model.listItems.map { item -> String in
      switch item.kind {
      case .folder(let node): "\(item.depth):" + node.name + "/"
      case .microspace(_, let node): "\(item.depth):" + node.name + "*"
      case .session: "\(item.depth):session"
      default: "\(item.depth):other"
      }
    }
    #expect(labels.contains("1:tools/") && labels.contains("2:sub/") && labels.contains("3:x*"))
    #expect(labels.contains("1:c*") && labels.contains("2:session"))
  }

  @Test func aCollapsedFolderHidesTheFolderInIt() {
    openCompactable(collapsed: ["tools"])
    #expect(rows().contains("1:tools/") && !rows().contains("2:sub/"))
  }

  @Test func selectingAFolderOrMicrospaceSelectsItsOwnRow() {
    openCompactable()
    model.selectTreeRow("tools")
    #expect(model.macroWindow.selectedTreeKey == "tools")
    model.selectTreeRow("c")
    #expect(model.macroWindow.selectedTreeKey == "c", "not its one agent")
    #expect(model.sidebarSelection == AnyHashable("c"))
  }

  @Test func theArrowsActOnTheFolderItself() {
    openCompactable()
    model.selectTreeRow("tools")
    #expect(model.sidebarArrow(.left, deep: false), "collapses tools")
    #expect(!model.isExpanded("tools"))
    #expect(model.isExpanded("tools/sub"), "the folder in it keeps its state")
    #expect(model.sidebarArrow(.left, deep: false), "then up")
    #expect(model.macroWindow.selectedTreeKey == MacroSpaceTree.rootKey)
  }

  @Test func aMicrospaceNeverJoinsWhatsInsideIt() throws {
    openCompactable()
    model.setAgentFilter(.active)
    let agent = try running(in: "c")
    model.select(nil)
    model.store.recordPackageIn(agent, folder: "src")
    #expect(cRows() == ["1:c*", "2:src/", "3:session"], "c keeps its own row")
    let all = rows()
    #expect(
      !all.contains("2:a*") && !all.contains("3:x*"),
      "Active lists active agents and their folders: no idle microspace (item 034051)")
  }

  // MARK: A microspace of one agent (its own row since 30 Nov)

  private func openSolo(filter: AgentFilter = .allFiles) {
    model.openTestMacrospace(
      root, microspaces: [root + "/group/a", root + "/c"],
      conversations: [
        root + "/group/a": [conversation("2026-11-01-090000+1100-x")]
      ],
      filter: filter, collapsedWrites: writes)
  }

  @Test func aMicrospaceOfOneAgentKeepsItsOwnRow() throws {
    openSolo()
    let all = rows()
    let at = try #require(all.firstIndex(of: "2:a*"))
    #expect(Array(all[at...].prefix(2)) == ["2:a*", "3:2026-11-01-090000+1100-x"])
    let item = try #require(model.sidebarItems.first { $0.id == AnyHashable("group/a") })
    guard case .microspace = item.kind else {
      Issue.record("the microspace's row is its own")
      return
    }
  }

  @Test func theAgentHasItsOwnRowUnderAll() {
    openSolo()
    #expect(rows().contains("2:a*") && rows().contains("3:2026-11-01-090000+1100-x"))
    model.setAgentFilter(.active)
    #expect(
      rows() == ["0:root", "1:macromail"],
      "inactive: not listed, nor its microspace and folder (034051)")
  }

  @Test func aSecondSessionDoesNotReshapeTheRows() throws {
    openSolo(filter: .active)
    let frame = ["0:root", "1:macromail", "1:group/", "2:a*"]
    let first = try #require(model.newSession(in: id("group/a")))
    model.store.recordConversation(first, conversation: "run-" + UUID().uuidString)
    model.select(nil)
    #expect(rows() == frame + ["3:session"], "one session")
    let second = try #require(model.newSession(in: id("group/a")))
    model.store.recordConversation(second, conversation: "run-" + UUID().uuidString)
    model.select(nil)
    #expect(rows() == frame + ["3:session", "3:session"], "two")
  }

  @Test func selectingTheMicrospaceSelectsTheMicrospace() throws {
    openSolo()
    let session = try #require(model.store.sessions(in: id("group/a")).first?.id)
    model.select(session)
    model.selectTreeRow("group/a")
    #expect(model.macroWindow.selectedTreeKey == "group/a")
    #expect(model.sidebarSelection == AnyHashable("group/a"), "not its one agent")
  }

  @Test func leftFromAnAgentSelectsItsMicrospace() throws {
    openSolo()
    let session = try #require(model.store.sessions(in: id("group/a")).first?.id)
    model.select(session)
    #expect(model.sidebarArrow(.left, deep: false))
    #expect(model.sidebarSelection == AnyHashable("group/a"))
  }

  @Test func revealingATopLevelFolderSelectsIt() throws {
    // Bug 032702: a top-level folder is a row like any other, no longer a section's header.
    openSolo()
    let session = try #require(model.store.sessions(in: id("group/a")).first?.id)
    model.select(session)
    model.setExpanded("group", false)
    model.revealTreeRow("group")
    #expect(model.sidebarSelection == AnyHashable("group"), "the folder is selected")
    model.revealTreeRow("c")
    #expect(model.sidebarSelection == AnyHashable("c"), "any other row is selected")
  }

  // MARK: Revealing a group the filter doesn't list (043404)

  /// group/ holds b, a10 and a2, all idle; c runs a session.
  private func openUnlistedGroup(_ filter: AgentFilter) throws {
    model.openTestMacrospace(
      root, microspaces: [root + "/group/b", root + "/group/a10", root + "/group/a2", root + "/c"],
      filter: filter, collapsedWrites: writes)
    _ = try running(in: "c")
  }

  @Test func revealingAnIdleGroupUnderActiveSelectsItsFirstMicrospace() throws {
    try openUnlistedGroup(.active)
    model.select(nil)
    #expect(!rows().contains("1:group/"), "group/ holds nothing running")
    model.revealTreeRow("group")
    #expect(model.sidebarSelection == AnyHashable("group/a2"), "a2 before a10 and b, as the rows read")
    #expect(rows().contains("1:group/") && rows().contains("2:a2*"), "the folder and the microspace show")
  }

  @Test func revealingAGroupOffTheSelectedPathSelectsItsFirstMicrospace() throws {
    try openUnlistedGroup(.selected)
    model.revealTreeRow("c")
    #expect(model.sidebarSelection == AnyHashable("c"))
    model.revealTreeRow("group")
    #expect(model.sidebarSelection == AnyHashable("group/a2"))
    #expect(rows().contains("1:group/") && rows().contains("2:a2*"))
  }

  @Test func theFirstMicrospaceFollowsTheRowsOrderAndIsNilOutsideAFolder() throws {
    try openUnlistedGroup(.allFiles)
    #expect(model.firstMicrospace(under: "group") == "group/a2")
    #expect(model.firstMicrospace(under: "nowhere") == nil)
    #expect(model.firstMicrospace(under: "c") == nil, "a microspace isn't a group")
  }

  @Test func aCollapsedMicrospaceKeepsItsOwnRow() {
    openSolo()
    model.setExpanded(["group/a"], false)
    #expect(rows().contains("2:a*"))
  }

  @Test func aCollapsedRowsChildrenAreLeftOut() {
    open(collapsed: ["group"])
    #expect(rows() == ["0:root", "1:macromail", "1:c*", "1:group/"])
    open(collapsed: ["."])
    #expect(rows() == ["0:root"])
  }

  @Test func activeHidesInactiveConversationsButKeepsTheOnesThatStillMatter() throws {
    let idle = "2026-11-01-090000+1100-idle"
    let held = "2026-11-02-090000+1100-held"
    let mailed = "2026-11-03-090000+1100-mailed"
    model.openTestMacrospace(
      root, microspaces: [root + "/c"],
      conversations: [
        root + "/c": [
          conversation(idle), conversation(held, lock: .held(pid: 99999)), conversation(mailed),
        ]
      ],
      filter: .active, collapsedWrites: writes)
    let c = id("c")
    let mailedRow = try #require(model.store.conversationRow(mailed, in: c))
    model.mail.stages[.init(microspace: c, target: .conversation(mailed))] = .ended(mailedRow.id)
    let ended = try #require(model.newSession(in: c))
    model.store.recordConversation(ended, conversation: "run-" + UUID().uuidString)
    model.store.markExited(ended, code: 1)
    let listed = model.sidebarItems.compactMap { item -> Session.ID? in
      if case .session(let id) = item.kind { id } else { nil }
    }
    let idleRow = try #require(model.store.conversationRow(idle, in: c))
    let heldRow = try #require(model.store.conversationRow(held, in: c))
    #expect(!listed.contains(idleRow.id), "no session running anywhere: hidden")
    #expect(listed.contains(heldRow.id), "active in another app: kept")
    #expect(listed.contains(mailedRow.id), "undelivered mail: kept")
    #expect(listed.contains(ended), "exited: kept, to restart")
    model.select(idleRow.id)
    #expect(model.isListed(try #require(model.store.session(idleRow.id))), "selected: kept")
    #expect(rows().contains("1:c*"), "the microspace stays: it holds listed rows")
  }

  @Test func sessionsAreListedByTheirShownNamesInNaturalOrder() throws {
    model.openTestMacrospace(
      root, microspaces: [root + "/c"],
      conversations: [
        root + "/c": [
          conversation("2026-11-05-090000+1100-session-10"),
          conversation("2026-11-04-090000+1100-Session-2"),
          conversation("2026-11-03-090000+1100-alpha"),
          conversation("2026-11-02-090000+1100-twin"),
          conversation("2026-11-01-090000+1100-twin"),
        ]
      ],
      collapsedWrites: writes)
    let names = { self.model.sidebarSessions(in: self.id("c")).map(\.title) }
    let ids = { self.model.sidebarSessions(in: self.id("c")).compactMap(\.conversationID) }
    #expect(names() == ["alpha", "Session-2", "session-10", "twin", "twin"])
    #expect(ids().suffix(2) == ["2026-11-01-090000+1100-twin", "2026-11-02-090000+1100-twin"])
    #expect(rows().suffix(5).map { $0.split(separator: "+").last.map(String.init) } == [
      "1100-alpha", "1100-Session-2", "1100-session-10", "1100-twin", "1100-twin",
    ])

    // Hiding inactive conversations and renaming a row both keep the sort.
    model.setAgentFilter(.active)
    let live = try #require(model.newSession(in: id("c")))
    model.store.renameSession(live, to: "beta")
    model.setAgentFilter(.allFiles)
    #expect(names() == ["beta", "alpha", "Session-2", "session-10", "twin", "twin"], "live first")
    model.store.renameSession(live, to: "zulu")
    #expect(names().first == "zulu", "a rename keeps a live row with the live")
  }

  @Test func activeSessionsComeFirstThenInactiveEachByName() throws {
    model.openTestMacrospace(
      root, microspaces: [root + "/c"],
      conversations: [
        root + "/c": [
          conversation("2026-11-05-090000+1100-delta"),
          conversation("2026-11-04-090000+1100-alpha"),
          conversation("2026-11-03-090000+1100-charlie"),
          conversation("2026-11-02-090000+1100-bravo"),
        ]
      ],
      collapsedWrites: writes)
    let sessions = { self.model.sidebarSessions(in: self.id("c")) }
    let names = { sessions().map(\.title) }
    #expect(names() == ["alpha", "bravo", "charlie", "delta"], "all inactive: by name")

    let byName = { name in try #require(sessions().first { $0.title == name }).id }
    let delta = try byName("delta")
    let bravo = try byName("bravo")
    model.store.markStarting(delta)
    model.store.markStarting(bravo)
    #expect(names() == ["bravo", "delta", "alpha", "charlie"], "active first, each group by name")

    let fresh = try #require(model.newSession(in: id("c")))
    model.store.renameSession(fresh, to: "aardvark")
    #expect(names() == ["aardvark", "bravo", "delta", "alpha", "charlie"])

    model.store.markInactive(bravo)
    #expect(names() == ["aardvark", "delta", "alpha", "bravo", "charlie"], "stopping moves it down")
  }

  @Test func theFiltersAreSavedBesideTheCollapsedSetAndARepeatIsNot() {
    open(collapsed: ["c"])
    #expect(
      model.macroWindow.agentFilter == .allFiles && !model.macroWindow.showsHiddenFiles,
      "All Files, hidden files hidden")
    model.setAgentFilter(.active)
    model.setAgentFilter(.active)
    #expect(model.macroWindow.agentFilter == .active)
    #expect(writes.states == [.init(collapsed: ["c"], agentFilter: .active)])
    model.setShowsHiddenFiles(true)
    model.setShowsHiddenFiles(true)
    #expect(writes.states.count == 2)
    #expect(writes.states.last?.showsHiddenFiles == true)
  }

  @Test func theSavedFiltersComeBack() {
    model.openTestMacrospace(
      root, microspaces: [root + "/c"], filter: .active, showsHiddenFiles: true)
    #expect(model.macroWindow.agentFilter == .active && model.macroWindow.showsHiddenFiles)
  }

  /// The bar's click reaches the tree once its fill has landed (021800), and the last of
  /// quick clicks wins; a menu's level is at once and drops a waiting click.
  @Test func theBarsChoiceWaitsForTheFillAndTheLastWins() async throws {
    open(collapsed: [])
    model.chooseAgentFilter(.active)
    #expect(model.macroWindow.agentFilter == .allFiles, "not while the fill moves")
    model.chooseAgentFilter(.selected)
    #expect(model.macroWindow.agentFilterWaiting == .selected, "the last click waits")
    // Waits for the waiting change itself, not a clock: a parallel run keeps the main actor
    // busy, and first a fixed 450 ms, then a 5 s deadline (regression run, 30 Nov) came too
    // soon.
    let change = try #require(model.macroWindow.agentFilterChange)
    await change.value
    #expect(model.macroWindow.agentFilter == .selected, "the last click wins")
    #expect(model.macroWindow.agentFilterWaiting == nil, "none waits once it lands")
    #expect(writes.states.map(\.agentFilter) == [.selected], "saved once")
    model.chooseAgentFilter(.all)
    model.setAgentFilter(.active)
    try await Task.sleep(for: AppModel.agentFilterSettle * 3)
    #expect(model.macroWindow.agentFilter == .active, "the menu's choice drops the waiting click")
    #expect(model.macroWindow.agentFilterWaiting == nil)
  }

  /// macs-11 (T2 of macs-10's review): a click still waiting when the window takes another
  /// macrospace is dropped, so that macrospace opens on its own saved filter.
  @Test func anotherMacrospaceDropsAWaitingClick() async throws {
    open(collapsed: [])
    model.chooseAgentFilter(.selected)
    let other = CollapsedWrites()
    model.openTestMacrospace(
      root + "-other", microspaces: [root + "-other/d"], filter: .active, collapsedWrites: other)
    try await Task.sleep(for: AppModel.agentFilterSettle * 3)
    #expect(model.macroWindow.agentFilter == .active, "the new macrospace's saved filter")
    #expect(other.states.isEmpty, "the old click saved nothing over it")
  }

  // MARK: The views

  /// group/a runs a session, group/b and c hold an idle conversation each.
  private func openWithOneRunning(_ filter: AgentFilter) throws -> Session.ID {
    model.openTestMacrospace(
      root, microspaces: [root + "/group/a", root + "/group/b", root + "/c"],
      conversations: [
        root + "/group/b": [conversation("2026-11-01-090000+1100-b-idle")],
        root + "/c": [conversation("2026-11-01-090000+1100-c-idle")],
      ],
      filter: filter, collapsedWrites: writes)
    let running = try #require(model.newSession(in: id("group/a")))
    model.store.markStarting(running)
    // A row comes from the listing (macs-1): named, so the harness's tree has its node.
    model.store.recordConversation(running, conversation: "run-" + UUID().uuidString)
    model.select(nil)
    return running
  }

  @Test func allListsEveryConversation() throws {
    _ = try openWithOneRunning(.all)
    #expect(
      rows() == [
        "0:root", "1:macromail", "1:c*", "2:2026-11-01-090000+1100-c-idle", "1:group/", "2:a*",
        "3:session", "2:b*", "3:2026-11-01-090000+1100-b-idle",
      ])
  }

  /// Active lists the agents running and the folders down to them (034051).
  @Test func activeListsOnlyTheAgentsRunningAndTheirFolders() throws {
    _ = try openWithOneRunning(.active)
    #expect(
      rows() == ["0:root", "1:macromail", "1:group/", "2:a*", "3:session"],
      "the idle conversations are not listed, nor their microspaces")
  }

  @Test func activeDropsAFolderWithNothingRunningBelowIt() throws {
    let running = try openWithOneRunning(.active)
    model.store.markInactive(running)
    let fresh = try #require(model.newSession(in: id("c")))
    model.store.recordConversation(fresh, conversation: "run-" + UUID().uuidString)
    model.select(nil)
    #expect(model.store.session(fresh)?.state.isLive == true)
    #expect(
      rows() == ["0:root", "1:macromail", "1:c*", "2:session"],
      "group/ goes with its idle microspaces")
  }

  @Test func activeKeepsAConversationThatStillMatters() throws {
    let running = try openWithOneRunning(.active)
    model.store.markInactive(running)
    let b = id("group/b")
    let idle = try #require(model.store.conversationRow("2026-11-01-090000+1100-b-idle", in: b))
    let frame = ["0:root", "1:macromail"]
    let kept = frame + ["1:group/", "2:b*", "3:2026-11-01-090000+1100-b-idle"]

    model.select(idle.id)
    #expect(rows() == kept, "selected")
    model.select(nil)
    #expect(rows() == frame, "unselected, no mail: the conversation is hidden")

    model.mail.stages[.init(microspace: b, target: .conversation(idle.conversationID!))] =
      .ended(idle.id)
    #expect(rows() == kept, "undelivered mail")
  }

  @Test func sessionsKeepsAConversationActiveInAnotherApp() throws {
    model.openTestMacrospace(
      root, microspaces: [root + "/group/a", root + "/c"],
      conversations: [
        root + "/c": [conversation("2026-11-02-090000+1100-held", lock: .held(pid: 99999))]
      ],
      filter: .active, collapsedWrites: writes)
    #expect(
      rows() == [
        "0:root", "1:macromail", "1:c*", "2:2026-11-02-090000+1100-held",
      ])
  }

  @Test func activeKeepsAFailedEndedSession() throws {
    open()
    let ended = try #require(model.newSession(in: id("group/b")))
    model.store.recordConversation(ended, conversation: "run-" + UUID().uuidString)
    model.store.markExited(ended, code: 1)
    model.select(nil)
    model.setAgentFilter(.active)
    #expect(rows().contains("3:session"), "a failed exit is red, so it stays in Active (082750)")
  }

  /// Active hides an asleep session (the human, 11 Nov); only All lists it (D4, macs-8), unless
  /// it is selected, has mail or asks.
  @Test func activeHidesAPausedAgentUnlessItsSelectedOrAsking() throws {
    let running = try openWithOneRunning(.active)
    model.store.recordActivity(running, stated: .away)
    #expect(model.store.session(running)?.status == .paused)
    #expect(
      rows() == ["0:root", "1:macromail"],
      "the paused session is hidden, and its microspace and folder with it")
    let all = [
      "0:root", "1:macromail", "1:c*", "2:2026-11-01-090000+1100-c-idle", "1:group/", "2:a*",
      "3:session", "2:b*", "3:2026-11-01-090000+1100-b-idle",
    ]
    model.setAgentFilter(.allFiles)
    #expect(rows() == all, "All lists it")
    model.setAgentFilter(.active)
    let shown = ["0:root", "1:macromail", "1:group/", "2:a*", "3:session"]
    model.select(running)
    #expect(rows() == shown, "selected")
    model.select(nil)
    model.store.recordActivity(running, stated: .approval)
    #expect(rows() == shown, "asking")
  }

  /// 122247: an asleep agent that Active keeps says why in its row's tooltip; an awake one,
  /// or any other filter, says nothing.
  @Test func anAsleepAgentKeptUnderActiveSaysWhy() throws {
    let running = try openWithOneRunning(.active)
    let item = AppModel.SidebarItem(kind: .session(running), depth: 0, id: AnyHashable(running))
    #expect(model.listRowLook(of: item).help.contains("Asleep") == false, "awake")
    model.store.recordActivity(running, stated: .away)
    model.select(running)
    #expect(
      model.listRowLook(of: item).help.hasSuffix("\nAsleep, kept in the list: selected"),
      "selected")
    model.setAgentFilter(.all)
    #expect(model.listRowLook(of: item).help.contains("Asleep") == false, "only under Active")
  }

  /// 122247: an asleep agent with mail, and one asking with mail, name them in scopekit's order.
  @Test func anAsleepAgentWithMailSaysSo() throws {
    let running = try openWithOneRunning(.active)
    let item = AppModel.SidebarItem(kind: .session(running), depth: 0, id: AnyHashable(running))
    model.store.recordActivity(running, stated: .away)
    model.mail.stages[.init(microspace: id("group/a"), target: .conversation("mail-target"))] =
      .ended(running)
    #expect(
      model.listRowLook(of: item).help.hasSuffix("\nAsleep, kept in the list: has mail"),
      "mail")
    model.select(running)
    #expect(
      model.listRowLook(of: item).help.hasSuffix(
        "\nAsleep, kept in the list: selected, has mail"),
      "selected, then mail")
  }

  /// 122247: the tooltip line names each reason, joined in the order given.
  @Test func theKeptAsleepNoteNamesEachReason() {
    #expect(AppModel.staysListedNote([]) == nil)
    #expect(
      AppModel.staysListedNote([.selected, .asking, .hasMail, .hasReminder])
        == "Asleep, kept in the list: selected, asking, has mail, has a reminder")
    #expect(AppModel.staysListedNote([.hasMail]) == "Asleep, kept in the list: has mail")
    #expect(  // 111100
      AppModel.staysListedNote([.hasRunningShell]) == "Asleep, kept in the list: has a running shell")
  }

  /// 091827, changed by 000131: under Active with idle agents hidden, an asleep agent is hidden
  /// with or without a reminder; a reminder alone no longer keeps it listed. With idle agents
  /// shown it is listed, and wears an alarm clock where a plain asleep row wears the moon.
  @Test func anAsleepAgentKeptByAReminderWearsAnAlarmClock() throws {
    let running = try openWithOneRunning(.active)
    let item = AppModel.SidebarItem(kind: .session(running), depth: 0, id: AnyHashable(running))
    func session() throws -> Session { try #require(model.store.session(running)) }
    let moon = AgentStatus.asleep.look().badge
    let alarm = RowIconLook.Badge.bare("alarm.fill", .idle)
    let working = try session()
    #expect(model.isListed(working) == true, "working: listed")
    #expect(model.listRowLook(of: item).rowIcon?.badge != alarm, "working: no alarm clock")
    model.store.recordActivity(running, stated: .away)
    model.select(nil)
    #expect(model.isListed(try session()) == false, "asleep, no reminder: hidden under Active")
    model.select(running)
    #expect(model.listRowLook(of: item).rowIcon?.badge == moon, "selected only: moon")
    model.select(nil)
    let stamp = try #require(try session().stamp)
    model.applyScheduledPrompts(
      [
        ScheduledPrompt(
          id: "r1", stamp: stamp, name: "a", prompt: "p", label: "l",
          nextDue: "2030-01-01T00:00:00Z", lastRan: nil)
      ], to: id("group/a"))
    #expect(
      model.isListed(try session()) == false, "asleep with a reminder: hidden (000131)")
    model.setShowsIdleAgents(true)
    #expect(model.isListed(try session()), "idle agents shown: listed")
    #expect(model.listRowLook(of: item).rowIcon?.badge == alarm, "alarm clock")
    #expect(
      model.listState(of: item.kind)?.words() == "Asleep (with a reminder)", "the state's words")
  }

  /// With nothing running, Active lists no microspace; All Files lists every one (034051).
  @Test func activeWithNothingRunningListsNoMicrospace() throws {
    open()
    let frame = ["0:root", "1:macromail", "1:c*", "1:group/", "2:a*", "2:b*"]
    model.setAgentFilter(.active)
    #expect(rows() == ["0:root", "1:macromail"])
    model.setAgentFilter(.allFiles)
    #expect(rows() == frame)
  }

  @Test func activeListsASessionWhileItIsActive() throws {
    open()
    model.setAgentFilter(.active)
    let session = try running(in: "group/b")
    model.select(nil)
    #expect(rows() == ["0:root", "1:macromail", "1:group/", "2:b*", "3:session"])
    model.store.markInactive(session)
    #expect(rows() == ["0:root", "1:macromail"], "the session goes, its microspace and folder too")
  }

  @Test func aFolderHoldingOnlyIdleMicrospacesIsNotListedInActive() throws {
    open()
    model.setAgentFilter(.active)
    _ = try running(in: "c")
    model.select(nil)
    let folders = model.sidebarItems.filter { if case .folder = $0.kind { true } else { false } }
    #expect(folders.isEmpty, "group/ holds a and b, both idle")
    #expect(rows() == ["0:root", "1:macromail", "1:c*", "2:session"])
  }

  @Test func aSelectedPausedSessionKeepsItsRowInActive() throws {
    // A lone paused session is hidden, unless it is the shown one.
    let running = try openWithOneRunning(.active)
    model.store.recordActivity(running, stated: .away)
    #expect(rows() == ["0:root", "1:macromail"])
    model.select(running)
    #expect(rows() == ["0:root", "1:macromail", "1:group/", "2:a*", "3:session"])
    #expect(model.sidebarItems.contains { $0.id == AnyHashable(running) }, "its own row")
  }

  // MARK: Active opens and closes like the others (tour finding 58)

  /// Two microspaces with a session each, one in a subdirectory, so Active has a folder, two
  /// microspaces and a directory to open; `collapsed` is saved once they are running (a new
  /// session opens the rows above it).
  private func openBusy(collapsed: Set<String> = []) throws -> (Session.ID, Session.ID) {
    model.openTestMacrospace(
      root, microspaces: [root + "/group/a", root + "/group/b", root + "/c"],
      conversations: [root + "/c": [conversation("2026-11-01-090000+1100-c-idle")]],
      filter: .active, collapsedWrites: writes)
    let a = try running(in: "group/a")
    let b = try running(in: "group/b")
    model.store.recordWorkdir(b, cwd: "docs")
    model.select(nil)
    model.setExpanded(collapsed, false)
    return (a, b)
  }

  @Test func activeHonoursWhatIsSavedCollapsed() throws {
    _ = try openBusy(collapsed: ["group/b"])
    #expect(!model.isExpanded("group/b"), "Active reads the shared state")
    #expect(model.isExpanded("group/a"))
    #expect(rows().contains("3:session"), "a's session still shows")
    #expect(!rows().contains("3:docs/"), "b's directory is folded away")
    #expect(model.macroWindow.collapsedFolders.contains("group/b"))
  }

  @Test func activeRowsHaveADisclosure() throws {
    _ = try openBusy()
    let group = try #require(model.sidebarItems.first { AppModel.disclosureKey($0.kind) == "group" })
    #expect(model.listDisclosure(of: group) != .none)
    #expect(model.sidebarItems.contains { AppModel.disclosureKey($0.kind) == "group/a" })
  }

  @Test func theArrowsOpenAndCloseInActive() throws {
    let (a, _) = try openBusy()
    model.selectTreeRow("group")
    #expect(model.isExpanded("group"))
    #expect(model.sidebarArrow(.left, deep: false), "left closes an open row")
    #expect(!model.isExpanded("group"))
    #expect(model.macroWindow.collapsedFolders.contains("group"), "and saves it")
    #expect(model.sidebarArrow(.right, deep: false), "right opens it again")
    #expect(model.isExpanded("group"))
    model.select(a)
    #expect(model.sidebarArrow(.left, deep: false), "a session goes up to its microspace")
    #expect(model.sidebarSelection == AnyHashable("group/a"))
  }

  @Test func switchingToActiveAndBackLeavesTheSharedStateUntouched() throws {
    model.openTestMacrospace(
      root, microspaces: [root + "/group/a", root + "/group/b", root + "/c"],
      collapsed: ["group", "c"], collapsedWrites: writes)
    model.setExpanded("group/docs", true)
    let collapsed = model.macroWindow.collapsedFolders
    let expanded = model.macroWindow.expandedFolders
    let before = rows()
    for filter in [AgentFilter.active, .all, .active, .all] {
      model.setAgentFilter(filter)
      model.setShowsHiddenFiles(filter == .active)
      #expect(model.macroWindow.collapsedFolders == collapsed, "\(filter)")
      #expect(model.macroWindow.expandedFolders == expanded, "\(filter)")
    }
    #expect(rows() == before, "All comes back as it was")
  }

  @Test func everyFilterKeepsItsDisclosureAndSharesOneState() throws {
    open()
    for filter in [AgentFilter.all, .allFiles] {
      model.setAgentFilter(filter)
      #expect(
        model.sidebarItems.contains { AppModel.disclosureKey($0.kind) == "group" }, "\(filter)")
    }
    model.setExpanded("group", false)
    model.setShowsHiddenFiles(true)
    #expect(!model.isExpanded("group"), "one state, hidden files or not")
    model.setAgentFilter(.active)
    #expect(!model.isExpanded("group"), "Active reads it too")
  }

  @Test func aCollapsedRootFoldsActiveAwayToo() throws {
    _ = try openBusy(collapsed: ["."])
    #expect(rows() == ["0:root"])
    model.setAgentFilter(.allFiles)
    #expect(rows() == ["0:root"], "as in All")
  }

  @Test func anEmptyMacrospaceShowsOnlyTheRootAndMacromail() {
    model.openTestMacrospace(root, microspaces: [], filter: .active)
    #expect(rows() == ["0:root", "1:macromail"])
  }

  // MARK: The arrow keys (as Finder's list view)

  /// group/a holds a conversation; c a shell.
  private func openForArrows(collapsed: Set<String> = []) throws -> Session.ID {
    model.openTestMacrospace(
      root, microspaces: [root + "/group/a", root + "/group/b", root + "/c"],
      conversations: [
        root + "/group/a": [
          conversation("2026-11-01-090000+1100-x"), conversation("2026-11-01-090000+1100-y"),
        ]
      ],
      collapsed: collapsed, collapsedWrites: writes)
    return try #require(model.store.sessions(in: id("group/a")).first?.id)
  }

  @Test func rightExpandsACollapsedFolderAndLeavesAnExpandedOne() throws {
    _ = try openForArrows(collapsed: ["group"])
    model.selectTreeRow("group")
    #expect(model.sidebarArrow(.right, deep: false))
    #expect(model.isExpanded("group"))
    #expect(!model.sidebarArrow(.right, deep: false), "already expanded: nothing")
    #expect(model.sidebarSelection == AnyHashable("group"), "the selection stays")
    #expect(writes.sets == [[]], "saved once")
  }

  @Test func leftCollapsesAnExpandedFolderThenSelectsItsParent() throws {
    _ = try openForArrows()
    model.selectTreeRow("group/a")
    #expect(model.sidebarArrow(.left, deep: false))
    #expect(!model.isExpanded("group/a"))
    #expect(model.sidebarSelection == AnyHashable("group/a"))
    #expect(model.sidebarArrow(.left, deep: false), "then its top-level parent (bug 032702)")
    #expect(model.sidebarSelection == AnyHashable("group"))
    #expect(model.isExpanded("group"), "and nothing more collapses")
  }

  @Test func leftOnAConversationSelectsItsMicrospaceAndKeepsThePane() throws {
    let row = try openForArrows()
    model.select(row)
    #expect(model.sidebarArrow(.left, deep: false))
    #expect(model.sidebarSelection == AnyHashable("group/a"))
    #expect(model.store.selectedSessionID == row, "the right pane still shows it")
  }

  @Test func rightOnALeafDoesNothing() throws {
    let row = try openForArrows()
    model.select(row)
    #expect(!model.sidebarArrow(.right, deep: false))
    model.selectMacromail()
    #expect(!model.sidebarArrow(.right, deep: false))
  }

  @Test func leftOnMacromailSelectsTheRootAndTheRootGoesNowhere() throws {
    _ = try openForArrows()
    model.selectMacromail()
    #expect(model.sidebarArrow(.left, deep: false))
    #expect(model.sidebarSelection == AnyHashable(MacroSpaceTree.rootKey))
    #expect(model.sidebarArrow(.left, deep: false), "the root collapses")
    #expect(!model.sidebarArrow(.left, deep: false), "a collapsed root has no parent")
  }

  @Test func optionArrowsActOnEverythingInside() throws {
    _ = try openForArrows()
    model.selectTreeRow(MacroSpaceTree.rootKey)
    #expect(model.sidebarArrow(.left, deep: true))
    #expect(
      model.macroWindow.collapsedFolders == [".", ServicesGroupID.macrospaceKey, "group", "group/a", "group/b", "c"],
      "the root's Services group is inside it too")
    #expect(writes.sets.count == 1, "saved once")
    #expect(model.sidebarArrow(.right, deep: true))
    #expect(model.macroWindow.collapsedFolders.isEmpty)
    model.selectTreeRow("group")
    #expect(model.sidebarArrow(.left, deep: true))
    #expect(model.macroWindow.collapsedFolders == ["group", "group/a", "group/b"])
    #expect(model.sidebarArrow(.right, deep: false))
    #expect(model.macroWindow.collapsedFolders == ["group/a", "group/b"], "plain → opens one level")
  }

  @Test func selectingASessionOrMacromailClearsTheTreeRow() throws {
    let row = try openForArrows()
    model.selectTreeRow("group")
    model.select(row)
    #expect(model.macroWindow.selectedTreeKey == nil)
    model.selectTreeRow("group")
    model.selectMacromail()
    #expect(model.macroWindow.selectedTreeKey == nil)
    #expect(model.sidebarSelection == AnyHashable(AppModel.macromailRowID))
  }

  @Test func theRowsWithChevronsAreTheOnesTheArrowsOpen() throws {
    _ = try openForArrows()
    let keys = model.sidebarItems.compactMap { AppModel.disclosureKey($0.kind) }
    #expect(keys == [".", "c", "group", "group/a", "group/b"])
  }

  // MARK: Sessions in subdirectories (the human, 7 Nov)

  /// A running MICA session in `microspace`, with a conversation announced, so the
  /// harness's tree (`FakeNavTree`) places it.
  private func running(in microspace: String) throws -> Session.ID {
    let session = try #require(model.newSession(in: id(microspace)))
    model.store.markStarting(session)
    model.store.recordConversation(session, conversation: "run-" + UUID().uuidString)
    return session
  }

  /// c's row and the rows under it.
  private func cRows() -> [String] {
    let all = rows()
    guard let start = all.firstIndex(of: "1:c*") else { return [] }
    return ["1:c*"] + all[(start + 1)...].prefix { !$0.hasPrefix("1:") && !$0.hasPrefix("0:") }
  }

  /// macs-1 (153921): the place is the package's folder alone; a `cd` moves no row.
  @Test func anAgentChangingDirectoryMovesNoRow() throws {
    open()
    model.setAgentFilter(.active)
    let session = try running(in: "c")
    model.select(nil)
    #expect(cRows() == ["1:c*", "2:session"])

    for cwd in ["docs/api", "docs", "."] {
      model.store.recordWorkdir(session, cwd: cwd)
      #expect(cRows() == ["1:c*", "2:session"], "cd \(cwd): the row stays")
      #expect(try top("c").children.isEmpty)
    }
  }

  // MARK: One row per agent, always at home (macs-54, item 102545)

  /// Item 102545: an agent's one row stays at its home whatever it is doing; where it
  /// works is the Working In column's (`WorkingIn`). It never moves, and there is no ghost.
  @Test func aWorkingAgentAwayFromHomeStaysAtHome() throws {
    open()
    model.setAgentFilter(.active)
    let session = try running(in: "c")
    model.select(nil)
    model.store.recordPackageIn(session, folder: ".")
    model.store.recordWorkdir(session, cwd: "docs")
    model.store.recordActivity(session, stated: .working)
    #expect(
      cRows() == ["1:c*", "2:session"],
      "in a turn: the one row is at home, with no docs/ and no ghost")

    model.store.recordActivity(session, stated: .idle)
    #expect(cRows() == ["1:c*", "2:session"], "idle: still at home")
  }

  @Test func needsApprovalAndWaitingForYouStayAtHome() throws {
    open()
    model.setAgentFilter(.active)
    let session = try running(in: "c")
    model.select(nil)
    model.store.recordPackageIn(session, folder: "src")
    model.store.recordWorkdir(session, cwd: "docs")
    for activity in [MicaActivity.working, .approval, .question] {
      model.store.recordActivity(session, stated: activity)
      #expect(cRows() == ["1:c*", "2:src/", "3:session"], "\(activity)")
    }
    model.store.recordActivity(session, stated: .idle)
    #expect(cRows() == ["1:c*", "2:src/", "3:session"], "idle: at home")
    // Asleep leaves Active, so its place is checked directly.
    model.store.recordActivity(session, stated: .away)
    #expect(model.sidebarPlace(try #require(model.store.session(session))) == "src", "asleep")
  }

  /// MACS's own statuses (`Session.status`), the mapping most likely to drift from scopekit's.
  @Test func stoppingStoppedLimitedAndHeldAreAllAtHome() throws {
    open()
    model.setAgentFilter(.active)
    let session = try running(in: "c")
    model.select(nil)
    model.store.recordPackageIn(session, folder: "src")
    model.store.recordWorkdir(session, cwd: "docs")
    model.store.recordActivity(session, stated: .working)
    model.store.recordStop(session, AgentStop(state: .pending, by: "felix"))
    #expect(
      cRows() == ["1:c*", "2:src/", "3:session"], "Stopping: at home")

    model.store.recordActivity(session, stated: .idle)
    model.store.recordStop(session, AgentStop(state: .stopped, by: "felix"))
    #expect(model.store.session(session)?.status == .stopped)
    #expect(cRows() == ["1:c*", "2:src/", "3:session"], "Stopped: at home")

    model.store.recordStop(session, nil)
    model.store.recordLimit(session, LimitStatus(kind: .credit))
    #expect(model.store.session(session)?.isLimited == true)
    #expect(cRows() == ["1:c*", "2:src/", "3:session"], "Limited: at home")

    model.store.recordLimit(session, nil)
    model.store.recordPaceHold(session, .pace)
    #expect(model.store.session(session)?.status == .held(.pace))
    #expect(cRows() == ["1:c*", "2:src/", "3:session"], "Waiting for a slot: at home")
  }

  /// A run the harness holds unwatched (an inactive row with a `harnessRun`) is at home too.
  @Test func aRunTheHarnessHoldsUnwatchedIsAtHome() throws {
    open()
    let session = try running(in: "c")
    model.store.markInactive(session)
    model.store.recordPackageIn(session, folder: "src")
    model.store.recordWorkdir(session, cwd: "docs")
    model.store.setHarnessRuns([session: Session.HarnessRun(session: "s1", status: .working)])
    #expect(
      model.sidebarPlace(try #require(model.store.session(session))) == "src",
      "working unwatched: at home")
    model.store.setHarnessRuns([session: Session.HarnessRun(session: "s1", status: .running)])
    #expect(
      model.sidebarPlace(try #require(model.store.session(session))) == "src",
      "idle unwatched: at home")
  }

  /// Item 102545: the list's Working In says where the agent works, from its home, and
  /// updates as it moves; blank at home, when it isn't running, and on other rows.
  @Test func workingInSaysWhereALiveAgentWorksFromItsHome() throws {
    open()
    let session = try running(in: "c")
    let root = try #require(model.store.microspace(id("c"))).displayPath
    model.store.recordPackageIn(session, folder: "src")
    model.store.recordWorkdir(session, cwd: "src/views")
    model.store.recordActivity(session, stated: .working)
    let row = AppModel.SidebarItem.Kind.session(session)
    #expect(model.listWorkingIn(of: row) == .init(words: "./views/", path: root + "/src/views/"))
    model.store.recordWorkdir(session, cwd: "docs/plans")
    #expect(model.listWorkingIn(of: row) == .init(words: "$/docs/plans/", path: root + "/docs/plans/"))
    model.store.recordWorkdir(session, cwd: ".")
    #expect(model.listWorkingIn(of: row) == .init(words: "$/", path: root + "/"), "the microspace root")
    model.store.recordWorkdir(session, cwd: "src")
    #expect(model.listWorkingIn(of: row) == nil, "at home")
    model.store.recordWorkdir(session, cwd: "docs")
    model.store.markInactive(session)
    #expect(model.listWorkingIn(of: row) == nil, "not running: its directory is only its last")
    #expect(model.listWorkingIn(of: .root) == nil)
  }

  /// Item 023218: the list's Model says the short form of the model a live agent runs on, the
  /// whole id as its help; it follows a switch, and is blank when none is known, when the
  /// agent isn't running, and on other rows.
  @Test func modelSaysWhatALiveAgentRunsOn() throws {
    open()
    let session = try running(in: "c")
    let row = AppModel.SidebarItem.Kind.session(session)
    #expect(model.listModel(of: row) == nil, "none known yet")
    model.store.recordModel(session, "claude-opus-5-5")
    #expect(model.listModel(of: row) == .init(words: "opus-5-5", id: "claude-opus-5-5"))
    model.store.recordModel(session, "claude-sonnet-5-5")
    #expect(model.listModel(of: row) == .init(words: "sonnet-5-5", id: "claude-sonnet-5-5"), "a switch")
    model.store.recordModel(session, "accounts/fireworks/models/glm-5")
    #expect(model.listModel(of: row)?.words == "glm-5")
    model.store.recordModel(session, nil)
    #expect(model.listModel(of: row) == nil, "the summary left it out")
    model.store.recordModel(session, "claude-opus-5-5")
    model.store.markInactive(session)
    #expect(model.listModel(of: row) == nil, "not running")
    #expect(model.listModel(of: .root) == nil)
  }

  /// Item 110823: Model reads `tier (model)` as the composer does, and Provider reads the
  /// composer's provider text, the account for Claude Code only; both follow a change
  /// (`/tier`, `/provider`) and are blank when the agent isn't running.
  @Test func modelShowsTierAndProviderShowsTheLabel() throws {
    open()
    let session = try running(in: "c")
    let row = AppModel.SidebarItem.Kind.session(session)
    #expect(model.listProvider(of: row) == nil, "none known yet")
    model.store.recordModel(session, "claude-opus-5-5")
    model.store.recordProviderTier(session, provider: "Claude-Code", account: "anthropic2", tier: "large")
    #expect(model.listModel(of: row)?.words == "large (opus-5-5)")
    #expect(model.listProvider(of: row)?.words == "claude-code (anthropic2)")
    model.store.recordProviderTier(session, provider: "claude-code", account: "anthropic2", tier: "small")
    #expect(model.listModel(of: row)?.words == "small (opus-5-5)", "a /tier change")
    model.store.recordProviderTier(session, provider: "fireworks", account: "x", tier: nil)
    #expect(model.listProvider(of: row)?.words == "fireworks", "no account off Claude Code")
    #expect(model.listModel(of: row)?.words == "opus-5-5", "no tier: the bare model")
    model.store.recordProviderTier(session, provider: nil, account: nil, tier: nil)
    #expect(model.listProvider(of: row) == nil)
    model.store.recordProviderTier(session, provider: "fireworks", account: nil, tier: "small")
    model.store.markInactive(session)
    #expect(model.listProvider(of: row) == nil, "not running")
    #expect(model.listModel(of: row) == nil, "not running")
    #expect(model.listProvider(of: .root) == nil)
  }

  /// Item 110823: a `provider-changed` the pane's transcript has applied reaches the row.
  @Test func aProviderEventUpdatesTheRow() throws {
    open()
    let session = try running(in: "c")
    model.handle(
      .providerTierChanged(provider: "claude-code", account: "anthropic1", tier: "medium"), from: session)
    model.handle(.modelChanged("claude-sonnet-5-5"), from: session)
    let row = AppModel.SidebarItem.Kind.session(session)
    #expect(model.listProvider(of: row)?.words == "claude-code (anthropic1)")
    #expect(model.listModel(of: row)?.words == "medium (sonnet-5-5)")
  }

  /// Item 110823: the trail still reads as one chain of the two parts.
  @Test func theTrailIsTheProviderPartThenTheTierModelPart() {
    let trail = TranscriptStatus.trail(
      provider: "claude-code", account: "anthropic2", tier: "large", model: "claude-opus-5-5")
    #expect(trail == "claude-code (anthropic2)  ›  large (opus-5-5)")
    #expect(TranscriptStatus.tierModelText(provider: "claude-code/opus", tier: nil, model: nil) == "opus")
  }

  @Test func aWorkingDirectoryNeverPlacesARowAndHomeStandsForThePackage() throws {
    open()
    model.setAgentFilter(.active)
    let session = try running(in: "c")
    model.select(nil)
    model.store.recordWorkdir(session, cwd: "docs")
    #expect(cRows() == ["1:c*", "2:session"], "no package: the working directory places nothing")
    model.store.recordPackageIn(session, folder: "src")
    #expect(cRows() == ["1:c*", "2:src/", "3:session"], "the test's stand-in for a package in src")
  }

  /// Some filters don't list the agent at all; none lists it twice.
  @Test func noFilterShowsAnAgentTwice() throws {
    open()
    let session = try running(in: "c")
    model.select(nil)
    model.store.recordPackageIn(session, folder: ".")
    model.store.recordWorkdir(session, cwd: "docs")
    for activity in [MicaActivity.working, .idle] {
      model.store.recordActivity(session, stated: activity)
      for tab in AgentFilter.allCases {
        model.setAgentFilter(tab)
        #expect(rows().filter { $0.hasSuffix(":session") }.count <= 1, "\(tab), \(activity)")
      }
    }
  }

  @Test func twoSessionsShareADirectoryUntilTheLastLeavesOrEnds() throws {
    open()
    model.setAgentFilter(.active)
    let first = try running(in: "c")
    let second = try running(in: "c")
    let stays = try running(in: "c")
    model.select(nil)
    model.store.recordPackageIn(first, folder: "src")
    model.store.recordPackageIn(second, folder: "src")
    #expect(
      cRows() == ["1:c*", "2:session", "2:src/", "3:session", "3:session"],
      "src holds first and second; the package-less one is at the root of c")

    // A failed exit is red, so it stays in Active (082750); the row stays at its place.
    model.store.markExited(first, code: 1)
    #expect(
      cRows() == ["1:c*", "2:session", "2:src/", "3:session", "3:session"],
      "the failed one stays in Active (082750), as do the other two sessions")
    #expect(model.store.session(first).flatMap { model.sidebarPlace($0) } == "src")

    model.store.markInactive(second)
    #expect(rows().contains("2:src/"), "src/ stays: it still holds the failed one (082750)")
    #expect(model.store.session(stays)?.state.isLive == true)
  }

  @Test func theFiltersShowADirectoryWithItsSessions() throws {
    let session = try openWithOneRunning(.active)
    // Named, so the harness's tree (`FakeNavTree`) places it.
    model.store.recordConversation(session, conversation: "run-a")
    model.store.recordPackageIn(session, folder: "docs")
    #expect(
      rows() == [
        "0:root", "1:macromail", "1:group/", "2:a*", "3:docs/", "4:session",
      ], "b and c have no agent running: not listed")
    model.setAgentFilter(.allFiles)
    #expect(
      rows() == [
        "0:root", "1:macromail", "1:c*", "2:2026-11-01-090000+1100-c-idle", "1:group/", "2:a*",
        "3:docs/", "4:session", "2:b*", "3:2026-11-01-090000+1100-b-idle",
      ])
    model.setShowsHiddenFiles(true)
    #expect(rows().contains("3:docs/") && rows().contains("4:session"))
  }

  @Test func aDirectoryOpensAndClosesWithTheArrowsAndIsOpenedToRevealItsSession() throws {
    open()
    let session = try running(in: "c")
    model.store.recordPackageIn(session, folder: "docs")
    #expect(model.sidebarItems.compactMap { AppModel.disclosureKey($0.kind) }.contains("c/docs"))

    model.selectTreeRow("c/docs")
    #expect(model.sidebarArrow(.left, deep: false))
    #expect(!model.isExpanded("c/docs"))
    #expect(!rows().contains("3:session"), "collapsed: its session is hidden")
    #expect(model.sidebarArrow(.left, deep: false))
    #expect(model.sidebarSelection == AnyHashable("c"), "then up to the microspace")
    #expect(model.subtreeKeys("c") == ["c", "c/docs"])

    model.select(session)
    #expect(model.isExpanded("c/docs"), "showing the session opened its directory")
    #expect(
      model.treeKeys(down: try #require(model.store.session(session))) == [".", "c", "c/docs"])
  }

  @Test func aCollapsedDirectoryWearsTheMarkOfASessionAskingInIt() throws {
    open()
    let asking = try running(in: "c")
    let other = try running(in: "c")
    model.store.recordPackageIn(asking, folder: "docs")
    model.store.recordPackageIn(other, folder: "src")
    model.store.markNeedsAttention(asking)
    let directories = try top("c").children
    try #require(directories.map(\.path) == ["c/docs", "c/src"])
    #expect(model.needsAttention(directories[0]))
    #expect(!model.needsAttention(directories[1]))
  }

  // MARK: View › Visible Items

  private var sidebarMenu: NSMenu? {
    let owner = ViewMenuOwner(
      manager: WindowManager(
        notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil)))
    return owner.menu.items.first { $0.title == ViewMenuOwner.visibleItemsTitle }?.submenu
  }

  /// The agent filters on ⌘0 to ⌘3, then Show Hidden Files on ⇧⌘., spelt ">" (macs-8, D1 and D5;
  /// All Files, item 034051; Filter until item 140632).
  @Test func theVisibleItemsSubmenuHasTheFiltersAndShowHiddenFiles() throws {
    let menu = try #require(sidebarMenu)
    let filters = Array(menu.items.prefix(5))
    #expect(
      filters.map(\.title) == ["Selected", "Attention", "Active", "All Agents", "All Files"])
    #expect(filters.map(\.keyEquivalent) == ["0", "1", "2", "3", "4"])
    #expect(filters.allSatisfy { $0.keyEquivalentModifierMask == .command })
    #expect(filters.map(ViewMenuOwner.filter(of:)) == [.selected, .attention, .active, .all, .allFiles])
    #expect(menu.items.count == 8 && menu.items[5].isSeparatorItem)
    #expect(menu.items[7].title == "Show Idle Agents")  // 003050
    let hidden = menu.items[6]
    #expect(hidden.title == "Show Hidden Files")
    #expect(hidden.keyEquivalent == ">" && hidden.keyEquivalentModifierMask == .command)
    #expect(ViewMenuOwner.filter(of: hidden) == nil)
  }

  /// The View menu's structure and titles are `ViewMenuTests`' (item 140632).
  @Test func theViewMenuHasNoRevealNorCloseAndGoHoldsBackAndForward() throws {
    let owner = ViewMenuOwner(
      manager: WindowManager(
        notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil)))
    // Reveal in Files and Close Content Column are gone (finding 35, macs-14).
    #expect(!owner.menu.everyItem.contains { $0.title == "Reveal in Files" })
    #expect(!owner.menu.everyItem.contains { $0.title == SlotHeader.closeTitle })
    // Back and Forward are the Go menu's now (finding 32).
    let back = try #require(owner.goMenu.items.first { $0.title == ViewMenuOwner.backTitle })
    let forward = try #require(owner.goMenu.items.first { $0.title == ViewMenuOwner.forwardTitle })
    #expect(back.keyEquivalent == "[" && forward.keyEquivalent == "]")
    #expect(back.keyEquivalentModifierMask == .command && forward.keyEquivalentModifierMask == .command)
    // No window, so no history: both are disabled.
    #expect(!owner.validateMenuItem(back) && !owner.validateMenuItem(forward))
  }

  /// No other menu item takes ⌘0 to ⌘4: the whole menu bar, as the app builds it.
  /// ⌘0 to ⌘3 are the agent filters; ⌘4 is free (macs-8, D2; item 034051).
  @Test func commandZeroToFourAreTheFiltersAlone() {
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    let bar = MainMenu.build(
      file: FileMenuOwner(manager: manager).menu, view: ViewMenuOwner(manager: manager).menu,
      agent: AgentMenuOwner(manager: manager).menu)
    func items(_ menu: NSMenu) -> [NSMenuItem] {
      menu.items.flatMap { [$0] + ($0.submenu.map(items) ?? []) }
    }
    let digits = items(bar).filter {
      ["0", "1", "2", "3", "4"].contains($0.keyEquivalent)
        && $0.keyEquivalentModifierMask.intersection([.command, .shift, .option, .control])
          == .command
    }
    #expect(
      digits.map(\.title) == ["Selected", "Attention", "Active", "All Agents", "All Files"])
  }

  // MARK: The rows' icons

  @Test func everyRowWearsHumansIcon() {
    #expect(SidebarSymbols.folder == "folder", "the outline, not folder.fill")
    #expect(SidebarSymbols.microspace == "cube")
    #expect(SessionRowPresentation.kindSymbol(.microAgent) == "sparkles")
    #expect(MacromailRow.symbol == "tray.2")
    let names = [
      SidebarSymbols.folder, SidebarSymbols.microspace,
      SidebarSymbols.agent, SidebarSymbols.shell, MacromailRow.symbol,
    ]
    for name in names {
      #expect(NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil, "\(name)")
    }
  }

  /// The trailing slots keep one order and their widths (backlog 20261126223429).
  @Test func theRowSlotsRunInOneOrderAtFixedWidths() {
    #expect(
      RowSlot.allCases == [.close, .progress, .startedBy, .background, .mail, .time, .state])
    #expect(RowSlot.run(.mail, through: .state) == [.mail, .time, .state])
    #expect(RowSlot.run(.state, through: .state) == [.state])
    #expect(RowSlot.run(.state, through: .mail).isEmpty, "a backwards run is empty")
    for slot in RowSlot.allCases {
      #expect(slot.width > 0, "\(slot)")
    }
  }

  // MARK: The window's title

  /// The title is macrospace — microspace — item (111915); the subtitle
  /// still says where the shown session is.
  @Test func theWindowIsTitledByItsThreePartsAndSubtitledWhereTheSessionIs() throws {
    open()
    #expect(model.windowTitle == "sidebar-ms")
    #expect(model.windowSubtitle.isEmpty)
    let session = try #require(model.newSession(in: id("group/a")))
    let name = try #require(model.store.session(session)).title
    #expect(model.windowTitle == "sidebar-ms\(AppModel.titleSeparator)a\(AppModel.titleSeparator)\(name)")
    #expect(model.windowSubtitle == "group/a")
    model.selectMacromail()
    #expect(model.windowTitle == "sidebar-ms\(AppModel.titleSeparator)Macromail")
    #expect(model.windowSubtitle.isEmpty)
  }

  @Test func theSubtitleCarriesTheSubdirectoryASessionStartedIn() throws {
    open()
    _ = try #require(model.newSession(in: id("group/a"), directory: root + "/group/a/docs/notes"))
    #expect(model.windowSubtitle == "group/a/docs/notes")
    _ = try #require(model.newSession(in: id("c")))
    #expect(model.windowSubtitle == "c")
  }
}

/// Only shells are workers (fx-agents-arch's `2026-12-01-only-shells-are-workers-design.md`,
/// item 111725): an agent's rows are its shells alone. The channel has no workers event
/// any more (wk-macs-3), so a summary's `workers` can't reach the pane.
@MainActor
struct NoDirectWorkerRowsTests {
  /// An agent with no shells yet, over a pane of its own.
  private func agentWithShells() throws -> (AppModel, UUID, ProtocolPane) {
    let model = AppModel(
      factory: ProtocolPaneFactory(),
      launch: { _, microspace, _ in
        LaunchCommand(
          executable: "/nonexistent/fx-microharness", arguments: [], environment: [:],
          currentDirectory: microspace.url ?? URL(fileURLWithPath: "/tmp"))
      },
      validate: { .success($0) })
    let ws = URL(fileURLWithPath: "/tmp/no-workers-\(UUID())")
    model.openMicroSpace(at: ws)
    let id = try #require(model.store.sessions(in: ws.path).first?.id)
    let pane = try #require(model.pane(for: id) as? ProtocolPane)
    pane.receive(.shells([]))
    return (model, id, pane)
  }

  /// Selected (item 042437, review F2 and F3): a selected shell shows with its agent, and
  /// the agent's shell rows open, with that shell alone.
  @Test func selectedListsASelectedShellWithItsAgent() throws {
    let (model, id, pane) = try agentWithShells()
    pane.shells.update([HarnessShell(name: "1"), HarnessShell(name: "2")])
    let place = ShellPlace(owner: id, name: "2")
    model.select(id)
    model.macroWindow.panels.selectedShell = place
    model.setAgentFilter(.selected)
    #expect(model.isListed(try #require(model.store.session(id))))
    #expect(model.shellsExpanded(id), "opened above the selected shell")
    #expect(model.shellRows(of: id, depth: 1).map(\.id) == [AnyHashable(place)])
  }

  /// Selected: a selected agent's shells hide, open or not.
  @Test func selectedHidesTheShellsOfASelectedAgent() throws {
    let (model, id, pane) = try agentWithShells()
    pane.shells.update([HarnessShell(name: "1")])
    model.setShellsExpanded(id, true)
    model.select(id)
    model.setAgentFilter(.selected)
    #expect(model.isListed(try #require(model.store.session(id))))
    #expect(model.shellRows(of: id, depth: 1).isEmpty)
  }

  /// An agent's Tool Calls is a tab of its pane, never a row (design 133730): with no
  /// shells it has no chevron, and its shells alone are under it.
  @Test func anAgentHasNoToolCallsRow() throws {
    let model = AppModel(
      factory: ProtocolPaneFactory(),
      launch: { _, microspace, _ in
        LaunchCommand(
          executable: "/nonexistent/fx-microharness", arguments: [], environment: [:],
          currentDirectory: microspace.url ?? URL(fileURLWithPath: "/tmp"))
      },
      validate: { .success($0) })
    let ws = URL(fileURLWithPath: "/tmp/no-workers-\(UUID())")
    model.openMicroSpace(at: ws)
    let id = try #require(model.store.sessions(in: ws.path).first?.id)
    let pane = try #require(model.pane(for: id) as? ProtocolPane)
    pane.receive(.shells([]))
    #expect(!model.hasShellRows(id), "no shells, no chevron")
    model.setShellsExpanded(id, true)
    #expect(model.shellRows(of: id, depth: 1).isEmpty)
    pane.shells.update([HarnessShell(name: "1")])
    #expect(
      model.shellRows(of: id, depth: 1).map(\.id)
        == [AnyHashable(ShellPlace(owner: id, name: "1"))])
  }
}
