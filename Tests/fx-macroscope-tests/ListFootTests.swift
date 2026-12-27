import AppKit
import Foundation
import MacsShared
import Testing

@testable import fx_macroscope
import MacsModel
import MicroProtocol

/// Column 1's foot (fl-macs-4): the path bar's names, their clicks and needs-you counts, and
/// the status strip's bars and words.
@MainActor
struct ListPathBarTests {
  let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
  let root = "/tmp/list-foot-ms"

  private func open(listRoot: String = MacroSpaceTree.rootKey) {
    model.openTestMacrospace(
      root, microspaces: [root + "/group/a", root + "/group/b", root + "/c"],
      listRoot: listRoot, collapsedWrites: CollapsedWrites())
  }

  private func id(_ path: String) -> MicroSpace.ID {
    MicroSpace(url: URL(fileURLWithPath: root + "/" + path)).id
  }

  /// A new agent in the microspace, with a package: the tree lists an agent by its package
  /// (maha's way), and a bare new session has none, so it would have no row.
  private func agent(in microspace: MicroSpace.ID) throws -> Session.ID {
    let session = try #require(model.newSession(in: microspace))
    model.store.recordPackageIn(session, folder: ".")
    return session
  }

  @Test func theNamesRunFromTheMacrospaceToTheRoot() {
    open(listRoot: "group/a")
    let path = model.listPath
    #expect(path.map(\.key) == [MacroSpaceTree.rootKey, "group", "group/a"])
    #expect(path.map(\.name) == [model.displayName, "group", "a"])
    // The bar reads the row's look (item 232958): a microspace with nothing in it is Off,
    // an outline (navigation states design).
    #expect(
      path.map(\.icon) == [
        .macrospace(.fill), .symbol(SidebarSymbols.folder), .symbol(SidebarSymbols.microspace),
      ])
    // The macrospace's is drawn at the bar's icon size, not scaled from the row's.
    let image = ListPathBar.icon(path[0])
    #expect(image?.isTemplate == true)
    #expect(image?.size == NSSize(width: ListPathBar.iconSize, height: ListPathBar.iconSize))
  }

  @Test func atTheMacrospaceThePathIsItsNameAlone() {
    open()
    #expect(model.listPath.map(\.key) == [MacroSpaceTree.rootKey])
  }

  @Test func aRootThatsGoneShowsThePathToItsFallback() {
    open(listRoot: "group/gone")
    #expect(model.listPath.map(\.key) == [MacroSpaceTree.rootKey, "group"])
  }

  /// A click on a name above the list's rows makes it the root, as a visit: back returns to
  /// the root before it.
  @Test func aClickOnANameMakesItTheRoot() throws {
    open(listRoot: "group/a")
    let group = try #require(model.listPath.first { $0.key == AnyHashable("group") })
    #expect(!group.isListed)
    model.choosePathPart(group)
    #expect(model.shownListRoot == "group")
    #expect(model.listPath.map(\.key) == [MacroSpaceTree.rootKey, "group"])
    model.choosePathPart(model.listPath[0])
    #expect(model.shownListRoot == MacroSpaceTree.rootKey)
  }

  /// The path runs on down to the selected row, through every row it is under, each name
  /// with its row's look (backlog 20261129235545).
  @Test func thePathRunsDownToTheSelectedRow() throws {
    open()
    let session = try agent(in: id("group/a"))
    model.select(session)
    let path = model.listPath
    #expect(path.map(\.key) == [MacroSpaceTree.rootKey, "group", "group/a", AnyHashable(session)])
    #expect(path.map(\.name).prefix(3) == [model.displayName, "group", "a"])
    let row = try #require(model.listItems.first { $0.id == AnyHashable(session) })
    #expect(path.last?.look == model.listRowLook(of: row))
    #expect(path.allSatisfy { $0.isListed })
  }

  /// Under a root of its own, the names above the root come first, then the rows.
  @Test func underARootThePathRunsThroughItToTheRow() throws {
    open(listRoot: "group")
    let session = try agent(in: id("group/a"))
    model.select(session)
    #expect(model.listPath.map(\.key) == [MacroSpaceTree.rootKey, "group", "group/a", AnyHashable(session)])
    // The root's own row is listed (tour finding 54), so its name selects it.
    #expect(model.listPath.map(\.isListed) == [false, true, true, true])
  }

  /// A selection that isn't one of the list's rows shows the path to the root alone.
  @Test func aSelectionOutsideTheListShowsThePathToTheRoot() throws {
    open(listRoot: "group/a")
    let far = try agent(in: id("c"))
    model.select(far)
    #expect(model.listPath.map(\.key) == [MacroSpaceTree.rootKey, "group", "group/a"])
  }

  /// A click on one of the rows' names selects that row, and the root stays.
  @Test func aClickOnARowsNameSelectsIt() throws {
    open()
    let session = try agent(in: id("group/a"))
    model.select(session)
    let group = try #require(model.listPath.first { $0.key == AnyHashable("group") })
    model.choosePathPart(group)
    #expect(model.sidebarSelection == AnyHashable("group"))
    #expect(model.shownListRoot == MacroSpaceTree.rootKey)
    #expect(model.listPath.map(\.key) == [MacroSpaceTree.rootKey, "group"])
  }

  /// Each name above the root counts the agents under it, outside the root, that need
  /// The human; the root itself counts none.
  @Test func eachNameAboveTheRootCountsTheAgentsUnderItThatNeedYou() throws {
    open(listRoot: "group/a")
    let inside = try agent(in: id("group/a"))
    let sibling = try agent(in: id("group/b"))
    let far = try agent(in: id("c"))
    // Red by the icon rule (135300): an open ask alone leaves a starting agent's status
    // unchanged, so each agent states its question.
    for id in [inside, sibling] {
      model.store.recordAgentStatus(id, .hasQuestion)
      model.store.markNeedsAttention(id)
    }
    model.store.markStartFailed(far)
    let counts = model.listPath.map(\.needsYou)
    #expect(counts == [2, 1, 0])
    #expect(model.listPath[1].needsYouKind == .waiting)
    #expect(model.listPath[2].needsYouKind == nil)
    #expect(model.listPath[0].needsYou == model.needsYouOutsideRoot, "the macrospace's name matches its favourite")
  }

  // MARK: The Services groups (svc-macs-3)

  private let top = AnyHashable(ServicesGroupID(scope: .top))
  private let own = AnyHashable(ServicesGroupID(scope: .macrospace))
  private let resuming = AnyHashable(AppModel.resumingRowID)

  /// A top service is named after its group: `Omniservices › Location`, both listed. (Location,
  /// since it is always there: the Pacer needs a harness, which this macrospace hasn't.)
  @Test func aTopServiceIsNamedUnderItsGroup() {
    open()
    model.goTo(.location)
    let path = model.listPath
    #expect(path.map(\.key) == [top, AnyHashable(AppModel.locationRowID)])
    #expect(path.map(\.name) == ["Omniservices", AppModel.GoPlace.location.title])
    #expect(path.map(\.isListed) == [true, true])
  }

  /// With its group closed the service is named all the same, from its id: the group is
  /// listed, the service isn't. (Selected first, then closed: going to a service opens its
  /// group, svc-macs-4.)
  @Test func aTopServiceInAClosedGroupIsStillNamed() {
    open()
    model.goTo(.location)
    model.setExpanded(ServicesGroupID.topKey, false)
    let path = model.listPath
    #expect(path.map(\.key) == [top, AnyHashable(AppModel.locationRowID)])
    #expect(path.map(\.isListed) == [true, false])
  }

  /// A macrospace service is named under the macrospace and its group:
  /// `fx-agents › Macroservices › Resuming`.
  @Test func aMacrospaceServiceIsNamedUnderTheMacrospaceAndItsGroup() {
    open()
    model.selectResuming()
    let path = model.listPath
    #expect(path.map(\.key) == [MacroSpaceTree.rootKey, own, resuming])
    #expect(path.map(\.name) == [model.displayName, "Macroservices", ResumingSidebarRow.title])
    #expect(path.map(\.isListed) == [true, true, true])
  }

  @Test func aMacrospaceServiceInAClosedGroupIsStillNamed() {
    open()
    model.selectResuming()
    model.setExpanded(ServicesGroupID.macrospaceKey, false)
    #expect(model.listPath.map(\.key) == [MacroSpaceTree.rootKey, own, resuming])
    #expect(model.listPath.map(\.isListed) == [true, true, false])
  }

  /// Under a folder root the macrospace's services aren't listed; the path still names
  /// them, and the macrospace's name makes it the root.
  @Test func aMacrospaceServiceUnderAFolderRootIsStillNamed() {
    open(listRoot: "group")
    model.selectResuming()
    #expect(model.shownListRoot == "group")
    #expect(model.listPath.map(\.key) == [MacroSpaceTree.rootKey, own, resuming])
    #expect(model.listPath.map(\.isListed) == [false, false, false])
  }

  /// A selected group: `Omniservices`, or `fx-agents › Macroservices` for the macrospace's.
  @Test func aSelectedGroupIsNamedAsItsServicesAre() {
    open()
    model.selectSidebarRow(top)
    #expect(model.listPath.map(\.key) == [top])
    #expect(model.listPath.map(\.name) == ["Omniservices"])
    model.selectSidebarRow(own)
    #expect(model.listPath.map(\.key) == [MacroSpaceTree.rootKey, own])
    #expect(model.listPath.map(\.name) == [model.displayName, "Macroservices"])
    #expect(model.listPath.map(\.isListed) == [true, true])
  }

  /// A long path shrinks its middle names first, then every name but the root's.
  @Test func theShrinkStepsKeepTheRootsName() {
    #expect(ListPathBar.shrinkSteps(count: 1) == [[]])
    #expect(ListPathBar.shrinkSteps(count: 2) == [[], [0]])
    #expect(ListPathBar.shrinkSteps(count: 4) == [[], [1, 2], [0, 1, 2]])
  }

  /// A last name too long even for the narrowest step is cut short inside the bar: it never
  /// asks the column for more width, and no name runs past the bar's edge (the regression
  /// run of 30 Nov: `OutsideWindowStressTests` found a 3000-character name's button 17539 pt
  /// wide, clipped but past the window).
  @Test func aNameTooLongForTheBarIsCutShortInsideIt() throws {
    open(listRoot: "group/a")
    var items = model.listPath
    let last = try #require(items.indices.last)
    items[last].look.name = String(repeating: "x", count: 3000)
    let bar = ListPathBar { _ in }
    bar.frame = NSRect(x: 0, y: 0, width: 300, height: ListPathBar.height)
    bar.items = items
    bar.layoutSubtreeIfNeeded()
    bar.layoutSubtreeIfNeeded()
    #expect(bar.fittingSize.width <= 300, "the bar asks for \(bar.fittingSize.width)")
    let row = try #require(bar.subviews.first as? NSStackView)
    for view in row.arrangedSubviews where !view.isHidden {
      let frame = bar.convert(view.frame, from: row)
      #expect(frame.maxX <= bar.bounds.maxX + 0.5, "\(view) ends at \(frame.maxX)")
    }
    let lastButton = try #require(row.arrangedSubviews.last { $0 is FootButton && !$0.isHidden })
    #expect(lastButton.frame.width > 20, "the last name is cut short, not squeezed away")
  }
}

