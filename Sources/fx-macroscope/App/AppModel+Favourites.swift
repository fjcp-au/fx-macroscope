import Foundation
import MacsModel
import MacsSharedCore

/// The sidebar's Favourites (the human, 22 Nov, backlog `20261118003031`): a section at the top,
/// under Reports and above the macrospace's root, listing the favourite folders and files
/// inside this window's macrospace; a click shows the folder's or file's own row in the
/// tree (its rows above opened, the Files tab when the tab doesn't list it) and selects it.
/// Added and removed from a folder's, a directory's, a microspace's or a file's menu
/// (items 084230, 091433), and removed from the favourite's own.
extension AppModel {
  /// One favourite of this window: its tree key, its name and its folder or file.
  struct Favourite: Equatable {
    let key: String
    let name: String
    let url: URL
    /// The folder or file is there now; a missing one (deleted, renamed, on a disk not
    /// mounted) keeps its row, dimmed, so it can come back or be removed.
    var exists = true
    /// A folder, not a file (items 084230, 091433); a missing one is taken for a folder
    /// unless its name has an extension.
    var isFolder = true
    /// The folder is one of the window's microspaces: its row shows the cube (003115).
    var isMicrospace = false
  }

  /// The favourites inside this window's macrospace, in the order added; the rest belong
  /// to other windows.
  var windowFavourites: [Favourite] {
    let microspaces = Set(store.microspaces.compactMap { $0.url.map(FavouriteFolders.path) })
    return favourites.paths.compactMap { path in
      var isDirectory: ObjCBool = false
      let exists = FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
      let isFolder = exists ? isDirectory.boolValue : (path as NSString).pathExtension.isEmpty
      let url = URL(fileURLWithPath: path, isDirectory: isFolder)
      guard let key = fileKey(for: url), key != MacroSpaceTree.rootKey else { return nil }
      return Favourite(
        key: key, name: url.lastPathComponent, url: url, exists: exists, isFolder: isFolder,
        isMicrospace: isFolder && microspaces.contains(FavouriteFolders.path(url)))
    }
  }

  /// The Favourites header's row id; each favourite's is `favouriteRowID(key)`, apart
  /// from its tree row's key, so the two never share a selection.
  static let favouritesRowID = "favourites"
  static func favouriteRowID(_ key: String) -> String { "favourite:" + key }

  /// The folder or file a row's Add to Favourites pins: a folder's, a microspace's, a
  /// directory's, a file's or an open file's (items 084230, 091433), on this Mac; nil for
  /// any other row, and for a file outside this window's macrospace (an open file can be),
  /// whose favourite would never be listed.
  func favouriteURL(for kind: SidebarItem.Kind) -> URL? {
    switch kind {
    case .folder(let node), .directory(let node), .microspace(_, let node):
      node.path == MacroSpaceTree.rootKey ? nil : sidebarURL(of: node)
    case .file(let file): inWindow(file.url)
    case .viewer(let id): viewer(id)?.fileURL.flatMap(inWindow)
    default: nil
    }
  }

  /// `url` when it is in this window's macrospace (it has a tree key), else nil.
  private func inWindow(_ url: URL) -> URL? { fileKey(for: url) == nil ? nil : url }

  func toggleFavourite(_ url: URL) { toggleFavourite(entry: FavouriteFolders.entry(url)) }

  func toggleFavourite(entry: String) {
    if favourites.contains(entry) { favourites.remove(entry) } else { favourites.add(entry) }
  }

  // MARK: Column 0's rows (macs-3)

  /// One row of column 0: its entry and what it shows.
  struct FavouriteRow: Equatable {
    enum Kind: Equatable {
      case place(GoPlace)
      case folder(Favourite)
      /// An agent, by its microspace and stamp; `session` is nil while it isn't listed
      /// (archived, or not loaded yet), and the row is dimmed.
      case agent(name: String, session: Session.ID?)
    }
    let entry: String
    let kind: Kind
    /// The label the favourite shows instead of its target's name (104209); nil for none.
    var label: String?

