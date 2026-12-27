import FXLog
import Foundation
import MacroHarness
import MacsModel
import MacsSharedCore

private let rowLog = FXLog.Logger(category: "agent-rows")

/// The navigation tree (fx-agents-arch's `2026-12-03-maha-builds-the-tree-design.md`): the
/// harness builds the sidebar's rows and sends them (`nav-root`, `nav-microspace`, scopekit
/// 20.2.0), and every tab draws from them alone (macs-12: the app's own builders are gone):
///
/// - **Active and All Agents** (macs-10) draw maha's rows (`navChildren`): one list per row,
///   every kind together in Finder's order (`NavOrder`, item 131403), agents among the folders.
/// - **All Files from levels** (macs-12, `AppModel+NavLevels`): All Files draws maha's rows
///   too, each row shown open being a level: its files, the hidden ones dimmed, a refusal as
///   the row's note, and the "and N more" row last (`SidebarChild.more`). A harness that
///   opens no levels gives All Files the outline alone (macs-13: the disk merge is gone).
/// - **Selected** draws maha's rows on the selected path, and the selected row from the disk
///   when maha doesn't list it (`navSelectedOnDisk`).
/// - **Keys are maha's** (1.188.0 and later scope an agent's, a shell's and a reminder's by
///   microspace, `agent:<ms>|<id>`): the app takes them as sent (macs-13).
/// - **No tree** (a harness that doesn't offer it, or hasn't sent it yet): no microspaces.
///
/// - **Agent and terminal rows come from their nodes** (item 133156): an agent node takes its
///   session row, a terminal node the shell row whose pane watches its `session`.
/// - **A row comes only from the listing:** an agent row no node takes is drawn nowhere (it
///   waits for its node, and the app makes no placeholder row); `logUnclaimedRows` says so at
///   debug (category `agent-rows`).
/// - **Shells and reminders** are drawn by `shellRows`, in the order of the agent node's
///   children (`SidebarNav.childOrder`); one the node doesn't name goes after them.
extension AppModel {
  /// The tree the sidebar draws: the harness's, else the tests' stand-in (`navTreeSource`),
  /// else an empty one.
  var currentNavTree: NavTreeStore {
    navTree ?? navTreeSource?(self) ?? NavTreeStore()
  }

  /// The window's microspaces by their row's key (`microspaceKey`). Worked out once per
  /// change of the microspaces, the macrospace's root or the anonymous flag: a pass asks
  /// for it once per agent row (`navAgentPlace`), and each ask standardized every
  /// microspace's URL (144654: it was the list pass's biggest own cost in a sample).
  var sidebarMicrospaceKeys: [String: MicroSpace.ID] {
    let microspaces = store.microspaces
    let root = macrospace?.root
    let isAnonymous = anonymous != nil
    if let cached = microspaceKeysCache, cached.microspaces == microspaces, cached.root == root,
      cached.isAnonymous == isAnonymous
    {
      return cached.keys
    }
    var keys: [String: MicroSpace.ID] = [:]
    for microspace in microspaces {
      if let key = microspaceKey(of: microspace) { keys[key] = microspace.id }
    }
    microspaceKeysCache = (microspaces, root, isAnonymous, keys)
    microspaceKeysComputed += 1
    return keys
  }

  /// The window's microspace a microspace node stands for: by its key, else by the harness's
  /// location for it.
  func navMicrospaceID(_ node: NavNode, keys: [String: MicroSpace.ID]) -> MicroSpace.ID? {
    keys[node.key]
      ?? node.location.flatMap { location in
        windowHarness.flatMap { microspaceID(atHarnessLocation: location, in: $0) }
      }
  }

  /// The tree's rows under the macrospace's own.
  static func navTop(_ tree: NavTreeStore) -> [NavNode] {
    let joined = tree.joined()
    return joined.count == 1 && joined[0].key == MacroSpaceTree.rootKey ? joined[0].children : joined
  }

  /// The tree's folders, microspaces and directories as the sidebar's frame; a microspace the
  /// window doesn't know is left out, with everything under it.
  func navFrame(_ tree: NavTreeStore, keys: [String: MicroSpace.ID]) -> [MacroSpaceTree.Node] {
    func frame(_ node: NavNode, owner: (id: MicroSpace.ID, key: String)?) -> MacroSpaceTree.Node? {
      let kind: MacroSpaceTree.Node.Kind
      var owner = owner
      switch node.kind {
      case .folder:
        kind = .folder
      case .microspace:
        guard let id = navMicrospaceID(node, keys: keys) else { return nil }
        kind = .microspace(id)
        owner = (id: id, key: node.key)
      case .directory:
        guard let owner, let workdir = Self.navWorkdir(node.key, under: owner.key) else { return nil }
        kind = .directory(owner.id, workdir: workdir)
      case .agent, .file, .shell, .reminder, .terminal:
        return nil
      }
      return MacroSpaceTree.Node(
        path: node.key, name: node.label, kind: kind,
        children: node.children.compactMap { frame($0, owner: owner) })
    }
    return Self.navTop(tree).compactMap { frame($0, owner: nil) }
  }

