import Foundation
import Testing

@testable import fx_macroscope
import MacsModel

/// View › Show or Hide Services (the sidebar rows design, item 133730): off
/// leaves both Services
/// groups and their services out of the list, and every other row in; a hidden selection
/// moves to the list's root row; going to a service another way turns it back on.
@MainActor
struct ShowServicesTests {
  let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
  let root = "/tmp/show-services-ms"

  /// The window over a fake harness, so Macromail is listed.
  private func open() {
    model.makeHarness = { root in
      WindowHarness(root: root) { _, deliver in WindowHarnessTests.FakeConnection(deliver: deliver) }
    }
    model.openTestMacrospace(
      root, microspaces: [root + "/a", root + "/b"], collapsedWrites: CollapsedWrites())
    model.setExpanded(
      [ServicesGroupID.topKey, ServicesGroupID.macrospaceKey, MacroSpaceTree.rootKey], true)
  }

  /// Whether the row is a Services group or one of its services.
  private func isService(_ id: AnyHashable) -> Bool {
    id.base is ServicesGroupID || AppModel.servicesScope(of: id) != nil
  }

  private var rootRow: AnyHashable { AnyHashable(MacroSpaceTree.rootKey) }

  @Test func itIsOnByDefault() {
    open()
    #expect(model.macroWindow.showsServices)
    #expect(model.listItems.contains { $0.id.base is ServicesGroupID })
  }

  @Test func offHidesBothGroupsAndKeepsEveryOtherRow() {
    open()
    let before = model.listItems.map(\.id)
    #expect(before.filter { $0.base is ServicesGroupID }.count == 2)
    model.setShowsServices(false)
    let after = model.listItems.map(\.id)
    #expect(!after.contains(where: isService))
    #expect(after == before.filter { !isService($0) })
    #expect(after.contains(rootRow) && after.count > 1)
    model.setShowsServices(true)
    #expect(model.listItems.map(\.id) == before)
  }

  @Test func hidingASelectedServiceSelectsTheRootRow() {
    open()
    model.goTo(.providers)
    #expect(model.macroWindow.isProvidersSelected)
    model.setShowsServices(false)
    #expect(model.sidebarSelection == rootRow)
    #expect(!model.macroWindow.isProvidersSelected)
  }

  @Test func hidingASelectedGroupSelectsTheRootRow() {
    open()
    model.selectServicesGroup(.macrospace)
    #expect(model.isServiceSelected)
    model.setShowsServices(false)
    #expect(model.sidebarSelection == rootRow)
  }

  @Test func hidingLeavesAnyOtherSelection() {
    open()
    model.clickTreeRow("a")
    model.setShowsServices(false)
    #expect(model.sidebarSelection == AnyHashable("a"))
  }

  @Test func aRestoredServiceWhileHiddenSelectsTheRootRow() {
    open()
    model.setShowsServices(false)
    model.restoreSelection(.init(place: .providers))
    #expect(model.sidebarSelection == rootRow)
    #expect(!model.macroWindow.showsServices, "a restore doesn't turn it on")
  }

  @Test func goingToAServiceTurnsItBackOn() {
    open()
    for place in [AppModel.GoPlace.pacer, .macromail] {
      model.setShowsServices(false)
      model.goTo(place)
      #expect(model.macroWindow.showsServices, "\(place)")
      #expect(model.listItems.contains { $0.id == place.rowID }, "\(place)")
    }
    model.setShowsServices(false)
    model.chooseFavourite(
      .init(entry: AppModel.GoPlace.providers.favouriteEntry, kind: .place(.providers)))
    #expect(model.macroWindow.showsServices)
  }

  @Test func theWindowRecordKeepsIt() {
    open()
    model.setShowsServices(false)
    #expect(model.windowRecord.showsServices == false)
  }
}
