import AppKit
import EditorCore
import Foundation
import MacroHarness
import MacsModel
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// Links and aliases (macs-22, item 084229; fx-agents-arch's
/// `docs/2026-12-05-link-arrow-design.md`): maha's `NavNode.link` reaches the file's row,
/// which has the Finder's arrow and says where it leads; a click, a double-click and Show
/// Original go to the original, and a link with no original here opens nothing.
@MainActor
struct LinkArrowTests {
  let model: AppModel
  let scratch: ScratchDir
  let root: URL
  let channel = FakeNavLevelChannel()

  /// On disk: microspace `c` with `docs/guide.md` and `notes.md`.
  init() throws {
    model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    // A harness over a fake connection: a column can show the macrospace's files.
    model.makeHarness = { root in
      WindowHarness(root: root) { _, deliver in WindowHarnessTests.FakeConnection(deliver: deliver) }
    }
    scratch = try ScratchDir()
    root = scratch.url.appendingPathComponent("ms").standardizedFileURL
    try scratch.dir("ms/c/docs")
    for file in ["ms/c/notes.md", "ms/c/docs/guide.md"] { try scratch.file(file) }
  }

  private var toGuide: NavLink {
    NavLink(to: root.path + "/c/docs/guide.md", key: "file:c/docs/guide.md")
  }
  private var toDocs: NavLink { NavLink(to: root.path + "/c/docs", key: "c/docs", folder: true) }
  private let outside = NavLink(to: "/elsewhere/y.md")
  private var broken: NavLink { NavLink(to: root.path + "/c/gone.md", gone: true) }
  /// A file no level lists: one in an agent's package.
  private var toPackage: NavLink {
    NavLink(to: root.path + "/c/x.agent/agent.json", key: "file:c/x.agent/agent.json")
  }

  /// Opens the macrospace under All Files, with maha's tree: `c`'s level holds `docs`,
  /// `notes.md` and a link of each kind; `c/docs`'s holds `guide.md`.
  private func open() {
    let c = root.appendingPathComponent("c").path
    model.navLevelChannelOverride = channel
    model.openTestMacrospace(root.path, microspaces: [c], conversations: [c: []], filter: .allFiles)
    var tree = NavTreeStore()
    let line =
      #"{"type":"nav-root","nodes":[{"key":"c","kind":"microspace","label":"c","children":[],"location":"c"}]}"#
    if let message = NavTreeMessage(line: line) { tree.apply(message) }
    func file(_ path: String, link: NavLink? = nil) -> NavNode {
      NavNode(
        key: "file:c/" + path, kind: .file, label: (path as NSString).lastPathComponent, path: path,
        link: link)
    }
    let links = [
      file("to-guide.md", link: toGuide), file("to-docs", link: toDocs),
      file("outside.md", link: outside), file("broken.md", link: broken),
      file("to-package", link: toPackage),
    ]
    let docs = NavNode(key: "c/docs", kind: .directory, label: "docs")
    tree.apply(.level(NavLevel(key: "c", nodes: [docs, file("notes.md")] + links)))
    tree.apply(.level(NavLevel(key: "c/docs", nodes: [file("docs/guide.md")])))
    model.navTree = tree
    model.syncNavLevels()
  }