  /// A directory node's path in its microspace (`WorkdirTree`'s form), from its key.
  static func navWorkdir(_ key: String, under microspaceKey: String) -> String? {
    guard key.hasPrefix(microspaceKey + "/") else { return nil }
    return WorkdirTree.key(String(key.dropFirst(microspaceKey.count + 1)))
  }

  // MARK: Where the tree puts each agent

  /// Where the tree puts an agent's row in its microspace: its directory node's path, its
  /// file node's folder, or nil for the microspace's root. The package's folder when no node
  /// names the row.
  /// The node found is the one the row's harness session names (`session`), else the one
  /// whose id is the row's package, as `claimSessions` takes them (macs-1).
  func navAgentPlace(_ session: Session) -> String? {
    // The place is the package's folder from the package alone, tree or no tree (142506).
    // A package in an `agents/` folder places at the folder above it (105021).
    let byPackage = WorkdirTree.place(package: session.package)
    guard let places = navAgentPlaces[session.microspaceID] else { return byPackage }
    if let running = harnessSessionID(of: session), let place = places.bySession[running] {
      return place
    }
    // By lookups made when the places were (115939), not a scan of every node per row.
    if let package = session.package,
      let found = places.byID[package]
        ?? WorkdirForm.normalise(package).flatMap({ places.byNormalID[$0] })
    {
      return found
    }
    // A row of the old store (no package) is its conversation's id.
    if session.package == nil, let id = session.conversationID {
      if let exact = places.byID[id] { return exact }
      if let found = places.byStamp[Conversation.stamp(of: id)] { return found }
    }
    return byPackage
  }

  /// The agent row the tree gives a harness session: the node whose `session` it is, then
  /// that node's package (a row with no package, of the old store, by the node's id). Never
  /// by a name or the start summary's stamp: a copy shares its original's stamp (macs-1).
  func navRow(ofHarnessSession session: String, in id: MicroSpace.ID) -> Session? {
    let rows = store.sessions(in: id).filter { $0.kind == .microAgent }
    if let own = rows.first(where: { harnessSessionID(of: $0) == session }) { return own }
    guard let nodeID = navAgentPlaces[id]?.nodeOfSession[session] else { return nil }
    let found = rows.filter { row in
      if let package = row.package { return Self.samePackage(package, nodeID) }
      return row.conversationID == nodeID
    }
    return found.first { $0.state.isLive } ?? found.first
  }

  /// Whether two package paths are the same package (a trailing slash makes no difference).
  static func samePackage(_ a: String, _ b: String) -> Bool {
    a == b || (WorkdirForm.normalise(a).map { $0 == WorkdirForm.normalise(b) } ?? false)
  }

  /// An agent node's place, by the node's id and by the session that runs it.
  struct NavAgentPlaces {
    var byID: [String: String?] = [:]
    var bySession: [String: String?] = [:]
    /// The same places by the id's normal form (`WorkdirForm.normalise`) and by its stamp, so a
    /// row finds its node without a scan (115939).
    var byNormalID: [String: String?] = [:]
    var byStamp: [String: String?] = [:]
    /// The id (the package's path) of the node that names this harness session.
    var nodeOfSession: [String: String] = [:]

    /// The place of the node with this id; nil for the microspace's own row or no node.
    subscript(id: String) -> String? { byID[id] ?? nil }
  }

  /// Each microspace's agent nodes (by id and by session), and where each sits, worked out
  /// once per tree the harness sends and the window's microspaces (a microspace can arrive
  /// after the tree).
  var navAgentPlaces: [MicroSpace.ID: NavAgentPlaces] {
    let keys = sidebarMicrospaceKeys
    if navTree != nil, let cached = navAgentPlacesCache, cached.keys == keys {
      return cached.places
    }
    let places = makeNavAgentPlaces(keys: keys)
    if navTree != nil { navAgentPlacesCache = (keys, places) }
    return places
  }

