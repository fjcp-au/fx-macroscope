import AppKit
import EditorCore
import Foundation
import MacroHarness
import MacsModel
import MacsTerminal

/// A right-click menu's groups, in the menu's order: a divider sits between two groups, and
/// an empty group is left out. The order is the menus redesign's merged order, the File and
/// Agent menus' groups interleaved by kind (fx-agents-arch's
/// `2026-12-06-menus-redesign-design.md`, macs-15).
enum MenuGroup: Int, CaseIterable, Comparable {
  /// Where to see it: Open in Content Panel, Open in New Window, Open With ▸.
  case open
  /// What the row can make.
  case new
  /// Start, sleep and stop.
  case run
  /// Sleep Idle Agents.
  case idle
  /// The ticks: Keep Awake, Receive Mail.
  case settings
  /// The item on disk: Show in Finder, Show Original, Rename…, Duplicate.
  case item
  /// A shell's Copy Command.
  case copy
  /// Attach to File…, Attach Agent ▸, Detach from File.
  case attach
  /// Add to (or Remove from) Favourites.
  case favourites
  /// Close Shell.
  case close
  /// Move to Bin, Archive, Remove from Window: a row's last.
  case removing
  /// A link's own items, after its row's (021502): Open Link, Copy Link.
  case link

  static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// Every item a row's right-click menu can show, whichever source adds it. The case order
/// is the rank: the order of the items within their group, the menu bar's. Each has the
/// title of its menu bar item, but for the exceptions with no menu bar home: Copy Command,
/// Close Shell, Open Link and Copy Link (the menus redesign), and Open in New Window (one
/// item alone; File's item opens the whole panel since 102328).
enum RowCommand: Int, CaseIterable, Comparable {
  // Open
  case openInNavigationPanel, openInContentPanel, openInNewWindow, openWith
  // New
  case newAgent, newScratchAgent, newShell, newUnsandboxedShell, newMicrospace, newFolder, newTextFile
  // Run
  case start, restart, putToSleep, wake, stopAfterThisTurn, carryOn, stopNow
  // Idle
  case putIdleAgentsToSleep
  // Settings
  case keepAwake, receiveMicrospaceMail
  // The item
  case showInFinder, showOriginal, rename, duplicate
  // Copy
  case copyCommand
  // Attach
  case attachToFile, adoptIntoAgent, detach
  // Favourites
  case favourite
  // Close
  case closeShell
  // Removing
  case moveToBin, archive, removeFromWindow
  // Link
  case openLink, copyLink

  static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }

  /// The item's group.
  var group: MenuGroup {
    switch self {
    case .openInNavigationPanel, .openInContentPanel, .openInNewWindow, .openWith: .open
    case .newAgent, .newScratchAgent, .newShell, .newUnsandboxedShell, .newMicrospace, .newFolder,
      .newTextFile:
      .new
    case .start, .restart, .putToSleep, .wake, .stopAfterThisTurn, .carryOn, .stopNow: .run
    case .putIdleAgentsToSleep: .idle
    case .keepAwake, .receiveMicrospaceMail: .settings
    case .showInFinder, .showOriginal, .rename, .duplicate: .item
    case .copyCommand: .copy
    case .attachToFile, .adoptIntoAgent, .detach: .attach
    case .favourite: .favourites
    case .closeShell: .close
    case .moveToBin, .archive, .removeFromWindow: .removing
    case .openLink, .copyLink: .link
    }
  }

  /// `commands` in groups in the menu's order, each in rank order, once each, with no empty
  /// group: for a menu made of commands alone (the shell column's header, macs-34).
  static func groups(_ commands: some Sequence<RowCommand>) -> [[RowCommand]] {
    let ranked = Set(commands).sorted()
    return MenuGroup.allCases.compactMap { group in
      let items = ranked.filter { $0.group == group }
      return items.isEmpty ? nil : items
    }
  }
}

