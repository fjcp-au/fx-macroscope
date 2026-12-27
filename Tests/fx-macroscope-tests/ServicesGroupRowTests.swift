import Foundation
import MacsSharedCore
import MicroProtocol
import Testing

@testable import fx_macroscope
import MacsModel

/// A Services group's row in column 1 (the services groups design, svc-macs-2): its look
/// and State from its services' roll-up, ← and → on a group and on a service, the group
/// standing in for a hidden service, and the content area's view of a selected group.
@MainActor
struct ServicesGroupRowTests {
  let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
  let root = "/tmp/services-group-row-ms"

  /// The window over a fake harness, so Macromail is listed.
  private func open(listRoot: String = MacroSpaceTree.rootKey) {
    model.makeHarness = { root in
      WindowHarness(root: root) { _, deliver in WindowHarnessTests.FakeConnection(deliver: deliver) }
    }
    model.openTestMacrospace(
      root, microspaces: [root + "/a", root + "/b"], listRoot: listRoot,
      collapsedWrites: CollapsedWrites())
  }

  private let top = AnyHashable(ServicesGroupID(scope: .top))
  private let own = AnyHashable(ServicesGroupID(scope: .macrospace))
  private let rootID = AnyHashable(MacroSpaceTree.rootKey)

  /// ← or → over column 1's rows.
  @discardableResult
  private func arrow(_ arrow: AppModel.SidebarArrow) -> Bool {
    model.sidebarArrow(arrow, deep: false, in: model.listItems)
  }

  // MARK: Look and state

  /// Each group's state is the highest of its services', and the macrospace's is as before.
  @Test func aGroupsStateIsItsServicesRollUp() {
    open()
    for scope in [ServicesGroupID.Scope.top, .macrospace] {
      let states = model.serviceItems(scope, depth: 0).compactMap { model.navState(of: $0.kind) }
      #expect(!states.isEmpty, "\(scope): its services have states")
      #expect(model.navState(of: .services(scope)) == NavRollUp.highest(states), "\(scope)")
    }
    let mine = [model.macromailNavState(), model.resumingNavState, model.defaultProviderNavState]
    #expect(model.navState(of: .services(.macrospace)) == NavRollUp.highest(mine))
    #expect(model.navState(of: .root) == model.macrospaceNavState(), "the macrospace's is unchanged")
  }

  /// The row is named "Omniservices", its stack in its state's look, its words in the State
  /// column; never quiet.
  @Test func aGroupsRowShowsItsState() throws {
    open()
    let item = try #require(model.listItems.first { $0.id == top })
    let look = model.listRowLook(of: item)
    let state = model.servicesNavState(.top)
    #expect(look.name == ServicesGroupID.title(.top))
    #expect(look.state == state)
    #expect(!look.isQuiet && !look.fadesIcon)
    #expect(model.listState(of: item.kind)?.level3 == .words(state.words), "the State column")
  }

  /// Selected (item 042437): a selected service shows with its group and the root, and no
  /// other service or group.
  @Test func selectedListsASelectedServiceWithItsGroupAlone() {
    open()
    model.goTo(.pacer)
    model.setAgentFilter(.selected)
    let ids = Set(model.listItems.map(\.id))
    let pacer = AnyHashable(AppModel.pacerRowID)
    #expect(ids.contains(top) && ids.contains(pacer) && ids.contains(rootID))
    #expect(!ids.contains(own), "the macrospace's group holds nothing selected")
    let services = model.serviceItems(.top, depth: 0).map(\.id).filter(ids.contains)
    #expect(services == [pacer], "the group's other services are left out")
  }

  // MARK: The arrows

  /// ← on a top service selects its group; ← again closes it; ← on the closed top group
  /// does nothing; → opens it again.
  @Test func leftFromATopServiceSelectsThenClosesItsGroup() {
    open()
    model.goTo(.pacer)
    #expect(!arrow(.right), "→ on a service: nothing")
    #expect(arrow(.left))
    #expect(model.macroWindow.selectedServicesGroup == .top, "its group is selected")
    #expect(model.sidebarSelection == top)
    #expect(arrow(.left))
    #expect(!model.isExpanded(ServicesGroupID.topKey), "then it closes")
    #expect(!arrow(.left), "a top row has no parent")
    #expect(model.macroWindow.selectedServicesGroup == .top)
    #expect(arrow(.right))
    #expect(model.isExpanded(ServicesGroupID.topKey), "→ opens it")
  }

