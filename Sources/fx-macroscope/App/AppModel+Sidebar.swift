import Foundation
import MacsSharedCore
import MacroHarness
import MacsModel

/// The sidebar as a tree of the macrospace's folders (fx-agents-arch's macrospace design,
/// "The sidebar"): the root folder, then Macromail, then the folders, microspaces and files
/// the harness sends (`AppModel+NavTree`, `AppModel+NavLevels`). The agent filter
/// (`AgentFilter`, macs-8 and item 034051: Selected, Active, All Agents or All Files) shows
/// each level's items and the folders down to them; files list under All Files only, and
/// hidden ones there only with Show Hidden Files on (scki's `listedKeys`). Every level has its
/// disclosure triangles, as Finder's (tour finding 58), and they share one state: the
/// folders on the way to microspaces, the microspaces and the folders sessions work in
/// start expanded, every other folder collapsed; what the human changes is kept in the macrospace's
/// `config.local.toml`, and a collapsed row shows when something inside it needs
/// attention, so collapsing hides nothing that's waiting.
extension AppModel {
  /// The list's frame: the harness's folders, microspaces and directories (`navFrame`,
  /// macs-12), with the directories of the window's own rows put in (`withOwnDirectories`).
  /// What starts expanded under every filter (`sidebarOpenByDefault`).
  var sidebarTree: [MacroSpaceTree.Node] {
    navFrame(currentNavTree, keys: sidebarMicrospaceKeys).map(withOwnDirectories)
  }

  // MARK: The window's own directories (the human, 7 Nov)

  /// The node with the directories the harness doesn't know put under each microspace: an
  /// open viewer's folder (`WorkdirTree`).
  private func withOwnDirectories(_ node: MacroSpaceTree.Node) -> MacroSpaceTree.Node {
    var node = node
    switch node.kind {
    case .folder:
      node.children = node.children.map(withOwnDirectories)
    case .microspace(let id):
      let workdirs = viewers.filter { $0.microspaceID == id && !isScratchNote($0) }.map(\.folder)
      let own = MacroSpaceTree.directories(
        WorkdirTree.nodes(workdirs: workdirs), in: id, under: node.path)
      node.children = Self.merged(node.children, own)
    case .directory:
      break
    }
    return node
  }

  /// `nodes` with `extra` merged in by path: a node of both keeps its place, the rest of
  /// `extra` goes after.
  private static func merged(
    _ nodes: [MacroSpaceTree.Node], _ extra: [MacroSpaceTree.Node]
  ) -> [MacroSpaceTree.Node] {
    var result = nodes
    for node in extra {
      if let index = result.firstIndex(where: { $0.path == node.path }) {
        result[index].children = merged(result[index].children, node.children)
      } else {
        result.append(node)
      }
    }
    return result
  }

  /// Where a session's row goes in its microspace: the subdirectory (`WorkdirTree.key`), or
  /// nil for the microspace's own row: where the harness's tree puts the agent
  /// (`navAgentPlace`).
  func sidebarPlace(_ session: Session) -> String? {
    navAgentPlace(session)
  }

  // MARK: Expanded and collapsed

  /// The rows that start expanded: the root, both Services groups, and `sidebarTree`'s (the
  /// folders on the way to microspaces, the microspaces, the folders live sessions work
  /// in), and the harness tree's folders, microspaces and directories (macs-10). Every other
  /// row (the disk's folders under All Files) starts collapsed.
  var sidebarOpenByDefault: Set<String> {
    func keys(_ nodes: [MacroSpaceTree.Node]) -> Set<String> {
      nodes.reduce(into: []) { found, node in
        found.insert(node.path)
        found.formUnion(keys(node.children))
      }
    }
    // The outline's rows alone: a level's are opened by hand (macs-12, `navOutline`).
    let frame = navFrame(navOutline, keys: sidebarMicrospaceKeys).map(withOwnDirectories)
    return keys(frame).union([MacroSpaceTree.rootKey, Self.scratchNotesRowID])
      .union(ServicesGroupID.keys).union(navContainerKeys)
  }

  func isExpanded(_ path: String) -> Bool {
    isExpanded(path, openByDefault: sidebarOpenByDefault)
  }

  /// `isExpanded`, with the rows open by default worked out once: the same in every tab,
  /// Active too (tour finding 58).
  func isExpanded(_ path: String, openByDefault: Set<String>) -> Bool {
    openByDefault.contains(path)
      ? !macroWindow.collapsedFolders.contains(path) : macroWindow.expandedFolders.contains(path)
  }

  /// Expands or collapses a row, and saves the sidebar's state when it changed.
  func setExpanded(_ path: String, _ expanded: Bool) {
    setExpanded([path], expanded)
  }

  /// Expands or collapses several rows at once, saving once; whether anything changed. A
  /// row open by default is kept among the collapsed, any other among the expanded.
  @discardableResult
  func setExpanded(_ keys: Set<String>, _ expanded: Bool) -> Bool {
    let open = sidebarOpenByDefault
    let byDefault = keys.intersection(open)
    let others = keys.subtracting(open)
    let window = macroWindow
    let before = (window.collapsedFolders, window.expandedFolders)
    if expanded {
      window.collapsedFolders.subtract(byDefault)
      window.expandedFolders.formUnion(others)
    } else {
      window.collapsedFolders.formUnion(byDefault)
      window.expandedFolders.subtract(others)
    }
    guard before != (window.collapsedFolders, window.expandedFolders) else { return false }
    saveSidebarState()
    return true
  }

  /// Saves the sidebar's state in this Mac's settings: the macrospace's under its key
  /// (config v2: never in a file of the macrospace), the anonymous macrospace's under
  /// its own. What is open inside a microspace is saved against the microspace instead
  /// (macs-7, `splitInsideState`). Once the macrospace's layout file is attached, the
  /// rest is the window's record there (macs-22, `observeWindowRecord`), not the settings.
  func saveSidebarState() {
    // What the windows show open may have changed: the levels follow (macs-12).
    syncNavLevels()
    let (outside, inside) = splitInsideState()
    for (path, state) in inside where settings.inside(of: path) != state {
      settings.setInside(state, of: path)
    }
    guard layouts.store == nil else { return }
    let state = MacroSpaceFolder.SidebarState(
      collapsed: outside.collapsed, expanded: outside.expanded,
      agentFilter: macroWindow.agentFilter, showsHiddenFiles: macroWindow.showsHiddenFiles,
      showsServices: macroWindow.showsServices, showsIdleAgents: macroWindow.showsIdleAgents,
      root: macroWindow.listRoot)
    if anonymous != nil {
      settings.anonymousSidebar = state
      return
    }
    guard let macrospace else { return }
    if let writeSidebarState {
      writeSidebarState(macrospace, state)
    } else {
      settings.setSidebar(state, for: macrospace.settingsKey)
    }
  }

