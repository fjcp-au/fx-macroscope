import Foundation
import MacsSharedCore
import MicroProtocol
import Testing

@testable import fx_macroscope
import MacsModel

/// The Providers row (item 092509, fx-agents-arch `docs/2026-11-29-providers-item-design.md`):
/// a suite place in the Go menu and column 0, its selection, its place in the history, and
/// its words, which are scopekit's `ProvidersRow` of what the app holds.
@MainActor
struct ProvidersRowTests {
  private let now = Date(timeIntervalSince1970: 1_796_072_400)

  private var limits: MicaUsageLimits {
    MicaUsageLimits(
      source: MicaUsageLimits.claudeSubscription, observedAt: now,
      windows: [.init(name: "five_hour", utilization: 0.42, resetsAt: now.addingTimeInterval(3_600))])
  }

  private func model() -> AppModel {
    let model = AppModel(factory: FakeSessionPaneFactory())
    model.favourites = FavouriteFolders(defaults: UserDefaults(suiteName: "providers-\(UUID())")!)
    return model
  }

  // MARK: The selection

  @Test func theRowTakesTheSelectionWithSlotsOfItsOwn() {
    let model = model()
    #expect(model.canGo(.providers), "always there, even with no harness")
    model.goTo(.providers)
    #expect(model.macroWindow.isProvidersSelected)
    #expect(model.sidebarSelection == AnyHashable(AppModel.providersRowID))
    #expect(model.shownGoPlace == .providers)
    #expect(model.currentPlace == .providers)
    #expect(model.slotOwner == .providers, "its own side columns, as the Pacer has")
    #expect(model.itemKey(of: .providers) == .providers)
    #expect(model.shownAgentPane == nil)
    #expect(model.shownSession == nil)
  }

  @Test func anyOtherSelectionClearsIt() {
    let model = model()
    let window = model.macroWindow
    model.selectProviders()
    model.selectPacer()
    #expect(!window.isProvidersSelected)
    #expect(window.isPacerSelected)
    model.selectProviders()
    #expect(!window.isPacerSelected, "and it clears the others")
    model.selectAudit()
    #expect(!window.isProvidersSelected)
    model.selectProviders()
    model.selectMacromail()
    #expect(!window.isProvidersSelected)
    model.selectProviders()
    model.selectResuming()
    #expect(!window.isProvidersSelected)
    model.selectProviders()
    model.select(nil)
    #expect(!window.isProvidersSelected)
  }

  @Test func theRowsIDSelectsIt() {
    let model = model()
    model.selectSidebarRow(AnyHashable(AppModel.providersRowID))
    #expect(model.macroWindow.isProvidersSelected)
  }

