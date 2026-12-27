import Foundation
import MacsSharedCore
import Testing
import os

@testable import fx_macroscope
import MacsModel

/// The Default Provider row (item 150511, fx-agents-arch's
/// `docs/designs/2026-12-11-150511-default-provider-per-macrospace-design.md`): a place in
/// the macrospace's Services group; its words; the caption under the global list; the file
/// caption under its own; and no row in the scratch window.
@MainActor
struct DefaultProviderRowTests {
  private let root = "/tmp/default-provider-row"

  private func open(scratch: Bool = false) -> AppModel {
    let model = AppModel(factory: FakeSessionPaneFactory())
    model.favourites = FavouriteFolders(defaults: UserDefaults(suiteName: "default-provider-\(UUID())")!)
    model.openTestMacrospace(root, microspaces: [root + "/a"])
    if scratch { model.scratchFolder = URL(fileURLWithPath: root, isDirectory: true) }
    return model
  }

  // MARK: The selection

  @Test func theRowTakesTheSelection() {
    let model = open()
    #expect(model.canGo(.defaultProvider))
    model.goTo(.defaultProvider)
    #expect(model.macroWindow.isDefaultProviderSelected)
    #expect(model.sidebarSelection == AnyHashable(AppModel.defaultProviderRowID))
    #expect(model.shownGoPlace == .defaultProvider)
    #expect(model.currentPlace == .defaultProvider)
    #expect(model.selectionToSave == .init(place: .defaultProvider))
    #expect(model.shownAgentPane == nil)
    #expect(model.shownSession == nil)
  }

  @Test func anyOtherSelectionClearsIt() {
    let model = open()
    let window = model.macroWindow
    model.selectDefaultProvider()
    model.selectProviders()
    #expect(!window.isDefaultProviderSelected)
    model.selectDefaultProvider()
    #expect(!window.isProvidersSelected, "and it clears the others")
    model.selectLocation()
    #expect(!window.isDefaultProviderSelected)
  }

  @Test func theRowsIDSelectsItAndItIsAFavouriteablePlace() {
    let model = open()
    model.selectSidebarRow(AnyHashable(AppModel.defaultProviderRowID))
    #expect(model.macroWindow.isDefaultProviderSelected)
    #expect(AppModel.GoPlace.defaultProvider.favouriteEntry == "place:default-provider")
    #expect(AppModel.GoPlace.defaultProvider.title == "Default Provider")
  }

  // MARK: Where it is listed

  @Test func itIsInTheMacrospacesGroupOnly() {
    let model = open()
    let own = model.serviceItems(.macrospace, depth: 0).map(\.id)
    let top = model.serviceItems(.top, depth: 0).map(\.id)
    #expect(own.contains(AnyHashable(AppModel.defaultProviderRowID)))
    #expect(!top.contains(AnyHashable(AppModel.defaultProviderRowID)))
    #expect(AppModel.servicesScope(of: AnyHashable(AppModel.defaultProviderRowID)) == .macrospace)
  }

  @Test func theScratchWindowHasNoRow() {
    let model = open(scratch: true)
    #expect(model.isScratchWindow)
    #expect(!model.canGo(.defaultProvider))
    model.goTo(.defaultProvider)
    #expect(!model.macroWindow.isDefaultProviderSelected, "nothing to go to")
    #expect(
      !model.serviceItems(.macrospace, depth: 0).contains { $0.id == AnyHashable(AppModel.defaultProviderRowID) })
  }

  @Test func aWindowWithNoMacrospaceHasNoRow() {
    let model = AppModel(factory: FakeSessionPaneFactory())
    #expect(!model.canGo(.defaultProvider))
  }

  // MARK: The words

  @Test func theRowsStateSaysWhetherTheMacrospaceSetsItsOwn() {
    #expect(DefaultProviderRow.navState(nil) == NavState("Follows global", .off))
    #expect(DefaultProviderRow.navState("openai").level2 == .resting)
    #expect(DefaultProviderRow.path == "Macroservices › Default Provider")
  }

  @Test func theRowsStateFollowsASetAndTheFilesAreReadOnlyOnARefresh() {
    let model = open()
    let state = OSAllocatedUnfairLock<String?>(initialState: nil)
    let reads = OSAllocatedUnfairLock<Int>(initialState: 0)
    let controls = ProviderControls(
      canSwitchAccount: { true }, isSwitching: { false }, switchAccount: { _ in },
      choices: { _ in
        reads.withLock { $0 += 1 }
        return ProviderChoices(macrospaceName: state.withLock { $0 })
      },
      canSetDefault: { true }, isSettingDefault: { false },
      setDefault: { name, _, _ in state.withLock { $0 = name } }, listedAccounts: { nil })
    model.providerControls = { controls }
    #expect(model.defaultProviderNavState == NavState("Follows global", .off))
    model.refreshMacrospaceDefaultProvider()
    #expect(model.defaultProviderNavState == NavState("Follows global", .off))
    let before = reads.withLock { $0 }
    _ = model.defaultProviderNavState
    _ = model.defaultProviderNavState
    #expect(reads.withLock { $0 } == before, "a redraw reads no file")
    // The pane's set, then its refresh.
    state.withLock { $0 = "openai" }
    #expect(model.defaultProviderNavState == NavState("Follows global", .off), "until refreshed")
    model.refreshMacrospaceDefaultProvider()
    #expect(model.defaultProviderNavState.level2 == .resting)
    #expect(model.macrospaceDefaultProvider == "openai")
    state.withLock { $0 = nil }
    model.refreshMacrospaceDefaultProvider()
    #expect(model.defaultProviderNavState == NavState("Follows global", .off))
  }

  @Test func theCaptionUnderTheGlobalListNamesTheMacrospacesDefault() {
    #expect(ProvidersPaneView.macrospaceCaption(ProviderChoices()) == nil)
    let own = ProviderChoices(globalName: "anthropic", macrospaceName: "openai")
    #expect(
      ProvidersPaneView.macrospaceCaption(own)
        == "This macrospace uses \(ProviderDisplayName.titled("openai")) (Macroservices › Default Provider)")
  }

  @Test func theFileCaptionNamesTheFileThatSetsIt() {
    #expect(DefaultProviderRow.fileCaption(ProviderChoices()) == nil)
    #expect(DefaultProviderRow.fileCaption(ProviderChoices(globalName: "anthropic")) == nil)
    let own = ProviderChoices(macrospaceName: "openai", macrospaceFile: "microspace.local.toml")
    #expect(DefaultProviderRow.fileCaption(own) == "Set in .macrospace/microspace.local.toml")
  }
}
