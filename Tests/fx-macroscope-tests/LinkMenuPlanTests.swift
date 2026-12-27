import Foundation
import MacroHarness
import MacsSharedCore
import MacsTestSupport
import Testing

@testable import fx_macroscope
import MacsModel

/// A link's right-click menu is its row's (021502, the navigation-rows design's step
/// macs-12): the row it finds, the plan it draws, and the menu of a link with no row.
@MainActor
struct LinkMenuPlanTests {
  typealias FakeConnection = WindowHarnessTests.FakeConnection

  private final class Made { var value: [FakeConnection] = [] }

  /// A window whose harness offers viewers and editors, its microspace `ms/a` holding two
  /// files and a folder, a file `elsewhere.md` outside it; and a viewer of `notes.md`.
  private func rig() async throws -> (AppModel, URL, ViewerSession, ScratchDir) {
    let scratch = try ScratchDir()
    let root = scratch.url.appendingPathComponent("ms").standardizedFileURL
    try scratch.dir("ms/a")
    try scratch.dir("ms/a/docs")
    for file in ["ms/a/notes.md", "ms/a/third.md", "elsewhere.md"] { try scratch.file(file) }
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.validate = { .success($0) }
    let model = manager.makeModel()
    let made = Made()
    model.makeHarness = { root in
      WindowHarness(root: root) { _, deliver in
        let connection = FakeConnection(deliver: deliver)
        made.value.append(connection)
        return connection
      }
    }
    let microspace = root.appendingPathComponent("a")
    model.openTestMacrospace(root.path, microspaces: [microspace.path])
    let harness = try #require(model.windowHarness)
    try harness.start()
    let connection = try #require(made.value.last)
    connection.feed(
      #"{"type":"hello","protocol":1,"version":"0.9.0","kinds":["agent","mover","terminal","viewer","editor"],"root":"\#(root.path)","client":1}"#
    )
    for _ in 0..<3 {
      await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
    }
    let id = try #require(model.store.microspaces.first?.id)
    let handle = HarnessFileSession(
      harness: harness, kind: "viewer", location: microspace.path, path: "notes.md",
      payload: "{}", attachingTo: nil)
    let viewer = ViewerSession(
      microspaceID: id, path: "notes.md", rootURL: microspace, handle: handle)
    return (model, microspace, viewer, scratch)
  }

  private func commands(_ plan: [[RowMenuEntry]]) -> [[RowCommand]] {
    plan.map { $0.map(\.command) }
  }

  private let copyLink = [RowCommand.copyLink]

  @Test func aLinkToAFileIsItsRowsMenuLessRenameThenTheLinkGroup() async throws {
    let (model, microspace, _, scratch) = try await rig()
    _ = scratch
    let url = microspace.appendingPathComponent("third.md")
    let row = try #require(model.linkRow(for: url))
    guard case .file(let file) = row.kind else {
      Issue.record("a file's link finds its file row: \(row.kind)")
      return
    }
    #expect(file.opens)
    let plan = model.linkMenuPlan(to: url, copyText: "third.md")
    let rowPlan = model.rowMenuPlan(for: [model.target(of: row)], row: row)
    let linkCommands = Set(plan.dropLast().joined().map(\.command))
    #expect(!linkCommands.contains(.rename))
    #expect(linkCommands == Set(rowPlan.joined().map(\.command)).subtracting([.rename]))
    #expect(linkCommands.contains(.openInContentPanel))
    #expect(plan.last == [RowMenuEntry(command: .copyLink, title: "Copy Link", run: .copy("third.md"))])
  }

  @Test func withSeveralRowsSelectedALinkActsOnItsOwnRow() async throws {
    let (model, microspace, _, scratch) = try await rig()
    _ = scratch
    let url = microspace.appendingPathComponent("third.md")
    let row = try #require(model.linkRow(for: url))
    let other = try #require(model.linkRow(for: microspace.appendingPathComponent("notes.md")))
    model.macroWindow.multiSelection = MultiSelection(ids: [row.id, other.id], primary: other.id)
    let plan = model.linkMenuPlan(to: url, copyText: "third.md")
    let open = try #require(plan.joined().first { $0.command == .openInContentPanel })
    #expect(open.run == .selection(.open, [model.target(of: row)]))
  }

  @Test func aWebOrMailLinkHasOpenLinkAndCopyLink() async throws {
    let (model, _, _, scratch) = try await rig()
    _ = scratch
    for address in ["https://example.com", "mailto:someone@example.com"] {
      let url = try #require(URL(string: address))
      let plan = model.linkMenuPlan(to: url, copyText: address)
      #expect(commands(plan) == [[.openLink, .copyLink]], "\(address)")
      #expect(plan[0][0].run == .url(url))
    }
  }

  @Test func aFileOutsideTheWindowHasItsOriginalsThenCopyLink() async throws {
    let (model, _, _, scratch) = try await rig()
    let url = scratch.url.appendingPathComponent("elsewhere.md")
    #expect(model.linkRow(for: url) == nil)
    model.openWithApps = .stub(apps: ["TextEdit"], defaultApp: "TextEdit")
    let plan = LinkPolicy.withTestTypes { model.linkMenuPlan(to: url, copyText: url.path) }
    #expect(commands(plan) == [[.openWith, .showInFinder], copyLink])
    #expect(plan[0].map(\.title) == [AppModel.openWithTitle, RevealItems.showInFinderTitle])
    #expect(plan[0][0].run == .submenu(model.openWithGroups(for: [url])), "Open With ▸, its apps")
  }

