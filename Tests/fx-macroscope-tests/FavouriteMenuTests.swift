import Foundation
import MacsTestSupport
import Testing

@testable import fx_macroscope
import MacsModel

/// A favourite's right-click menu (macs-23, fx-agents-arch's menus redesign, "Right-click in
/// the content"): the menu of the row it stands for, with Remove from Favourites
/// (`AppModel.favouriteMenuPlan`).
@MainActor
struct FavouriteMenuTests {
  let model: AppModel
  let scratch: ScratchDir
  let root: URL
  let suite = "favourite-menu-\(UUID().uuidString)"

  init() throws {
    model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    scratch = try ScratchDir()
    root = scratch.url.appendingPathComponent("ms").standardizedFileURL
    for folder in ["ms/a/src", "ms/docs"] { try scratch.dir(folder) }
    try scratch.file("ms/docs/x.md")
    let a = root.appendingPathComponent("a").path
    model.openTestMacrospace(root.path, microspaces: [a], conversations: [a: []])
    model.favourites = FavouriteFolders(defaults: try #require(UserDefaults(suiteName: suite)))
  }

  private func cleanUp() { UserDefaults.standard.removePersistentDomain(forName: suite) }

  private func commands(_ plan: [[RowMenuEntry]]) -> [[RowCommand]] { plan.map { $0.map(\.command) } }

  /// The plan's commands without Rename Favourite… (the row's own plan has none, 104209).
  private func commandsWithoutRename(_ plan: [[RowMenuEntry]]) -> [[RowCommand]] {
    plan.map { $0.map(\.command).filter { $0 != .rename } }.filter { !$0.isEmpty }
  }

  /// The favourite listed for `entry`.
  private func favourite(_ entry: String) throws -> AppModel.FavouriteRow {
    try #require(model.windowFavouriteRows.first { $0.entry == entry }, "\(entry) is listed")
  }

  /// The row's own plan, as column 1 draws it for that row alone with no Rename….
  private func rowPlan(_ row: AppModel.SidebarItem) -> [[RowMenuEntry]] {
    model.rowMenuPlan(for: [model.target(of: row)], row: row, canRename: false)
  }

  /// The plan's Remove from Favourites: one, titled so, removing `entry`.
  private func expectRemove(_ plan: [[RowMenuEntry]], _ entry: String) {
    let removes = plan.joined().filter { $0.command == .favourite }
    #expect(removes.count == 1, "one Favourites item")
    #expect(removes.first?.title == NavbarView.removeFavouriteTitle)
    #expect(removes.first?.run == .favourite(entry))
  }

  @Test func aFoldersMenuIsItsRowsWithRemove() throws {
    defer { cleanUp() }
    let url = root.appendingPathComponent("a/src")
    let entry = FavouriteFolders.entry(url)
    model.favourites.add(url)
    let plan = model.favouriteMenuPlan(try favourite(entry))
    let row = try #require(model.linkRow(for: url))
    #expect(commandsWithoutRename(plan) == commands(rowPlan(row)), "the row's own menu, in its order")
    #expect(plan.joined().contains { $0.command == .showInFinder })
    let renames = plan.joined().filter { $0.command == .rename }
    #expect(renames.count == 1, "Rename Favourite…")
    #expect(renames.first?.title == AppModel.renameFavouriteTitle)
    #expect(renames.first?.run == .renameFavourite(entry))
    expectRemove(plan, entry)
  }

  @Test func aFolderOutsideEveryMicrospaceKeepsOpenWithAndShowInFinder() throws {
    defer { cleanUp() }
    model.openWithApps = .stub(apps: ["TextEdit"], defaultApp: "TextEdit")
    let url = root.appendingPathComponent("docs")
    let entry = FavouriteFolders.entry(url)
    model.favourites.add(url)
    #expect(model.linkRow(for: url) == nil, "no row stands for it")
    let commands = model.favouriteMenuPlan(try favourite(entry)).joined().map(\.command)
    #expect(commands.count == 4)
    #expect(commands.contains(.rename))
    #expect(commands.contains(.openWith))
    #expect(commands.contains(.showInFinder))
    #expect(commands.contains(.favourite))
  }

  @Test func aFilesMenuIsItsRowsWithRemove() throws {
    defer { cleanUp() }
    let url = root.appendingPathComponent("docs/x.md")
    let entry = FavouriteFolders.entry(url)
    model.favourites.add(url)
    let plan = model.favouriteMenuPlan(try favourite(entry))
    let row = try #require(model.linkRow(for: url))
    #expect(commandsWithoutRename(plan) == commands(rowPlan(row)))
    expectRemove(plan, entry)
  }

  @Test func anAgentsMenuIsItsRowsWithRemove() throws {
    defer { cleanUp() }
    let microspace = try #require(model.store.microspaces.first?.id)
    let agent = try #require(model.newSession(in: microspace))
    model.store.recordConversation(
      agent, conversation: "2026-12-06-010000+1100-x", stamp: "2026-12-06-010000+1100")
    let entry = try #require(model.agentFavouriteEntry(agent))
    model.favourites.add(entry)
    let plan = model.favouriteMenuPlan(try favourite(entry))
    let row = AppModel.SidebarItem(kind: .session(agent), depth: 0, id: AnyHashable(agent))
    #expect(commandsWithoutRename(plan) == commands(rowPlan(row)))
    #expect(plan.count > 1, "more than Remove from Favourites")
    expectRemove(plan, entry)
  }

  @Test func aPlacesMenuIsItsServicesRowsWithRemove() throws {
    defer { cleanUp() }
    for place in [AppModel.GoPlace.macrospace, .pacer, .audit] where model.canGo(place) {
      if !model.favourites.contains(place.favouriteEntry) { model.favourites.add(place.favouriteEntry) }
      let row = try favourite(place.favouriteEntry)
      let plan = model.favouriteMenuPlan(row)
      let navigation = try #require(model.favouriteMenuRow(row))
      #expect(commandsWithoutRename(plan) == commands(rowPlan(navigation)), "\(place)")
      expectRemove(plan, place.favouriteEntry)
    }
  }

  @Test func aMissingFolderOrAnUnlistedAgentHasRemoveAlone() throws {
    defer { cleanUp() }
    let gone = root.appendingPathComponent("gone")
    model.favourites.add(gone)
    let missing = try favourite(FavouriteFolders.entry(gone))
    #expect(commands(model.favouriteMenuPlan(missing)) == [[.rename], [.favourite]])
    let unlisted = AppModel.FavouriteRow(entry: "agent:x", kind: .agent(name: "x", session: nil))
    #expect(commands(model.favouriteMenuPlan(unlisted)) == [[.rename], [.favourite]])
    expectRemove(model.favouriteMenuPlan(unlisted), "agent:x")
  }

  @Test func removeFromFavouritesRemovesIt() throws {
    defer { cleanUp() }
    let url = root.appendingPathComponent("docs")
    let entry = FavouriteFolders.entry(url)
    model.favourites.add(url)
    let remove = try #require(model.favouriteMenuPlan(try favourite(entry)).joined().first { $0.command == .favourite })
    model.perform(remove)
    #expect(!model.favourites.contains(entry))
  }
}