  // MARK: Open inside a microspace (macs-7, tour finding 81)

  /// The local microspaces' node keys (`microspaceKey`), each with its folder's path. A
  /// scratch microspace has none: it comes and goes, and its key would never be pruned, so
  /// what is open inside it stays the macrospace's.
  var insideNodes: [String: String] {
    store.microspaces.reduce(into: [:]) { nodes, microspace in
      guard !microspace.isScratch, let key = microspaceKey(microspace.id),
        let path = microspace.url?.standardizedFileURL.path
      else { return }
      nodes[key] = path
    }
  }

  /// The node key of the microspace whose rows `key` is inside: the deepest one above it.
  /// Nil for a key outside every microspace, and for a microspace's own row, which is the
  /// macrospace's to keep; a shell's key (`shells:`) is in none.
  static func insideOwner(of key: String, in nodes: [String: String]) -> String? {
    guard nodes[key] == nil else { return nil }
    var above = key
    while let slash = above.lastIndex(of: "/") {
      above = String(above[..<slash])
      if nodes[above] != nil { return above }
    }
    return nil
  }

  /// The open and closed rows, split into the macrospace's and each local microspace's
  /// (by its folder's path, the keys relative to it). Every local microspace has an
  /// entry, so one whose rows were all put back is saved so.
  func splitInsideState() -> (
    outside: MacroSpaceSettings.InsideState, inside: [String: MacroSpaceSettings.InsideState]
  ) {
    let nodes = insideNodes
    var outside = MacroSpaceSettings.InsideState()
    var inside = Dictionary(
      nodes.values.map { ($0, MacroSpaceSettings.InsideState()) }, uniquingKeysWith: { a, _ in a })
    func assign(_ key: String, _ add: (inout MacroSpaceSettings.InsideState, String) -> Void) {
      if let node = Self.insideOwner(of: key, in: nodes), let path = nodes[node] {
        add(&inside[path, default: .init()], String(key.dropFirst(node.count + 1)))
      } else {
        add(&outside, key)
      }
    }
    for key in macroWindow.collapsedFolders { assign(key) { $0.collapsed.insert($1) } }
    for key in macroWindow.expandedFolders { assign(key) { $0.expanded.insert($1) } }
    return (outside, inside)
  }

  /// Puts in what was saved as open and closed inside each of `ids` (microspaces new to
  /// the window), in place of what the macrospace's state held for them. One with nothing
  /// saved keeps the macrospace's (saved before macs-7), until the next save moves it.
  func applyInsideState(of ids: [MicroSpace.ID]) {
    let nodes = insideNodes
    let window = macroWindow
    var collapsed = window.collapsedFolders
    var expanded = window.expandedFolders
    for id in ids {
      guard let node = microspaceKey(id), let path = nodes[node],
        let saved = settings.inside(of: path)
      else { continue }
      let isInside = { (key: String) in Self.insideOwner(of: key, in: nodes) == node }
      collapsed = collapsed.filter { !isInside($0) }.union(saved.collapsed.map { node + "/" + $0 })
      expanded = expanded.filter { !isInside($0) }.union(saved.expanded.map { node + "/" + $0 })
    }
    if collapsed != window.collapsedFolders { window.collapsedFolders = collapsed }
    if expanded != window.expandedFolders { window.expandedFolders = expanded }
    syncNavLevels()
  }

  // MARK: The agent filter and hidden files (macs-8)

  /// Shows the active window's agent `filter` (the segmented control, Visible Items, ⌘0 to
  /// ⌘4), and saves it when it changed. The selection stays where it is (`sidebarStandIn` when
  /// the filter doesn't show it). Selected opens the rows above the selection
  /// (`openAboveSelected`).
  func setAgentFilter(_ filter: AgentFilter) {
    dropAgentFilterChange()
    guard filter != macroWindow.agentFilter else { return }
    macroWindow.agentFilter = filter
    if filter == .selected { openAboveSelected() }
    saveSidebarState()
  }

  /// Shows or hides the active window's hidden files (dot files and git-ignored ones; Visible Items ›
  /// Show or Hide Hidden Files, ⌘⇧.), and saves it when it changed. It changes only All Files: the other
  /// levels list a hidden folder by the agents in it (item 034051).
  func setShowsHiddenFiles(_ shows: Bool) {
    guard shows != macroWindow.showsHiddenFiles else { return }
    macroWindow.showsHiddenFiles = shows
    saveSidebarState()
  }

  /// Shows or hides idle agents under the active window's Active filter (View › Show Idle
  /// Agents, ⇧⌘I; 003050), and saves it when it changed. It changes only Active.
  func setShowsIdleAgents(_ shows: Bool) {
    guard shows != macroWindow.showsIdleAgents else { return }
    macroWindow.showsIdleAgents = shows
    saveSidebarState()
  }

  /// Shows or hides the active window's two Services groups and their services (View ›
  /// Show Services, item 133730), and saves it when it changed. Hiding them while a group
  /// or a service is selected selects the list's root row; shells and every other row stay.
  func setShowsServices(_ shows: Bool) {
    guard shows != macroWindow.showsServices else { return }
    macroWindow.showsServices = shows
    if !shows, isServiceSelected { selectListRootRow() }
    saveSidebarState()
  }

  /// The segmented control's choice (021800): the tree changes once the control has drawn
  /// the chosen segment. Rebuilding the tree and saving the level take the main thread for
  /// a moment; done at once, they held the control's redraw. A later choice in the same
  /// window replaces a waiting one; the choice lands in the window it was made in.
  func chooseAgentFilter(_ filter: AgentFilter) {
    let window = macroWindow
    window.agentFilterChange?.cancel()
    window.agentFilterWaiting = filter
    window.agentFilterChange = Task { @MainActor [weak self, weak window] in
      try? await Task.sleep(for: Self.agentFilterSettle)
      guard !Task.isCancelled, let self, let window else { return }
      self.within(window) { self.setAgentFilter(filter) }
    }
  }