  /// A Services group (svc-macs-1) is a selection of its own: choosing it clears the
  /// Providers row and the rest, and every other selection clears it.
  @Test func aServicesGroupAndTheRowsClearEachOther() {
    let model = model()
    model.selectProviders()
    model.selectSidebarRow(AnyHashable(ServicesGroupID(scope: .top)))
    let window = model.macroWindow
    #expect(window.selectedServicesGroup == .top)
    #expect(model.sidebarSelection == AnyHashable(ServicesGroupID(scope: .top)))
    #expect(!window.isProvidersSelected)
    let others: [(String, (AppModel) -> Void)] = [
      ("providers", { $0.selectProviders() }), ("pacer", { $0.selectPacer() }),
      ("audit", { $0.selectAudit() }), ("location", { $0.selectLocation() }),
      ("macromail", { $0.selectMacromail() }), ("resuming", { $0.selectResuming() }),
      ("a tree row", { $0.selectTreeRow("group") }), ("nothing", { $0.select(nil) }),
    ]
    for (name, select) in others {
      model.selectServicesGroup(.macrospace)
      #expect(window.selectedServicesGroup == .macrospace)
      #expect(
        !window.isProvidersSelected && !window.isPacerSelected && !window.isAuditSelected
          && !window.isMacromailSelected && !window.isResumingSelected, "it clears the others")
      select(model)
      #expect(window.selectedServicesGroup == nil, "\(name) clears it")
    }
  }

  /// Selecting a group leaves no agent selected, so no agent's pane stays shown under it
  /// (review F1 of svc-macs-1).
  @Test func aServicesGroupLeavesNoAgentSelected() throws {
    let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    model.openMicroSpace(at: URL(fileURLWithPath: "/tmp/ws-services-group"))
    _ = try #require(model.store.selectedSessionID, "opening a microspace selects its agent")
    model.selectServicesGroup(.top)
    #expect(model.store.selectedSessionID == nil)
    #expect(model.macroWindow.selectedServicesGroup == .top, "and the group stays selected")
  }

  /// Lets the places observer's record, queued for the main queue's next turn, run.
  private func settle() async {
    for _ in 0..<2 {
      await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
    }
  }

  @Test func backComesBackToIt() async {
    let model = model()
    model.selectProviders()
    await settle()
    // Macromail, not the Pacer: with no harness, Back and Forward skip the Pacer.
    model.selectMacromail()
    await settle()
    model.goBack()
    await settle()
    #expect(model.macroWindow.isProvidersSelected)
    #expect(model.currentPlace == .providers)
    model.goForward()
    await settle()
    #expect(
      model.macroWindow.isMacromailSelected && !model.macroWindow.isProvidersSelected,
      "Forward leaves it again")
  }

  // MARK: Column 0 and the Go menu

  @Test func itIsAPlaceUnderTheAuditTrail() {
    let all = AppModel.GoPlace.allCases
    #expect(all.firstIndex(of: .providers) == all.firstIndex(of: .audit).map { $0 + 1 })
    #expect(AppModel.GoPlace.providers.title == ProvidersRow.title)
    #expect(AppModel.GoPlace.providers.favouriteEntry == "place:providers")
    let model = model()
    #expect(model.windowFavouriteRows.contains { $0.kind == .place(.providers) })
    FavouritesColumnView.choose(FavouritesColumnView.tag(.providers), in: model)
    #expect(model.macroWindow.isProvidersSelected)
    #expect(FavouritesColumnView.highlighted(model) == FavouritesColumnView.tag(.providers))
  }

  /// Items 082749 and scki-9: the navigation row reads Inference; the Go menu keeps Providers.
  @Test func theNavigationRowReadsInference() {
    let row = AppModel.SidebarItem(kind: .providers, depth: 0, id: AppModel.providersRowID)
    #expect(model().listRowLook(of: row).name == "Inference")
    #expect(AppModel.GoPlace.providers.title == "Providers")
  }

  // MARK: The words

  @Test func noFiguresIsTheTitleAloneGreyed() {
    let row = model().providersRow(now: now)
    #expect(row == ProvidersRow(accounts: nil, usage: nil, now: now), "the words are scopekit's")
    #expect(row.text == ProvidersRow.rowTitle)
    #expect(row.isGreyed)
  }

  /// The board's newest only from an older harness; once the accounts line has come, the
  /// active account's figures or none (152921), never the board's, which may be another's.
  @Test func theFiguresAreTheSubscriptionsNewestOnlyWithoutTheAccountsLine() {
    let model = model()
    model.usage.board.keep(limits)
    let older = model.providersRow(now: now)
    #expect(older == ProvidersRow(accounts: nil, usage: limits, now: now))
    #expect(!older.isGreyed)
    model.usage.keep(claudeAccountsLine: #"{"type":"claude-accounts","accounts":[{"name":"work","active":true}]}"#)
    #expect(model.providersRow(now: now) == ProvidersRow(accounts: model.usage.claudeAccounts, usage: nil, now: now))
  }
}

/// Providers in column 0's Favourites: the first launch adds it with the rest; a list seeded
/// before it came gets it once, after the Audit trail.
@MainActor
struct ProvidersFavouriteTests {
  private func defaults() -> UserDefaults { UserDefaults(suiteName: "providers-favourites-\(UUID())")! }

  @Test func theFirstLaunchAddsItAfterTheAuditTrail() {
    let entries = FavouriteFolders(defaults: defaults()).entries
    #expect(entries.firstIndex(of: "place:providers") == entries.firstIndex(of: "place:audit").map { $0 + 1 })
  }

  @Test func aListSeededBeforeGetsItOnceAfterTheAuditTrail() {
    let defaults = defaults()
    defaults.set(true, forKey: FavouriteFolders.seededKey)
    defaults.set(true, forKey: FavouriteFolders.resumingSeededKey)
    defaults.set(["place:macrospace", "place:audit", "/a/docs"], forKey: FavouriteFolders.defaultsKey)
    let favourites = FavouriteFolders(defaults: defaults)
    #expect(favourites.entries == ["place:macrospace", "place:audit", "place:providers", "/a/docs"])
    favourites.remove("place:providers")
    #expect(!FavouriteFolders(defaults: defaults).contains("place:providers"), "removed, it stays out")
  }