  private func makeNavAgentPlaces(
    keys: [String: MicroSpace.ID]
  ) -> [MicroSpace.ID: NavAgentPlaces] {
    var places: [MicroSpace.ID: NavAgentPlaces] = [:]
    func walk(_ nodes: [NavNode], owner: (id: MicroSpace.ID, key: String)?, place: String?) {
      for node in nodes {
        switch node.kind {
        case .folder:
          walk(node.children, owner: nil, place: nil)
        case .microspace:
          let id = navMicrospaceID(node, keys: keys)
          walk(node.children, owner: id.map { (id: $0, key: node.key) }, place: nil)
        case .directory:
          guard let owner else { continue }
          walk(node.children, owner: owner, place: Self.navWorkdir(node.key, under: owner.key))
        case .file:
          let folder = node.path.flatMap { WorkdirTree.key(($0 as NSString).deletingLastPathComponent) }
          walk(node.children, owner: owner, place: folder)
        case .agent:
          guard let owner else { continue }
          if let id = node.id, places[owner.id]?.byID[id] == nil {
            places[owner.id, default: NavAgentPlaces()].byID[id] = .some(place)
          }
          if let id = node.id {
            if let normal = WorkdirForm.normalise(id), places[owner.id]?.byNormalID[normal] == nil {
              places[owner.id, default: NavAgentPlaces()].byNormalID[normal] = .some(place)
            }
            let stamp = Conversation.stamp(of: id)
            if places[owner.id]?.byStamp[stamp] == nil {
              places[owner.id, default: NavAgentPlaces()].byStamp[stamp] = .some(place)
            }
          }
          if let session = node.session, places[owner.id]?.bySession[session] == nil {
            places[owner.id, default: NavAgentPlaces()].bySession[session] = .some(place)
            if let id = node.id { places[owner.id]?.nodeOfSession[session] = id }
          }
        case .terminal, .shell, .reminder:
          break
        }
      }
    }
    walk(Self.navTop(currentNavTree), owner: nil, place: nil)
    return places
  }

  /// The harness's tree changed: take a copy, so the sidebar redraws. Nil while the harness
  /// doesn't offer the tree.
  func navTreeChanged() {
    navTreeCopyChanged()
  }

  /// The harness sent a tree message (194329): take the copy, then offer the runs that
  /// wait for a node again, since a node's arrival is what joins one to its row. Without
  /// this a run joined only at the next registry change, and an agent whose node came
  /// last and sent no update had no pane.
  func navTreeArrived() {
    navTreeCopyChanged()
    if let harness = windowHarness, harness.offersNavTree { attachUnwatchedHarnessSessions(harness) }
  }

  private func navTreeCopyChanged() {
    // A tree that changed can show other rows open (a level came with them): ask for theirs,
    // once per burst of changes (144653).
    defer { scheduleNavLevelsSync() }
    guard let harness = windowHarness, harness.offersNavTree else {
      if navTree != nil { navTree = nil }
      return
    }
    takeNavTree(harness.navTree)
    openNameFieldOfNewAgents()
  }

  /// Takes the harness's tree as `navTree`, unless it holds the rows already held. The store's
  /// `version` goes up on every message, so `==` calls a resend of the same rows a change,
  /// and each one cost a full list pass (092456).
  func takeNavTree(_ tree: NavTreeStore) {
    let names = NavTreeTraffic.differences(navTree, tree)
    navTreeTraffic.note(names)
    if !names.isEmpty {
      navTree = tree
    } else if let harness = windowHarness {
      // 133652: say why a message was held and who waits, so a missing row can be told
      // from a tree that never carried it.
      // Info only while sessions are held back for a start (rare), else debug: a held
      // message is the usual case.
      let heldBack = harness.heldSessionCount
      let line =
        "tree message held (version \(tree.version)): same rows as the last; \(heldBack) session(s) held back for a start or scratch"
      if heldBack > 0 { rowLog.info(line) } else { rowLog.debug(line) }
    }
  }

  /// A new agent macs started has no row until the listing brings it (no placeholder row):
  /// when a node names its run, its row opens for a name, as it did when the row was made at
  /// the start. The node's arrival ends the wait, renamable or not: a later exit is then an
  /// ordinary one, never a failed start (142506).
  func openNameFieldOfNewAgents() {
    for id in newAgentsAwaitingRow {
      guard let session = store.session(id) else {
        newAgentsAwaitingRow.remove(id)
        continue
      }
      guard let run = harnessSessionID(of: session),
        navAgentPlaces[session.microspaceID]?.nodeOfSession[run] != nil
      else { continue }
      newAgentsAwaitingRow.remove(id)
      if canRenameSession(id) { askRename(id) }
    }
  }

  /// The keys of the outline's folder, microspace and directory rows: open by default, as the
  /// builders' are (`sidebarOpenByDefault`). A level's rows are not (`navOutline`).
  var navContainerKeys: Set<String> {
    var keys = Set<String>()
    for node in navOutline.joined().flatMap(\.descendants) {
      switch node.kind {
      case .folder, .microspace, .directory: keys.insert(node.key)
      case .agent, .file, .shell, .reminder, .terminal: break
      }
    }
    return keys
  }

  /// A row under a container with the name and key it sorts by (`NavOrder.compare`), and
  /// whether it is a starred agent's, which sorts first (item 230656): a file's row brings its
  /// agent's row along.
  struct NavPlaced {
    let name: String
    let key: String
    let children: [SidebarChild]
    var starred = false
  }