  /// Drops a choice still waiting to land (`chooseAgentFilter`): when a filter is set, and
  /// when the window takes another macrospace, whose saved filter must not be overwritten
  /// by the old one's choice (macs-11, T2 of macs-10's review).
  func dropAgentFilterChange() {
    macroWindow.agentFilterChange?.cancel()
    macroWindow.agentFilterChange = nil
    macroWindow.agentFilterWaiting = nil
  }

  /// How long the control's choice waits before the tree changes: a frame or so.
  static let agentFilterSettle = Duration.milliseconds(150)

  /// A microspace's sessions in the order the window's own rows list (the agents the
  /// harness's tree places come in its order, `navChildren`): the active ones first, then
  /// the inactive (the human, 7 Nov), each group by the short name shown, in Finder's natural
  /// order ("Session 2" before "Session 10", case-insensitive; the human, 6 Nov), ties broken by
  /// the conversation id and then the session id. The store keeps its own order (newest
  /// conversation first), which mail's fallback recipient still uses.
  func sidebarSessions(in id: MicroSpace.ID) -> [Session] {
    // A conversation the harness runs for mail, unwatched, is as active as one with a
    // pane: it is running.
    func isActive(_ session: Session) -> Bool {
      session.state != .inactive || session.harnessRun != nil
    }
    return store.sessions(in: id).map { (session: $0, title: $0.title) }
      .sorted { a, b in
        let aActive = isActive(a.session)
        if aActive != isActive(b.session) { return aActive }
        return switch a.title.localizedStandardCompare(b.title) {
        case .orderedAscending: true
        case .orderedDescending: false
        case .orderedSame:
          (a.session.conversationID ?? "", a.session.id.uuidString)
            < (b.session.conversationID ?? "", b.session.id.uuidString)
        }
      }
      .map(\.session)
  }

  /// What the tabs decide a session's row on (`SidebarViewMode.Conversation`): running
  /// here or unwatched in the harness (started for mail), active in another app, with mail
  /// it couldn't be told about, selected (the right pane shows it), paused (an agent, or a
  /// shell labelled paused), asking, or with a reminder (`AppModel+Reminders`), or starred
  /// (103948). An ended agent, failed or not, is not kept (215319).
  func sidebarFacts(_ session: Session) -> SidebarViewMode.Conversation {
    let status = session.status
    var facts = SidebarViewMode.Conversation(
      isRunning: session.state.isLive || session.harnessRun != nil, hasEnded: false,
      isActiveElsewhere: session.activeElsewhere, hasMail: mail.isMarked(session.id),
      isSelected: store.selectedSessionID == session.id, isPaused: status == .paused,
      isAsking: status == .waiting || status == .approval,
      hasReminders: session.kind == .microAgent && hasReminders(stamp: session.stamp))
    facts.hasRunningShell = shells(of: session.id)?.hasRunningShell ?? false  // 111100
    facts.isIdle = store.isIdleListed(session)  // 003050: idle once past its linger
    facts.waitingOnYou = session.agentState.waitingOnYou  // 135300: the icon is red
    facts.isStarred = session.showsStar  // 103948, 175647: listed at every filter but Selected
    return facts
  }

  /// The session's row is listed under the agent filter (`AgentFilter.lists`, macs-8): All
  /// Agents and All Files list every one, asleep ones too; Active leaves out a conversation with no session
  /// running anywhere, unless it's kept (`sidebarFacts`), and an asleep one unless it is
  /// selected, has mail or asks. Selected lists the selected session
  /// (the shared rule), and any other on the selected path (item 042437): another of
  /// several selected, or the agent of a selected shell.
  func isListed(_ session: Session) -> Bool {
    let filter = macroWindow.agentFilter
    if filter == .selected, isOnSelectedPath(AnyHashable(session.id)) { return true }
    return filter.lists(sidebarFacts(session), showsIdle: macroWindow.showsIdleAgents)
  }

  // MARK: The rows, flattened

  /// One sidebar row: the tree flattened in display order, with each row's depth, so
  /// the sidebar draws its own disclosure chevrons (the human, 6 Nov: one colour always).
  struct SidebarItem: Identifiable {
    enum Kind {
      /// The Auditor row (the harness's audit log), above the root: in the old sidebar only
      /// while the harness serves it (`offersAudit`); in column 1 always, a shared row after
      /// the Pacer (`sharedRows`, backlog 20261130124538).
      case audit
      /// The Resumer row (`AppModel+Resuming.swift`): in the old sidebar under the
      /// Auditor, only while the harness's resume queue lists something (`showsResuming`); in
      /// column 1 always, the root's child after the Mailer (`macrospaceRows`), quiet while
      /// there is nothing to resume (tour findings 49 and 50).
      case resuming
      /// The Favourites section's heading, under the Auditor; only while there are some.
      case favourites
      /// A favourite folder, under the heading (`AppModel+Favourites`).
      case favourite(Favourite)
      case root
      case macromail
      /// The anonymous macrospace's note in the Mailer row's place: its mail isn't
      /// moved.
      case mailNotMoved
      /// The pacer (macs-5, `AppModel+Pacer.swift`): in the old sidebar after Macromail, for
      /// every window with a harness; in column 1 the first shared row, above the root
      /// (`sharedRows`, backlog 20261130124538).
      case pacer
      /// Providers (backlog 20261129233505): column 1's shared row above the root, after the
      /// Audit trail (`sharedRows`); the old sidebar never shows it.
      case providers
      /// MCP Servers (the MCP client OAuth design, item 091120, `AppModel+McpServers.swift`):
      /// a shared row in the top Services group, after Providers; the old sidebar never shows
      /// it.
      case mcpServers
      /// Location (tour finding 14, `AppModel+Location.swift`): column 1's last shared row
      /// above the root, after Providers (`sharedRows`), which replaced the app menu's
      /// Location submenu; the old sidebar never shows it.
      case location
      /// Default Provider (item 150511, `AppModel+DefaultProvider.swift`): a row of the
      /// macrospace's Services group, which sets this macrospace's own default provider; the
      /// scratch window has none.
      case defaultProvider
      /// A Services group (the services groups design, `AppModel+ServicesGroups.swift`): a
      /// folder of service rows, nothing on disk. The top one holds the shared rows
      /// (`sharedRows`); the macrospace's, Macromail and Resuming (`macrospaceRows`).
      case services(ServicesGroupID.Scope)
      /// A declared process (item 074504, `AppModel+DeclaredProcesses.swift`): a row at the end
      /// of the macrospace's Services group; a click opens its log.
      case process(ProcessPlace)
      case folder(MacroSpaceTree.Node)
      case microspace(MicroSpace.ID, MacroSpaceTree.Node)
      /// A subdirectory of a microspace: one a session is working in, or one on the way
      /// to one; in Files and All, any.
      case directory(MacroSpaceTree.Node)
      case session(Session.ID)
      /// An open file: its first session (a viewer or an editor), in its file's place. The
      /// row stands for the file's view (084222).
      case viewer(ViewerSession.ID)
      /// A file with nothing open on it (Files and All).
      case file(SidebarFile)
      /// A file's agent (084222, `AppModel+FileAgentRows`): a child row under its file's,
      /// active or inactive; its shells under it.
      case fileAgent(FileAgentPlace)
      /// An orphaned file conversation (Files and All, v1.104.0): its file is gone; under
      /// the folder the file was in.
      case orphan(FileOrphan)
      /// One of an agent's shells (macs-9): under its agent's row, behind the agent's own
      /// chevron, collapsed by default.
      case shell(ShellPlace)
      /// One of an agent's reminders (`AppModel+Reminders`): under its agent's row, after its
      /// shells, behind the same chevron; a click shows it in the main pane.
      case reminder(ReminderPlace)
      /// The scratch window's Notes row (macs-6, `AppModel+ScratchNotes`): after the
      /// microspaces, its notes under it, newest first.
      case notes
      /// A level's "and N more" row (macs-12): the last under a row maha sent only part of;
      /// drawn quietly, and never selected.
      case more(Int)
    }