/// One item of a right-click menu's plan: its command, its title, and what it runs.
struct RowMenuEntry: Equatable {
  /// What choosing the item does.
  enum Run: Equatable {
    /// A selection action, on the rows the menu was opened for.
    case selection(SelectionAction, [SidebarTarget])
    /// An Agent menu item, on the agent the row stands for.
    case agent(AgentItem, AgentSubject)
    /// An Agent menu item on an agent no session holds here: a closed file's, or a lost one
    /// (macs-41).
    case dormantAgent(AgentItem, AppModel.DormantAgent)
    /// New Shell (sandboxed) or New Unsandboxed Shell, for the agent.
    case newShell(owner: UUID, sandboxed: Bool)
    /// A shell row's item: its command says which (open in a new column, stop, close).
    case shell(ShellPlace)
    /// Copy Command or Copy Link: the text it copies.
    case copy(String)
    /// New Agent on a subdirectory: an agent whose home is the folder.
    case newAgentHere(MacroSpaceTree.Node)
    /// An item on a folder, a file or a link: its command says which (New Text File, New
    /// Folder, New Microspace…, Duplicate, Show in Finder, Open Link).
    case url(URL)
    /// A submenu of these groups, a divider between two: Open With ▸ (macs-6).
    case submenu([[RowMenuEntry]])
    /// One of Open With ▸'s items: the items, and the app; nil is Other… (macs-6).
    case openWithApp([URL], app: URL?)
    /// Open in Content Panel (macs-25, macs-7) on an agent's or a file agent's row: the item a new
    /// column of the strip shows.
    case column(Placed)
    /// A file's Open in Content Panel: at a link's line when it has one (the editor's, or
    /// the viewer's), else as File › Open in Content Panel.
    case file(URL, line: EditorPlace?)
    /// Open in Navigation Panel (macs-16): the folder's tree key, the list's new root.
    case listRoot(String)
    /// Attach Agent ▸: the file, and the folder agents it can join, one item each.
    case adopt(URL, [AdoptChoice])
    /// Rename…: the row whose name is edited in place.
    case rename(AnyHashable)
    /// Add to (or Remove from) Favourites: the favourite's entry.
    case favourite(String)
    /// Rename Favourite…: the favourite's entry, whose label column 0 edits (104209).
    case renameFavourite(String)
    /// Open in New Window (macs-24): a folder as a new window's root, an agent or a file
    /// alone in one.
    case newWindow(NewWindowItem)
    /// Show Original (macs-22): the link whose original's row is shown.
    case showOriginal(NavLink)
    /// Stop or Start on a declared process's row (081634).
    case process(AppModel.ProcessPlace, start: Bool)
  }

  /// One of Attach Agent ▸'s items: the folder agent's title, and the agent.
  struct AdoptChoice: Equatable {
    let title: String
    let session: Session.ID
  }

  let command: RowCommand
  let title: String
  let run: Run
  /// A tick's mark: on, a dash (`.mixed`, a recipient by default) or none.
  var state: NSControl.StateValue = .off
  /// Why the item is greyed out; nil while it can act.
  var disabledReason: String?

  /// The selection action the item runs, if it is one.
  var selectionAction: SelectionAction? {
    switch run {
    case .selection(let action, _): action
    default: nil
    }
  }
}

extension SelectionAction {
  /// The menu item the action is, for these rows (a microspace's Sleep is its Sleep Idle Agents,
  /// as its title says).
  func command(for targets: [SidebarTarget]) -> RowCommand {
    switch self {
    case .newSession: .newAgent
    case .start: .start
    case .restart: .restart
    case .pause:
      targets.allSatisfy { if case .microspace = $0 { true } else { false } }
        ? .putIdleAgentsToSleep : .putToSleep
    // A file's Open is Open in Content Panel (macs-16): the menu bar's title, and its act.
    case .open: .openInContentPanel
    case .openInDefaultApp: .openWith
    case .openInFinder: .showInFinder
    case .stop: .stopNow
    case .removeFromWindow: .removeFromWindow
    // An agent's Move to Bin (File › Move to Bin does it, the menus redesign): one item
    // with a file's, the file's kept where a row has both.
    case .moveToBin, .delete: .moveToBin
    case .wake: .wake
    case .stopAfterTurn: .stopAfterThisTurn
    case .carryOn: .carryOn
    case .archive: .archive
    case .duplicate: .duplicate
    case .favourite: .favourite
    }
  }

