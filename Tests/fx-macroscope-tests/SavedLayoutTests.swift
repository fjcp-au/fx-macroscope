import AppKit
import Foundation
import MacsTestSupport
import Testing

@testable import fx_macroscope
import MacsModel

/// The window's layout, saved per macrospace (macs-7, tour finding 81): Favourites' width
/// and hiding, the place selected, and what is open inside each microspace, kept against
/// the microspace.
struct SavedLayoutSettingsTests {
  private func settings() -> MacroSpaceSettings {
    MacroSpaceSettings(defaults: UserDefaults(suiteName: "saved-layout-\(UUID())")!)
  }

  @Test func favouritesWidthAndHidingRoundTripPerMacrospace() {
    let settings = settings()
    #expect(settings.favouritesWidth(for: "a") == nil, "nothing until it's dragged")
    #expect(!settings.favouritesHidden(for: "a"), "shown until it's hidden")
    settings.setFavouritesWidth(210, for: "a")
    settings.setFavouritesHidden(true, for: "b")
    #expect(settings.favouritesWidth(for: "a") == 210)
    #expect(settings.favouritesWidth(for: "b") == nil, "each macrospace its own")
    #expect(settings.favouritesHidden(for: "b") && !settings.favouritesHidden(for: "a"))
  }

  @Test func whatIsOpenInsideAMicrospaceRoundTrips() {
    let settings = settings()
    #expect(settings.inside(of: "/ms/a") == nil, "nothing saved: the macrospace's state stands")
    let state = MacroSpaceSettings.InsideState(collapsed: ["docs"], expanded: ["docs/old", "src"])
    settings.setInside(state, of: "/ms/a")
    #expect(settings.inside(of: "/ms/a") == state)
    settings.setInside(.init(), of: "/ms/a")
    #expect(settings.inside(of: "/ms/a") == .init(), "all put back is saved too")
    #expect(settings.inside(of: "/ms/b") == nil)
  }

  @Test func aSelectionSavedBeforePlacesStillReads() throws {
    let old = #"{"microspace":"/ms/a","conversation":"c"}"#
    let decoded = try JSONDecoder().decode(MacroSpaceSettings.Selection.self, from: Data(old.utf8))
    #expect(decoded == .init(microspace: "/ms/a", conversation: "c"))
    #expect(decoded.place == nil)
    #expect(decoded.shell == nil, "042429: no shell in an older file")
    let withShell = MacroSpaceSettings.Selection(microspace: "/ms/a", conversation: "c", shell: "2")
    let again = try JSONDecoder().decode(
      MacroSpaceSettings.Selection.self, from: JSONEncoder().encode(withShell))
    #expect(again == withShell)

    let settings = settings()
    let file = MacroSpaceSettings.Selection(microspace: "/ms/a", place: .file, file: "docs/x.md")
    settings.setSelection(file, for: "k")
    #expect(settings.selection(for: "k") == file)
    settings.setSelection(.init(place: .audit), for: "k")
    #expect(settings.selection(for: "k") == .init(place: .audit))
  }