  /// The rows directly under `node`, from the harness's tree, as one list: its listed
  /// agents, terminals, folders, directories and files in maha's order (by label in Finder's
  /// order, item 131403), with the selected row from the disk sorted in when the tree doesn't
  /// list it (`navSelectedOnDisk`, `navMerged`); then the orphans whose file was here. A hidden directory
  /// is drawn dimmed (`navIsHidden`; from levels, as maha marks it); a level with more rows
  /// than it sent ends with the "and N more" row.
  func navChildren(
    of node: MacroSpaceTree.Node, nav: SidebarNav, build: SidebarBuild
  ) -> [SidebarChild] {
    let rows = nav.rows(under: node.path)
    var placed: [NavPlaced] = []
    var own: [NavPlaced] = []
    for row in rows {
      switch row.kind {
      case .agent, .terminal:
        if let id = nav.sessionRow(row) {
          placed.append(
            NavPlaced(
              name: row.label, key: row.key, children: [.session(id)],
              starred: store.session(id)?.showsStar ?? false))
        }
      case .folder, .microspace, .directory:
        if nav.listed.contains(row.key),
          !isNotesFolder(row.key, under: node, nav: nav),
          let child = nav.container(row)
        {
          placed.append(
            NavPlaced(
              name: row.label, key: row.key,
              children: [.container(child, hidden: row.hidden || navIsHidden(child))]))
        }
      case .file:
        let children = navFileChildren(row, nav: nav)
        if !children.isEmpty {
          placed.append(NavPlaced(name: row.label, key: row.key, children: children))
        }
      case .shell, .reminder:
        break
      }
    }
    let navKeys = Set(rows.map(\.key))
    // A file node's key is maha's (`file:…`), its row's the tree key: both are taken.
    let fileKeys = rows.compactMap { $0.kind == .file ? nav.files[$0.key]?.key : nil }
    let taken = navKeys.union(fileKeys)
    own += navSelectedOnDisk(under: node, taken: taken, nav: nav, build: build)
    var lost: [SidebarChild] = []
    if let id = node.microspaceID {
      let workdir: String? = if case .directory(_, let path) = node.kind { path } else { nil }
      for orphan in orphans(in: id, folder: workdir)
      where nav.filter != .active || isOnSelectedPath(AnyHashable(orphan)) {
        lost.append(.orphan(orphan))
      }
    }
    var more: [SidebarChild] = []
    if nav.usesLevels, let count = nav.levels[node.path]?.more, count > 0 {
      more.append(.more(key: node.path, count: count))
    }
    return Self.navMerged(placed, own) + lost + more
  }

  /// maha's rows in its order, with the app's own sorted in: starred agents first, as maha
  /// sends its own (item 230656), then by name (`NavOrder.compare`); each before the first of
  /// maha's that sorts after it, so no unstarred row goes ahead of a starred one.
  static func navMerged(_ maha: [NavPlaced], _ own: [NavPlaced]) -> [SidebarChild] {
    func before(_ a: NavPlaced, _ b: NavPlaced) -> Bool {
      if a.starred != b.starred { return a.starred }
      return NavOrder.compare((a.name, a.key), (b.name, b.key))
    }
    var rest = own.sorted(by: before)[...]
    var children: [SidebarChild] = []
    for row in maha {
      while let next = rest.first, before(next, row) {
        children += next.children
        rest = rest.dropFirst()
      }
      children += row.children
    }
    return children + rest.flatMap(\.children)
  }

  /// The shared scratch microspace's notes folder: the Notes row (macs-6), not a folder of it,
  /// unless something listed works there: an agent or terminal node maha placed there.
  private func isNotesFolder(_ key: String, under node: MacroSpaceTree.Node, nav: SidebarNav) -> Bool {
    guard isSharedScratch(node), key == SidebarFiles.childKey(node.path, ScratchNotes.folderName)
    else { return false }
    let holdsListed =
      nav.byKey[key]?.descendants.contains { row in
        (row.kind == .agent || row.kind == .terminal) && nav.listed.contains(row.key)
      } ?? false
    return !holdsListed
  }

  /// A directory row is hidden by its name: a dot-folder. A folder or microspace row never is
  /// (the list keeps the folders down to a microspace). maha marks the rest (`NavNode.hidden`).
  private func navIsHidden(_ node: MacroSpaceTree.Node) -> Bool {
    guard case .directory = node.kind else { return false }
    return node.folderName.hasPrefix(".")
  }

  /// The rows under `node` on the way to each selected file or folder (every one of several),
  /// from the disk, when the tree doesn't list them (`taken`): a selected row is listed under
  /// every tab (scki's `listsFile`), hidden or not, and a new item shows there while it is
  /// named (finding 17).
  private func navSelectedOnDisk(
    under node: MacroSpaceTree.Node, taken: Set<String>, nav: SidebarNav, build: SidebarBuild
  ) -> [NavPlaced] {
    guard let folder = sidebarURL(of: node) else { return [] }
    var placed: [NavPlaced] = []
    var taken = taken
    for case let selected as String in selectedRowIDs.map(\.base) where !Self.isOwnRowKey(selected) {
      guard
        let row = navSelectedOnDisk(
          selected, under: node, folder: folder, taken: taken, nav: nav, build: build)
      else { continue }
      placed.append(row)
      taken.insert(row.key)
    }
    return placed
  }