  /// The menu's group: its command's (Sleep is in Run, Sleep Idle Agents in Idle).
  var group: MenuGroup { command(for: []).group }
}

extension AgentItem {
  /// The menu item this Agent menu item is on a row.
  var command: RowCommand {
    switch self {
    case .start: .start
    case .restart: .restart
    case .putToSleep: .putToSleep
    case .wake: .wake
    case .stopAfterTurn: .stopAfterThisTurn
    case .carryOn: .carryOn
    case .stop: .stopNow
    case .keepAwake: .keepAwake
    case .receiveMail: .receiveMicrospaceMail
    case .attachToFile: .attachToFile
    case .detach: .detach
    case .delete: .moveToBin
    case .archive: .archive
    }
  }
}

extension AppModel {
  /// A right-click menu's items for `targets` (the clicked row, or the selection it is in),
  /// in groups in the menu's order, each in rank order, with no empty group and one entry
  /// per command: the selection's actions, and for one row (`row`) the agent's items, New
  /// Shell and New Unsandboxed Shell, a shell row's items, the row's own items, its "new"
  /// items and its extras (Rename… only with `canRename`). Where an action and another
  /// item are one command, the action's entry is kept.
  ///
  /// - **A link's menu** (021502) passes the link's `line`: a file's Open in Content Panel
  ///   opens it there.
  func rowMenuPlan(
    for targets: [SidebarTarget], row: SidebarItem? = nil, canRename: Bool = true,
    line: EditorPlace? = nil
  ) -> [[RowMenuEntry]] {
    // A single row keeps its own entries for the items added for several rows, and a
    // document's agent row keeps its own menu (105349).
    let fileAgentRow =
      row.map { if case .fileAgent = $0.kind { true } else { false } } ?? false
    let offered =
      targets.count == 1 && fileAgentRow
      ? [] : rowMenuActions(for: targets).filter { targets.count > 1 || !$0.isAddedItem }
    let actions = offered.compactMap { action -> RowMenuEntry? in
      // Open With ▸ with nothing on this Mac to open (a remote microspace's) is left out,
      // never drawn as an empty submenu.
      if action == .openInDefaultApp, openWithItems(of: targets).isEmpty { return nil }
      var entry = RowMenuEntry(
        command: action.command(for: targets),
        title: action == .favourite ? favouriteTitle(for: targets) : action.title(for: targets),
        run: run(of: action, on: targets, line: line))
      // Several rows: an item some row can't take is greyed, not skipped (105349).
      if targets.count > 1, !isSelectionActionEnabled(action, on: targets) {
        entry.disabledReason = "Not every selected row can do this."
      }
      return entry
    }
    let own =
      targets.count == 1
      ? row.map { oneRowEntries(for: $0, canRename: canRename) } ?? [] : []
    var seen = Set<RowCommand>()
    let entries = (actions + own).filter { seen.insert($0.command).inserted }
      .sorted { $0.command < $1.command }
    return MenuGroup.allCases.compactMap { group in
      let items = entries.filter { $0.command.group == group }
      return items.isEmpty ? nil : items
    }
  }

  /// A selection action's run: a file's or a viewer's Open at the link's line when there is
  /// one, a link's row's Open its original file's, else the action on the rows.
  private func run(
    of action: SelectionAction, on targets: [SidebarTarget], line: EditorPlace?
  ) -> RowMenuEntry.Run {
    // Open With ▸ (macs-6): the apps for the rows' items, asked as the menu opens.
    if action == .openInDefaultApp { return .submenu(openWithGroups(for: openWithItems(of: targets))) }
    guard action == .open, targets.count == 1 else { return .selection(action, targets) }
    switch targets[0] {
    // A link's Open is its original's, in a column (macs-22, macs-16), never its own path.
    case .file(let file):
      if let link = file.link, let url = linkOriginalFileURL(link) { return .file(url, line: line) }
      if file.link == nil, let line { return .file(file.url, line: line) }
    case .viewer(let id):
      if let line, let url = viewer(id)?.fileURL { return .file(url, line: line) }
    default: break
    }
    return .selection(action, targets)
  }

