import AppKit
import Foundation
import MacsTestSupport
import Testing

@testable import fx_macroscope
import MacsModel

/// The menu bar's homes for the right-click items (macs-14): Agent › New Agent and Adopt
/// into Agent ▸, and File's, Edit's, View's and Go's, act on the selected row
/// (`AppModel+MenuBarHomes.swift`).
@MainActor
struct MenuBarHomesTests {
  let factory = FakeSessionPaneFactory()
  let model: AppModel
  let scratch: ScratchDir
  let root: URL

  /// The macrospace on disk: microspace `a` with a folder and a file, `b`, and a plain folder.
  init() throws {
    model = AppModel(factory: factory, validate: { .success($0) })
    scratch = try ScratchDir()
    root = scratch.url.appendingPathComponent("ms").standardizedFileURL
    for folder in ["ms/a/src", "ms/b", "ms/docs"] { try scratch.dir(folder) }
    try scratch.file("ms/a/README.md")
  }

  /// Opens the macrospace with `a` expanded (`b` a microspace too when asked), and waits
  /// for its rows to be listed.
  private func open(withB: Bool = false) async {
    let names = withB ? ["a", "b"] : ["a"]
    model.openTestMacrospace(
      root.path, microspaces: names.map { root.appendingPathComponent($0).path })
    model.useDiskLevels()
    model.setExpanded("a", true)
    for _ in 0..<300 where !hasRow("a/README.md") || !hasRow("a/src") {
      _ = model.sidebarItems
      try? await Task.sleep(for: .milliseconds(10))
    }
  }

  private func hasRow(_ key: String) -> Bool {
    model.sidebarItems.contains { $0.id == AnyHashable(key) }
  }

  /// A window manager with this test's window as its key one.
  private func keyManager() -> WindowManager {
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.noteBecameKey(model)
    return manager
  }

  /// The microspace rows' ids, in the sidebar's order.
  private var microspaceRows: [AnyHashable] {
    model.sidebarItems.compactMap { item -> AnyHashable? in
      if case .microspace = item.kind { return item.id }
      return nil
    }
  }

  @Test func newAgentStartsOnTheSelectedMicrospaceOrFolder() async throws {
    await open()
    let a = try #require(model.store.microspaces.first?.id)
    model.selectTreeRow("a")
    let onMicrospace = try #require(model.newAgentOnSelection())
    #expect(model.store.session(onMicrospace)?.microspaceID == a)
    #expect(model.store.session(onMicrospace)?.savedDirectory == nil, "at the root")
    model.selectTreeRow("a/src")
    let onFolder = try #require(model.newAgentOnSelection())
    let session = try #require(model.store.session(onFolder))
    #expect(session.microspaceID == a)
    #expect(session.savedDirectory?.hasSuffix("/a/src") == true, "the folder is its home")
  }

  @Test func adoptIntoAgentIsOnlyForAFileRow() async {
    await open()
    model.selectTreeRow("a/README.md")
    #expect(model.adoptableFile()?.lastPathComponent == "README.md")
    model.selectTreeRow("a/src")
    #expect(model.adoptableFile() == nil, "a folder")
    model.selectTreeRow("a")
    #expect(model.adoptableFile() == nil, "a microspace")
  }


  /// Several selected microspaces get an agent each, through the several-row New Agent; a
  /// microspace with a folder greys it, and starts nothing.
  @Test func newAgentOnSeveralMicrospacesStartsOneInEach() async throws {
    await open(withB: true)
    let rows = microspaceRows
    try #require(rows.count == 2)
    model.setSidebarSelection(Set(rows))
    #expect(model.hasMultiSelection)
    #expect(model.canNewAgentOnSelection())
    model.newAgentOnSelection()
    for microspace in model.store.microspaces {
      #expect(model.store.sessions(in: microspace.id).count == 1, "one in \(microspace.name)")
    }
    model.setSidebarSelection([rows[0], AnyHashable("a/src")])
    #expect(!model.canNewAgentOnSelection(), "a folder can't take the several-row New Agent")
    #expect(model.newAgentOnSelection() == nil)
    #expect(model.store.sessions(in: model.store.microspaces[0].id).count == 1)
  }