  /// The row under `node` on the way to `selected`, from the disk, unless `taken`.
  private func navSelectedOnDisk(
    _ selected: String, under node: MacroSpaceTree.Node, folder: URL, taken: Set<String>,
    nav: SidebarNav, build: SidebarBuild
  ) -> NavPlaced? {
    guard selected != MacroSpaceTree.rootKey else { return nil }
    let rest: Substring
    if node.path == MacroSpaceTree.rootKey {
      rest = selected[...]
    } else if selected.hasPrefix(node.path + "/") {
      rest = selected.dropFirst(node.path.count + 1)
    } else {
      return nil
    }
    // `.` and `..` are no child: the root's own key, selected, is `.`.
    guard let first = rest.split(separator: "/").first, first != ".", first != ".." else {
      return nil
    }
    let name = String(first)
    let key = SidebarFiles.childKey(node.path, name)
    guard !taken.contains(key), nav.byKey[key] == nil, nav.files[key] == nil,
      !isNotesFolder(key, under: node, nav: nav)
    else { return nil }
    let url = folder.appendingPathComponent(name)
    var isDirectory: ObjCBool = false
    guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
      return nil
    }
    let hidden = name.hasPrefix(".")
    let child: SidebarChild
    if isDirectory.boolValue || key != selected {
      child = .container(childNode(named: name, in: node, build: build), hidden: hidden)
    } else {
      let id = node.microspaceID
      let opens = id.flatMap { store.microspace($0)?.url } != nil && (offersViewers || offersEditors)
      child = .file(SidebarFile(key: key, name: name, url: url, opens: opens), hidden: hidden)
    }
    return NavPlaced(name: name, key: key, children: [child])
  }

  /// A file node's rows: its open sessions' (`.viewer`), or the file's own, each followed by
  /// its agent's row while that is listed.
  private func navFileChildren(_ row: NavNode, nav: SidebarNav) -> [SidebarChild] {
    guard nav.listed.contains(row.key), let file = nav.files[row.key] else { return [] }
    let hidden = nav.usesLevels && row.hidden
    let agentShows = file.agentKey.map(nav.listed.contains) ?? false
    var children: [SidebarChild] = []
    if file.viewers.isEmpty {
      guard let url = file.url else { return [] }
      let agent = file.agent
      children.append(
        .file(
          SidebarFile(
            key: file.key, name: file.name, url: url, opens: file.opens,
            conversation: agent?.conversation, link: file.link),
          hidden: hidden))
      if let agent, agentShows { children.append(.fileAgent(agent, hidden: false)) }
      return children
    }
    for viewer in file.viewers {
      children.append(.viewer(viewer.id, hidden: false))
      if agentShows, let agent = fileAgentPlace(fileKey: file.key, viewer: viewer) {
        children.append(.fileAgent(agent, hidden: false))
      }
    }
    return children
  }
}

/// One build's reading of the harness's tree, worked out once (`SidebarBuild.nav`): the
/// rows by key, the window's microspaces and sessions each node stands for, the keys the tab
/// lists (scki's `listedKeys`), and where the app's own rows go.
@MainActor
final class SidebarNav {
  /// A file node, as the sidebar draws it.
  struct File {
    /// Its tree key (`SidebarFiles.childKey`): the builders' key for the same file.
    let key: String
    let name: String
    let url: URL?
    let opens: Bool
    /// Its open sessions, which take the file's row.
    let viewers: [ViewerSession]
    /// Its agent node's key, when it has one.
    let agentKey: String?
    /// Its agent's row, when the file has an agent the app knows.
    let agent: AppModel.FileAgentPlace?
    /// Where it leads, when it is a symbolic link or an alias (macs-22).
    let link: NavLink?
  }

  let filter: AgentFilter
  /// The harness opens levels (`AppModel.navLevelChannel`).
  let offersLevels: Bool
  /// All Files draws from levels (macs-12): maha's rows alone, every file among them.
  var usesLevels: Bool { offersLevels && filter == .allFiles }
  /// The levels held, by the opened row's key.
  let levels: [String: NavLevel]
  /// The window shows hidden files.
  let showsHidden: Bool
  /// The window lists idle agents under Active (003050).
  let showsIdle: Bool
  /// The rows under the macrospace's own.
  let top: [NavNode]
  private(set) var byKey: [String: NavNode] = [:]
  private(set) var parentKey: [String: String] = [:]
  /// The agent nodes' keys, in the tree's order.
  private var agentKeys: [String] = []
  /// Each microspace and directory node's microspace, with the microspace's key.
  private(set) var microspaceOf: [String: (id: MicroSpace.ID, key: String)] = [:]
  /// Each agent node's session row, by the node's key.
  private(set) var sessions: [String: Session.ID] = [:]
  /// The node that took each session row, by the row: the inverse of `sessions`.
  private var nodeOf: [Session.ID: String] = [:]
  /// The session rows an agent or terminal node took: the rest are the app's own.
  private(set) var claimed: Set<Session.ID> = []
  /// The list's frame (`AppModel.sidebarTree`) by key: maha's folders, microspaces and
  /// directories, with the directories of the app's own rows (`sidebarPlace`) it didn't send.
  private(set) var skeleton: [String: MacroSpaceTree.Node] = [:]
  /// Each frame row's parent's key.
  private var skeletonParent: [String: String] = [:]
  /// The file nodes, by key.
  private(set) var files: [String: File] = [:]
  /// The keys the tab lists.
  private(set) var listed: Set<String> = []
  /// The rows' viewers by file, worked out once per build (item 144653): `file` looks its
  /// own up, rather than sorting its microspace's every viewer.
  private let viewersByFile: [AppModel.ViewerFileKey: [ViewerSession]]

