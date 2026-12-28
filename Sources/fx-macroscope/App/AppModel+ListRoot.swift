import FXLog
import Foundation
import MacsModel
import MacsSharedCore

private let log = FXLog.Logger(category: "navigation")

/// The list's root (macs-3, fx-agents-arch's Finder look design): column 1 lists one
/// folder or microspace at a time, as Finder's list view does.
///
/// - **Kept** in the window's `listRoot` (`MacroWindow`), a `MacroSpaceTree` key, saved with the sidebar's state; the
///   macrospace (`.`) at first.
/// - **Set** by ⌘↓ or a double-click on a folder or microspace, the path bar's parents, and
///   a favourite (`setListRoot`); each is a place, so ⌘[ and ⌘] go back across roots.
/// - **A root that's gone** (its folder deleted, or not in the tree any more) shows its
///   nearest folder that is, else the macrospace; the saved key stays, so it comes back.
/// - **The root's own row** heads the root's rows at every root but the macrospace (tour
///   finding 54), and the window's title is the root's path (finding 53; fx-agents-arch's
///   folder-root design).
/// - **The shared rows** come first at every root (backlog 20261130124538 at the macrospace,
///   as its peers; item 20261130125622 at a folder root), so the Pacer, the Audit trail,
///   Providers and Location are always at the top of column 1.
extension AppModel {
  /// The rows column 1 lists: the rows every macrospace shares at depth 0 (backlog
  /// 20261130124538; at every root, item 20261130125622), then the root's own row at depth
  /// 0, its tree under it. At the macrospace, the macrospace's row (backlog
  /// 20261129233505), with its own rows, the folders and the scratch window's Notes under
  /// it; below the macrospace, the folder's or microspace's row, built as the tree builds
  /// it, with only its own rows under it.
  var listItems: [SidebarItem] { listItems(build: SidebarBuild(model: self)) }

  /// The rows from a build already made: column 1's refresh makes one for its rows and its
  /// path bar.
  func listItems(build: SidebarBuild) -> [SidebarItem] {
    Self.uniqueRows(rootListItems(build: build))
  }

  /// Each row once (item 131631): a selection is a set of ids, so two rows sharing one would
  /// select together, and an action on the selection would reach a row never clicked. A later
  /// row whose id is listed already goes, with the rows under it, and the log says so: a
  /// repeat is a bug upstream, so it shows rather than a row going missing.
  static func uniqueRows(_ items: [SidebarItem]) -> [SidebarItem] {
    var seen = Set<AnyHashable>()
    var dropping: Int?
    var rows: [SidebarItem] = []
    for item in items {
      if let depth = dropping, item.depth > depth { continue }
      dropping = nil
      guard seen.insert(item.id).inserted else {
        log.error("navigation: dropped a repeated row \(String(describing: item.id.base))")
        dropping = item.depth
        continue
      }
      rows.append(item)
    }
    return rows
  }

  private func rootListItems(build: SidebarBuild) -> [SidebarItem] {
    guard hasMacroSpace else { return [] }
    let root = listRootNode(build: build)
    // Each Services group lists last at its level (item 230657).
    let shared = sharedRows(depth: 0, build: build)
    guard root.path == MacroSpaceTree.rootKey else {
      guard let item = containerItem(root, depth: 0, hidden: false, build: build) else {
        return Self.servicesLast(shared, after: treeRows(under: root, depth: 0, build: build))
      }
      guard item.isExpanded else { return Self.servicesLast(shared, after: [item]) }
      return Self.servicesLast(shared, after: [item] + treeRows(under: root, depth: 1, build: build))
    }
    let key = MacroSpaceTree.rootKey
    var items = [SidebarItem(kind: .root, depth: 0, id: key, isExpanded: build.isExpanded(key))]
    if build.isExpanded(key) {
      // The scratch window's Notes come after the folders; Macroservices after them.
      items += Self.servicesLast(
        macrospaceRows(depth: 1, build: build),
        after: treeRows(under: root, depth: 1, build: build) + scratchNoteItems(build: build))
    }
    return Self.servicesLast(shared, after: items)
  }

  /// A folder's, directory's or microspace's row, as the tree builds every one: its kind,
  /// open state and note. Nil for a microspace the store doesn't know.
  func containerItem(
    _ node: MacroSpaceTree.Node, depth: Int, hidden: Bool, build: SidebarBuild
  ) -> SidebarItem? {
    let item = SidebarItem(
      kind: Self.itemKind(node), depth: depth, id: node.path,
      isExpanded: build.isExpanded(node.path), isHidden: hidden, note: build.denied(node))
    if case .microspace(let id, _) = item.kind, store.microspace(id) == nil { return nil }
    return item
  }

