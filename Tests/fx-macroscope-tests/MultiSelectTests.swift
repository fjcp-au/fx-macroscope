import Foundation
import Testing

@testable import fx_macroscope
import MacsModel

/// Several rows selected at once in the sidebar (fx-agents-arch backlog
/// `20261116051946`): the selection model, which actions a selection offers by the kind of
/// its rows, a many-session start with one failure, and the questions asked once.
@MainActor
struct MultiSelectTests {
  let root = "/tmp/multi-select-ms"
  let factory = FakeSessionPaneFactory()
  let model: AppModel

  let first = "2026-11-01-090000+1100-first"
  let second = "2026-11-01-090100+1100-second"
  let third = "2026-11-01-090200+1100-third"

  init() {
    model = AppModel(factory: factory, validate: { .success($0) })
    model.openTestMacrospace(
      root, microspaces: [root + "/group/a", root + "/group/b", root + "/c"],
      conversations: [
        root + "/group/a": [
          Conversation(id: first, lastActive: Date(timeIntervalSince1970: 3), lock: .free),
          Conversation(id: second, lastActive: Date(timeIntervalSince1970: 2), lock: .free),
          Conversation(id: third, lastActive: Date(timeIntervalSince1970: 1), lock: .free),
        ]
      ])
    model.setExpanded("group", true)
    model.setExpanded("group/a", true)
  }

  private var store: MicroSpaceStore { model.store }

  private func microspaceID(_ name: String) -> MicroSpace.ID {
    store.microspaces.first { $0.name == name }!.id
  }

  /// The conversation rows of microspace `a`, newest first (the sidebar's order).
  private var conversations: [Session] { store.sessions(in: microspaceID("a")) }

  private func rowID(where match: (AppModel.SidebarItem.Kind) -> Bool) -> AnyHashable? {
    model.sidebarItems.first { match($0.kind) }?.id
  }

  // MARK: The selection

  @Test func severalRowsKeepTheFirstSelectedAsThePrimary() throws {
    let a = try #require(rowID { if case .microspace(let id, _) = $0 { id == microspaceID("a") } else { false } })
    let c = try #require(rowID { if case .microspace(let id, _) = $0 { id == microspaceID("c") } else { false } })
    model.setSidebarSelection([a])
    #expect(!model.hasMultiSelection)
    model.setSidebarSelection([a, c])
    #expect(model.hasMultiSelection)
    #expect(model.selectedRowIDs == [a, c])
    #expect(model.sidebarSelection == a, "the right pane keeps the row selected first")
    model.setSidebarSelection([a])
    #expect(!model.hasMultiSelection)
    #expect(model.selectedRowIDs == [a])
  }

  @Test func whenThePrimaryLeavesTheSelectionTheFirstInOrderTakesOver() throws {
    let a = try #require(rowID { if case .microspace(let id, _) = $0 { id == microspaceID("a") } else { false } })
    let b = try #require(rowID { if case .microspace(let id, _) = $0 { id == microspaceID("b") } else { false } })
    let c = try #require(rowID { if case .microspace(let id, _) = $0 { id == microspaceID("c") } else { false } })
    model.setSidebarSelection([a, b, c])
    model.setSidebarSelection([c, b])
    #expect(model.selectedRowIDs == [b, c])
    #expect(model.sidebarSelection == c, "c is listed before b")
  }

  @Test func theSelectionIsOneAgainOnceThePrimaryMovesOn() throws {
    let a = try #require(rowID { if case .microspace(let id, _) = $0 { id == microspaceID("a") } else { false } })
    let c = try #require(rowID { if case .microspace(let id, _) = $0 { id == microspaceID("c") } else { false } })
    model.setSidebarSelection([a, c])
    model.selectTreeRow("group")
    #expect(!model.hasMultiSelection, "a plain click elsewhere ends it")
    #expect(model.selectedRowIDs == [AnyHashable("group")])
  }

  @Test func theTargetsComeInTheSidebarsOrderWhateverTheSetsOrder() throws {
    let a = microspaceID("a")
    let c = microspaceID("c")
    let ids = model.sidebarItems.filter {
      if case .microspace(let id, _) = $0.kind { id == a || id == c } else { false }
    }.map(\.id)
    model.setSidebarSelection(Set(ids.reversed()))
    #expect(model.selectedTargets == [.microspace(c), .microspace(a)], "c is listed before group/a")
  }

  // MARK: Which actions