/// The status strip's content, without drawing it.
@MainActor
struct StatusStripTests {
  let now = Date(timeIntervalSince1970: 1_800_000_000)

  private func limits(
    source: String = MicaUsageLimits.claudeSubscription, limiting: String? = nil
  ) -> MicaUsageLimits {
    MicaUsageLimits(
      source: source, observedAt: now, limitingWindow: limiting,
      windows: [
        .init(name: "five_hour", utilization: 0.24, resetsAt: now.addingTimeInterval(3600)),
        .init(name: "seven_day", utilization: 0.5, resetsAt: now.addingTimeInterval(86_400)),
      ])
  }

  private func strip(
    _ limits: MicaUsageLimits?, pacing: String? = nil, emergency: EmergencyStatus = .init(),
    quotaAgain: Bool = false, resuming: Bool = false, badge: Int? = nil
  ) -> StatusStrip {
    StatusStrip.make(
      limits: limits, pacingWindow: pacing, providerReports: nil, emergency: emergency,
      quotaAgain: quotaAgain, resuming: resuming, resumingBadge: badge, now: now)
  }

  @Test func oneBarPerWindow() {
    let strip = strip(limits())
    #expect(strip.bars.map(\.label) == ["5-hour", "Weekly"])
    #expect(strip.bars.map(\.percent) == [24, 50])
    #expect(strip.bars.allSatisfy { !$0.time.isEmpty }, "each with its reset time")
    #expect(strip.placeholder == nil)
    #expect(strip.help.contains("5-hour 24%") && strip.help.contains("Weekly 50%"), "the tooltip has each window")
  }