  /// The rows every macrospace shares (backlog 20261130124538): at the top level at every
  /// root (item 20261130125622), beside the macrospace's row as its peers, since they are the
  /// suite's, not one macrospace's, listed after the rows beside them (`rootListItems`, item
  /// 230657). The top group, Omniservices, at `depth` (the services groups design), then,
  /// while it is open, the Pacer, the Audit trail, Providers and Location under it. Every one is always listed (tour findings 49 and 50: rows never come and go);
  /// one with nothing to show is drawn quietly (`listRowLook`). Under Selected, only those on
  /// the selected path (item 042437). None while the services are hidden (View › Show or
  /// Hide Services, item 133730).
  func sharedRows(depth: Int, build: SidebarBuild? = nil) -> [SidebarItem] {
    guard macroWindow.showsServices else { return [] }
    let group = servicesGroupItem(.top, depth: depth, build: build)
    guard group.isExpanded else { return listedOnSelectedPath([group]) }
    return listedOnSelectedPath([group] + serviceItems(.top, depth: depth + 1))
  }

  /// The macrospace's own rows (backlog 20261130124538): under its row, as its children,
  /// last among its folders (`rootListItems`, item 230657). Its Macroservices group
  /// at `depth` (the services groups design), then,
  /// while it is open, Macromail (or the note that an anonymous window's mail isn't moved)
  /// and Resuming under it; each always listed, as the shared rows are (but under Selected,
  /// only those on the selected path, item 042437). None while View › Navigation hides services
  /// (item 133730).
  func macrospaceRows(depth: Int, build: SidebarBuild? = nil) -> [SidebarItem] {
    guard macroWindow.showsServices else { return [] }
    let group = servicesGroupItem(.macrospace, depth: depth, build: build)
    guard group.isExpanded else { return listedOnSelectedPath([group]) }
    return listedOnSelectedPath([group] + serviceItems(.macrospace, depth: depth + 1))
  }

  /// The root column 1 shows: `listRoot`'s node, or its nearest that exists.
  func listRootNode(build: SidebarBuild) -> MacroSpaceTree.Node {
    var key = macroWindow.listRoot
    while key != MacroSpaceTree.rootKey {
      if let node = listNode(for: key, build: build) ?? skeletonNode(for: key) { return node }
      key = Self.parentKey(of: key)
    }
    return build.root
  }

  /// The key the root shows, after any fallback.
  var shownListRoot: String {
    // At the macrospace itself the walk up stops at once on the root: no build is needed (140642).
    if macroWindow.listRoot == MacroSpaceTree.rootKey { return MacroSpaceTree.rootKey }
    return listRootNode(build: SidebarBuild(model: self)).path
  }

  // MARK: The window's title

  /// The dash between a title's parts: a spaced em dash, as `macrospaceTitled` leads.
  static let titleSeparator = " \u{2014} "

  /// The window's title (111915): `macrospace — microspace — item`, the item being the
  /// selected agent's or file's name; no paths. A second window with the same title gets
  /// ` (2)` after it, a third ` (3)` (macs-21, 045031), so the Window menu tells them apart.
  var windowTitle: String {
    Self.numberedTitle(plainWindowTitle, number: windowNumber)
  }

  /// The title before any number. A part with no value is left out, with its dash.
  /// - An agent, its shell, or a file: macrospace, its microspace, its name.
  /// - Macromail, Audit, Pacer, Providers, Resuming, Locator, MCP: macrospace and the row's name (no microspace).
  /// - A microspace row: macrospace and microspace. A folder row, clicked, clears the agent: the macrospace alone; selected without a click (rename, new microspace) it leaves the agent shown.
  /// - Nothing selected, or a file conversation (orphan): the macrospace's name.
  var plainWindowTitle: String { plainTitle(of: macroWindow) }