  @Test func microspacesShareTheirOwnActions() {
    let targets: [SidebarTarget] = [.microspace(microspaceID("a")), .microspace(microspaceID("c"))]
    #expect(
      model.commonActions(for: targets)
        == [.newSession, .pause, .openInDefaultApp, .openInFinder, .removeFromWindow])
  }

  @Test func inactiveConversationsOfferStartAndDelete() {
    let targets = conversations.prefix(2).map { SidebarTarget.session($0.id) }
    let common = model.commonActions(for: targets)
    for action in [SelectionAction.start, .openInDefaultApp, .openInFinder, .moveToBin] {
      #expect(common.contains(action), "\(action)")
    }
    #expect(model.isSelectionActionEnabled(.start, on: targets))
    #expect(!model.isSelectionActionEnabled(.pause, on: targets), "listed, but greyed: not running")
  }

  @Test func liveSessionsOfferWhatARunningOneDoes() throws {
    let row = try #require(conversations.first)
    #expect(model.startConversation(row.id))
    let other = try #require(conversations.last)
    let live = model.commonActions(for: [.session(row.id)])
    #expect(live.contains(.stop) && live.contains(.restart))
    #expect(!model.rowMenuActions(for: [.session(row.id)]).contains(.start), "a live agent's own menu hides Start")
    let mixed = model.commonActions(for: [.session(row.id), .session(other.id)])
    #expect(mixed.contains(.moveToBin) && !mixed.contains(.delete), "one Bin item")
    #expect(model.isSelectionActionEnabled(.moveToBin, on: [.session(row.id), .session(other.id)]))
    #expect(!model.isSelectionActionEnabled(.stop, on: [.session(row.id), .session(other.id)]), "one isn’t running")
  }

  @Test func aMixedSelectionOffersOnlyTheCommonActions() {
    let microspace = SidebarTarget.microspace(microspaceID("a"))
    let session = SidebarTarget.session(conversations[0].id)
    #expect(model.commonActions(for: [microspace, session]) == [.openInFinder])
    let folder = SidebarTarget.folder(
      model.sidebarItems.compactMap { item -> MacroSpaceTree.Node? in
        if case .folder(let node) = item.kind, node.path == "group" { node } else { nil }
      }.first!)
    #expect(model.commonActions(for: [microspace, folder]) == [.openInFinder])
    #expect(model.commonActions(for: [session, folder]) == [.openInFinder, .moveToBin])
  }

  /// Open with Default App on several microspaces opens each root folder, as a
  /// double-click in the Finder would.
  @Test func openWithDefaultAppOpensEachMicrospacesRoot() {
    var opened: [String] = []
    model.openInDefaultApp = { opened.append($0.path) }
    model.performSelection(
      .openInDefaultApp, on: [.microspace(microspaceID("a")), .microspace(microspaceID("c"))])
    let roots = ["a", "c"].compactMap { store.microspace(microspaceID($0))?.url?.path }
    #expect(roots.count == 2)
    #expect(opened == roots)
  }

  // MARK: One menu for several rows (105349)

  @Test func anEnabledItemNeedsEveryRowToTakeIt() {
    let live = conversations[0]
    #expect(model.startConversation(live.id))
    let targets = [SidebarTarget.session(live.id), .session(conversations[1].id)]
    #expect(!model.isSelectionActionEnabled(.start, on: targets), "one is live already")
    let inactive = [SidebarTarget.session(conversations[1].id), .session(conversations[2].id)]
    #expect(model.isSelectionActionEnabled(.start, on: inactive))
  }

  @Test func aMultiMenuKeepsAnItemASelectionCantTakeAndGreysIt() {
    let c = SidebarTarget.microspace(microspaceID("c"))
    let a = SidebarTarget.microspace(microspaceID("a"))
    let targets = [c, a]
    #expect(model.rowMenuActions(for: targets).contains(.pause), "kept")
    #expect(!model.isSelectionActionEnabled(.pause, on: targets), "c has no idle agent")
    let entries = model.rowMenuPlan(for: targets).flatMap { $0 }
    #expect(entries.first { $0.selectionAction == .pause }?.disabledReason != nil, "greyed")
    #expect(entries.first { $0.selectionAction == .openInFinder }?.disabledReason == nil)
  }

  @Test func aFolderAndAnAgentShareShowInFinderAndMoveToBin() {
    let folder = SidebarTarget.folder(
      model.sidebarItems.compactMap { item -> MacroSpaceTree.Node? in
        if case .folder(let node) = item.kind, node.path == "group" { node } else { nil }
      }.first!)
    let common = model.commonActions(for: [folder, .session(conversations[0].id)])
    #expect(common == [.openInFinder, .moveToBin])
  }

  @Test func theSameSelectionInAnotherOrderGivesTheSameMenu() {
    let a = SidebarTarget.microspace(microspaceID("a"))
    let c = SidebarTarget.microspace(microspaceID("c"))
    #expect(model.commonActions(for: [a, c]) == model.commonActions(for: [c, a]))
  }

  @Test func aRowWithNoActionsLeavesNone() {
    let microspace = SidebarTarget.microspace(microspaceID("a"))
    #expect(model.commonActions(for: [microspace, .other]).isEmpty)
    #expect(model.commonActions(for: []).isEmpty)
  }

  @Test func anActionIsGreyedOutWhenNoRowCanTakeIt() throws {
    let targets = conversations.map { SidebarTarget.session($0.id) }
    #expect(model.isSelectionActionEnabled(.start, on: targets))
    for row in conversations { #expect(model.startConversation(row.id)) }
    #expect(!model.isSelectionActionEnabled(.start, on: targets), "none is inactive now")
    #expect(model.isSelectionActionEnabled(.stop, on: targets))
  }

  @Test func aRightClickHidesWhatNoRowCanTakeNow() throws {
    // Microspace `c` has no running agent, so none idle to put to sleep.
    let targets: [SidebarTarget] = [.microspace(microspaceID("c"))]
    #expect(model.commonActions(for: targets).contains(.pause), "the menu bar still greys it out")
    #expect(!model.rowMenuActions(for: targets).contains(.pause), "no idle agent to put to sleep")
    #expect(model.rowMenuActions(for: targets).contains(.openInFinder))
    let enabled = model.commonActions(for: targets).filter { model.isSelectionActionEnabled($0, on: targets) }
    #expect(model.rowMenuActions(for: targets) == enabled)
  }

  @Test func pauseIsNamedForTheInactiveSessionsOfAMicrospace() {
    let microspaces: [SidebarTarget] = [.microspace(microspaceID("a")), .microspace(microspaceID("b"))]
    #expect(SelectionAction.pause.title(for: microspaces) == "Sleep Idle Agents")
    #expect(SelectionAction.pause.title(for: [.session(conversations[0].id)]) == "Sleep")
  }

  // MARK: A many-session start

  @Test func startingManyStartsOneEachInOrderAndReportsTheOneThatFailed() throws {
    let rows = conversations
    #expect(rows.map(\.savedConversation) == [first, second, third])
    // The second is held by another app.
    model.readLock = { dir in dir.lastPathComponent == second ? .held(pid: 99999) : .free }
    let failures = model.performSelection(.start, on: rows.map { .session($0.id) })
    #expect(failures.map(\.name) == [rows[1].title])
    #expect(store.session(rows[0].id)?.state.isLive == true)
    #expect(store.session(rows[1].id)?.state == .inactive, "the failed one stays as it was")
    #expect(store.session(rows[2].id)?.state.isLive == true, "a failure doesn't stop the rest")
    let resumed = factory.made.compactMap { $0.started.first?.arguments.last }
    #expect(resumed == [first, third].map { LaunchCommand.resumeArgument($0) }, "one session each, in explorer order")
    #expect(model.alert?.title == "Couldn\u{2019}t start 1 of 3")
    #expect(model.alert?.message.contains("\(rows[1].title): It is active in another app.") == true)
    #expect(store.selectedSessionID == rows[2].id, "the last started is shown")
    #expect(!model.hasMultiSelection)
  }

  @Test func severalFailuresAreReportedTogether() throws {
    let rows = conversations
    model.readLock = { dir in dir.lastPathComponent == third ? .free : .held(pid: 99999) }
    let failures = model.performSelection(.start, on: rows.map { .session($0.id) })
    #expect(failures.count == 2)
    #expect(model.alert?.title == "Couldn\u{2019}t start 2 of 3")
    let lines = model.alert?.message.split(separator: "\n").map(String.init) ?? []
    #expect(lines.count == 2 && lines[0].hasPrefix(rows[0].title))
  }

  @Test func aNewSessionInEachMicrospaceStartsOneEach() throws {
    let a = microspaceID("a")
    let c = microspaceID("c")
    let failures = model.performSelection(.newSession, on: [.microspace(a), .microspace(c)])
    #expect(failures.isEmpty)
    #expect(factory.made.count == 2)
    let directories = factory.made.compactMap { $0.started.first?.currentDirectory }
    #expect(directories == [store.microspace(a)?.url, store.microspace(c)?.url])
    #expect(model.alert == nil)
  }

  // MARK: Asking once

  @Test func stoppingManyAsksOnceNamingThemAll() throws {
    let rows = conversations
    for row in rows { #expect(model.startConversation(row.id)) }
    var asked: [SelectionQuestion] = []
    model.performSelection(.stop, on: rows.map { .session($0.id) }) { question in
      asked.append(question)
      return false
    }
    #expect(asked.count == 1)
    #expect(asked.first?.title == "Stop 3 active agents?")
    for row in rows { #expect(asked.first?.message.contains("\u{2022} \(row.title)") == true) }
    #expect(rows.allSatisfy { store.session($0.id)?.state.isLive == true }, "declined: nothing stops")
    model.performSelection(.stop, on: rows.map { .session($0.id) }) { _ in true }
    #expect(rows.allSatisfy { store.session($0.id)?.state == .inactive })
  }

  @Test func theQuestionsListAFewAndCountTheRest() {
    let names = (1...12).map { "row \($0)" }
    let question = SelectionQuestion.stopping(names)
    #expect(question.title == "Stop 12 active agents?")
    #expect(question.message.contains("\u{2022} row 8"))
    #expect(!question.message.contains("row 9"))
    #expect(question.message.hasSuffix("and 4 more"))
    #expect(SelectionQuestion.removing(["a", "b"], liveCount: 1).message.hasPrefix("1 active agent ends."))
  }

  @Test func deletingManyAsksOnceNamingHowManyAndWhich() {
    let rows = conversations
    model.performSelection(.moveToBin, on: rows.map { .session($0.id) })
    let question = model.deleteQuestion
    #expect(question?.items.count == 3)
    #expect(question?.headline == "Move 3 agents to the Bin?")
    #expect(question?.message.contains("Put Back can usually bring them back") == true)
    for row in rows { #expect(question?.message.contains("\u{2022} \(row.title)") == true) }
  }

  @Test func deletingOneKeepsTheSingleWording() {
    model.askDeleteConversation(conversations[0].id)
    #expect(model.deleteQuestion?.headline == "Move \u{201C}\(conversations[0].title)\u{201D} to the Bin?")
    #expect(model.deleteQuestion?.message.hasSuffix("Put Back can usually bring it back.") == true)
  }

  // MARK: A file's agent (backlog 20261120234656)

  private var closedFile: AppModel.SidebarFile {
    AppModel.SidebarFile(
      key: "group/a/plan.md", name: "plan.md", url: URL(fileURLWithPath: root + "/group/a/plan.md"),
      opens: true, conversation: "2026-11-01-091000+1100")
  }

  @Test func aClosedFilesAgentIsDeletedAsTheFilesAgentAndTheFileStays() {
    let plain = AppModel.SidebarFile(
      key: "group/a/x.md", name: "x.md", url: URL(fileURLWithPath: root + "/group/a/x.md"), opens: true)
    #expect(!model.applies(.delete, to: .file(plain)), "no agent, nothing to delete")
    #expect(model.applies(.delete, to: .file(closedFile)))
    #expect(model.canPerform(.delete, on: .file(closedFile)))
    model.askDeleteFileAgent(closedFile)
    let question = model.deleteQuestion
    #expect(question?.subject == .stored(microspace: microspaceID("a"), conversation: "2026-11-01-091000+1100"))
    #expect(question?.headline == "Move the agent for \u{201C}plan.md\u{201D} to the Bin?")
    #expect(question?.message.contains("The file stays.") == true)
  }

  @Test func anOrphansAgentIsNamedByWhereItsFileWas() {
    let orphan = FileOrphan(microspaceID: microspaceID("a"), conversation: "2026-11-01-092000+1100", path: "tmp/backlog.html")
    model.askDeleteOrphan(orphan)
    let question = model.deleteQuestion
    #expect(question?.subject == .stored(microspace: microspaceID("a"), conversation: "2026-11-01-092000+1100"))
    #expect(question?.headline == "Move the agent for \u{201C}tmp/backlog.html\u{201D} to the Bin?")
    #expect(question?.message.hasPrefix("Its file is gone. ") == true)
    #expect(question?.items[0].phrase == "the agent for \u{201C}tmp/backlog.html\u{201D} (its file is gone)")
  }

  /// A file and a viewer share Show in Finder (and Open With, Move to Bin, Favourites), not Open.
  @Test func aFileAndAViewerShareShowInFinder() {
    let file = AppModel.SidebarFile(
      key: "group/a/x.md", name: "x.md", url: URL(fileURLWithPath: root + "/group/a/x.md"), opens: true)
    let common = model.commonActions(for: [.file(file), .viewer(UUID())])
    #expect(common.contains(.openInFinder))
    #expect(!common.contains(.open))
    #expect(!common.contains(.start))
  }

  /// A live and an inactive agent: Restart and Start are listed, and greyed (a row can't take them).
  @Test func aLiveAndAnInactiveAgentListStartAndRestartGreyed() throws {
    let live = try #require(conversations.first)
    #expect(model.startConversation(live.id))
    let other = try #require(conversations.last)
    let targets: [SidebarTarget] = [.session(live.id), .session(other.id)]
    let common = model.commonActions(for: targets)
    #expect(common.contains(.start) && common.contains(.restart) && common.contains(.pause))
    #expect(!model.isSelectionActionEnabled(.start, on: targets), "one is already running")
    #expect(!model.isSelectionActionEnabled(.restart, on: targets), "one isn\u{2019}t running")
    #expect(!model.isSelectionActionEnabled(.pause, on: targets))
  }

  /// A file the side column can't open greys Open for the selection.
  @Test func openIsGreyedWhenOneFileDoesNotOpen() {
    func file(_ name: String, opens: Bool) -> SidebarTarget {
      .file(
        AppModel.SidebarFile(
          key: "group/a/\(name)", name: name, url: URL(fileURLWithPath: root + "/group/a/\(name)"),
          opens: opens))
    }
    let targets = [file("a.md", opens: true), file("b.bin", opens: false)]
    #expect(model.commonActions(for: targets).contains(.open))
    #expect(!model.isSelectionActionEnabled(.open, on: targets))
  }

  /// 105349: a row with no menu of its own (a place row, Mailer) makes the menu the minimal one.
  @Test func aRowWithNoMenuMakesTheSelectionOfferNothing() {
    let session = SidebarTarget.session(conversations[0].id)
    #expect(model.commonActions(for: [.other, session]).isEmpty)
    #expect(model.commonActions(for: [.other, .other]).isEmpty)
    #expect(!model.isSelectionActionEnabled(.openInFinder, on: [.other, session]))
  }

  /// Two microspaces with no idle agent: Pause is listed (both are microspaces) but greyed.
  @Test func pauseIsGreyedWhenNoMicrospaceHasAnIdleAgent() {
    let targets: [SidebarTarget] = [.microspace(microspaceID("a")), .microspace(microspaceID("c"))]
    #expect(model.commonActions(for: targets).contains(.pause))
    #expect(!model.isSelectionActionEnabled(.pause, on: targets))
  }

  /// An item that is enabled for the selection acts on every row: Start starts each one.
  @Test func anEnabledItemActsOnEveryRow() {
    let targets = conversations.prefix(2).map { SidebarTarget.session($0.id) }
    #expect(model.isSelectionActionEnabled(.start, on: targets))
    let failures = model.performSelection(.start, on: targets, confirm: { _ in true }, confirmLift: { _ in true })
    #expect(failures.isEmpty)
    for target in targets {
      if case .session(let id) = target { #expect(store.session(id)?.state != .inactive) }
    }
  }

  /// The menu's path (Move to Bin on an agent and a file): the file is a file, not an
  /// agent, so one question names the agent and the file, and both go to the Bin.
  @Test func binningAnAgentAndAFileTogetherAsksOnceAndTheFileGoesToo() {
    let session = SidebarTarget.session(conversations[0].id)
    #expect(model.commonActions(for: [session, .file(closedFile)]).contains(.moveToBin))
    model.performSelection(.moveToBin, on: [session, .file(closedFile)])
    let question = model.deleteQuestion
    #expect(question?.items.count == 1, "one agent")
    #expect(question?.headline == "Move 2 items to the Bin?")
    #expect(question?.message.contains("The files and folders listed go too") == true)
    #expect(question?.message.contains("\u{2022} \(conversations[0].title)") == true)
    #expect(question?.message.contains("\u{2022} plan.md") == true)
  }
}