  /// macs-6, finding 101: a narrow column showed one chart even with a five-hour and a weekly
  /// limit; it keeps both, each with its reset time, and drops only the labels.
  @Test func whenNarrowEveryWindowStaysWithItsResetTime() {
    let narrow = strip(limits(), pacing: "seven_day").bars(narrow: true)
    #expect(narrow.map(\.window) == ["five_hour", "seven_day"], "both windows")
    #expect(narrow.map(\.percent) == [24, 50])
    #expect(narrow.allSatisfy { !$0.time.isEmpty }, "each with its reset time")
    #expect(narrow.allSatisfy { $0.label.isEmpty }, "the labels go: the tooltip names them")
    #expect(strip(limits(), pacing: "seven_day").bars(narrow: false).map(\.label) == ["5-hour", "Weekly"])
  }

  @Test func noFiguresYet() {
    let strip = strip(nil)
    #expect(strip.placeholder == StatusStrip.noFigures)
    #expect(strip.bars.isEmpty)
    #expect(!strip.help.isEmpty)
  }

  @Test func emergencyShowsWhileAgentsAreSwitched() {
    let switched = strip(limits(), emergency: EmergencyStatus(providers: ["fireworks"], switched: 3))
    #expect(switched.words == [.emergency("3 on fireworks")])
    #expect(switched.words.first?.text == "Emergency")
    let named = strip(limits(), emergency: EmergencyStatus(providers: ["fireworks"]))
    #expect(named.words.isEmpty, "a provider named, none switched: no word")
  }