    /// The icon a row shows (fx-agents-arch's navigation rows design, item 003115): the
    /// navigation's, still.
    enum Icon: Equatable {
      /// The agent's sparkle in the idle tone, never spinning (`FavouritesColumnView.agentLook`).
      case agent
      /// The cube, as the tree draws a microspace.
      case microspace
      /// Finder's icon for the folder or file, as the tree draws it.
      case finder(URL, isFolder: Bool)
    }

    /// The row's icon; nil for a place, which keeps its own symbol.
    var icon: Icon? {
      switch kind {
      case .place: nil
      case .agent: .agent
      case .folder(let favourite):
        favourite.isMicrospace ? .microspace : .finder(favourite.url, isFolder: favourite.isFolder)
      }
    }
  }

  /// Column 0's rows, in your order: the places this window has, the folders inside its
  /// macrospace, and its microspaces' agents; the rest belong to other windows.
  var windowFavouriteRows: [FavouriteRow] {
    favourites.entries.compactMap(favouriteRow)
  }

  private func favouriteRow(_ entry: String) -> FavouriteRow? {
    if let name = FavouriteFolders.place(of: entry) {
      guard let place = GoPlace.allCases.first(where: { $0.favouriteName == name }), canGo(place)
      else { return nil }
      return FavouriteRow(entry: entry, kind: .place(place), label: favourites.label(for: entry))
    }
    if let agent = FavouriteFolders.agent(of: entry) {
      guard let microspace = store.microspaces.first(where: {
          $0.url.map(FavouriteFolders.path) == agent.microspace
        })
      else { return nil }
      let session = store.sessions(in: microspace.id).first { $0.stamp == agent.stamp }
      return FavouriteRow(
        entry: entry, kind: .agent(name: session?.title ?? agent.stamp, session: session?.id),
        label: favourites.label(for: entry))
    }
    return windowFavourites.first { FavouriteFolders.entry($0.url) == entry }
      .map { FavouriteRow(entry: entry, kind: .folder($0), label: favourites.label(for: entry)) }
  }

  /// What a row's Add to Favourites pins: the macrospace, a folder, a microspace, a file, an
  /// agent, Macromail, the Pacer, the Audit trail, Providers, MCP Servers, Location or
  /// Resuming (item 124253, tour finding 103, items 084230 and 091433); nil for any other row.
  func favouriteEntry(for kind: SidebarItem.Kind) -> String? {
    switch kind {
    case .folder, .directory, .microspace, .file, .viewer:
      favouriteURL(for: kind).map(FavouriteFolders.entry)
    case .root: GoPlace.macrospace.favouriteEntry
    case .macromail: GoPlace.macromail.favouriteEntry
    case .pacer: GoPlace.pacer.favouriteEntry
    case .audit: GoPlace.audit.favouriteEntry
    case .providers: GoPlace.providers.favouriteEntry
    case .mcpServers: GoPlace.mcpServers.favouriteEntry
    case .location: GoPlace.location.favouriteEntry
    case .defaultProvider: GoPlace.defaultProvider.favouriteEntry
    case .resuming: GoPlace.resuming.favouriteEntry
    case .session(let id): agentFavouriteEntry(id)
    default: nil
    }
  }

  /// An agent's entry: its microspace's folder and its stamp; nil without a stamp.
  func agentFavouriteEntry(_ id: Session.ID) -> String? {
    guard let session = store.session(id), let stamp = session.stamp,
      let url = store.microspace(session.microspaceID)?.url
    else { return nil }
    return FavouriteFolders.entry(agentIn: url, stamp: stamp)
  }

  /// What File › Add to Favourites pins: the place whose pane shows, else the selected row,
  /// else the root (the macrospace, or its folder).
  var selectedFavouriteEntry: String? {
    if let place = shownGoPlace { return place.favouriteEntry }
    if let item = selectedSidebarItem { return favouriteEntry(for: item.kind) }
    let root = shownListRoot
    if root == MacroSpaceTree.rootKey { return GoPlace.macrospace.favouriteEntry }
    return sidebarURL(of: listRootNode(build: SidebarBuild(model: self))).map(FavouriteFolders.entry)
  }