  @Test func withNoAuditTrailItGoesAtTheEnd() {
    #expect(FavouriteFolders.addingProviders(to: ["/a/docs"]) == ["/a/docs", "place:providers"])
    #expect(FavouriteFolders.addingProviders(to: ["place:providers"]) == ["place:providers"])
  }
}

/// The Providers pane's model (macs-2): the accounts in scki's words, the active one first,
/// and the buttons reaching the app's menu owners through `ProviderControls`.
@MainActor
struct ProvidersPaneTests {
  private let now = Date(timeIntervalSince1970: 1_796_072_400)

  private func limits(_ names: [String]) -> MicaUsageLimits {
    MicaUsageLimits(
      source: MicaUsageLimits.claudeSubscription, observedAt: now.addingTimeInterval(-7_200),
      windows: names.map { .init(name: $0, utilization: 0.3, resetsAt: now.addingTimeInterval(3_600)) })
  }

  @Test func theActiveAccountComesFirstInScopekitsWords() {
    let model = AppModel(factory: FakeSessionPaneFactory())
    let work = MicroProtocol.ClaudeAccounts.Account(name: "work", usage: limits(["seven_day"]))
    let home = MicroProtocol.ClaudeAccounts.Account(
      name: "home", active: true, usage: limits(["five_hour", "seven_day"]))
    let spare = MicroProtocol.ClaudeAccounts.Account(name: "spare")
    model.usage.claudeAccounts = MicroProtocol.ClaudeAccounts(accounts: [work, home, spare])
    let rows = model.providerAccounts(now: now)
    #expect(rows.map(\.name) == ["home", "work", "spare"])
    #expect(rows[0].isActive && !rows[1].isActive)
    #expect(rows[0].windows == home.rows(now: now), "the window words are scopekit's")
    #expect(rows[0].age == PacerPane.age(of: now.addingTimeInterval(-7_200), now: now))
    #expect(rows[0].note == nil)
    #expect(rows[1].note == ProviderAccountRow.weeklyOnly)
    #expect(rows[2].note == ProviderAccountRow.noFigures)
    #expect(rows[2].age == nil)
  }

  @Test func noAccountsLineIsNoRows() {
    #expect(AppModel(factory: FakeSessionPaneFactory()).providerAccounts(now: now).isEmpty)
  }

  @Test func anOlderHarnessShowsTheSubscriptionsFigures() {
    let model = AppModel(factory: FakeSessionPaneFactory())
    #expect(model.providerFallbackLimits == nil, "no figures, nothing to draw")
    let figures = limits(["five_hour", "seven_day"])
    model.usage.board.keep(figures)
    #expect(model.providerFallbackLimits == figures, "no accounts line: the gauge's figures")
    model.usage.claudeAccounts = MicroProtocol.ClaudeAccounts(accounts: [])
    #expect(model.providerFallbackLimits == nil, "the accounts line, once come, wins")
  }

  @Test func withNoControlsThereAreNoChoices() {
    #expect(AppModel(factory: FakeSessionPaneFactory()).providerChoices() == ProviderChoices())
  }

  @Test func theChoicesAndTheButtonsGoThroughTheControls() async {
    let model = AppModel(factory: FakeSessionPaneFactory())
    var asked: [URL?] = []
    var switched: [String] = []
    var set: [String] = []
    let controls = ProviderControls(
      canSwitchAccount: { true }, isSwitching: { false },
      switchAccount: { switched.append($0) },
      choices: { asked.append($0); return ProviderChoices(providers: ["anthropic"], defaultName: "anthropic") },
      canSetDefault: { true }, isSettingDefault: { false }, setDefault: { name, _, _ in set.append(name ?? "(unset)") })
    model.providerControls = { controls }
    #expect(model.providerChoices() == ProviderChoices(providers: ["anthropic"], defaultName: "anthropic"))
    #expect(asked == [nil], "no macrospace, no macrospace level")
    await model.providerControls()?.switchAccount("work")
    await model.providerControls()?.setDefault("fireworks", .global, model)
    #expect(switched == ["work"])
    #expect(set == ["fireworks"])
  }

  @Test func theWindowManagerHandsEveryWindowTheAppsControls() {
    let manager = WindowManager(notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    let model = manager.makeModel()
    #expect(model.providerControls() == nil, "none before the app sets them")
    manager.providerControls = ProviderControls(
      canSwitchAccount: { false }, isSwitching: { false }, switchAccount: { _ in },
      choices: { _ in ProviderChoices() }, canSetDefault: { false }, isSettingDefault: { false },
      setDefault: { _, _, _ in })
    #expect(model.providerControls() != nil, "read when wanted, so a window made first gets them")
  }
}
