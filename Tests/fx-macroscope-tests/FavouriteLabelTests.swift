import Foundation
import MacsTestSupport
import Testing

@testable import fx_macroscope
import MacsModel

/// A favourite's own label (104209): shown in column 0 instead of its target's name, kept
/// apart from the target, which is never touched.
@MainActor
struct FavouriteLabelTests {
  let suite = "favourite-labels-\(UUID().uuidString)"
  let defaults: UserDefaults

  init() throws { defaults = try #require(UserDefaults(suiteName: suite)) }

  private func cleanUp() { UserDefaults.standard.removePersistentDomain(forName: suite) }

  @Test func aLabelIsKeptAndTrimmedToOneLine() {
    defer { cleanUp() }
    let favourites = FavouriteFolders(defaults: defaults)
    favourites.add("/a/very-long-folder-name")
    favourites.setLabel("  Short \nsecond line", for: "/a/very-long-folder-name")
    #expect(favourites.label(for: "/a/very-long-folder-name") == "Short")
  }

  @Test func anEmptyLabelBringsTheTargetsNameBack() {
    defer { cleanUp() }
    let favourites = FavouriteFolders(defaults: defaults)
    favourites.add("/a/b")
    favourites.setLabel("B", for: "/a/b")
    favourites.setLabel("   ", for: "/a/b")
    #expect(favourites.label(for: "/a/b") == nil)
    #expect(defaults.dictionary(forKey: FavouriteFolders.labelsKey)?.isEmpty == true)
  }

  @Test func theLabelSurvivesAReload() {
    defer { cleanUp() }
    let first = FavouriteFolders(defaults: defaults)
    first.add("/a/b")
    first.setLabel("B", for: "/a/b")
    #expect(FavouriteFolders(defaults: defaults).label(for: "/a/b") == "B")
  }

  @Test func reorderingKeepsTheLabelWithItsFavourite() {
    defer { cleanUp() }
    let favourites = FavouriteFolders(defaults: defaults)
    favourites.add("/a/b")
    favourites.add("/a/c")
    favourites.setLabel("C", for: "/a/c")
    favourites.move(["/a/c"], before: "/a/b")
    #expect(favourites.label(for: "/a/c") == "C")
  }

  @Test func removingAndReAddingStartsWithNoLabel() {
    defer { cleanUp() }
    let favourites = FavouriteFolders(defaults: defaults)
    favourites.add("/a/b")
    favourites.setLabel("B", for: "/a/b")
    favourites.remove("/a/b")
    favourites.add("/a/b")
    #expect(favourites.label(for: "/a/b") == nil)
    #expect(defaults.dictionary(forKey: FavouriteFolders.labelsKey)?.isEmpty == true)
  }

  @Test func aLabelWorksForPlaceAndAgentEntries() {
    defer { cleanUp() }
    let favourites = FavouriteFolders(defaults: defaults)
    let agent = FavouriteFolders.agentPrefix + "/ms|2026-12-06-010000+1100"
    favourites.add(agent)
    favourites.setLabel("Bot", for: agent)
    favourites.setLabel("Mail", for: "place:macromail")
    #expect(favourites.label(for: agent) == "Bot")
    #expect(favourites.label(for: "place:macromail") == "Mail")
  }

  @Test func noLabelForAnEntryThatIsNotAFavourite() {
    defer { cleanUp() }
    let favourites = FavouriteFolders(defaults: defaults)
    favourites.setLabel("X", for: "/nope")
    #expect(favourites.label(for: "/nope") == nil)
  }

  @Test func renamingChangesTheRowsLabelAndNotTheFolder() throws {
    defer { cleanUp() }
    let scratch = try ScratchDir()
    let root = scratch.url.appendingPathComponent("ms").standardizedFileURL
    try scratch.dir("ms/a/long-folder-name")
    let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    let a = root.appendingPathComponent("a").path
    model.openTestMacrospace(root.path, microspaces: [a], conversations: [a: []])
    model.favourites = FavouriteFolders(defaults: defaults)
    let url = root.appendingPathComponent("a/long-folder-name")
    let entry = FavouriteFolders.entry(url)
    model.favourites.add(url)
    let row = try #require(model.windowFavouriteRows.first { $0.entry == entry })
    #expect(row.label == nil)
    let rename = try #require(
      model.favouriteMenuPlan(row).joined().first { $0.command == .rename })
    model.perform(rename)
    #expect(model.renamingFavourite == entry)
    model.renameFavourite(entry, to: "Long")
    #expect(model.renamingFavourite == nil)
    let renamed = try #require(model.windowFavouriteRows.first { $0.entry == entry })
    #expect(renamed.label == "Long")
    #expect(FileManager.default.fileExists(atPath: url.path), "the folder keeps its name")
  }
}