  /// The menus' title for an entry: Add, or Remove once it is one.
  func favouriteTitle(_ entry: String) -> String {
    favourites.contains(entry) ? NavbarView.removeFavouriteTitle : NavbarView.addFavouriteTitle
  }

  /// A click on a row of column 0 does what a click on its item in column 1 does (tour
  /// finding 51): the macrospace becomes the root and its row is selected; a place shows
  /// its pane; a folder's or file's row is revealed and selected, the macrospace becoming the
  /// root first when it isn't under the root; an agent is selected, its microspace
  /// becoming the root first when it isn't under the root.
  func chooseFavourite(_ row: FavouriteRow) {
    switch row.kind {
    case .place(.macrospace):
      goTo(.macrospace)
      selectSidebarRow(AnyHashable(MacroSpaceTree.rootKey))
    case .place(let place): goTo(place)
    case .folder(let favourite):
      guard favourite.exists else { return }
      if !Self.isKey(favourite.key, atOrUnder: shownListRoot) { setListRoot(MacroSpaceTree.rootKey) }
      // A file's filter is chosen before its row is selected: a selected row lists at any
      // level, so selecting first would hide that the filter hides it.
      if favourite.isFolder { revealFavourite(favourite.key) } else { openFavouriteFile(favourite) }
    case .agent(_, let id):
      guard let id, let session = store.session(id) else { return }
      if let key = microspaceKey(session.microspaceID),
        !Self.isKey(rowKey(of: session, in: key), atOrUnder: shownListRoot)
      {
        setListRoot(key)
      }
      select(id)
    }
  }

  /// A drag in column 0: the rows at `source` go before the row at `destination` (past the
  /// last, to the end).
  func moveFavourites(_ source: IndexSet, to destination: Int) {
    let rows = windowFavouriteRows
    let moved = source.filter(rows.indices.contains).map { rows[$0].entry }
    let target = destination < rows.count ? rows[destination].entry : nil
    favourites.move(moved, before: target)
  }

  /// Shows the favourite's own row: opens the rows above it, turns Show Hidden Files on
  /// when the row is a hidden one under All Files (macs-8), and selects
  /// it. The other levels stay (items 042437, 034051): the favourite becomes the selected
  /// row, so it shows. It is selected as a click on its row does, leaving no agent selected
  /// (bug 032702).
  func revealFavourite(_ key: String) {
    setExpanded(Self.keysAbove(key), true)
    if macroWindow.agentFilter == .allFiles, !sidebarItems.contains(where: { $0.id == AnyHashable(key) }) {
      setShowsHiddenFiles(true)
    }
    revealTreeRow(key)
  }

  /// A favourited file's click (item 141211): its row is made listed, by the least filter
  /// that lists it (so no stand-in parent is drawn selected), then the file opens in the
  /// content area as a double-click on its row opens it.
  func openFavouriteFile(_ favourite: Favourite) {
    func listed() -> Bool { sidebarItems.contains { $0.id == AnyHashable(favourite.key) } }
    setExpanded(Self.keysAbove(favourite.key), true)
    if !listed() {
      // Narrowest to widest; Attention and Selected are not on this way (Attention lists no
      // file), so from either the widening starts at Active.
      let order: [AgentFilter] = [.active, .all, .allFiles]
      let next = order.firstIndex(of: macroWindow.agentFilter).map { $0 + 1 } ?? 0
      for filter in order[next...] {
        setAgentFilter(filter)
        if filter == .allFiles, !listed() { setShowsHiddenFiles(true) }
        if listed() { break }
      }
      if !listed() { setShowsHiddenFiles(true) }
    }
    revealTreeRow(favourite.key)
    openLinkedFile(favourite.url, other: false)
  }

  /// The tree keys of the rows above `key`'s: the root, then each folder on the way
  /// (`a`, `a/b` for `a/b/c`; an anonymous window's absolute keys likewise).
  static func keysAbove(_ key: String) -> Set<String> {
    var keys: Set<String> = [MacroSpaceTree.rootKey]
    var path = (key as NSString).deletingLastPathComponent
    while !path.isEmpty, path != "/" {
      keys.insert(path)
      path = (path as NSString).deletingLastPathComponent
    }
    return keys
  }
}