  /// `plainWindowTitle` for any window, read from its own selection: a title never runs
  /// `within` another window (`windowNumber` asks every window on the macrospace).
  func plainTitle(of window: MacroWindow) -> String {
    var parts = [displayName]
    if window.isMacromailSelected {
      parts.append("Macromail")
    } else if window.isAuditSelected {
      parts.append("Audit")
    } else if window.isPacerSelected {
      parts.append("Pacer")
    } else if window.isProvidersSelected {
      parts.append("Providers")
    } else if window.isResumingSelected {
      parts.append(ResumingSidebarRow.title)
    } else if window.isLocationSelected {
      parts.append(LocationRow.title)
    } else if window.isMcpServersSelected {
      parts.append(McpServersRow.title)
    } else if window.isDefaultProviderSelected {
      parts.append(DefaultProviderRow.title)
    } else if window.selectedOrphan != nil {
      // The macrospace's name alone.
    } else if let key = window.selectedTreeKey,
      let microspace = store.microspaces.first(where: { microspaceKey(of: $0) == key })
    {
      // A microspace row, selected as the sidebar shows it: macrospace and microspace.
      parts.append(microspace.title)
    } else if let viewer = window.selectedViewerID.flatMap({ self.viewer($0) }).map({ self.frontViewer(of: $0) }) {
      parts += [store.microspace(viewer.microspaceID)?.title, viewer.name].compactMap { $0 }
    } else if let session = window.selection.id.flatMap(store.session) {
      let name = session.title
      parts += [store.microspace(session.microspaceID)?.title, name.isEmpty ? Session.newAgentName : name]
        .compactMap { $0 }
    }
    return parts.filter { !$0.isEmpty }.joined(separator: Self.titleSeparator)
  }

  /// The active window's number among the macrospace's windows with the same title, in the
  /// order they opened: 1 for the first (or for one not in the list).
  var windowNumber: Int {
    let window = macroWindow
    let mine = plainTitle(of: window)
    let same = macroWindows.filter { $0 === window || plainTitle(of: $0) == mine }
    return (same.firstIndex { $0 === window } ?? 0) + 1
  }

  /// The title as is for the first window on a root; ` (2)`, ` (3)` after it for the others.
  static func numberedTitle(_ title: String, number: Int) -> String {
    number > 1 ? "\(title) (\(number))" : title
  }

  /// The node `key` names in the tab's tree, walked from the root through the containers
  /// it lists; nil when the tab doesn't list it.
  func listNode(for key: String, build: SidebarBuild) -> MacroSpaceTree.Node? {
    var node = build.root
    while node.path != key {
      let next = sidebarChildren(of: node, build: build).lazy.compactMap {
        child -> MacroSpaceTree.Node? in
        guard case .container(let candidate, _) = child, Self.isKey(key, atOrUnder: candidate.path)
        else { return nil }
        return candidate
      }.first
      guard let next else { return nil }
      node = next
    }
    return node
  }

  /// The folder or microspace `key` names in the whole tree, listed or not: a root the
  /// filter has emptied stays the root, with nothing under it.
  func skeletonNode(for key: String) -> MacroSpaceTree.Node? {
    var nodes = sidebarTree
    while let node = nodes.first(where: { Self.isKey(key, atOrUnder: $0.path) }) {
      if node.path == key { return node }
      nodes = node.children
    }
    return nil
  }

  /// `key` is `base` or below it.
  static func isKey(_ key: String, atOrUnder base: String) -> Bool {
    base == MacroSpaceTree.rootKey || key == base
      || key.hasPrefix(base.hasSuffix("/") ? base : base + "/")
  }

  /// The key of the folder holding `key`'s: the macrospace's for a top folder, and for an
  /// anonymous macrospace's folder (an absolute path).
  static func parentKey(of key: String) -> String {
    guard key != MacroSpaceTree.rootKey else { return key }
    let parent = (key as NSString).deletingLastPathComponent
    if parent.isEmpty || parent == "/" || parent == key { return MacroSpaceTree.rootKey }
    return parent
  }

  // MARK: Changing the root

  /// Makes `key` the root, as a visit: back returns to the root before it, with the place
  /// shown then. The selection stays where it is.
  func setListRoot(_ key: String) {
    let window = macroWindow
    guard key != window.listRoot else { return }
    // Only when nothing records where we are now (a fresh window): every recorded stop
    // carries its root already.
    if window.places.current?.root != window.listRoot {
      window.places.visit(Stop(currentPlace, root: window.listRoot))
    }
    applyListRoot(key)
    window.places.visit(Stop(currentPlace, root: key))
    syncPlaceNav()
  }