  init(
    model: AppModel, tree: NavTreeStore, microspaceKeys: [String: MicroSpace.ID],
    root: MacroSpaceTree.Node
  ) {
    filter = model.macroWindow.agentFilter
    offersLevels = model.navLevelChannel?.offersNavLevels ?? false
    showsHidden = model.macroWindow.showsHiddenFiles
    showsIdle = model.macroWindow.showsIdleAgents
    levels = tree.levels
    top = AppModel.navTop(tree)
    viewersByFile = model.sidebarViewersByFile()
    index(top, parent: nil, microspace: nil, model: model, keys: microspaceKeys)
    indexSkeleton(root, parent: nil)
    claimed = claimSessions(model: model)
    logUnclaimedRows(model: model, claimed: claimed)
    listed = listedKeys(model: model, tree: tree)
  }

  /// The rows directly under the row `key`: the top rows under the root's.
  func rows(under key: String) -> [NavNode] {
    key == MacroSpaceTree.rootKey ? top : (byKey[key]?.children ?? [])
  }

  /// An agent or terminal node's session row, while the tab lists the node.
  func sessionRow(_ row: NavNode) -> Session.ID? {
    guard row.kind == .agent || row.kind == .terminal, listed.contains(row.key) else { return nil }
    return sessions[row.key]
  }

  /// The shell and reminder nodes under the agent node that took the session row `id`, in
  /// maha's order: the order of the row's shell rows (`AppModel.shellRows`). Empty for a row
  /// no node took.
  func childOrder(of id: Session.ID) -> [NavNode] {
    nodeOf[id].flatMap { byKey[$0]?.children } ?? []
  }

  /// The node's container, built down through its folders, microspaces and directories (so a
  /// folder's attention marks see its microspaces); nil for a microspace the window doesn't
  /// list.
  func container(_ node: NavNode) -> MacroSpaceTree.Node? {
    let kind: MacroSpaceTree.Node.Kind
    switch node.kind {
    case .folder:
      kind = .folder
    case .microspace:
      guard let id = microspaceOf[node.key]?.id else { return nil }
      kind = .microspace(id)
    case .directory:
      guard let owner = microspaceOf[node.key],
        let workdir = AppModel.navWorkdir(node.key, under: owner.key)
      else { return nil }
      kind = .directory(owner.id, workdir: workdir)
    case .agent, .file, .shell, .reminder, .terminal:
      return nil
    }
    return MacroSpaceTree.Node(
      path: node.key, name: node.label, kind: kind, children: node.children.compactMap(container))
  }

  // MARK: Worked out once

  private func indexSkeleton(_ node: MacroSpaceTree.Node, parent: String?) {
    skeleton[node.path] = node
    if let parent { skeletonParent[node.path] = parent }
    for child in node.children { indexSkeleton(child, parent: node.path) }
  }

  private func index(
    _ nodes: [NavNode], parent: String?, microspace: (id: MicroSpace.ID, key: String)?,
    model: AppModel, keys: [String: MicroSpace.ID]
  ) {
    for node in nodes {
      byKey[node.key] = node
      if let parent { parentKey[node.key] = parent }
      var owner = microspace
      switch node.kind {
      case .microspace:
        owner = model.navMicrospaceID(node, keys: keys).map { (id: $0, key: node.key) }
        if let owner { microspaceOf[node.key] = owner }
      case .directory:
        if let owner { microspaceOf[node.key] = owner }
      case .file:
        if let owner {
          files[node.key] = file(node, in: owner, model: model)
        } else {
          files[node.key] = fileAbove(node, model: model)
        }
      case .agent:
        agentKeys.append(node.key)
      case .folder, .terminal, .shell, .reminder:
        break
      }
      index(node.children, parent: node.key, microspace: owner, model: model, keys: keys)
    }
  }

