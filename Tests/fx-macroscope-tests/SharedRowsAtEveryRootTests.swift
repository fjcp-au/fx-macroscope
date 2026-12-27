import Foundation
import Testing

@testable import fx_macroscope
import MacsModel

/// The shared rows at every root (item 20261130125622): the Pacer, the Audit trail,
/// Providers and Location stay at the top of column 1 under a folder root, a place chosen
/// from Go or Favourites highlights its row there, and the path bar names the row under its
/// group. Since the services groups design (svc-macs-1) they sit under the top Services
/// group, and the macrospace's own under its own group.
@MainActor
struct SharedRowsAtEveryRootTests {
  let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
  let root = "/tmp/shared-rows-ms"

  /// The window over a fake harness, so the Pacer has its pane.
  private func open(listRoot: String, extra: [String] = []) {
    model.makeHarness = { root in
      WindowHarness(root: root) { _, deliver in WindowHarnessTests.FakeConnection(deliver: deliver) }
    }
    model.openTestMacrospace(
      root, microspaces: [root + "/group/a", root + "/group/b", root + "/c"] + extra.map { root + "/" + $0 },
      listRoot: listRoot, collapsedWrites: CollapsedWrites())
  }

  private var sharedIDs: [AnyHashable] {
    [
      AppModel.pacerRowID, AppModel.auditRowID, AppModel.providersRowID, AppModel.mcpServersRowID,
      AppModel.locationRowID,
    ]
    .map(AnyHashable.init)
  }

  private let top = AnyHashable(ServicesGroupID(scope: .top))
  private let own = AnyHashable(ServicesGroupID(scope: .macrospace))

  /// The top group lists after the root's own row (item 230657), so the group and its rows
  /// follow the root's.
  @Test func aFolderRootSortsTheSharedRowsInAndThePathBarNamesTheRowUnderItsGroup() throws {
    open(listRoot: "group")
    #expect(model.shownListRoot == "group")
    let items = model.listItems
    #expect(items.first?.id == AnyHashable("group"), "the root's own row sorts first")
    #expect(items.first?.depth == 0)
    let at = try #require(items.firstIndex { $0.id == top })
    #expect(items[at].depth == 0 && items[at].isExpanded, "the top group beside it, open by default")
    let shared = Array(items[(at + 1)...].prefix(sharedIDs.count))
    #expect(Set(shared.map(\.id)) == Set(sharedIDs), "the shared rows under it")
    #expect(shared.map(\.id) == model.serviceItems(.top, depth: 1).map(\.id), "by name")
    #expect(shared.allSatisfy { $0.depth == 1 })

    model.goTo(.pacer)
    #expect(model.shownListRoot == "group", "the root stays")
    #expect(model.sidebarSelection == AnyHashable(AppModel.pacerRowID), "its row is highlighted")
    #expect(model.listPath.map(\.name) == ["Omniservices", AppModel.GoPlace.pacer.title])
    #expect(model.listPath.map(\.key) == [top, AnyHashable(AppModel.pacerRowID)])
  }

  /// Every shared place, from Go or Favourites, highlights its row under a folder root.
  @Test func eachSharedPlaceIsChosenAtAFolderRoot() throws {
    open(listRoot: "group/a")
    for place in [AppModel.GoPlace.audit, .providers, .mcpServers, .location] where model.canGo(place) {
      model.chooseFavourite(.init(entry: place.favouriteEntry, kind: .place(place)))
      #expect(model.shownListRoot == "group/a", "\(place): the root stays")
      let id = try #require(model.sidebarSelection)
      #expect(model.listItems.contains { $0.id == id }, "\(place): its row is listed")
      #expect(model.listPath.map(\.key) == [top, id], "\(place): under its group")
    }
  }

  /// At the macrospace the path bar names a shared row under its group too, not under the
  /// macrospace.
  @Test func atTheMacrospaceASharedRowIsNamedUnderItsGroup() {
    open(listRoot: MacroSpaceTree.rootKey)
    model.goTo(.location)
    #expect(model.listPath.map(\.key) == [top, AnyHashable(AppModel.locationRowID)])
  }

  // MARK: The Services groups (svc-macs-1)