  /// Sets the root and saves it, recording nothing (a back or forward, a window's restore).
  /// The root's own row opens, so its rows show under it.
  func applyListRoot(_ key: String) {
    guard key != macroWindow.listRoot else { return }
    macroWindow.listRoot = key
    if key != MacroSpaceTree.rootKey { setExpanded(key, true) }
    saveSidebarState()
  }

  /// File › Open (⌘↓) and a double-click on a row: a folder or microspace becomes the root,
  /// a file opens, an agent is selected (the list takes it to its composer). False for a row that does
  /// nothing, the root's own row among them (the design's D3): it is the root already, and
  /// at a fallback root a visit would overwrite the saved key. A link opens its original
  /// (macs-22).
  @discardableResult
  func openListRow(_ item: SidebarItem) -> Bool {
    if case .file(let file) = item.kind, let link = file.link { return openLinkOriginal(link) }
    guard canOpenListRow(item) else { return false }
    switch item.kind {
    case .folder(let node), .directory(let node), .microspace(_, let node):
      setListRoot(node.path)
    case .file(let file):
      openSidebarFile(file, other: false)
    case .session(let id):
      select(id, fronting: true)
    case .viewer(let id):
      selectViewer(id, keepingTab: true)
    case .fileAgent(let place):
      clickFileAgentRow(place.id)
    case .shell(let shell):
      selectShell(shell)
    case .orphan(let orphan):
      selectOrphan(orphan)
    case .process(let place):
      return openProcessLog(place, byClick: true)
    default:
      return false
    }
    return true
  }

  /// Whether `openListRow` does something with the row (File › Open's enablement).
  func canOpenListRow(_ item: SidebarItem) -> Bool {
    switch item.kind {
    case .folder(let node), .directory(let node), .microspace(_, let node):
      node.path != shownListRoot
    case .file(let file):
      file.link.map(canOpenLinkOriginal) ?? file.opens
    case .session, .viewer, .fileAgent, .shell, .orphan:
      true
    case .process(let place):
      declaredProcess(place).map { !$0.log.isEmpty } ?? false
    default:
      false
    }
  }

  // MARK: Needs you, outside the root

  /// How many agents outside the root need the human, by the red-icon rule (`AgentStatus.waitingOnYou`;
  /// mail alone doesn't count): the macrospace's favourite shows the count, so nothing goes
  /// unseen. Zero at the macrospace.
  var needsYouOutsideRoot: Int {
    needingYou(under: MacroSpaceTree.rootKey, outside: shownListRoot).count
  }

  /// The most urgent state of those agents, for the dot beside the count; nil when none.
  var needsYouOutsideRootKind: SessionStatusKind? {
    Self.mostUrgentKind(needingYou(under: MacroSpaceTree.rootKey, outside: shownListRoot))
  }

  /// The most urgent state of `sessions`, as their rows' dots show it; nil for none.
  static func mostUrgentKind(_ sessions: [Session]) -> SessionStatusKind? {
    SessionStatusKind.mostUrgent(
      sessions.flatMap { session -> [SessionStatusKind?] in
        // An open ask is a mark beside the status, and reads as waiting on you.
        let open: SessionStatusKind? = session.needsAttention ? .waiting : nil
        return [SessionRowPresentation.kind(session.status), open]
      })
  }

  /// The agents under `base` but outside `root` that need the human: the macrospace's favourite
  /// counts them under the macrospace, and each path bar name above the root under itself.
  /// An agent is placed where its row is (`sidebarPlace`), so a root
  /// inside a microspace holds only the agents whose rows are under it. None when the root
  /// is the macrospace.
  func needingYou(under base: String, outside root: String) -> [Session] {
    guard root != MacroSpaceTree.rootKey else { return [] }
    return store.microspaces.flatMap { microspace -> [Session] in
      let key = microspaceKey(microspace.id)
      return store.sessions(in: microspace.id).filter { session in
        if let key {
          let row = rowKey(of: session, in: key)
          if Self.isKey(row, atOrUnder: root) || !Self.isKey(row, atOrUnder: base) { return false }
        } else if base != MacroSpaceTree.rootKey {
          return false
        }
        // The red-icon rule, as the Attention filter lists (135300): mail alone no longer counts.
        return session.agentState.waitingOnYou
      }
    }
  }

  /// The tree key of the folder a session's row sits in: its microspace's, or a folder in it.
  func rowKey(of session: Session, in microspaceKey: String) -> String {
    guard let folder = sidebarPlace(session) else { return microspaceKey }
    return microspaceKey + "/" + folder
  }
}
