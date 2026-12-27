import Foundation
import MacsTestSupport
import Testing

@testable import fx_macroscope
import MacsModel

extension OpenWithApps {
  /// A stand-in Mac: each name is an app in /Applications (or a path, for a second copy),
  /// its bundle ID taken from its name, so two copies of one app share one.
  static func stub(
    apps: [String], defaultApp: String?,
    appsFor: ((URL) -> [String])? = nil, defaultFor: ((URL) -> String?)? = nil,
    picked: String? = nil, opened: @escaping ([URL], URL) -> Void = { _, _ in }
  ) -> OpenWithApps {
    func app(_ name: String) -> URL {
      URL(fileURLWithPath: name.contains("/") ? name : "/Applications/\(name).app")
    }
    return OpenWithApps(
      apps: { url in (appsFor?(url) ?? apps).map(app) },
      defaultApp: { url in (defaultFor.map { $0(url) } ?? defaultApp).map(app) },
      name: { $0.deletingPathExtension().lastPathComponent },
      bundleID: { "id." + $0.deletingPathExtension().lastPathComponent },
      open: opened,
      pickApp: { picked.map(app) })
  }
}

/// Open With ▸ (the menus redesign's macs-6, 153440): the apps for the items, the default
/// first and marked, the rest by name, each app once; then Other….
@MainActor
struct OpenWithTests {
  let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
  let notes = URL(fileURLWithPath: "/tmp/ms/notes.md")
  let code = URL(fileURLWithPath: "/tmp/ms/main.swift")

  private func titles(_ items: [URL]) -> [String] {
    model.openWithChoices(for: items).map(\.title)
  }

  @Test func theDefaultComesFirstMarkedThenTheRestByName() {
    model.openWithApps = .stub(apps: ["Xcode", "BBEdit", "TextEdit", "atom"], defaultApp: "TextEdit")
    #expect(titles([notes]) == ["TextEdit (default)", "atom", "BBEdit", "Xcode"])
    #expect(model.openWithChoices(for: [notes]).map(\.isDefault) == [true, false, false, false])
  }

  @Test func twoCopiesOfOneAppShowOnce() {
    model.openWithApps = .stub(
      apps: ["TextEdit", "/System/Applications/TextEdit.app", "BBEdit", "/Volumes/Old/BBEdit.app"],
      defaultApp: "TextEdit")
    #expect(titles([notes]) == ["TextEdit (default)", "BBEdit"])
  }

  @Test func noDefaultLeavesNothingMarked() {
    model.openWithApps = .stub(apps: ["Xcode", "BBEdit"], defaultApp: nil)
    #expect(titles([notes]) == ["BBEdit", "Xcode"])
  }

  /// Several items: only the apps that open every one; the default only when they share it.
  @Test func severalItemsShareTheirAppsAndOnlyASharedDefault() {
    let apps: (URL) -> [String] = { $0.pathExtension == "md" ? ["TextEdit", "BBEdit", "Xcode"] : ["Xcode", "BBEdit"] }
    model.openWithApps = .stub(
      apps: [], defaultApp: nil, appsFor: apps,
      defaultFor: { $0.pathExtension == "md" ? "TextEdit" : "Xcode" })
    #expect(titles([notes, code]) == ["BBEdit", "Xcode"])
    model.openWithApps = .stub(apps: [], defaultApp: "Xcode", appsFor: apps)
    #expect(titles([notes, code]) == ["Xcode (default)", "BBEdit"])
  }

  /// The apps, a divider, then Other…; Other… alone with no app; nothing for no items.
  @Test func theGroupsEndInOther() {
    model.openWithApps = .stub(apps: ["BBEdit"], defaultApp: "BBEdit")
    let groups = model.openWithGroups(for: [notes])
    #expect(groups.map { $0.map(\.title) } == [["BBEdit (default)"], [AppModel.openWithOtherTitle]])
    #expect(groups.joined().allSatisfy { $0.command == .openWith })
    #expect(groups[1][0].run == .openWithApp([notes], app: nil))
    model.openWithApps = .stub(apps: [], defaultApp: nil)
    #expect(model.openWithGroups(for: [notes]).map { $0.map(\.title) } == [[AppModel.openWithOtherTitle]])
    #expect(model.openWithGroups(for: []).isEmpty)
    #expect(model.openWithEntry(for: []) == nil)
  }

  /// An app opens the items with it; Other… asks first, and a cancelled question opens
  /// nothing.
  @Test func anEntryOpensWithItsAppOrAsks() {
    var opened: [([URL], String)] = []
    func mac(picked: String?) -> OpenWithApps {
      .stub(apps: ["BBEdit"], defaultApp: nil, picked: picked) { items, app in
        opened.append((items, app.deletingPathExtension().lastPathComponent))
      }
    }
    model.openWithApps = mac(picked: "Nova")
    let groups = model.openWithGroups(for: [notes, code])
    model.perform(groups[0][0])
    model.perform(groups[1][0])
    model.openWithApps = mac(picked: nil)
    model.perform(groups[1][0])
    #expect(opened.map(\.1) == ["BBEdit", "Nova"])
    #expect(opened.allSatisfy { $0.0 == [notes, code] })
  }

  /// A file row's right-click has Open With ▸, its apps for the row's file.
  @Test func aFileRowsMenuHasOpenWithItsApps() async throws {
    let (model, scratch) = try await RowMenuPlanTests.diskModel()
    defer { _ = scratch }
    model.openWithApps = .stub(apps: ["TextEdit"], defaultApp: "TextEdit")
    let row = try #require(model.sidebarItems.first { $0.id == AnyHashable("a/README.md") })
    let target = model.target(of: row)
    let file = try #require(model.openWithItem(of: target))
    #expect(file.lastPathComponent == "README.md")
    let entry = try #require(
      model.rowMenuPlan(for: [target], row: row).joined().first { $0.command == .openWith })
    #expect(entry.title == AppModel.openWithTitle)
    #expect(entry.run == .submenu(model.openWithGroups(for: [file])))
  }
}