  /// At the macrospace its own group is a child of the root, after the microspaces and
  /// folders (item 230657); its services one deeper.
  @Test func theMacrospacesGroupListsLastUnderTheRoot() throws {
    open(listRoot: MacroSpaceTree.rootKey)
    let items = model.listItems
    let at = try #require(items.firstIndex { $0.id == own })
    let root = try #require(items.firstIndex { $0.id == AnyHashable(MacroSpaceTree.rootKey) })
    let children = items[(root + 1)...].prefix { $0.depth > 0 }.filter { $0.depth == 1 }.map(\.id)
    #expect(children == [AnyHashable("c"), AnyHashable("group"), own], "c, group, Macroservices")
    #expect(items[at].depth == 1 && items[at].isExpanded, "one deeper, open by default")
    let inside = Array(items[(at + 1)...].prefix(3))
    #expect(
      inside.map(\.id)
        == [AppModel.defaultProviderRowID, AppModel.macromailRowID, AppModel.resumingRowID]
        .map { AnyHashable($0) })
    #expect(inside.allSatisfy { $0.depth == 2 })
  }

  @Test func bothGroupsAreOpenByDefault() {
    open(listRoot: MacroSpaceTree.rootKey)
    #expect(model.isExpanded(ServicesGroupID.topKey))
    #expect(model.isExpanded(ServicesGroupID.macrospaceKey))
  }

  /// A closed group keeps its own row and hides its services.
  @Test func closingAGroupHidesItsServices() {
    open(listRoot: MacroSpaceTree.rootKey)
    model.setExpanded(ServicesGroupID.topKey, false)
    model.setExpanded(ServicesGroupID.macrospaceKey, false)
    let ids = model.listItems.map(\.id)
    #expect(ids.last == top && ids.contains(own))
    for id in sharedIDs
      + [AppModel.defaultProviderRowID, AppModel.macromailRowID, AppModel.resumingRowID]
      .map({ AnyHashable($0) })
    {
      #expect(!ids.contains(id), "\(id) hidden")
    }
    #expect(ids.first == AnyHashable(MacroSpaceTree.rootKey), "the root first")
  }

  // MARK: The groups list last (item 230657)

  /// The top group lists after the root's row, even when the root's name sorts after
  /// "Omniservices": it keys on the group's kind, not its name.
  @Test func theTopGroupListsLastAtAFolderRootNamedLater() {
    open(listRoot: "zzz", extra: ["zzz"])
    #expect(model.listItems.filter { $0.depth == 0 }.map(\.id) == [AnyHashable("zzz"), top])
  }

  @Test func theTopGroupListsLastAtTheMacrospace() {
    open(listRoot: MacroSpaceTree.rootKey, extra: ["zzz"])
    #expect(
      model.listItems.filter { $0.depth == 0 }.map(\.id) == [AnyHashable(MacroSpaceTree.rootKey), top],
      "the macrospace's name (shared-rows-ms) sorts after Omniservices; the group still follows")
  }

  /// The macrospace's group lists after every folder under the root, even one whose name
  /// sorts after "Macroservices".
  @Test func theMacrospacesGroupListsAfterALaterNamedFolder() throws {
    open(listRoot: MacroSpaceTree.rootKey, extra: ["zzz"])
    let items = model.listItems
    let root = try #require(items.firstIndex { $0.id == AnyHashable(MacroSpaceTree.rootKey) })
    let children = items[(root + 1)...].prefix { $0.depth > 0 }.filter { $0.depth == 1 }.map(\.id)
    #expect(children == [AnyHashable("c"), AnyHashable("group"), AnyHashable("zzz"), own])
  }

  // MARK: The groups' names (item 230658)

  /// The top group is Omniservices, the macrospace's Macroservices, on their rows too.
  @Test func theGroupsAreNamedOmniservicesAndMacroservices() throws {
    open(listRoot: MacroSpaceTree.rootKey)
    #expect(ServicesGroupID.title(.top) == "Omniservices")
    #expect(ServicesGroupID.title(.macrospace) == "Macroservices")
    let items = model.listItems
    let topRow = try #require(items.first { $0.id == top })
    let ownRow = try #require(items.first { $0.id == own })
    #expect(model.listRowLook(of: topRow).name == "Omniservices")
    #expect(model.listRowLook(of: ownRow).name == "Macroservices")
  }

  /// A group's chevron is its own key; ⌥-click on one opens it alone, and on the root,
  /// the macrospace's group with the rest.
  @Test func aGroupsKeysAreItsOwn() throws {
    open(listRoot: MacroSpaceTree.rootKey)
    #expect(AppModel.disclosureKey(.services(.top)) == ServicesGroupID.topKey)
    #expect(AppModel.disclosureKey(.services(.macrospace)) == ServicesGroupID.macrospaceKey)
    #expect(model.subtreeKeys(ServicesGroupID.topKey) == [ServicesGroupID.topKey])
    #expect(model.subtreeKeys(ServicesGroupID.macrospaceKey) == [ServicesGroupID.macrospaceKey])
    let root = model.subtreeKeys(MacroSpaceTree.rootKey)
    #expect(root.contains(ServicesGroupID.macrospaceKey) && !root.contains(ServicesGroupID.topKey))
    let row = try #require(model.listItems.first { $0.id == top })
    #expect(model.target(of: row) == .other, "no multiple action")
  }

  /// A click on a group selects it, and its row is highlighted.
  @Test func aGroupIsSelectedByItsRow() {
    open(listRoot: MacroSpaceTree.rootKey)
    model.selectSidebarRow(own)
    #expect(model.macroWindow.selectedServicesGroup == .macrospace)
    #expect(model.sidebarSelection == own)
    #expect(model.macroWindow.selectedTreeKey == nil, "not a tree key")
    model.selectResuming()
    #expect(model.macroWindow.selectedServicesGroup == nil)
    #expect(model.sidebarSelection == AnyHashable(AppModel.resumingRowID))
  }
}