    let kind: Kind
    let depth: Int
    /// A session's id (the List's selection and the scroll target), the Macromail
    /// row's, or a tree key.
    let id: AnyHashable
    /// A container's chevron points down.
    var isExpanded = false
    /// Hidden from Files (a dot file, a git-ignored one, a build folder), shown by All:
    /// drawn quieter, as Finder draws hidden files.
    var isHidden = false
    /// Why a folder's row is greyed out: macOS won't let it be listed.
    var note: String?
    /// A file's row whose file has an agent: the file's tree key, so its chevron opens and
    /// closes the agent's row (`fileAgentExpanded`).
    var agentFileKey: String?
  }

  /// A file's row in Files and All: its tree key (the selection), its name, where it is,
  /// and whether a click opens it (a file of one of the window's microspaces, with a
  /// harness that opens files).
  struct SidebarFile: Equatable {
    let key: String
    let name: String
    let url: URL
    let opens: Bool
    /// The file's conversation, when it has one (v1.104.0): its directory's name.
    var conversation: String? = nil
    /// What the row shows in place of the name: a scratch note's title (macs-6).
    var title: String? = nil
    /// Where it leads, when it is a symbolic link or an alias (macs-22): maha's, from its
    /// node.
    var link: NavLink? = nil
  }

  /// The Mailer row's id in the selection: no session has it.
  static let macromailRowID = UUID(uuidString: "00000000-0000-0000-0000-00000000A11A")!
  /// The Auditor row's id in the selection: no session has it. (`…A11B` was the
  /// Reports row's, retired with it in the audit trail.)
  static let auditRowID = UUID(uuidString: "00000000-0000-0000-0000-00000000A11C")!
  /// The anonymous macrospace's mail note's id; never selected.
  static let mailNotMovedRowID = "mail-not-moved"

  /// The rows the sidebar shows: an expanded row's children follow it, a collapsed
  /// row's are left out, and the tab leaves out what it doesn't list (in Active and Agents,
  /// the folders holding nothing listed; in Files, hidden files).
  var sidebarItems: [SidebarItem] {
    guard hasMacroSpace else { return [] }
    let build = SidebarBuild(model: self)
    var items: [SidebarItem] = []
    // The Audit trail, at the very top (UX wave 3, replacing Reports and the separate Audit
    // row): the harness's log of every agent's actions, above the root, not inside it, so a
    // collapsed root never hides it; shown only when the harness serves the log.
    if offersAudit {
      items.append(SidebarItem(kind: .audit, depth: 0, id: Self.auditRowID))
    }
    // Resuming, under it (backlog 20261124110447, replacing the strip above the tree):
    // after a relaunch, what the harness is resuming; gone once its queue is empty
    // (old tree; column 0's row is always there, item 20261129234044).
    if showsResuming {
      items.append(SidebarItem(kind: .resuming, depth: 0, id: Self.resumingRowID))
    }
    // Favourites, under the Audit trail (the human, 22 Nov): the favourite folders inside this
    // macrospace, as a section of their own; a collapsed root never hides them.
    let favourites = windowFavourites
    if !favourites.isEmpty {
      items.append(SidebarItem(kind: .favourites, depth: 0, id: Self.favouritesRowID))
      for favourite in favourites {
        items.append(
          SidebarItem(kind: .favourite(favourite), depth: 1, id: Self.favouriteRowID(favourite.key)))
      }
    }
    items.append(
      SidebarItem(
        kind: .root, depth: 0, id: MacroSpaceTree.rootKey,
        isExpanded: build.isExpanded(MacroSpaceTree.rootKey)))
    guard build.isExpanded(MacroSpaceTree.rootKey) else { return items }
    if anonymous != nil {
      items.append(SidebarItem(kind: .mailNotMoved, depth: 1, id: Self.mailNotMovedRowID))
    } else {
      items.append(SidebarItem(kind: .macromail, depth: 1, id: Self.macromailRowID))
    }
    // The pacer, beside Macromail: one per macrospace, as the mover is.
    if showsPacer {
      items.append(SidebarItem(kind: .pacer, depth: 1, id: Self.pacerRowID))
    }
    // The root's rows: its folders and microspaces, and in Files and All its own files.
    items += treeRows(under: build.root, depth: 1, build: build)
    // The scratch window's Notes, after its microspaces (macs-6).
    items += scratchNoteItems(build: build)
    return items
  }

