import Foundation
import Testing

@testable import fx_macroscope
import MacsModel

/// The list's root (macs-3): column 1 shows the root's row and the tree below it; ⌘↓ moves
/// it, back and forward cover it, a missing root falls back, the window's title is its
/// path (the folder-root design), and agents outside it that need the human are counted for the
/// macrospace's favourite.
@MainActor
struct ListRootTests {
  let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
  let writes = CollapsedWrites()
  let root = "/tmp/list-root-ms"

  private func open(listRoot: String = MacroSpaceTree.rootKey) {
    model.openTestMacrospace(
      root, microspaces: [root + "/group/a", root + "/group/b", root + "/c"],
      listRoot: listRoot, collapsedWrites: writes)
  }

  private func id(_ path: String) -> MicroSpace.ID {
    MicroSpace(url: URL(fileURLWithPath: root + "/" + path)).id
  }

  /// The tree rows of the list, as `path@depth`.
  private var listed: [String] {
    model.listItems.compactMap { item in
      switch item.kind {
      case .folder(let node), .directory(let node), .microspace(_, let node):
        "\(node.path)@\(item.depth)"
      default: nil
      }
    }
  }

  private func row(_ path: String) throws -> AppModel.SidebarItem {
    try #require(
      model.listItems.first { item in
        switch item.kind {
        case .folder(let node), .directory(let node), .microspace(_, let node):
          node.path == path
        default: false
        }
      })
  }

  /// At the macrospace the tree sits under its root row (backlog 20261129233505), with the
  /// top Omniservices group after it (item 230657).
  @Test func theMacrospaceRootListsTheWholeTreeUnderItsRow() {
    open()
    #expect(listed == ["c@1", "group@1", "group/a@2", "group/b@2"], "microspaces first, as the sidebar")
    let tops = model.listItems.filter { $0.depth == 0 }.map(\.id)
    #expect(
      tops == [AnyHashable(MacroSpaceTree.rootKey), AnyHashable(ServicesGroupID(scope: .top))],
      "the root row, then Omniservices")
  }

  /// ⌥-click on a triangle (review of macs-3, item 5): every level, even rows not loaded yet.
  @Test func optionClickOpensAndClosesEveryLevel() throws {
    open()
    let group = try row("group")
    model.setListExpanded(group, true, deep: true)
    #expect(model.isExpanded("group") && model.isExpanded("group/a") && model.isExpanded("group/b"))
    model.setListExpanded(group, false, deep: true)
    #expect(!model.isExpanded("group") && !model.isExpanded("group/a") && !model.isExpanded("group/b"))
    model.setListExpanded(group, true)
    #expect(model.isExpanded("group"))
    #expect(!model.isExpanded("group/a"), "a plain click opens one level")
  }

  @Test func aFolderRootListsOnlyWhatIsUnderIt() {
    open(listRoot: "group")
    #expect(model.shownListRoot == "group")
    #expect(listed == ["group@0", "group/a@1", "group/b@1"], "the root's own row heads it")
  }

  /// Tour finding 54: the root's row collapses like any other, leaving itself alone.
  @Test func theRootsRowCollapsesToItself() throws {
    open(listRoot: "group")
    model.setListExpanded(try row("group"), false)
    #expect(listed == ["group@0"])
    model.setListExpanded(try row("group"), true)
    #expect(listed == ["group@0", "group/a@1", "group/b@1"])
  }

  /// A root that was closed in the macrospace's tree opens when it becomes the root.
  @Test func aFolderOpensWhenItBecomesTheRoot() throws {
    open()
    model.setListExpanded(try row("group"), false)
    #expect(model.openListRow(try row("group")))
    #expect(model.isExpanded("group"))
    #expect(listed == ["group@0", "group/a@1", "group/b@1"])
  }

  /// The design's D3: ⌘↓ or a double-click on the root's own row does nothing.
  @Test func openingTheRootsOwnRowDoesNothing() throws {
    open(listRoot: "group")
    #expect(!model.openListRow(try row("group")))
    #expect(model.macroWindow.listRoot == "group")
    #expect(writes.states.isEmpty)
  }

  /// At a fallback root the saved key stays, so the gone folder still comes back.
  @Test func openingAFallbackRootsRowKeepsTheSavedKey() throws {
    open(listRoot: "group/gone")
    #expect(!model.openListRow(try row("group")))
    #expect(model.macroWindow.listRoot == "group/gone")
  }

  @Test func commandDownOnAFolderMakesItTheRootAndSavesIt() throws {
    open()
    #expect(model.openListRow(try row("group")))
    #expect(model.macroWindow.listRoot == "group")
    #expect(writes.states.last?.root == "group")
  }

  @Test func backAndForwardCrossRoots() {
    open()
    model.setListRoot("group")
    model.setListRoot("group/a")
    model.goBack()
    #expect(model.macroWindow.listRoot == "group")
    model.goBack()
    #expect(model.macroWindow.listRoot == MacroSpaceTree.rootKey)
    model.goForward()
    #expect(model.macroWindow.listRoot == "group")
  }

  /// arch/reviewer's macs-3 review, item 3: each step keeps the root with the place, and
  /// back from a root change is one step that restores both, with no step that changes
  /// nothing.
  @Test func backRestoresTheRootAndThePlaceTogether() {
    open()
    model.selectMacromail()
    model.recordPlace()
    model.setListRoot("group")
    #expect(model.macroWindow.places.current == Stop(.macromail, root: "group"))
    model.goBack()
    #expect(model.macroWindow.listRoot == MacroSpaceTree.rootKey)
    #expect(model.macroWindow.isMacromailSelected)
    #expect(!model.macroWindow.places.canGoBack, "no extra step for the root before")
  }

  /// arch/reviewer's macs-3 review, item 2: a change of shape keeps the nodes of the rows
  /// that stay, so the outline applies it as a diff rather than a reload.
  @Test func aChangeOfShapeKeepsTheNodesOfRowsThatStay() throws {
    open()
    let group = try row("group")
    let before = ListNode.tree(model.listItems)
    let rootKey = AnyHashable(MacroSpaceTree.rootKey)
    let rootNode = try #require(before.first { AnyHashable($0.item.id) == rootKey })
    let groupNode = try #require(rootNode.children.first { $0.item.id == group.id })
    #expect(groupNode.children.count == 2)
    model.setListExpanded(group, false)
    let after = ListNode.tree(model.listItems, reusing: before)
    #expect(after.map { AnyHashable($0.item.id) } == before.map { AnyHashable($0.item.id) })
    #expect(zip(before, after).allSatisfy { $0 === $1 })
    #expect(groupNode.children.isEmpty)
    let rootAfter = after.first { AnyHashable($0.item.id) == rootKey }
    #expect(rootAfter?.children.contains { $0 === groupNode } == true, "the same node")
    let fresh = ListNode.tree(model.listItems)
    #expect(!zip(fresh, after).contains { $0 === $1 }, "no old nodes, all new")
  }

  @Test func aMissingRootFallsBackToItsNearestFolderAndKeepsTheSavedKey() {
    open(listRoot: "group/gone")
    #expect(model.shownListRoot == "group")
    #expect(model.macroWindow.listRoot == "group/gone")
    #expect(listed == ["group@0", "group/a@1", "group/b@1"])
  }

  @Test func aRootWithNothingLeftFallsBackToTheMacrospace() {
    open(listRoot: "nowhere/deeper")
    #expect(model.shownListRoot == MacroSpaceTree.rootKey)
    #expect(model.windowTitle == model.displayName)
  }

  // MARK: The window's title (111915)

  private var dash: String { AppModel.titleSeparator }

  @Test func theTitleIsTheMacrospaceWithNothingSelected() {
    open()
    #expect(model.windowTitle == model.displayName)
  }

  @Test func theListRootNeverChangesTheTitle() {
    open(listRoot: "group")
    #expect(model.windowTitle == model.displayName)
    model.applyListRoot("group/a")
    #expect(model.windowTitle == model.displayName)
    #expect(!model.windowTitle.contains("\u{203A}"), "no path")
  }

  @Test func anAgentIsTitledByItsMicrospaceAndItsName() throws {
    open(listRoot: "group")
    let session = try #require(model.newSession(in: id("group/a")))
    #expect(model.store.selectedSession?.id == session)
    let name = try #require(model.store.session(session)).title
    #expect(model.windowTitle == [model.displayName, "a", name].joined(separator: dash))
  }

  @Test func selectingAnotherAgentChangesTheTitle() throws {
    open()
    let first = try #require(model.newSession(in: id("group/a")))
    let before = model.windowTitle
    let second = try #require(model.newSession(in: id("group/b")))
    #expect(first != second)
    #expect(model.windowTitle != before)
    #expect(model.windowTitle.contains("\(dash)b\(dash)"))
  }

  @Test func theRowsOfNoMicrospaceAreTitledByTheirOwnName() {
    open()
    let macrospace = model.displayName
    model.selectMacromail()
    #expect(model.windowTitle == macrospace + dash + "Macromail")
    model.selectAudit()
    #expect(model.windowTitle == macrospace + dash + "Audit")
    model.selectPacer()
    #expect(model.windowTitle == macrospace + dash + "Pacer")
    model.selectProviders()
    #expect(model.windowTitle == macrospace + dash + "Providers")
  }

  @Test func resumingLocatorAndMcpAreTitledByTheirRowNames() {
    open()
    model.selectResuming()
    #expect(model.windowTitle == model.displayName + dash + ResumingSidebarRow.title)
    model.selectLocation()
    #expect(model.windowTitle == model.displayName + dash + LocationRow.title)
    model.selectMcpServers()
    #expect(model.windowTitle == model.displayName + dash + McpServersRow.title)
  }

  @Test func anAgentWithNoNameYetIsNewAgent() throws {
    open()
    let session = try #require(model.newSession(in: id("group/a")))
    model.store.renameSession(session, to: nil)
    #expect(try #require(model.store.session(session)).title == Session.newAgentName, "a fresh agent is unnamed")
    #expect(model.windowTitle == [model.displayName, "a", Session.newAgentName].joined(separator: dash))
  }

  /// A microspace row is `macrospace — microspace`, even with an agent shown before
  /// (the analysis; 111915). A shell is the same agent's selection, so it has the agent's title.
  @Test func aMicrospaceRowIsTitledByItsMicrospace() throws {
    open()
    _ = try #require(model.newSession(in: id("group/a")))
    #expect(model.windowTitle.contains("\(dash)a\(dash)"))
    model.selectTreeRow("group/b")
    #expect(model.windowTitle == model.displayName + dash + "b")
    model.clickTreeRow("c")
    #expect(model.windowTitle == model.displayName + dash + "c")
  }

  @Test func aFolderRowLeavesTheTitleOnTheAgentShown() throws {
    open()
    _ = try #require(model.newSession(in: id("group/a")))
    let before = model.windowTitle
    model.selectTreeRow("group")
    #expect(model.windowTitle == before, "the pane still shows the agent")
  }

  /// A click clears the agent: the pane shows the row's placeholder, and so does the title.
  @Test func aClickOnAFolderRowTitlesTheMacrospaceAlone() throws {
    open()
    _ = try #require(model.newSession(in: id("group/a")))
    model.clickTreeRow("group")
    #expect(model.windowTitle == model.displayName)
  }

  @Test func aClickOnAMicrospaceRowAfterAnAgentTitlesTheMicrospace() throws {
    open()
    _ = try #require(model.newSession(in: id("group/a")))
    model.clickTreeRow("group/b")
    #expect(model.windowTitle == model.displayName + dash + "b")
  }

  @Test func noTitleHasADanglingOrDoubledDash() throws {
    open()
    var titles = [model.windowTitle]
    _ = try #require(model.newSession(in: id("c")))
    titles.append(model.windowTitle)
    model.selectMacromail()
    titles.append(model.windowTitle)
    model.selectAudit()
    titles.append(model.windowTitle)
    model.clickTreeRow("group/b")
    titles.append(model.windowTitle)
    model.clickTreeRow("group")
    titles.append(model.windowTitle)
    for title in titles {
      #expect(!title.hasPrefix(dash.trimmingCharacters(in: .whitespaces)), "\(title)")
      #expect(!title.hasSuffix(dash.trimmingCharacters(in: .whitespaces)), "\(title)")
      #expect(!title.contains(dash + dash), "\(title)")
      #expect(!title.contains("\u{2014}  \u{2014}"), "\(title)")
    }
  }

  @Test func agentsOutsideTheRootThatNeedYouAreCounted() throws {
    open(listRoot: "group")
    let inside = try #require(model.newSession(in: id("group/a")))
    let outside = try #require(model.newSession(in: id("c")))
    #expect(model.needsYouOutsideRoot == 0)
    model.store.markNeedsAttention(inside)
    model.store.recordAgentStatus(inside, .hasQuestion)
    #expect(model.needsYouOutsideRoot == 0, "inside the root it shows in the list")
    model.store.markNeedsAttention(outside)
    model.store.recordAgentStatus(outside, .hasQuestion)
    #expect(model.needsYouOutsideRoot == 1)
    model.applyListRoot(MacroSpaceTree.rootKey)
    #expect(model.needsYouOutsideRoot == 0, "nothing is outside the macrospace")
  }

  /// 135300: the count follows the red-icon rule: a credit pause counts, mail alone doesn't.
  @Test func theCountFollowsTheRedIconRuleNotMail() throws {
    open(listRoot: "group")
    let mailed = try #require(model.newSession(in: id("c")))
    model.mail.stages[MailAlerts.Key(microspace: id("c"), target: .newConversation)] =
      .ended(mailed)
    #expect(model.mail.isMarked(mailed))
    #expect(model.needsYouOutsideRoot == 0, "mail alone no longer counts")
    let paused = try #require(model.newSession(in: id("c")))
    model.store.recordAgentStatus(paused, .pausedForCredit)
    #expect(model.needsYouOutsideRoot == 1, "a credit pause is red, so it counts")
  }

  /// Review of macs-3, item 6: the count follows the red-icon rule (a failed start is
  /// red; one asking is too), with the most urgent state's dot.
  @Test func aFailedAgentOutsideCountsAndTheDotIsTheMostUrgent() throws {
    open(listRoot: "group")
    let failed = try #require(model.newSession(in: id("c")))
    model.store.markStartFailed(failed)
    #expect(model.needsYouOutsideRoot == 1)
    #expect(model.needsYouOutsideRootKind == .failed)
    let asking = try #require(model.newSession(in: id("c")))
    model.store.markNeedsAttention(asking)
    model.store.recordAgentStatus(asking, .hasQuestion)
    #expect(model.needsYouOutsideRoot == 2)
    #expect(model.needsYouOutsideRootKind.map { $0 < .failed } == true, "waiting on you outranks a failure")
  }

  /// A root inside a microspace: an agent is inside when its row is (its home's folder).
  @Test func anAgentWhoseHomeIsUnderAFolderRootIsInsideIt() throws {
    open(listRoot: "c/src")
    let home = try #require(model.newSession(in: id("c")))
    model.store.markStarting(home)
    // Named, so the harness's tree (`FakeNavTree`) places it.
    model.store.recordConversation(home, conversation: "run-home")
    model.store.recordPackageIn(home, folder: "src")
    model.store.markNeedsAttention(home)
    model.store.recordAgentStatus(home, .hasQuestion)
    #expect(model.needsYouOutsideRoot == 0, "its row is under the root")
    let atRoot = try #require(model.newSession(in: id("c")))
    model.store.markNeedsAttention(atRoot)
    model.store.recordAgentStatus(atRoot, .hasQuestion)
    #expect(model.needsYouOutsideRoot == 1, "the microspace's own rows are outside its folder")
  }

  @Test func theRootRoundTripsThroughTheSettings() {
    let settings = MacroSpaceSettings(defaults: UserDefaults(suiteName: "list-root-\(UUID())")!)
    settings.setSidebar(.init(collapsed: ["b"], agentFilter: .all, root: "group/a"), for: "/ms")
    #expect(settings.sidebar(for: "/ms")?.root == "group/a")
    settings.setSidebar(.init(agentFilter: .all), for: "/ms")
    #expect(settings.sidebar(for: "/ms")?.root == MacroSpaceTree.rootKey)
  }

  /// 053951's owner rule for a folder and a reminder: the click leaves no owner and no
  /// tree, nothing is stored under their keys, and the agent's column is back when it is
  /// selected again.
  @Test func aFolderOrReminderRowOwnsNoLayout() throws {
    open()
    let agent = try #require(model.newSession(in: id("group/a")))
    // The agent needs a conversation for a key of its own; without one it has no row.
    let stamp = "2026-12-13-070000+0800"
    model.store.recordConversation(agent, conversation: "\(stamp)-owner", stamp: stamp)
    model.select(agent)
    let owner = try #require(model.selectedItemKey)
    model.showInRow(.toolCalls)
    #expect(model.selectedRow?.index(of: .toolCalls) != nil)
    for key in ["group", AppModel.reminderKey(stamp: "t", id: "r")] {
      model.clickTreeRow(key)
      #expect(model.selectedItemKey == nil)
      #expect(model.selectedTree == nil)
      model.showInRow(.toolCalls)
      let stored = model.layouts.file.items.map(\.item)
      let foreign = stored.filter { !ContentOwner.hasContent($0) }
      #expect(foreign.isEmpty)
      let kept = model.layouts.row(for: owner)
      #expect(kept.index(of: .toolCalls) != nil, "the click left the agent's layout alone")
    }
    model.select(agent)
    #expect(model.selectedItemKey == owner)
    #expect(model.selectedRow?.index(of: .toolCalls) != nil)
  }

  /// The same for every other row with no content: Location, MCP Servers, Resuming, an
  /// orphaned file conversation, a Services group, a microspace, Default Provider and a
  /// viewer that has gone (no session: a nil owner like the orphan). Re-selecting the agent
  /// brings its layout back (053951's owner test; a shell selects its agent).
  @Test func everyRowWithNoContentOwnsNothingAndTheLayoutComesBack() throws {
    open()
    let agent = try #require(model.newSession(in: id("group/a")))
    let stamp = "2026-12-13-070200+0800"
    model.store.recordConversation(agent, conversation: "\(stamp)-none", stamp: stamp)
    model.select(agent)
    let owner = try #require(model.selectedItemKey)
    model.showInRow(.toolCalls)
    let orphan = FileOrphan(
      microspaceID: id("c"), conversation: "x", path: "gone.md", package: nil)
    let selections: [(String, () -> Void)] = [
      ("Location", { model.selectLocation() }),
      ("MCP Servers", { model.selectMcpServers() }),
      ("Resuming", { model.selectResuming() }),
      ("an orphan", { model.selectOrphan(orphan) }),
      ("a Services group", { model.selectServicesGroup(.top) }),
      ("a microspace", { model.clickTreeRow("c") }),
      ("a gone viewer", { model.setSelectedViewer(UUID()) }),
      ("Default Provider", { model.selectDefaultProvider() }),
    ]
    for (name, select) in selections {
      select()
      #expect(model.selectedItemKey == nil, "\(name) owns nothing")
      #expect(model.selectedTree == nil, "\(name) shows no tree")
      #expect(model.layouts.row(for: owner).index(of: .toolCalls) != nil, "\(name) left the agent's row")
      model.select(agent)
      #expect(model.selectedItemKey == owner, "back from \(name)")
      #expect(model.selectedRow?.index(of: .toolCalls) != nil, "back from \(name)")
    }
    let foreign = model.layouts.file.items.map(\.item).filter { !ContentOwner.hasContent($0) }
    #expect(foreign.isEmpty)
  }

  /// A default's Tool Calls enter a fresh agent's row (so its tree holds them); a row of
  /// an item with no agent never gets them.
  @Test func aFreshAgentTakesTheDefaultsToolCallsAndAMailRowDoesNot() throws {
    open()
    let both = ContentTree.leaf(tabs: [.conversation, .toolCalls], front: nil)
    model.layouts.useDefaults(DefaultTrees(trees: [.folderAgent: both, .macromail: both]))
    let agent = try #require(model.newSession(in: id("group/a")))
    let stamp = "2026-12-13-070100+0800"
    model.store.recordConversation(agent, conversation: "\(stamp)-def", stamp: stamp)
    model.select(agent)
    #expect(model.selectedHasAgent)
    #expect(model.selectedRow?.columns.map(\.content) == [.conversation, .toolCalls])
    #expect(model.selectedTree?.contents == [.conversation, .toolCalls])
    #expect(model.layouts.file.items.isEmpty, "the default row is never stored")
    // Select away and back: Tool Calls shows once.
    model.selectMacromail()
    #expect(!model.selectedHasAgent)
    #expect(model.selectedRow?.index(of: .toolCalls) == nil)
    model.select(agent)
    #expect(model.selectedRow?.columns.map(\.content) == [.conversation, .toolCalls])
    // Close Tool Calls by hand: it stays closed through a selection away and back.
    let at = try #require(model.selectedRow?.index(of: .toolCalls))
    model.closeRowColumn(at: at, confirm: { _ in true })
    #expect(model.selectedRow?.columns.map(\.content) == [.conversation])
    model.selectMacromail()
    model.select(agent)
    #expect(model.selectedRow?.columns.map(\.content) == [.conversation])
    #expect(model.selectedTree?.contents == [.conversation])
  }
}