  private func row(_ name: String) throws -> AppModel.SidebarItem {
    try #require(
      model.sidebarItems.first { item in
        if case .file(let file) = item.kind { file.name == name } else { false }
      }, "\(name)'s row")
  }

  private func file(_ name: String) throws -> AppModel.SidebarFile {
    guard case .file(let file) = try row(name).kind else { throw CancellationError() }
    return file
  }

  private func showOriginalEntry(_ name: String) throws -> RowMenuEntry? {
    let item = try row(name)
    return model.rowMenuPlan(for: [model.target(of: item)], row: item).joined()
      .first { $0.command == .showOriginal }
  }

  @Test func mahasLinkReachesItsRow() throws {
    open()
    #expect(try file("to-guide.md").link == toGuide)
    #expect(try file("notes.md").link == nil)
    #expect(try !file("outside.md").opens, "no original here: never a viewer")
    #expect(try !file("to-docs").opens, "a folder's link: never a viewer")
  }

  @Test func aLinksRowHasTheArrowAndSaysWhereItLeads() throws {
    open()
    let link = model.rowLook(of: .file(try file("to-guide.md")))
    #expect(link.linkIcon == .original(URL(fileURLWithPath: root.path + "/c/docs/guide.md"), folder: false))
    #expect(link.help.hasSuffix("\nLink to " + root.path + "/c/docs/guide.md"))
    let folder = model.rowLook(of: .file(try file("to-docs")))
    #expect(folder.linkIcon == .original(URL(fileURLWithPath: root.path + "/c/docs"), folder: true))
    let away = model.rowLook(of: .file(try file("outside.md")))
    #expect(away.linkIcon == .generic(folder: false), "nothing outside is read")
    #expect(away.help.hasSuffix("\nLink to /elsewhere/y.md") && !away.isQuiet)
    let gone = model.rowLook(of: .file(try file("broken.md")))
    #expect(gone.linkIcon == .generic(folder: false))
    #expect(gone.help.hasSuffix("\n" + AppModel.linkGoneLine))
    let plain = model.rowLook(of: .file(try file("notes.md")))
    #expect(plain.linkIcon == nil && !plain.help.contains("Link"))
    #expect(AppModel.linkLine(NavLink()) == "Link", "where maha doesn't know")
  }

  @Test func theIconIsTheBaseWithTheArrow() throws {
    open()
    let away = model.rowLook(of: .file(try file("outside.md")))
    let icon = try #require(ListNameCell.icon(away, isFolder: false))
    #expect(icon.size == NSSize(width: 16, height: 16))
    #expect(icon === FileIcons.icon(for: .generic(folder: false)), "kept, and drawn in place of the link's own")
    #expect(icon !== FileIcons.icon(for: .generic(folder: true)))
  }

  @Test func aClickOnALinkShowsItsOriginal() {
    open()
    model.clickTreeRow("c/to-guide.md")
    #expect(model.selectedPlaceholder == .file("guide.md"))
    model.clickTreeRow("c/to-docs")
    #expect(model.selectedPlaceholder == .folder("docs"))
  }

  @Test func aClickOnALinkWithNoOriginalHereShowsTheLine() throws {
    open()
    model.clickTreeRow("c/outside.md")
    let shown = try #require(model.selectedPlaceholder)
    #expect(shown.caption == "Link to /elsewhere/y.md")
    #expect(shown.finderURL == root.appendingPathComponent("c/outside.md"), "Show in Finder: the link")
    let windows = model.macroWindows.count
    model.doubleClickListRow(try row("outside.md"), from: nil)
    #expect(model.macroWindows.count == windows && model.viewers.isEmpty, "no window, no viewer")
    #expect(model.macroWindow.selectedTreeKey == "c/outside.md")
    #expect(!model.openListRow(try row("outside.md")), "File › Open does nothing")
  }

  @Test func aDoubleClickOnALinkDoesWhatItsOriginalsDoes() throws {
    open()
    model.doubleClickListRow(try row("to-docs"), from: nil)
    #expect(model.macroWindow.listRoot == "c/docs", "a folder becomes the root")
    model.offersViewers = true
    guard case .file(let original)? = model.linkOriginalItem(toGuide) else {
      Issue.record("a file opens alone, as its own row's double-click")
      return
    }
    #expect(original.key == "c/docs/guide.md" && original.opens)
  }

  /// Nothing on a link's row acts on its own path (review F1): Open, Open in New Window
  /// and Move to ▸ go to the original, alone or in a multiple selection.
  @Test func aLinksMenuNeverOpensItsOwnPath() throws {
    open()
    // After the open, which forgets them with the old harness's viewers.
    model.offersViewers = true
    model.offersEditors = true
    #expect(try file("notes.md").opens, "a plain file opens")
    let link = try file("to-guide.md")
    #expect(!link.opens, "a link is never handed to a viewer itself")
    let linkRow = try row("to-guide.md")
    let target = model.target(of: linkRow)
    let entries = Array(model.rowMenuPlan(for: [target], row: linkRow).joined())
    let atLine = Array(model.rowMenuPlan(for: [target], row: linkRow, line: EditorPlace(line: 3)).joined())
    for entry in entries + atLine {
      if case .file(let url, _) = entry.run { #expect(url != link.url, "an entry opens the link") }
    }
    let original = root.appendingPathComponent("c/docs/guide.md")
    let newWindow = try #require(entries.first { $0.command == .openInNewWindow })
    guard case .newWindow(.file(let item)) = newWindow.run else {
      Issue.record("Open in New Window opens the original")
      return
    }
    #expect(item.url.path == original.path && item.key == "c/docs/guide.md")
    #expect(model.canPerform(.open, on: target), "Open, through the original")
    #expect(!model.canPerform(.open, on: model.target(of: try row("outside.md"))))
  }

  /// Open in Content Panel on a link to a file opens its original in a column, on the row's
  /// menu and on File's (review of macs-16): never the click's side panel, never the link's
  /// own path. A link to a folder has Open in Navigation Panel instead.
  @Test func openInContentPanelOpensALinksOriginalInAColumn() throws {
    open()
    model.offersViewers = true
    model.offersEditors = true
    let original = root.appendingPathComponent("c/docs/guide.md")
    let linkRow = try row("to-guide.md")
    let target = model.target(of: linkRow)
    for line in [nil, EditorPlace(line: 3)] {
      let entry = try #require(
        model.rowMenuPlan(for: [target], row: linkRow, line: line).joined()
          .first { $0.command == .openInContentPanel })
      guard case .file(let url, let at) = entry.run else {
        Issue.record("a column of the original, not \(entry.run)")
        continue
      }
      #expect(url.path == original.path && at == line)
    }
    let link = try file("to-guide.md")
    #expect(model.linkOriginalFileURL(try #require(link.link))?.path == original.path)
    #expect(model.canOpenInContentPanel(.file(link)))
    #expect(!model.canOpenInContentPanel(.file(try file("to-docs"))), "a folder's link")
    #expect(!model.canOpenInContentPanel(.file(try file("outside.md"))), "no original here")
    #expect(!model.canPerform(.open, on: model.target(of: try row("to-docs"))))
    // As a plain file's: greyed where a column can't show it (an editor-only harness).
    model.offersViewers = false
    #expect(!model.canOpenInContentPanel(.file(link)))
    #expect(!model.canPerform(.open, on: target))
  }

  @Test func showOriginalRevealsTheOriginalsRow() throws {
    open()
    let entry = try #require(try showOriginalEntry("to-guide.md"))
    #expect(entry.run == .showOriginal(toGuide) && entry.disabledReason == nil)
    model.perform(entry)
    #expect(model.macroWindow.selectedTreeKey == "c/docs/guide.md")
    #expect(model.isExpanded("c/docs"), "the rows above open")
    #expect(try showOriginalEntry("notes.md") == nil, "only on a link")
  }

  @Test func showOriginalIsGreyedWithNoOriginalHere() throws {
    open()
    #expect(try showOriginalEntry("outside.md")?.disabledReason == "Its original isn\u{2019}t in this macrospace")
    #expect(try showOriginalEntry("broken.md")?.disabledReason == AppModel.linkGoneLine)
    model.clickTreeRow("c/notes.md")
    #expect(!model.showOriginal(of: outside))
    #expect(model.macroWindow.selectedTreeKey == "c/notes.md", "nothing happens")
  }

  /// File › Show Original (the menus redesign, 153440): the selected link's row, as its
  /// right-click's; greyed with the same reason; no reason on a plain file's row.
  @Test func fileShowOriginalActsOnTheSelectedLink() throws {
    open()
    model.setSidebarSelection([try row("to-guide.md").id])
    #expect(model.canShowSelectedOriginal)
    model.showSelectedOriginal()
    #expect(model.macroWindow.selectedTreeKey == "c/docs/guide.md")
    model.setSidebarSelection([try row("outside.md").id])
    #expect(!model.canShowSelectedOriginal)
    #expect(model.showSelectedOriginalNote == "Its original isn\u{2019}t in this macrospace")
    model.setSidebarSelection([try row("notes.md").id])
    #expect(!model.canShowSelectedOriginal)
    #expect(model.showSelectedOriginalNote == nil, "not a link")
  }

  /// File › Open in Navigation Panel (⌘↓) on a link to a folder opens its original, as
  /// Finder's ⌘↓ on an alias; a link to a file stays greyed (153440).
  @Test func openInNavigationPanelOpensALinksFolder() throws {
    open()
    model.setSidebarSelection([try row("to-guide.md").id])
    #expect(!model.canOpenSelectionInNavigationPanel, "a link to a file")
    model.setSidebarSelection([try row("to-docs").id])
    #expect(model.canOpenSelectionInNavigationPanel)
    model.openSelectionInNavigationPanel()
    #expect(model.macroWindow.listRoot == "c/docs")
  }

  /// An original no level lists (arch, macs-22): selected all the same, the side panel
  /// showing it.
  @Test func anOriginalNoLevelListsIsSelectedAllTheSame() {
    open()
    #expect(model.showOriginal(of: toPackage))
    #expect(model.macroWindow.selectedTreeKey == "c/x.agent/agent.json")
    #expect(model.selectedPlaceholder == .file("agent.json"))
  }
}