  /// The rows under `parent` (its children, then theirs while open), from `depth` on: the
  /// sidebar's tree under the macrospace's row, and the list's under its root (macs-3).
  func treeRows(
    under parent: MacroSpaceTree.Node, depth: Int, build: SidebarBuild
  ) -> [SidebarItem] {
    var items: [SidebarItem] = []
    func add(_ node: MacroSpaceTree.Node, depth: Int, hidden: Bool) {
      // Every folder, microspace and agent has a row of its own (the human, 30 Nov, backlog
      // 20261129233029): no folder chain shares a row, and no microspace shares its one
      // agent's.
      guard let item = containerItem(node, depth: depth, hidden: hidden, build: build) else {
        return
      }
      items.append(item)
      guard item.isExpanded else { return }
      addChildren(of: node, depth: depth + 1)
    }
    func addChildren(of node: MacroSpaceTree.Node, depth: Int) {
      let children = sidebarChildren(of: node, build: build)
      // A file's agent follows its file's row (084222): the file's chevron is the agent's.
      func agent(after index: Int) -> FileAgentPlace? {
        guard index + 1 < children.count, case .fileAgent(let place, _) = children[index + 1]
        else { return nil }
        return place
      }
      for (index, child) in children.enumerated() {
        switch child {
        case .session(let id):
          items.append(
            SidebarItem(kind: .session(id), depth: depth, id: id, isExpanded: shellsExpanded(id)))
          items += shellRows(of: id, depth: depth + 1, order: build.nav.childOrder(of: id))
        case .viewer(let id, let hidden):
          items.append(
            fileRow(.viewer(id), id: id, depth: depth, hidden: hidden, agent: agent(after: index)))
        case .file(let file, let hidden):
          items.append(
            fileRow(
              .file(file), id: file.key, depth: depth, hidden: hidden, agent: agent(after: index)))
        case .fileAgent(let place, let hidden):
          items += fileAgentRows(place, depth: depth + 1, hidden: hidden)
        case .orphan(let orphan):
          items.append(SidebarItem(kind: .orphan(orphan), depth: depth, id: orphan))
        case .container(let child, let hidden):
          add(child, depth: depth, hidden: hidden)
        case .more(let key, let count):
          items.append(SidebarItem(kind: .more(count), depth: depth, id: MoreRowID(key: key)))
        }
      }
    }
    addChildren(of: parent, depth: depth)
    return items
  }

  // MARK: Shell rows (macs-9)

  /// The chevron key of an agent's shells: its row's, kept with the folders' (collapsed
  /// by default, and in Active too, which opens everything else).
  static func shellsKey(_ owner: UUID) -> String { "shells:\(owner.uuidString)" }

  /// The agent `owner` has shells or reminders to list: its row has a chevron. Its Tool
  /// Calls is a tab of its own pane, not a row (design 133730).
  func hasShellRows(_ owner: UUID) -> Bool {
    !(shells(of: owner)?.list.isEmpty ?? true) || !reminders(of: owner).isEmpty
  }

  /// The agent's shell rows are open.
  func shellsExpanded(_ owner: UUID) -> Bool {
    hasShellRows(owner) && macroWindow.expandedFolders.contains(Self.shellsKey(owner))
  }

  /// Opens or closes an agent's shell rows.
  func setShellsExpanded(_ owner: UUID, _ expanded: Bool) {
    let key = Self.shellsKey(owner)
    let window = macroWindow
    guard window.expandedFolders.contains(key) != expanded else { return }
    if expanded { window.expandedFolders.insert(key) } else { window.expandedFolders.remove(key) }
    saveSidebarState()
  }

  /// An agent's shell and reminder rows, when open: in the order of its node's children
  /// (`order`, maha's: shells and reminders together, by label), then any the node doesn't
  /// name, its shells in the order the harness lists them and its reminders soonest first.
  /// A file agent's are its first file's row's (`owner` is that viewer's id). Under Selected,
  /// only a selected one (item 042437).
  func shellRows(of owner: UUID, depth: Int, order: [NavNode] = []) -> [SidebarItem] {
    guard shellsExpanded(owner) else { return [] }
    let rows = (shells(of: owner)?.list ?? []).map { shell in
      let place = ShellPlace(owner: owner, name: shell.name)
      return SidebarItem(kind: .shell(place), depth: depth, id: place)
    }
    let all = Self.inNodeOrder(rows + reminderRows(of: owner, depth: depth), order)
    return listedOnSelectedPath(all)
  }

  /// Shell and reminder rows in the order of their nodes (a shell's by its name, a
  /// reminder's by its id); the rows no node names after them, as they came.
  static func inNodeOrder(_ rows: [SidebarItem], _ order: [NavNode]) -> [SidebarItem] {
    guard !order.isEmpty else { return rows }
    var rank: [String: Int] = [:]
    for (index, node) in order.enumerated() {
      switch node.kind {
      case .shell: if let name = node.shell { rank["shell:" + name] = rank["shell:" + name] ?? index }
      case .reminder: if let id = node.id { rank["reminder:" + id] = rank["reminder:" + id] ?? index }
      case .folder, .microspace, .directory, .agent, .file, .terminal: break
      }
    }
    func position(_ row: SidebarItem) -> Int {
      let name: String? =
        switch row.kind {
        case .shell(let place): "shell:" + place.name
        case .reminder(let place): "reminder:" + place.id
        default: nil
        }
      return name.flatMap { rank[$0] } ?? order.count
    }
    return rows.enumerated()
      .sorted { (position($0.element), $0.offset) < (position($1.element), $1.offset) }
      .map(\.element)
  }

  /// A container's row kind.
  static func itemKind(_ node: MacroSpaceTree.Node) -> SidebarItem.Kind {
    switch node.kind {
    case .folder: .folder(node)
    case .microspace(let id): .microspace(id, node)
    case .directory: .directory(node)
    }
  }

  /// What a container shows directly under it, in order.
  enum SidebarChild {
    case session(Session.ID)
    case viewer(ViewerSession.ID, hidden: Bool)
    case file(SidebarFile, hidden: Bool)
    /// A file's agent, right after its file's `.viewer` or `.file` (084222).
    case fileAgent(FileAgentPlace, hidden: Bool)
    case container(MacroSpaceTree.Node, hidden: Bool)
    case orphan(FileOrphan)
    /// The rows of the level `key` that maha didn't send (macs-12): the last child.
    case more(key: String, count: Int)
  }

  /// The "and N more" row's id: the key of the level it ends.
  struct MoreRowID: Hashable {
    let key: String
  }

  /// The rows directly under `node`: the harness tree's (`navChildren`), under every tab
  /// (macs-10, macs-12; macs-13 dropped the merge with the disk).
  func sidebarChildren(of node: MacroSpaceTree.Node, build: SidebarBuild) -> [SidebarChild] {
    navChildren(of: node, nav: build.nav, build: build)
  }

