import Foundation
import Testing

@testable import fx_macroscope
import MacsModel

/// A service selected from outside the list opens its closed group (the services groups
/// design, svc-macs-4): `revealServiceRow`, from every service's `select*`. The ways in
/// are a favourite, Go, back or forward, and the launch selection.
@MainActor
struct ServiceRowRevealTests {
  let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
  let root = "/tmp/service-row-reveal-ms"

  /// The window over a fake harness, so Macromail is listed.
  private func open(listRoot: String = MacroSpaceTree.rootKey) {
    model.makeHarness = { root in
      WindowHarness(root: root) { _, deliver in WindowHarnessTests.FakeConnection(deliver: deliver) }
    }
    model.openTestMacrospace(
      root, microspaces: [root + "/a", root + "/b"], listRoot: listRoot,
      collapsedWrites: CollapsedWrites())
  }

  private let topKey = ServicesGroupID.topKey
  private let ownKey = ServicesGroupID.macrospaceKey
  private let rootKey = MacroSpaceTree.rootKey

  /// Every group closed, and the macrospace row.
  private func closeAll() {
    model.setExpanded([topKey, ownKey, rootKey], false)
  }

  /// Whether column 1 lists the place's row.
  private func lists(_ place: AppModel.GoPlace) -> Bool {
    model.listItems.contains { $0.id == place.rowID }
  }

  @Test func goOpensAServicesClosedGroup() {
    open()
    model.offersAudit = true
    for place in [AppModel.GoPlace.providers, .mcpServers, .location, .pacer, .audit] {
      closeAll()
      model.goTo(place)
      #expect(model.isExpanded(topKey), "\(place): its group opens")
      #expect(!model.isExpanded(rootKey), "\(place): the macrospace row stays as it was")
      #expect(lists(place))
    }
    for place in [AppModel.GoPlace.macromail, .resuming, .defaultProvider] {
      closeAll()
      model.goTo(place)
      #expect(model.isExpanded(ownKey) && model.isExpanded(rootKey), "\(place): its group and the macrospace row")
      #expect(!model.isExpanded(topKey), "\(place): the top group stays as it was")
      #expect(lists(place))
    }
  }

  @Test func aFavouriteOpensItsClosedGroup() {
    open()
    closeAll()
    model.chooseFavourite(.init(entry: AppModel.GoPlace.providers.favouriteEntry, kind: .place(.providers)))
    #expect(model.macroWindow.isProvidersSelected)
    #expect(lists(.providers))
    closeAll()
    model.chooseFavourite(.init(entry: AppModel.GoPlace.resuming.favouriteEntry, kind: .place(.resuming)))
    #expect(model.macroWindow.isResumingSelected)
    #expect(lists(.resuming))
  }

  @Test func backAndForwardOpenTheGroup() {
    open()
    let window = model.macroWindow
    window.places.visit(Stop(.providers, root: window.listRoot))
    window.places.visit(Stop(.resuming, root: window.listRoot))
    closeAll()
    model.goBack()
    #expect(window.isProvidersSelected)
    #expect(lists(.providers))
    closeAll()
    model.goForward()
    #expect(window.isResumingSelected)
    #expect(lists(.resuming))
  }

  @Test func theLaunchSelectionOpensItsGroup() {
    open()
    closeAll()
    model.restoreSelection(.init(place: .location))
    #expect(lists(.location))
    closeAll()
    model.restoreSelection(.init(place: .macromail))
    #expect(lists(.macromail))
  }

  /// Under a folder root the macrospace's services aren't listed: nothing opens, the pane
  /// still shows, and the root stays.
  @Test func aMacrospaceServiceUnderAFolderRootOpensNothing() {
    open(listRoot: "a")
    closeAll()
    model.selectResuming()
    #expect(model.macroWindow.isResumingSelected)
    #expect(!model.isExpanded(ownKey) && !model.isExpanded(rootKey))
    #expect(model.macroWindow.listRoot == "a")
    model.selectProviders()
    #expect(model.isExpanded(topKey), "the top group is at every root")
  }
}