  private func file(
    _ node: NavNode, in owner: (id: MicroSpace.ID, key: String), model: AppModel
  ) -> File? {
    guard let path = node.path, !node.gone else { return nil }
    let name = (path as NSString).lastPathComponent
    let folder = WorkdirTree.key((path as NSString).deletingLastPathComponent)
    let key = SidebarFiles.childKey(owner.key, path)
    let root = model.store.microspace(owner.id)?.url
    let url = root?.appendingPathComponent(path)
    let viewers =
      viewersByFile[AppModel.ViewerFileKey(microspace: owner.id, folder: folder, name: name)] ?? []
    let agent =
      viewers.first.flatMap { model.fileAgentPlace(fileKey: key, viewer: $0) }
      ?? url.flatMap { model.fileAgentPlace(fileKey: key, microspaceID: owner.id, path: path, url: $0) }
    // A link never opens its own path (macs-22): what opens is its original, through
    // `openLinkOriginal`, so nothing reads through the link.
    let opensAsLink = node.link == nil
    return File(
      key: key, name: name, url: url,
      opens: root != nil && (model.offersViewers || model.offersEditors) && opensAsLink,
      viewers: viewers, agentKey: node.children.first { $0.kind == .agent }?.key, agent: agent,
      link: node.link)
  }

  /// A file node above the microspaces (a level of a folder): its `path` is from the
  /// macrospace's root. It opens nowhere, having no microspace; none in an anonymous window.
  private func fileAbove(_ node: NavNode, model: AppModel) -> File? {
    guard let path = node.path, !node.gone, model.anonymous == nil,
      let root = model.macrospace?.root
    else { return nil }
    return File(
      key: path, name: (path as NSString).lastPathComponent,
      url: root.appendingPathComponent(path), opens: false, viewers: [], agentKey: nil,
      agent: nil, link: node.link)
  }

  /// Matches each agent node to its session row, each row once, in the tree's order (so the
  /// same tree always gives the same match), by the identity rules (macs-1): the row whose
  /// harness session is the node's `session`, else the row whose package is the node's id
  /// (the package's path, as maha sends it). Never by a name the row goes by. A row with no
  /// package (an old-store agent) is taken by its conversation's id. Of two rows for one
  /// package (an ended row and a live one), the live one. Says which rows were taken.
  private func claimSessions(model: AppModel) -> Set<Session.ID> {
    var claimed = Set<Session.ID>()
    // Each microspace's lookups, made once per pass (115939): a node then costs lookups,
    // not a filter over the rows.
    var lookups: [MicroSpace.ID: RowLookups] = [:]
    for key in agentKeys {
      guard let node = byKey[key], let parent = parentKey[key], let id = owner(of: parent)
      else { continue }
      if lookups[id] == nil { lookups[id] = RowLookups(model: model, rows: model.store.sessions(in: id)) }
      let found = lookups[id]!
      var row = node.session.flatMap { found.bySession[$0] }.flatMap {
        claimed.contains($0.id) ? nil : $0
      }
      if row == nil, let nodeID = node.id {
        row = found.row(for: nodeID, notIn: claimed)
      }
      guard let row else {
        rowLog.debug("agent node \(key) has no row (session \(node.session ?? "none"))")
        continue
      }
      claimed.insert(row.id)
      sessions[key] = row.id
    }
    for (key, id) in sessions { nodeOf[id] = key }
    return claimed
  }

  /// One microspace's agent rows, indexed for `claimSessions`: each `WorkdirForm.normalise`
  /// is made once per row, not once per row per node (115939). A row is kept with its place
  /// in the store's order, which breaks a tie as the filters over the rows did.
  @MainActor
  struct RowLookups {
    typealias Place = (at: Int, row: Session)
    var bySession: [HarnessSessionID: Session] = [:]
    /// A row with a package, by the package as it is, and by its normal form.
    private var byPackage: [String: [Place]] = [:]
    private var byNormalPackage: [String: [Place]] = [:]
    /// A row with no package, by its conversation's id, and by that id's stamp.
    private var byConversation: [String: [Place]] = [:]
    private var byStamp: [String: [Place]] = [:]

    init(model: AppModel, rows all: [Session]) {
      for (at, row) in all.filter({ $0.kind == .microAgent }).enumerated() {
        if let session = model.harnessSessionID(of: row) { bySession[session] = row }
        let place = (at: at, row: row)
        if let package = row.package {
          byPackage[package, default: []].append(place)
          if let normal = WorkdirForm.normalise(package) {
            byNormalPackage[normal, default: []].append(place)
          }
        } else if let conversation = row.conversationID {
          byConversation[conversation, default: []].append(place)
          byStamp[Conversation.stamp(of: conversation), default: []].append(place)
        }
      }
    }