  /// One row's entries beyond the selection's actions.
  private func oneRowEntries(for row: SidebarItem, canRename: Bool) -> [RowMenuEntry] {
    let kind = row.kind
    if case .process(let place) = kind { return processControlEntries(place) }
    return navigationPanelEntries(for: row) + agentEntries(for: kind) + dormantEntries(for: kind)
      + newShellEntries(for: kind) + shellEntries(for: kind) + newWindowEntries(for: kind)
      + ownEntries(for: kind) + makingEntries(for: row)
      + extraEntries(for: row, canRename: canRename)
  }

  /// Open in Navigation Panel (macs-16) on a folder, a microspace or a link to a folder,
  /// wherever File › Open in Navigation Panel would act (never on the root already shown).
  private func navigationPanelEntries(for row: SidebarItem) -> [RowMenuEntry] {
    guard let key = navigationPanelKey(of: row) else { return [] }
    return [
      RowMenuEntry(command: .openInNavigationPanel, title: Self.openInNavigationPanelTitle, run: .listRoot(key))
    ]
  }

  /// Open in New Window (macs-24) on a folder, an agent or a file that opens: what a
  /// double-click on an agent or a file does, and a new window rooted at a folder.
  ///
  /// - **A link's** are its original's (macs-22).
  private func newWindowEntries(for kind: SidebarItem.Kind) -> [RowMenuEntry] {
    guard let item = newWindowItem(for: kind) else { return [] }
    return [RowMenuEntry(command: .openInNewWindow, title: Self.openInNewWindowTitle, run: .newWindow(item))]
  }

  /// One row's items that only the old sidebar's menus had (arch's decision for macs-13),
  /// each only where it can act: New Agent on a subdirectory, Open in Content Panel on an
  /// agent or a viewer (a column of the strip, macs-25), Attach Agent ▸ on a file, and
  /// Duplicate on a plain file or folder, or a folder agent (`duplicableURL`).
  ///
  /// - **A file's Open in Content Panel** is the selection's Open (macs-16), so several
  ///   files have it too.
  /// - **No Edit and no Show Tool Calls** (the menus redesign): ⌥-click or View › Editor
  ///   edits a file; the pane header's button shows the calls.
  private func ownEntries(for kind: SidebarItem.Kind) -> [RowMenuEntry] {
    var entries: [RowMenuEntry] = []
    switch kind {
    case .directory(let node) where sidebarURL(of: node) != nil:
      entries.append(RowMenuEntry(command: .newAgent, title: NavbarView.newAgentHereTitle, run: .newAgentHere(node)))
    case .session, .viewer:
      if let item = columnItem(for: kind) {
        entries.append(
          RowMenuEntry(command: .openInContentPanel, title: Self.openInContentPanelTitle, run: .column(item)))
      }
    case .file(let file):
      // A link's Show Original (macs-22), greyed when its original isn't in the macrospace.
      if let link = file.link {
        entries.append(
          RowMenuEntry(
            command: .showOriginal, title: Self.showOriginalTitle, run: .showOriginal(link),
            disabledReason: Self.treeKey(ofOriginal: link) == nil ? Self.noOriginalReason(link) : nil))
      }
      let choices = adoptTargets(for: file.url).map { RowMenuEntry.AdoptChoice(title: $0.title, session: $0.id) }
      if !choices.isEmpty {
        entries.append(
          RowMenuEntry(command: .adoptIntoAgent, title: NavbarView.adoptTitle, run: .adopt(file.url, choices)))
      }
    default: break
    }
    if let url = duplicableURL(for: kind) {
      entries.append(RowMenuEntry(command: .duplicate, title: NavbarView.duplicateTitle, run: .url(url)))
    }
    return entries
  }