  // MARK: The arrow keys (v1.30.25, the human, 9 Nov: as Finder's list view)

  /// The sidebar's selected row, as `SidebarItem.id`: a folder or microspace row's key,
  /// else Macromail's id, else the selected session's.
  var sidebarSelection: AnyHashable? {
    let window = macroWindow
    if let orphan = window.selectedOrphan { return orphan }
    if let shell = window.panels.selectedShell { return shell }
    if let key = window.selectedTreeKey { return key }
    if let group = selectedServicesGroupID { return group }
    // The file's agent's row, when it was the one clicked (084222).
    if window.selectsFileAgent, let id = window.selectedViewerID, let row = fileAgentRowID(of: id) {
      return row
    }
    if let id = window.selectedViewerID { return id }
    if window.isMacromailSelected { return Self.macromailRowID }
    if window.isAuditSelected { return Self.auditRowID }
    if window.isResumingSelected { return Self.resumingRowID }
    if window.isPacerSelected { return Self.pacerRowID }
    if window.isProvidersSelected { return Self.providersRowID }
    if window.isMcpServersSelected { return Self.mcpServersRowID }
    if window.isLocationSelected { return Self.locationRowID }
    if window.isDefaultProviderSelected { return Self.defaultProviderRowID }
    return store.selectedSessionID
  }

  /// A tree row with no content of its own, as the content area shows it while it is
  /// selected: a large symbol, the name and a one-line caption (tour finding 75; every
  /// row, 004233).
  struct RowPlaceholder: Equatable {
    let name: String
    let symbol: String
    let caption: String
    /// What its Show in Finder button shows: a link's row with no original here (macs-22).
    var finderURL: URL? = nil

    /// The macrospace's root row, or a microspace's; `isAnonymous` is the root of the
    /// window of microspaces opened outside every macrospace.
    static func space(_ name: String, isMacrospace: Bool, isAnonymous: Bool = false) -> Self {
      if isAnonymous {
        return Self(
          name: name, symbol: SidebarSymbols.anonymous,
          caption: "Microspaces opened from outside every macrospace")
      }
      return isMacrospace
        ? Self(name: name, symbol: SidebarSymbols.folder, caption: "The macrospace")
        : Self(name: name, symbol: SidebarSymbols.microspace, caption: "A microspace")
    }

    /// A folder's or a microspace's subdirectory's row.
    static func folder(_ name: String) -> Self {
      Self(name: name, symbol: SidebarSymbols.folder, caption: "A folder")
    }

    /// The scratch window's Notes row.
    static let notes = Self(
      name: "Notes", symbol: SidebarSymbols.notes, caption: "Notes: double-click to open them")

    /// A file's row with nothing open on it.
    static func file(_ name: String) -> Self {
      Self(name: name, symbol: "doc", caption: "A file: double-click to open it")
    }
  }

  /// What the content area shows for `key`'s row: its space, folder, Notes or file
  /// placeholder; nil when no tree row has the key. The root of the "(no macrospace)"
  /// window is no macrospace: it shows as that window.
  func placeholder(forTreeKey key: String) -> RowPlaceholder? {
    if key == MacroSpaceTree.rootKey {
      return .space(displayName, isMacrospace: true, isAnonymous: anonymous != nil)
    }
    if key == Self.scratchNotesRowID { return .notes }
    let node = listNode(for: key, build: SidebarBuild(model: self)) ?? skeletonNode(for: key)
    if let node {
      switch node.kind {
      case .microspace: return .space(node.name, isMacrospace: false)
      case .folder, .directory: return .folder(node.name)
      }
    }
    // A file's row: looked for last, since it takes a walk of the rows.
    let file = fileRow(forTreeKey: key)
    guard let file else { return unlistedOriginalPlaceholder(key) }
    // A link's row shows its original, or says where it leads (macs-22).
    return file.link.map { linkPlaceholder(file, link: $0) } ?? .file(file.title ?? file.name)
  }

  /// The file row listed under `key`, if there is one: the list's rows first, then the sidebar's.
  func fileRow(forTreeKey key: String) -> SidebarFile? {
    let row = { (item: SidebarItem) -> SidebarFile? in
      guard item.id == AnyHashable(key), case .file(let file) = item.kind else { return nil }
      return file
    }
    return listItems.lazy.compactMap(row).first ?? sidebarItems.lazy.compactMap(row).first
  }

  /// The selected tree row's placeholder, when a tree row is selected.
  var selectedPlaceholder: RowPlaceholder? {
    macroWindow.selectedTreeKey.flatMap(placeholder(forTreeKey:))
  }

  /// A click (or an arrow key) on a tree row: a macrospace, microspace, folder, directory,
  /// Notes or file row leaves nothing else selected (tour finding 75, 004233), so the
  /// content area shows the row's placeholder, never the agent shown before.
  func clickTreeRow(_ key: String) {
    // A file's row opens its viewer, alone in the content panel (103321), as a double-click does.
    if let file = fileRow(forTreeKey: key), file.opens, file.link == nil {
      openSidebarFile(file, other: false)
      return
    }
    if placeholder(forTreeKey: key) != nil || Self.reminderIDs(ofKey: key) != nil {
      select(nil)
    }
    selectTreeRow(key)
  }

  /// Selects a folder or microspace row (the root's too), leaving the right pane as it
  /// is, and scrolls it into view. A click goes through `clickTreeRow`.
  func selectTreeRow(_ key: String) {
    macroWindow.selectedTreeKey = key
    macroWindow.selectedServicesGroup = nil
    macroWindow.selectedOrphan = nil
    revealCount += 1
  }

  /// Shows `key`'s row (a favourite, a dropped folder) and selects it as a
  /// click on its row does (`clickTreeRow`): the agent shown before leaves the side panel.
  /// A top folder is a row like any other: no section header has been drawn since 1.247.0
  /// (bug 032702 found the old header rule still kept it from being selected).
  ///
  /// - **A top folder the filter doesn't list** (an idle one under Active, or one off the
  ///   selected path under Selected; item 043404): its first microspace in the rows' order
  ///   (`firstMicrospace(under:)`) is selected, so it and the folder show. One holding no
  ///   microspace opens, and the selection stays.
  func revealTreeRow(_ key: String) {
    guard isUnlistedTopFolder(key) else {
      clickTreeRow(key)
      return
    }
    if let first = firstMicrospace(under: key) {
      setExpanded(Self.keysAbove(first), true)
      clickTreeRow(first)
      return
    }
    setExpanded(key, true)
    revealCount += 1
  }