    /// The row of the agent node `nodeID`, never one in `claimed`: a package row by its
    /// package, or a row of the old store (no package) by its conversation's id, in one pool
    /// (a conversation's id can be a package's path); else a row with no package by its
    /// stamp (two ids can share one). Of several, the live one, else the first.
    func row(for nodeID: String, notIn claimed: Set<Session.ID>) -> Session? {
      var found = (byPackage[nodeID] ?? [])
      if let normal = WorkdirForm.normalise(nodeID) {
        let seen = Set(found.map(\.at))
        found += (byNormalPackage[normal] ?? []).filter { !seen.contains($0.at) }
      }
      // A row with a package is never in the conversation lookup, so the two don't overlap.
      found += byConversation[nodeID] ?? []
      found = found.filter { !claimed.contains($0.row.id) }
      if found.isEmpty {
        found = (byStamp[Conversation.stamp(of: nodeID)] ?? []).filter {
          !claimed.contains($0.row.id)
        }
      }
      let ordered = found.sorted { $0.at < $1.at }
      return (ordered.first { $0.row.state.isLive } ?? ordered.first)?.row
    }
  }

  /// The microspace a row is in: its own, or the nearest above it.
  private func owner(of key: String) -> MicroSpace.ID? {
    var key: String? = key
    while let current = key {
      if let owner = microspaceOf[current] { return owner.id }
      key = parentKey[current]
    }
    return nil
  }

  /// An agent row no node took waits for its node: it is listed nowhere, and not at the
  /// microspace's row either (macs-1, 142506). Says so at debug, once per build.
  private func logUnclaimedRows(model: AppModel, claimed: Set<Session.ID>) {
    for (key, owner) in microspaceOf where owner.key == key {
      for session in model.sidebarSessions(in: owner.id) where !claimed.contains(session.id) {
        rowLog.debug(
          "an agent row has no node, not drawn: session \(session.id), package \(session.package ?? "none")"
        )
      }
    }
  }

  /// scki's `listedKeys`, with the app's facts.
  private func listedKeys(model: AppModel, tree: NavTreeStore) -> Set<String> {
    let path = model.selectedPath
    let facts = NavFacts(
      agent: { [self] node in
        if let session = sessions[node.key].flatMap({ model.store.session($0) }) {
          let id = session.id
          var facts = model.sidebarFacts(session)
          facts.isSelected = facts.isSelected || path.contains(AnyHashable(id))
          return facts
        }
        let place = parentKey[node.key].flatMap { files[$0]?.agent }
        var facts = NavFacts.conversation(
          running: place.map(model.listsFileAgent) ?? false, asking: false, asleep: false,
          ended: false, activeElsewhere: false, hasMail: false,
          selected: place.map { path.contains(AnyHashable($0.id)) } ?? false)
        facts.hasReminders = model.hasReminders(
          stamp: place?.viewer.flatMap(model.reminderStamp(of:)))
        return facts
      },
      isSelected: { [self] node in isSelected(node, path: path) },
      isHidden: { [self] node in usesLevels && node.hidden },
      isWaitingOnYou: { [self] node in
        // A shell is red itself (135300); a worker or reminder is not drawn red here.
        guard node.kind == .shell, let name = node.shell,
          let owner = parentKey[node.key].flatMap({ sessions[$0] })
        else { return false }
        return model.shells(of: owner)?.shell(name)?.workerStatus.waitingOnYou ?? false
      })
    var keys = tree.listedKeys(filter, facts: facts, showsHidden: usesLevels ? showsHidden : true,
      showsIdle: showsIdle)
    guard usesLevels else { return keys }
    // Every folder and file a level holds lists, an empty folder too (scki lists a folder
    // by what it holds); a hidden one only while the window shows them.
    for node in tree.joined().flatMap(\.descendants) where !node.hidden || showsHidden {
      switch node.kind {
      case .folder, .microspace, .directory, .file: keys.insert(node.key)
      case .agent, .shell, .reminder, .terminal: break
      }
    }
    return keys
  }

  private func isSelected(_ node: NavNode, path: Set<AnyHashable>) -> Bool {
    switch node.kind {
    case .folder, .microspace, .directory:
      return path.contains(AnyHashable(node.key))
    case .agent:
      return sessions[node.key].map { path.contains(AnyHashable($0)) } ?? false
    case .file:
      guard let file = files[node.key] else { return false }
      return path.contains(AnyHashable(file.key))
        || file.viewers.contains { path.contains(AnyHashable($0.id)) }
    case .shell:
      guard let name = node.shell, let owner = parentKey[node.key].flatMap({ sessions[$0] })
      else { return false }
      return path.contains(AnyHashable(ShellPlace(owner: owner, name: name)))
    case .reminder, .terminal:
      // A terminal's selection comes with its agent facts (`listedKeys`).
      return false
    }
  }
}

/// A build's reading of the tree, made on first use: a class, so every copy of the build
/// shares it.
@MainActor
final class SidebarNavBox {
  private var nav: SidebarNav?

  func nav(
    of model: AppModel, microspaceKeys: [String: MicroSpace.ID], root: MacroSpaceTree.Node
  ) -> SidebarNav {
    if let nav { return nav }
    let made = SidebarNav(
      model: model, tree: model.currentNavTree, microspaceKeys: microspaceKeys, root: root)
    nav = made
    return made
  }
}