  /// ← on a macrospace service selects its group, then closes it, then selects the
  /// macrospace row.
  @Test func leftFromAMacrospaceServiceClimbsToTheMacrospace() {
    open()
    model.selectResuming()
    #expect(arrow(.left))
    #expect(model.macroWindow.selectedServicesGroup == .macrospace)
    #expect(arrow(.left))
    #expect(!model.isExpanded(ServicesGroupID.macrospaceKey))
    #expect(arrow(.left))
    #expect(model.macroWindow.selectedServicesGroup == nil)
    #expect(model.macroWindow.selectedTreeKey == MacroSpaceTree.rootKey, "the macrospace row")
  }

  // MARK: Standing in

  /// A hidden service's closed group stands in for it; the macrospace's, then the
  /// macrospace row under a closed root.
  @Test func aClosedGroupStandsInForItsService() {
    open()
    model.goTo(.pacer)
    #expect(model.sidebarStandIn(in: model.listItems) == nil, "listed: no stand-in")
    model.setExpanded(ServicesGroupID.topKey, false)
    #expect(model.sidebarStandIn(in: model.listItems) == top)

    model.selectResuming()
    model.setExpanded(ServicesGroupID.macrospaceKey, false)
    #expect(model.sidebarStandIn(in: model.listItems) == own)
    model.setExpanded(MacroSpaceTree.rootKey, false)
    #expect(model.sidebarStandIn(in: model.listItems) == rootID)
  }

  /// A selected macrospace group under a closed root stands in as the root; the top
  /// group is always listed, so nothing stands in for it.
  @Test func aGroupsStandInIsTheMacrospaceRow() {
    open()
    model.selectSidebarRow(own)
    model.setExpanded(MacroSpaceTree.rootKey, false)
    #expect(model.sidebarStandIn(in: model.listItems) == rootID)
    #expect(model.standInKeys(for: own) == [rootID])
    #expect(model.standInKeys(for: top).isEmpty)
    #expect(model.standInKeys(for: AnyHashable(AppModel.mailNotMovedRowID)) == [own, rootID])
    #expect(model.standInKeys(for: AnyHashable(AppModel.pacerRowID)) == [top, rootID])
  }

  /// The old sidebar's items (`sidebarItems`, kept for the model) list no top group: a top
  /// service under a closed root stands in as the root there.
  @Test func theOldSidebarsRootStandsInForATopService() {
    open()
    model.goTo(.pacer)
    model.setExpanded(MacroSpaceTree.rootKey, false)
    #expect(model.sidebarStandIn(in: model.sidebarItems) == rootID)
  }

  // MARK: No place of its own

  /// A selected group is no back or forward stop, and isn't saved as the selection.
  @Test func aSelectedGroupIsNoPlace() {
    open()
    model.goTo(.pacer)
    model.recordPlace()
    let before = model.macroWindow.places.current?.place
    model.selectSidebarRow(top)
    #expect(model.currentPlace == nil)
    #expect(model.selectionToSave == nil)
    model.recordPlace()
    #expect(model.macroWindow.places.current?.place == before, "no new stop")
  }

  // MARK: The view for a selected group

  @Test func theViewNamesTheGroupsServices() {
    open()
    // In the group's order: by name, as every list (item 131403); Providers by its row's
    // name, "Inference" (item 082749, scki-9).
    let names = ([AppModel.GoPlace.pacer, .audit, .mcpServers, .location].map(\.title) + [ProvidersRow.rowTitle])
      .sorted { NavOrder.natural($0, $1) == .orderedAscending }
    #expect(
      model.servicesLine(.top)
        == "\(names[0]), \(names[1]), \(names[2]), \(names[3]) and \(names[4])")
    #expect(model.servicesLine(.macrospace) == "Default Provider, Mailer and Resumer")
    let symbol = model.servicesSymbol(.top)
    let filled = model.servicesNavState(.top).look.filled
    #expect(symbol.name == (filled ? ServicesGroupID.filledSymbol : ServicesGroupID.symbol))
  }

  @Test func namesAreListedAsASentence() {
    #expect(AppModel.namesLine([]) == "")
    #expect(AppModel.namesLine(["A"]) == "A")
    #expect(AppModel.namesLine(["A", "B"]) == "A and B")
    #expect(AppModel.namesLine(["A", "B", "C"]) == "A, B and C")
  }
}