  /// Whether `key` is a folder at the top of the tree that the filter doesn't list, which
  /// `revealTreeRow` reveals by its first microspace.
  private func isUnlistedTopFolder(_ key: String) -> Bool {
    !sidebarItems.contains { $0.id == AnyHashable(key) }
      && sidebarTree.contains { $0.path == key && $0.kind == .folder }
  }

  // MARK: A folder dropped on the sidebar (v1.30.30)

  /// The row a folder dropped on the sidebar selects, when it's already this window's:
  /// the deepest row at or above it (its microspace, a folder on the way to one, or,
  /// in a macrospace, the root). Nil when it's outside this window, so it opens as a
  /// Dock drop does. `folder` is resolved as `OpenRequest.folders` resolves it.
  func treeRowKey(for folder: URL) -> String? {
    // The list has a row for every folder: its own.
    if let key = fileKey(for: folder) { return key }
    var keys: Set<String> = []
    func collect(_ nodes: [MacroSpaceTree.Node]) {
      for node in nodes {
        keys.insert(node.path)
        collect(node.children)
      }
    }
    collect(sidebarTree)
    let path = folder.standardizedFileURL.path
    if anonymous != nil {
      var candidate = path
      while candidate != "/" && !candidate.isEmpty {
        if keys.contains(candidate) { return candidate }
        candidate = (candidate as NSString).deletingLastPathComponent
      }
      return nil
    }
    guard let root = macrospace?.root.standardizedFileURL.resolvingSymlinksInPath().path
    else { return nil }
    if path == root { return MacroSpaceTree.rootKey }
    let prefix = root == "/" ? "/" : root + "/"
    guard path.hasPrefix(prefix) else { return nil }
    var candidate = String(path.dropFirst(prefix.count))
    while !candidate.isEmpty {
      if keys.contains(candidate) { return candidate }
      candidate = (candidate as NSString).deletingLastPathComponent
    }
    return MacroSpaceTree.rootKey
  }

  /// Selects the row `treeRowKey(for:)` finds, opening the rows above it; false when
  /// the folder isn't this window's.
  @discardableResult
  func selectDroppedFolder(_ folder: URL) -> Bool {
    guard let key = treeRowKey(for: folder) else { return false }
    setExpanded(Set(sidebarKeys(above: key)), true)
    // A hidden folder's row shows once Show Hidden Files is on, so the drop always lands
    // somewhere visible (arch, 9 Nov). The other levels stay: the row it selects shows
    // (042437, 034051).
    if macroWindow.agentFilter == .allFiles,
      !sidebarItems.contains(where: { $0.id == AnyHashable(key) })
    {
      setShowsHiddenFiles(true)
    }
    revealTreeRow(key)
    return true
  }

  enum SidebarArrow { case left, right }

  /// ← or → pressed in the sidebar, as in Finder's list view; `deep` is ⌥ held. Returns
  /// whether it did anything.
  /// - → on a collapsed row expands it; on an expanded one, nothing; on a leaf, nothing.
  ///   ⌥→ expands the row and every row inside it.
  /// - ← on an expanded row collapses it (⌥←: it and every row inside it); on a leaf or
  ///   a collapsed row, selects its parent.
  /// - In Active too, the rows follow their saved collapses, as in the other tabs.
  /// - A Services group as the parent is selected as a group (svc-macs-1), not as a tree
  ///   row, so its key never lands in `selectedTreeKey`: ← on a service selects its group.
  /// - `items` are the rows the keys move over: the sidebar's, or column 1's
  ///   (`listItems`), whose Services groups are their services' parents.
  @discardableResult
  func sidebarArrow(_ arrow: SidebarArrow, deep: Bool, in rows: [SidebarItem]? = nil) -> Bool {
    let items = rows ?? sidebarItems
    guard let selection = sidebarSelection,
      let index = items.firstIndex(where: { $0.id == selection })
    else { return false }
    let item = items[index]
    let key = Self.disclosureKey(item.kind)
    switch arrow {
    case .right:
      guard let key else { return false }
      return setExpanded(deep ? subtreeKeys(key) : [key], true)
    case .left:
      if let key, isExpanded(key) {
        return setExpanded(deep ? subtreeKeys(key) : [key], false)
      }
      guard let parent = items[..<index].last(where: { $0.depth < item.depth }),
        let parentKey = Self.disclosureKey(parent.kind)
      else { return false }
      if case .services(let scope) = parent.kind {
        selectServicesGroup(scope)
        return true
      }
      selectTreeRow(parentKey)
      return true
    }
  }

  /// The key of a row with a chevron (the root, a folder, a microspace); nil for a leaf.
  static func disclosureKey(_ kind: SidebarItem.Kind) -> String? {
    switch kind {
    case .root: MacroSpaceTree.rootKey
    case .folder(let node), .microspace(_, let node), .directory(let node): node.path
    case .notes: scratchNotesRowID
    case .services(let scope): ServicesGroupID.key(scope)
    case .audit, .resuming, .favourites, .favourite, .macromail, .mailNotMoved, .pacer,
      .providers, .mcpServers, .location, .defaultProvider, .session, .viewer, .file, .fileAgent, .orphan, .shell, .reminder,
      .process, .more:
      nil
    }
  }

  /// The row's key and those of every folder and microspace inside it: the root's, its
  /// Services group's too; a group's, its own alone.
  func subtreeKeys(_ key: String) -> Set<String> {
    if ServicesGroupID.keys.contains(key) { return [key] }
    func keys(_ nodes: [MacroSpaceTree.Node]) -> Set<String> {
      nodes.reduce(into: []) { found, node in
        found.insert(node.path)
        found.formUnion(keys(node.children))
      }
    }
    func find(_ nodes: [MacroSpaceTree.Node]) -> MacroSpaceTree.Node? {
      for node in nodes {
        if node.path == key { return node }
        if let found = find(node.children) { return found }
      }
      return nil
    }
    let tree = sidebarTree
    if key == MacroSpaceTree.rootKey {
      return keys(tree).union([key, ServicesGroupID.macrospaceKey])
    }
    guard let node = find(tree) else { return [key] }
    return keys([node])
  }