  @Test func quotaAgainAndResumingStayInView() {
    let strip = strip(
      nil, emergency: EmergencyStatus(providers: ["fireworks"], switched: 1), quotaAgain: true,
      resuming: true, badge: 2)
    #expect(strip.words == [.emergency("1 on fireworks"), .quotaAgain, .resuming(2)])
    #expect(StatusStrip.Word.quotaAgain.help == EmergencyStatus.quotaAgain)
  }

  @Test func theActiveAccountsFiguresAreTheSubscriptions() {
    let other = limits(source: "other")
    let subscription = limits()
    #expect(AppModel.activeLimits([other, subscription])?.source == MicaUsageLimits.claudeSubscription)
    #expect(AppModel.activeLimits([other])?.source == "other")
    #expect(AppModel.activeLimits([])?.source == nil)
  }

  /// A `claude-accounts` line as the macro harness sends it: `default` with a weekly window
  /// alone, `anthropic2` with a 5-hour and a weekly one.
  private func accountsLine(active: String) -> String {
    let t = Int(now.timeIntervalSince1970)
    func mark(_ name: String) -> String { name == active ? #","active":true"# : "" }
    return #"{"type":"claude-accounts","accounts":["#
      + #"{"name":"default"\#(mark("default")),"usage":{"source":"claude-subscription","observed_at":\#(t),"#
      + #""windows":[{"name":"seven_day","utilization":0.69,"resets_at":\#(t + 86_400)}],"account":"default"}},"#
      + #"{"name":"anthropic2"\#(mark("anthropic2")),"usage":{"source":"claude-subscription","observed_at":\#(t),"#
      + #""limiting_window":"five_hour","windows":[{"name":"five_hour","utilization":0.94,"resets_at":\#(t + 3600)},"#
      + #"{"name":"seven_day","utilization":0.13,"resets_at":\#(t + 172_800)}],"account":"anthropic2"}}]}"#
  }

  /// The board's newest subscription figures, from a session on the other account.
  private func board(_ model: AppModel, windows: [MicaUsageLimits.Window]) {
    model.usage.board.keep(
      MicaUsageLimits(
        source: MicaUsageLimits.claudeSubscription, observedAt: now.addingTimeInterval(60), windows: windows))
  }

  @Test func anAccountWithBothWindowsShowsTheFiveHourAndWeeklyBars() {
    let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    board(model, windows: [.init(name: "seven_day", utilization: 0.69, resetsAt: now.addingTimeInterval(86_400))])
    model.usage.keep(claudeAccountsLine: accountsLine(active: "anthropic2"))
    let strip = model.statusStrip(now: now)
    #expect(strip.bars.map(\.label) == ["5-hour", "Weekly"])
    #expect(strip.bars.map(\.percent) == [94, 13])
    #expect(strip.bars.first?.setsPace == true, "the 5-hour window limits")
  }

  @Test func aWeeklyOnlyAccountShowsTheWeeklyBarAlone() {
    let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    board(model, windows: [
      .init(name: "five_hour", utilization: 0.94, resetsAt: now.addingTimeInterval(3600)),
      .init(name: "seven_day", utilization: 0.13, resetsAt: now.addingTimeInterval(172_800)),
    ])
    model.usage.keep(claudeAccountsLine: accountsLine(active: "default"))
    #expect(model.statusStrip(now: now).bars.map(\.label) == ["Weekly"])
  }

  @Test func thePacerPanesGaugeShowsTheActiveAccountsWindowsToo() {
    let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    board(model, windows: [.init(name: "seven_day", utilization: 0.69, resetsAt: now.addingTimeInterval(86_400))])
    model.usage.board.keep(MicaUsageLimits(source: "other", observedAt: now, windows: []))
    model.usage.keep(claudeAccountsLine: accountsLine(active: "anthropic2"))
    let shown = model.usage.shownLimits
    #expect(shown.map(\.source) == [MicaUsageLimits.claudeSubscription, "other"], "the other source kept")
    #expect(shown.first?.windows.map(\.name) == ["five_hour", "seven_day"])
  }

  /// 152921: once the accounts line has come, never the board's figures, which may be another
  /// account's.
  @Test func withoutAnActiveAccountsFiguresTheBoardsDoNotShow() {
    let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    board(model, windows: [.init(name: "seven_day", utilization: 0.5, resetsAt: now.addingTimeInterval(86_400))])
    model.usage.keep(claudeAccountsLine: accountsLine(active: "none"))
    let unmarked = model.statusStrip(now: now)
    #expect(unmarked.bars.isEmpty, "no account marked active")
    #expect(unmarked.placeholder == StatusStrip.noFigures)
    model.usage.keep(claudeAccountsLine: #"{"type":"claude-accounts","accounts":[{"name":"new","active":true}]}"#)
    let waiting = model.statusStrip(now: now)
    #expect(waiting.bars.isEmpty, "the active account has no figures yet")
    #expect(waiting.placeholder == "No figures yet for new")
  }

  @Test func aFreshWindowsStripHasNoFiguresYet() {
    let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    #expect(model.statusStrip(now: now).placeholder == StatusStrip.noFigures)
  }
}