  /// A file outside the window that isn't a document (a `.command`) offers no Open With:
  /// only Show in Finder (205003).
  @Test func aCommandOutsideTheWindowHasShowInFinderAlone() async throws {
    let (model, _, _, scratch) = try await rig()
    let url = try scratch.file("run.command")
    model.openWithApps = .stub(apps: ["Terminal"], defaultApp: "Terminal")
    #expect(commands(model.linkMenuPlan(to: url, copyText: url.path)) == [[.showInFinder], copyLink])
  }

  /// Any scheme but a web or mail address's has no Open Link (205003).
  @Test func anOtherSchemeHasCopyLinkAlone() async throws {
    let (model, _, _, scratch) = try await rig()
    _ = scratch
    for address in ["ssh://host", "fx-macroscope://open?path=/tmp"] {
      let url = try #require(URL(string: address))
      #expect(commands(model.linkMenuPlan(to: url, copyText: address)) == [copyLink], "\(address)")
    }
  }

  @Test func aMissingFileOrAnAnchorHasCopyLinkAlone() async throws {
    let (model, microspace, _, scratch) = try await rig()
    _ = scratch
    let gone = microspace.appendingPathComponent("gone.md")
    #expect(model.linkRow(for: gone) == nil)
    #expect(commands(model.linkMenuPlan(to: gone, copyText: "gone.md")) == [copyLink])
    #expect(commands(model.linkMenuPlan(to: nil, copyText: "#part")) == [copyLink])
  }

  @Test func aLinkToAFolderIsItsRowsMenu() async throws {
    let (model, microspace, _, scratch) = try await rig()
    _ = scratch
    let url = microspace.appendingPathComponent("docs")
    let row = try #require(model.linkRow(for: url))
    let id = try #require(model.store.microspaces.first?.id)
    guard case .directory(let node) = row.kind, node.kind == .directory(id, workdir: "docs") else {
      Issue.record("a microspace's folder the Active tab doesn't list finds its directory row: \(row.kind)")
      return
    }
    let plan = model.linkMenuPlan(to: url, copyText: "docs")
    #expect(
      Array(plan.dropLast())
        == model.rowMenuPlan(for: [model.target(of: row)], row: row, canRename: false))
    #expect(commands([plan.last ?? []]) == [copyLink])
  }

  @Test func aLinkToAFileWithAViewerOpenIsTheViewersRowsMenu() async throws {
    let (model, microspace, viewer, scratch) = try await rig()
    _ = scratch
    model.viewers.append(viewer)
    let url = microspace.appendingPathComponent("notes.md")
    let row = try #require(model.linkRow(for: url))
    guard case .viewer(let id) = row.kind, id == viewer.id else {
      Issue.record("a file with a viewer open finds the viewer's row: \(row.kind)")
      return
    }
    let plan = model.linkMenuPlan(to: url, copyText: "notes.md")
    #expect(
      Array(plan.dropLast())
        == model.rowMenuPlan(for: [model.target(of: row)], row: row, canRename: false))
    #expect(commands([plan.last ?? []]) == [copyLink])
  }

  @Test func aViewersLinkResolvesAgainstItsDocument() async throws {
    let (model, microspace, viewer, scratch) = try await rig()
    _ = scratch
    #expect(
      model.viewerLinkFile("third.md#part", from: viewer)
        == microspace.appendingPathComponent("third.md").standardizedFileURL)
    #expect(
      model.viewerLinkFile("sub%20dir/../third.md", from: viewer)
        == microspace.appendingPathComponent("third.md").standardizedFileURL)
    #expect(model.viewerLinkFile("#part", from: viewer) == nil, "an anchor")
    #expect(model.viewerLinkFile("https://example.com", from: viewer) == nil, "a web link")
  }

  @Test func aViewersLinkMenuIsItsTargetsThenCopyLink() async throws {
    let (model, microspace, viewer, scratch) = try await rig()
    _ = scratch
    let third = microspace.appendingPathComponent("third.md").standardizedFileURL
    let relative = model.viewerLinkMenuPlan(try #require(URL(string: "third.md")), from: viewer)
    #expect(relative.joined().contains { $0.command == .openInContentPanel })
    #expect(relative.last?.last?.run == .copy(third.path), "Copy Link copies the file's path")
    let fileURL = model.viewerLinkMenuPlan(microspace.appendingPathComponent("third.md"), from: viewer)
    #expect(commands(fileURL) == commands(relative), "a file: link is a file's")
    let web = model.viewerLinkMenuPlan(URL(string: "https://example.com")!, from: viewer)
    #expect(commands(web) == [[.openLink, .copyLink]])
    let anchor = model.viewerLinkMenuPlan(try #require(URL(string: "#part")), from: viewer)
    #expect(commands(anchor) == [copyLink])
    #expect(anchor.last?.last?.run == .copy("#part"))
  }
}