  /// Harness workers is gone (item 111725): a window that last had it selected opens with
  /// no selection, as any place this build doesn't know does.
  @Test func aSavedHarnessWorkersSelectionReadsAsNone() {
    let defaults = UserDefaults(suiteName: "saved-layout-\(UUID())")!
    let settings = MacroSpaceSettings(defaults: defaults)
    defaults.set(
      Data(#"{"place":"harnessWorkers"}"#.utf8), forKey: MacroSpaceSettings.selectionPrefix + "k")
    #expect(settings.selection(for: "k") == nil)
    settings.setSelection(.init(place: .resuming), for: "k")
    #expect(settings.selection(for: "k") == .init(place: .resuming), "the next save replaces it")
  }
}

/// Favourites (column 0) as the keeper saves it, in a main window that is never shown.
@MainActor
struct FavouritesKeeperTests {
  let manager: WindowManager
  let model: AppModel
  let settings: MacroSpaceSettings

  init() {
    manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    settings = MacroSpaceSettings(defaults: UserDefaults(suiteName: "favourites-keeper-\(UUID())")!)
    manager.settings = settings
    model = manager.makeModel()
  }

  /// A window on `model` (this one's when nil), on `part` (its active window's when nil).
  func window(
    model: AppModel? = nil, part: MacroWindow? = nil
  ) -> (QuietWindow, MainSplitViewController, SidebarWidthKeeper) {
    let (window, root) = MainWindowColumnsTests.window(
      model: model ?? self.model, manager: manager, part: part)
    let keeper = SidebarWidthKeeper(key: "k", settings: settings)
    keeper.attach(to: window)
    return (window, root, keeper)
  }

  @Test func aDraggedWidthIsRecordedAndComesBack() throws {
    let (window, root, keeper) = window()
    defer { window.close() }
    #expect(keeper.splitView === root.splitView)
    #expect(settings.favouritesWidth(for: "k") == nil, "nothing until it's dragged")
    root.splitView.setPosition(210, ofDividerAt: 0)
    root.splitView.layoutSubtreeIfNeeded()
    #expect(settings.favouritesWidth(for: "k") == 210)

    let (again, root2, _) = self.window()
    defer { again.close() }
    let width = root2.splitView.arrangedSubviews[0].frame.width
    #expect(abs(width - 210) < 0.5, "the new window has it: \(width)")
  }

  @Test func aSavedWidthComesBackWithinItsLimits() {
    settings.setFavouritesWidth(400, for: "k")
    let (window, root, _) = window()
    defer { window.close() }
    let width = root.splitView.arrangedSubviews[0].frame.width
    #expect(abs(width - MainSplitViewController.favouritesMaximum) < 0.5, "no wider than its widest: \(width)")
  }

  @Test func hiddenFavouritesStayHidden() throws {
    let (window, root, keeper) = window()
    defer { window.close() }
    let item = try #require(root.favouritesItem)
    item.isCollapsed = true
    root.view.layoutSubtreeIfNeeded()
    keeper.recordFavourites()
    #expect(settings.favouritesHidden(for: "k"))
    #expect(settings.favouritesWidth(for: "k") == nil, "a hidden column's width isn't kept")

    // The macrospace opened again: its window has no choice of its own yet.
    let (again, root2, keeper2) = self.window(model: manager.makeModel())
    defer { again.close() }
    let item2 = try #require(root2.favouritesItem)
    #expect(item2.isCollapsed, "the new window hides it too")
    item2.isCollapsed = false
    root2.view.layoutSubtreeIfNeeded()
    keeper2.recordFavourites()
    #expect(!settings.favouritesHidden(for: "k"), "shown again, it's saved shown")
  }

  /// macs-21: each window hides Favourites on its own; a new window starts as the one it
  /// came from.
  @Test func eachWindowKeepsItsOwnFavourites() throws {
    let (one, root1, keeper1) = window()
    defer { one.close() }
    let item1 = try #require(root1.favouritesItem)
    item1.isCollapsed = true
    root1.view.layoutSubtreeIfNeeded()
    keeper1.recordFavourites()
    root1.keepHidden()
    #expect(model.macroWindow.favouritesHidden == true)

    let part = model.addWindow()
    #expect(part.favouritesHidden == true, "a new window starts as its first did")
    let (two, root2, keeper2) = window(part: part)
    defer { two.close() }
    let item2 = try #require(root2.favouritesItem)
    #expect(item2.isCollapsed)
    item2.isCollapsed = false
    root2.view.layoutSubtreeIfNeeded()
    keeper2.recordFavourites()
    root2.keepHidden()
    #expect(part.favouritesHidden == false)
    #expect(item1.isCollapsed, "the first window keeps it hidden")
    #expect(root1.macroWindow.favouritesHidden == true)
  }

  /// macs-21: View › Hide Navigation collapses the list in its own window alone, and a
  /// window with both columns hidden shows the detail alone.
  @Test func hidingNavigationIsTheWindowsOwn() throws {
    let (one, root1, _) = window()
    defer { one.close() }
    let (two, root2, _) = window(part: model.addWindow())
    defer { two.close() }
    let list1 = try #require(root1.navigationItem)
    #expect(list1.canCollapse && !list1.isCollapsed)
    list1.isCollapsed = true
    try #require(root1.favouritesItem).isCollapsed = true
    root1.view.layoutSubtreeIfNeeded()
    root1.keepHidden()
    #expect(root1.macroWindow.navigationHidden && root1.macroWindow.favouritesHidden == true)
    #expect(try !#require(root2.navigationItem).isCollapsed, "the other window's list shows")
    #expect(!root2.macroWindow.navigationHidden)
    let detail = root1.splitView.arrangedSubviews[2].frame.width
    #expect(abs(detail - root1.splitView.bounds.width) < 4, "the detail fills it: \(detail)")
    // A window opened from it shows its list.
    #expect(!root1.macroWindow.opening().navigationHidden)
  }

  /// The list's width isn't recorded while the list is hidden.
  @Test func aHiddenListKeepsItsSavedWidth() throws {
    let (window, root, keeper) = window()
    defer { window.close() }
    keeper.restore(320)
    keeper.record()
    #expect(settings.sidebarWidth(for: "k") == 320)
    try #require(root.navigationItem).isCollapsed = true
    root.view.layoutSubtreeIfNeeded()
    keeper.record()
    #expect(settings.sidebarWidth(for: "k") == 320)
    #expect(keeper.width == nil)
  }
}

/// View › Hide Favourites slides it shut: nothing is recorded on the way, and its hiding
/// once it's done. The slide's completion needs the window server, so outside the sandbox.
@MainActor
@Suite(
  .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideFavouritesSlideTests {
  let keeperTests = FavouritesKeeperTests()
  var settings: MacroSpaceSettings { keeperTests.settings }

  @Test func hidingByTheMenuIsSavedOnceItHasSlidShut() async throws {
    let (window, root, keeper) = keeperTests.window()
    defer { window.close() }
    root.splitView.setPosition(200, ofDividerAt: 0)
    root.splitView.layoutSubtreeIfNeeded()
    #expect(settings.favouritesWidth(for: "k") == 200)
    root.toggleFavourites()
    #expect(root.favouritesAnimating)
    keeper.recordFavourites()
    #expect(!settings.favouritesHidden(for: "k"), "nothing while it slides")
    for _ in 0..<60 where root.favouritesAnimating {
      try await Task.sleep(for: .milliseconds(50))
    }
    #expect(!root.favouritesAnimating)
    #expect(settings.favouritesHidden(for: "k"), "saved hidden once shut")
    #expect(settings.favouritesWidth(for: "k") == 200, "its width as it was dragged")
  }
}

/// What is open inside a microspace, kept against the microspace's folder rather than the
/// macrospace, so it goes with the microspace into any macrospace.
@MainActor
struct SidebarInsideStateTests {
  let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
  let writes = CollapsedWrites()
  let root = "/tmp/inside-ms"

  @Test func aKeysOwnerIsTheDeepestMicrospaceAboveIt() {
    let nodes = ["a": "/x/a", "a/sub": "/x/a/sub", "group/b": "/x/b"]
    #expect(AppModel.insideOwner(of: "a/docs", in: nodes) == "a")
    #expect(AppModel.insideOwner(of: "a/sub/x/y", in: nodes) == "a/sub")
    #expect(AppModel.insideOwner(of: "group/b/c", in: nodes) == "group/b")
    #expect(AppModel.insideOwner(of: "a", in: nodes) == nil, "a microspace's own row is the macrospace's")
    #expect(AppModel.insideOwner(of: "group", in: nodes) == nil)
    #expect(AppModel.insideOwner(of: MacroSpaceTree.rootKey, in: nodes) == nil)
    #expect(AppModel.insideOwner(of: AppModel.shellsKey(UUID()), in: nodes) == nil)
  }

  @Test func savingKeepsWhatIsInsideAMicrospaceAgainstIt() {
    model.openTestMacrospace(
      root, microspaces: [root + "/group/a", root + "/c"], collapsedWrites: writes)
    model.setExpanded("group/a/docs", true)
    model.setExpanded("group", false)
    let saved = writes.states.last
    #expect(saved?.collapsed == ["group"], "the macrospace keeps its own rows")
    #expect(saved?.expanded == [], "and none inside a microspace")
    #expect(model.settings.inside(of: root + "/group/a") == .init(expanded: ["docs"]))
    #expect(model.settings.inside(of: root + "/c") == .init(), "every microspace is saved")
  }

  @Test func whatWasOpenInsideComesBackInAnyMacrospace() {
    let settings = MacroSpaceSettings(defaults: UserDefaults(suiteName: "inside-\(UUID())")!)
    settings.setInside(.init(collapsed: ["docs"], expanded: ["docs/old"]), of: root + "/group/a")
    model.openTestMacrospace(
      root, microspaces: [root + "/group/a", root + "/c"],
      collapsed: ["group/a/stale", "c/kept"], settings: settings)
    #expect(
      model.macroWindow.collapsedFolders == ["group/a/docs", "c/kept"],
      "the microspace's replace the macrospace's; one with none keeps them")
    #expect(model.macroWindow.expandedFolders == ["group/a/docs/old"])

    let other = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    other.openTestMacrospace(root + "/group", microspaces: [root + "/group/a"], settings: settings)
    #expect(other.macroWindow.collapsedFolders == ["a/docs"], "keyed in the other macrospace")
    #expect(other.macroWindow.expandedFolders == ["a/docs/old"])
  }

  @Test func aMicrospaceFoundOnARescanBringsItsOwnAndTheOthersKeepTheirs() {
    let settings = MacroSpaceSettings(defaults: UserDefaults(suiteName: "inside-\(UUID())")!)
    settings.setInside(.init(collapsed: ["docs"]), of: root + "/a")
    settings.setInside(.init(expanded: ["notes"]), of: root + "/c")
    model.openTestMacrospace(root, microspaces: [root + "/a"], settings: settings)
    #expect(model.macroWindow.collapsedFolders == ["a/docs"])
    model.setExpanded("a/src", true)
    // Saved since by another window: not put back over what this one shows.
    settings.setInside(.init(collapsed: ["stale"]), of: root + "/a")
    let both = [root + "/a", root + "/c"].map { URL(fileURLWithPath: $0) }
    model.walk = { _ in both }
    model.refresh()
    #expect(model.macroWindow.expandedFolders == ["a/src", "c/notes"], "the new one's rows come in")
    #expect(model.macroWindow.collapsedFolders == ["a/docs"], "one already in the window keeps what changed")
  }
}