  /// A greyed File item with one row selected has no note: "Not every selected row" is for
  /// several.
  @Test func aGreyedItemOnOneRowHasNoNote() async throws {
    await open()
    model.selectTreeRow("a")
    let manager = keyManager()  // the owner holds it weakly
    let owner = FileMenuOwner(manager: manager)
    let bin = try #require(
      owner.menu.items.first { $0.title == SelectionAction.moveToBin.title(for: []) })
    #expect(!owner.validateMenuItem(bin), "a microspace can't go to the Bin")
    #expect(bin.toolTip == nil)
    withExtendedLifetime(manager) {}
  }

  @Test func duplicateAndRenameAreForAPlainFileOrFolder() async {
    await open()
    model.selectTreeRow("a/README.md")
    #expect(model.selectedDuplicateURL?.lastPathComponent == "README.md")
    #expect(model.selectedRenameItem?.id == AnyHashable("a/README.md"))
    model.selectTreeRow("a/src")
    #expect(model.selectedDuplicateURL?.lastPathComponent == "src")
    #expect(model.selectedRenameItem != nil)
    model.selectTreeRow("a")
    #expect(model.selectedDuplicateURL == nil, "a microspace")
    #expect(model.selectedRenameItem == nil, "a microspace")
  }

  /// A folder row has no shell or side column: those items grey out, and Close Column,
  /// with no column clicked in, is greyed under its own title (macs-8).
  @Test func aFolderRowGreysTheShellAndColumnItems() async {
    await open()
    model.selectTreeRow("a/src")
    #expect(model.selectedSingleItem?.id == AnyHashable("a/src"))
    #expect(model.selectedShellPlace == nil)
    #expect(model.selectedShellCommand == nil, "Edit › Copy is greyed")
    #expect(!model.canOpenSelectionInContentPanel, "a folder can't show in the content panel")
    #expect(!model.canCloseActiveColumn)
    #expect(model.closeActiveColumnTitle == "Close Column")
  }

  /// Open With ▸ (macs-6) on a selected file: a ⌘ key searching the menu bar never fills
  /// the submenu, so it never asks the Mac about the selected rows.
  @Test func aCommandKeyNeverFillsOpenWith() async throws {
    await open()
    model.selectTreeRow("a/README.md")
    final class Asked { var count = 0 }
    let asked = Asked()
    var apps = OpenWithApps.stub(apps: ["TextEdit"], defaultApp: "TextEdit")
    let appsFor = apps.apps
    apps.apps = { url in
      asked.count += 1
      return appsFor(url)
    }
    model.openWithApps = apps
    let manager = keyManager()  // the owner holds it weakly
    let owner = FileMenuOwner(manager: manager)
    let sub = owner.openWithMenu
    let event = try #require(
      NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0,
        context: nil, characters: "c", charactersIgnoringModifiers: "c", isARepeat: false, keyCode: 8))
    var target: AnyObject?
    var action: Selector?
    #expect(!owner.openWithFiller.menuHasKeyEquivalent(sub, for: event, target: &target, action: &action))
    _ = owner.menu.performKeyEquivalent(with: event)
    #expect(asked.count == 0, "no Launch Services on a key")
    owner.openWithFiller.menuNeedsUpdate(sub)
    #expect(asked.count > 0, "opening it asks")
    #expect(sub.items.first?.title == "TextEdit" + AppModel.openWithDefaultMark)
    withExtendedLifetime(manager) {}
  }

  /// `/file-open-with` (macs-6): performing File's Open With, a submenu's item, as the scope
  /// command does, opens the selected file in its default app.
  @Test func fileOpenWithOpensTheDefaultApp() async throws {
    await open()
    model.selectTreeRow("a/README.md")
    var opened: [URL] = []
    model.openInDefaultApp = { opened.append($0) }
    let manager = keyManager()  // the owner holds it weakly
    let owner = FileMenuOwner(manager: manager)
    let outcome = ScopeMenu.perform(ScopeMenuItem(match: .title(AppModel.openWithTitle)), in: owner.menu)
    #expect(outcome == .done)
    #expect(opened.map(\.lastPathComponent) == ["README.md"])
    withExtendedLifetime(manager) {}
  }

  /// Open in Content Panel (macs-7) on several agents' rows: the selection's primary shows,
  /// and each other one gets a column in its row (153923: no window-level strip); again,
  /// and they come forward, adding none. A folder among the rows greys it, with a note.
  @Test func openInContentPanelGivesEverySelectedAgentAColumn() async throws {
    await open()
    let a = try #require(model.store.microspaces.first?.id)
    // Stamps, so each has a row.
    let first = try #require(
      model.store.addSession(to: a, conversation: "2026-12-02-130000+0800", selecting: false)).id
    let second = try #require(
      model.store.addSession(to: a, conversation: "2026-12-02-130100+0800", selecting: false)).id
    var rows: [AnyHashable] = []
    for _ in 0..<300 {
      rows = model.sidebarItems.compactMap { item -> AnyHashable? in
        if case .session = item.kind { return item.id }
        return nil
      }
      if rows.count == 2 { break }
      try? await Task.sleep(for: .milliseconds(10))
    }
    try #require(rows.count == 2)
    model.setSidebarSelection(Set(rows))
    #expect(model.canOpenSelectionInContentPanel)
    model.openSelectionInContentPanel()
    let primary = try #require(model.macroWindow.selectedSessionID)
    try #require([first, second].contains(primary), "the primary row is selected")
    let other = try #require(model.placed(primary == first ? second : first))
    let row: [RowColumn.Content] = [.conversation, .item(other)]
    #expect(model.selectedRow?.columns.map(\.content) == row)
    model.openSelectionInContentPanel()
    #expect(model.selectedRow?.columns.map(\.content) == row, "already open: it comes forward")
    model.setSidebarSelection(Set(rows + [AnyHashable("a/src")]))
    #expect(!model.canOpenSelectionInContentPanel, "a folder can't")
    let manager = keyManager()  // the owner holds it weakly
    let owner = FileMenuOwner(manager: manager)
    let item = try #require(owner.menu.items.first { $0.title == AppModel.openInContentPanelTitle })
    #expect(!owner.validateMenuItem(item))
    #expect(item.toolTip == AppModel.openInContentPanelNote)
    withExtendedLifetime(manager) {}
  }

  @Test func nothingSelectedGreysEveryOneRowItem() {
    #expect(model.selectedSingleItem == nil)
    #expect(model.selectedDuplicateURL == nil)
    #expect(model.selectedRenameItem == nil)
    #expect(!model.canOpenSelectionInContentPanel)
    #expect(!model.menuBarCan(.moveToBin))
  }

  /// Finding 94: a right-click on a row outside the selection leaves the selection alone,
  /// and its items act on the clicked row, not the selection.
  @Test func aRightClickOutsideTheSelectionLeavesItAndActsOnTheClickedRow() async throws {
    await open()
    let list = ListNavigatorController(model: model, manager: keyManager())
    list.view.frame = NSRect(x: 0, y: 0, width: 320, height: 400)
    model.selectTreeRow("a/src")
    list.refresh()
    let rows = (0..<list.outline.numberOfRows).map { (list.outline.item(atRow: $0) as? ListNode)?.item }
    let src = try #require(rows.firstIndex { $0?.id == AnyHashable("a/src") })
    let readme = try #require(rows.firstIndex { $0?.id == AnyHashable("a/README.md") })
    #expect(list.outline.selectedRowIndexes == [src])
    let menu = NSMenu()
    list.fillTreeMenu(menu, clicked: readme)
    #expect(list.outline.selectedRowIndexes == [src], "the selection never changes")
    #expect(model.selectedSingleItem?.id == AnyHashable("a/src"))
    let readmeRow = try #require(rows[readme])
    let choices = menu.items.compactMap { $0.representedObject as? RowMenuBuilder.ActionChoice }
    #expect(!choices.isEmpty)
    #expect(choices.allSatisfy { $0.targets == [model.target(of: readmeRow)] }, "the clicked row's")
    #expect(menu.items.contains { $0.title == "Rename\u{2026}" }, "the clicked file's own items")
  }

  // MARK: File › Open (073438)

  private func file(_ key: String, opens: Bool) -> AppModel.SidebarItem {
    let url = root.appendingPathComponent(key)
    return AppModel.SidebarItem(
      kind: .file(AppModel.SidebarFile(key: key, name: url.lastPathComponent, url: url, opens: opens)),
      depth: 1, id: AnyHashable(key))
  }

  /// Open, as the list's double-click: a folder or microspace becomes the root, unless it is
  /// the root already; a file opens only where the window's harness opens it.
  @Test func openIsGreyedOnTheShownRootAndAFileThatDoesNotOpenHere() async throws {
    await open()
    func row(_ key: String) throws -> AppModel.SidebarItem {
      try #require(model.sidebarItems.first { $0.id == AnyHashable(key) }, "\(key)")
    }
    let microspace = try row("a")
    let src = try row("a/src")
    #expect(model.canOpenListRow(microspace))
    #expect(model.canOpenListRow(src))
    #expect(model.canOpenListRow(file("a/README.md", opens: true)))
    #expect(!model.canOpenListRow(file("a/README.md", opens: false)), "a file this window doesn't open")
    #expect(!model.canOpenListRow(AppModel.SidebarItem(kind: .root, depth: 0, id: AnyHashable(MacroSpaceTree.rootKey))))
    model.setSidebarSelection([src.id])
    #expect(model.canOpenSelectionInNavigationPanel, "a folder: its double-click")
    model.setListRoot("a")
    #expect(!model.canOpenListRow(microspace), "the shown root's own row")
    #expect(model.canOpenListRow(src))
  }

  /// File › Open in Navigation Panel (153440) is a folder's or a microspace's alone: greyed
  /// on a file's row, and for several rows; it makes the folder the list's root (a plain
  /// folder as the root settles since 184425).
  @Test func openInNavigationPanelIsForAFolderOrMicrospace() async throws {
    await open()
    model.selectTreeRow("a/README.md")
    #expect(!model.canOpenSelectionInNavigationPanel, "a file")
    model.selectTreeRow("a")
    #expect(model.canOpenSelectionInNavigationPanel, "a microspace")
    model.setSidebarSelection([AnyHashable("a"), AnyHashable("a/src")])
    #expect(!model.canOpenSelectionInNavigationPanel, "several rows")
    model.selectTreeRow("a/src")
    #expect(model.canOpenSelectionInNavigationPanel, "a folder")
    model.openSelectionInNavigationPanel()
    #expect(model.shownListRoot == "a/src")
  }

  /// An agent's row opens (comes to the front) on its double-click, but has no Open in
  /// Navigation Panel; nor have several rows.
  @Test func openOnAnAgentAndOnSeveralRows() throws {
    let base = "/tmp/menu-bar-homes-open"
    let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    model.openTestMacrospace(
      base, microspaces: [base + "/a"],
      conversations: [
        base + "/a": [
          Conversation(id: "2026-12-02-010000+1100-first", lastActive: Date(timeIntervalSince1970: 1), lock: .free),
          Conversation(id: "2026-12-02-020000+1100-second", lastActive: Date(timeIntervalSince1970: 2), lock: .free),
        ]
      ])
    model.setExpanded("a", true)
    let agents = model.sidebarItems.filter { if case .session = $0.kind { true } else { false } }
    try #require(agents.count == 2, "\(model.sidebarItems.map(\.id))")
    #expect(agents.allSatisfy(model.canOpenListRow))
    model.setSidebarSelection([agents[0].id])
    #expect(!model.canOpenSelectionInNavigationPanel, "an agent")
    model.setSidebarSelection(Set(agents.map(\.id)))
    #expect(model.hasMultiSelection)
    #expect(!model.canOpenSelectionInNavigationPanel, "several rows")
  }

  /// Close Shell's question from the menu bar is the shell header's.
  @Test func closeShellAsksInTheHeadersWords() {
    let question = ShellCloseQuestion.shell("2")
    #expect(question.title == ShellCommandLook.closeQuestion("2"))
    #expect(question.message == ShellCommandLook.closeMessage)
    #expect(question.confirmButton == SlotHeader.closeShellTitle)
  }
}