  /// A row's "new" items: New Text File and New Folder (inside a folder, beside a file, in
  /// an agent's microspace; the tour's findings 17, 18 and 20), and New Microspace… on the
  /// root and plain folders (finding 19).
  private func makingEntries(for row: SidebarItem) -> [RowMenuEntry] {
    var entries: [RowMenuEntry] = []
    if let folder = newFileFolder(of: row) {
      entries.append(RowMenuEntry(command: .newTextFile, title: NavbarView.newTextFileTitle, run: .url(folder)))
      entries.append(RowMenuEntry(command: .newFolder, title: NavbarView.newFolderTitle, run: .url(folder)))
    }
    if canMakeMicrospaces, let folder = microspaceFolder(of: row.kind) {
      entries.append(RowMenuEntry(command: .newMicrospace, title: "New Microspace…", run: .url(folder)))
    }
    return entries
  }

  /// A row's extras: Rename… (with `canRename`), File › Rename…'s, on a file, a folder or
  /// an agent (whose harness renames it; was Rename Agent…), Show in Finder where the
  /// actions have none (the root, a favourite; finding 24), and Add to (or Remove from)
  /// Favourites (finding 26; macs-3).
  private func extraEntries(for row: SidebarItem, canRename: Bool) -> [RowMenuEntry] {
    var entries: [RowMenuEntry] = []
    if canRename, renameStartName(for: row) != nil {
      entries.append(RowMenuEntry(command: .rename, title: FileMenuOwner.renameTitle, run: .rename(row.id)))
    }
    if let url = revealURL(of: row.kind) {
      entries.append(RowMenuEntry(command: .showInFinder, title: RevealItems.showInFinderTitle, run: .url(url)))
    }
    if let entry = favouriteEntry(for: row.kind) {
      entries.append(RowMenuEntry(command: .favourite, title: favouriteTitle(entry), run: .favourite(entry)))
    }
    return entries
  }

  /// Where a row's New Microspace… picks from: the root's folder, or a plain folder's;
  /// nil for every other row.
  func microspaceFolder(of kind: SidebarItem.Kind) -> URL? {
    switch kind {
    case .root: macrospaceRootFolder
    case .folder(let node): sidebarURL(of: node)
    default: nil
    }
  }

  /// What a row the selection's actions leave out shows in Finder: the root's folder, a
  /// favourite's (when it is there); nil for a row with nothing on disk.
  func revealURL(of kind: SidebarItem.Kind) -> URL? {
    switch kind {
    case .root: macrospaceRootFolder
    case .favourite(let favourite): favourite.exists ? favourite.url : nil
    default: nil
    }
  }

  /// An agent's row's Agent menu items (a folder agent's, or a file's own agent's): each
  /// only where it can act, but a tick that is on stays, greyed with its reason when it
  /// can't be turned off. A tick shows its mark: a tick, or a dash on a recipient by default.
  private func agentEntries(for kind: SidebarItem.Kind) -> [RowMenuEntry] {
    guard let subject = rowAgentSubject(of: kind) else { return [] }
    return AgentItem.allCases.filter { showsOnRow($0, for: subject) }.map { item in
      RowMenuEntry(
        command: item.command, title: Self.title(of: item), run: .agent(item, subject),
        state: item.isTick ? rowMark(of: item, for: subject) : .off,
        disabledReason: canDo(item, on: subject) ? nil : note(for: item, on: subject))
    }
  }

  /// An agent's row's New Shell and New Unsandboxed Shell (macs-9), each only while the
  /// agent can open one (`FolderShells.canOpen`); an attached agent's on its own row, under
  /// the file (084222).
  private func newShellEntries(for kind: SidebarItem.Kind) -> [RowMenuEntry] {
    guard case .session(let owner) = rowAgentSubject(of: kind) else { return [] }
    guard let shells = shells(of: owner) else { return [] }
    var entries: [RowMenuEntry] = []
    if shells.canOpen(sandboxed: true) {
      entries.append(
        RowMenuEntry(
          command: .newShell, title: SlotHeader.newShellTitle, run: .newShell(owner: owner, sandboxed: true)))
    }
    if shells.canOpen(sandboxed: false) {
      entries.append(
        RowMenuEntry(
          command: .newUnsandboxedShell, title: SlotHeader.newUnsandboxedShellTitle,
          run: .newShell(owner: owner, sandboxed: false)))
    }
    return entries
  }