  // MARK: Revealing the shown session (the human, 6 Nov)

  /// A session became the one in the right pane, however it got there: every collapsed
  /// row above it opens (saved, as a click on its triangle would be), and the sidebar
  /// scrolls its row into view (`revealCount`).
  func reveal(_ session: Session) {
    macroWindow.selectedTreeKey = nil
    setExpanded(treeKeys(down: session), true)
    revealCount += 1
  }

  /// The keys of the rows from the root down to the session's: the microspace's
  /// (`treeKeys(down:)`), then each directory down to the one it is placed in.
  func treeKeys(down session: Session) -> Set<String> {
    treeKeys(down: session.microspaceID, workdir: sidebarPlace(session))
  }

  /// The keys of the rows from the root down to a microspace's subdirectory (`workdir`
  /// in `WorkdirTree`'s form; nil for the microspace itself).
  func treeKeys(down id: MicroSpace.ID, workdir: String?) -> Set<String> {
    var keys = treeKeys(down: id)
    guard let workdir, let base = microspaceKey(id) else { return keys }
    var key = base
    for component in workdir.split(separator: "/") {
      key += "/" + component
      keys.insert(key)
    }
    return keys
  }

  /// The microspace's node key: its path, absolute in the anonymous macrospace, else
  /// relative to the root; nil for one outside the tree.
  func microspaceKey(_ id: MicroSpace.ID) -> String? {
    microspaceKey(of: store.microspace(id))
  }

  /// `microspaceKey` of a microspace in hand (one lookup fewer per call).
  func microspaceKey(of microspace: MicroSpace?) -> String? {
    if anonymous != nil {
      return microspace?.url?.standardizedFileURL.path
    }
    return relativePath(of: microspace).flatMap { $0.isEmpty ? nil : $0 }
  }

  /// The keys of the rows from the root down to the microspace's own: the root, each
  /// folder on the way, the microspace. Just the root for one outside the tree. In the
  /// anonymous macrospace, the root and the microspace's path.
  func treeKeys(down id: MicroSpace.ID) -> Set<String> {
    var keys: Set<String> = [MacroSpaceTree.rootKey]
    if anonymous != nil {
      if let path = store.microspace(id)?.url?.standardizedFileURL.path { keys.insert(path) }
      return keys
    }
    guard let path = relativePath(of: store.microspace(id)) else { return keys }
    var key = ""
    for component in path.split(separator: "/") {
      key = key.isEmpty ? String(component) : key + "/" + component
      keys.insert(key)
    }
    return keys
  }

  /// The microspace's folder relative to the macrospace root, `/`-separated; nil for
  /// one outside it (a remote one) and empty for the root itself.
  func relativePath(of microspace: MicroSpace?) -> String? {
    guard let root = macrospace?.root.standardizedFileURL.path,
      let path = microspace?.url?.standardizedFileURL.path
    else { return nil }
    if path == root { return "" }
    let prefix = root == "/" ? "/" : root + "/"
    return path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : nil
  }

  // MARK: The window's title

  /// The session in the right pane: the selected one, unless the Mailer's pane shows.
  var shownSession: Session? {
    let window = macroWindow
    return window.isMacromailSelected || window.isAuditSelected || window.isResumingSelected
      || window.isPacerSelected || window.isProvidersSelected || window.isMcpServersSelected
      || window.isLocationSelected || window.isDefaultProviderSelected
      || window.selectedViewerID != nil
      ? nil : store.selectedSession
  }

  /// `name` after the macrospace's name, as a titled window's title leads ("fx-agents —
  /// manager"). The main window's title is `macrospace — microspace — item` (`windowTitle`,
  /// in `AppModel+ListRoot.swift`).
  func macrospaceTitled(_ name: String) -> String {
    name.isEmpty ? displayName : "\(displayName)\(Self.titleSeparator)\(name)"
  }

  /// Where the shown session is, relative to the macrospace (`_common/fx-agents-arch`),
  /// plus its subdirectory when it was started in one (or a shell or a running agent has
  /// moved into one); empty with no session showing. The main window no longer shows it
  /// (design 5: the subtitle that kept the band went with the band's move to the detail
  /// column).
  var windowSubtitle: String {
    if let viewer = selectedViewer { return viewerSubtitle(viewer) }
    return shownSession.map(place) ?? ""
  }

  /// Where `session` is, relative to the macrospace, as the window's subtitle says it.
  func place(of session: Session) -> String {
    guard let microspace = store.microspace(session.microspaceID) else { return "" }
    guard let base = relativePath(of: microspace) else { return microspace.displayPath }
    let location = base.isEmpty ? displayName : base
    // A running agent's is where it is now: its working directory, wherever its row sits.
    if session.kind == .microAgent, session.state.isLive || session.harnessRun != nil,
      let workdir = WorkdirTree.key(session.workdir)
    {
      return location + "/" + workdir
    }
    guard let directory = session.savedDirectory, let root = microspace.url?.standardizedFileURL.path,
      directory.hasPrefix(root + "/")
    else { return location }
    return location + "/" + directory.dropFirst(root.count + 1)
  }

  /// Something in the microspace needs the human: a session asking (a question or an
  /// approval) or held by a usage limit (macs-7), or mail waiting for one of its
  /// conversations.
  func microspaceNeedsAttention(_ id: MicroSpace.ID) -> Bool {
    store.sessions(in: id).contains { $0.needsAttention || $0.isLimited }
      || mail.hasMail(in: id)
  }

  /// A collapsed row's mark: something at or below it needs attention.
  /// A directory's: a session working at or below it asking, or with mail.
  func needsAttention(_ node: MacroSpaceTree.Node) -> Bool {
    guard case .directory(let id, let workdir) = node.kind else {
      return node.microspaces.contains(where: microspaceNeedsAttention)
    }
    return store.sessions(in: id).contains { session in
      guard let place = sidebarPlace(session),
        place == workdir || place.hasPrefix(workdir + "/")
      else { return false }
      return session.needsAttention || session.isLimited || mail.isMarked(session.id)
    }
  }

  /// The collapsed root's mark: anything in the macrospace, Macromail's holds and a Stopped
  /// pacer included.
  var macrospaceNeedsAttention: Bool {
    macromail.monitor.heldCount > 0 || pacerIsStopped
      || store.microspaces.contains { microspaceNeedsAttention($0.id) }
  }
}