  /// A shell row's items: open it in a new column (the slot showing it, else a new one;
  /// finding 95), Stop Now and Copy Command for its command, and Close Shell, greyed on the
  /// agent's own shell, which can't close (finding 96). Each only where the shell is.
  private func shellEntries(for kind: SidebarItem.Kind) -> [RowMenuEntry] {
    guard case .shell(let place) = kind, let shell = shells(of: place.owner)?.shell(place.name) else {
      return []
    }
    var entries = [
      RowMenuEntry(command: .openInContentPanel, title: Self.openInContentPanelTitle, run: .shell(place)),
      RowMenuEntry(
        command: .closeShell, title: SlotHeader.closeShellTitle, run: .shell(place),
        disabledReason: place.name == HarnessShell.firstName ? Self.firstShellNote : nil),
    ]
    if shell.canStop {
      entries.append(RowMenuEntry(command: .stopNow, title: ShellCommandLook.stopTitle, run: .shell(place)))
    }
    if let text = ShellCommandLook.copyText(shell) {
      entries.append(RowMenuEntry(command: .copyCommand, title: ShellCommandLook.copyTitle, run: .copy(text)))
    }
    return entries
  }

  /// Runs a plan's item. Close Shell closes only a shell that needs no asking: column 1's
  /// menu asks first, as a sheet, and closes it itself.
  func perform(_ entry: RowMenuEntry) {
    switch entry.run {
    case .selection(let action, let targets): performSelection(action, on: targets)
    case .agent(let item, let subject): perform(item, on: subject)
    case .dormantAgent(let item, let agent): perform(item, onDormant: agent)
    case .newShell(let owner, let sandboxed):
      shells(of: owner)?.open(sandboxed: sandboxed)
      setShellsExpanded(owner, true)
    case .copy(let text): ShellCommandLook.copy(text)
    case .shell(let place):
      guard let shells = shells(of: place.owner) else { return }
      switch entry.command {
      case .stopNow: shells.stop(place.name)
      case .closeShell: if !shells.closeNeedsAsking(place.name) { shells.close(place.name) }
      default: openInNewColumn(place)
      }
    case .newAgentHere(let node): _ = newAgentSession(on: node)
    case .url(let url): perform(entry.command, on: url)
    case .column(let item): openInContentPanel(item)
    case .file(let url, let line):
      if let line { openLinkedFile(url, other: false, at: line) } else { openFileInContentPanel(url: url) }
    case .listRoot(let key): setListRoot(key)
    case .adopt, .submenu: break  // a submenu: each of its items acts
    case .openWithApp(let items, let app): openWith(items, app: app)
    case .rename(let id):
      // An agent's row opens its folders first, so the field can show (`askRename`).
      if let session = id.base as? Session.ID, store.session(session) != nil {
        askRename(session)
      } else {
        renamingRowID = id
      }
    case .favourite(let favourite): toggleFavourite(entry: favourite)
    case .renameFavourite(let entry): renamingFavourite = entry
    case .newWindow(let item): openInNewMacroWindow(item, from: macroWindow)
    case .showOriginal(let link): showOriginal(of: link)
    case .process(let place, let start): performProcess(place, start: start)
    }
  }

  /// A folder's or file's item, by its command.
  private func perform(_ command: RowCommand, on url: URL) {
    switch command {
    case .newTextFile: askNewTextFile(in: url)
    case .newFolder: askNewFolder(in: url)
    case .newMicrospace: newMicrospaceWithPicker(in: url)
    case .duplicate: _ = duplicateItem(at: url)
    case .showInFinder: Self.revealInFinder(url)
    case .openLink: openInDefaultApp(url)
    default: break
    }
  }

  /// Why the agent's own shell's Close Shell is greyed.
  static let firstShellNote = "The agent\u{2019}s own shell can\u{2019}t be closed."
}
