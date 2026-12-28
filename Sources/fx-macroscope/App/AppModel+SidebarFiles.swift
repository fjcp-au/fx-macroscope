import AppKit
import Foundation
import MacsSharedCore
import MacsModel
import MicroProtocol

/// The list's folders and files: their keys and folders on this Mac, the order of a
/// folder's rows, opening a file, and the stand-in for a selection the tab doesn't show.
/// The rows themselves are the harness's (`AppModel+NavTree`, `AppModel+NavLevels`; macs-13
/// dropped the app's own listing of the disk).
///
/// - **A click** on a file opens it in a viewer, whatever the file (macs-9), ⌥-click in an
///   editor (`openSidebarFile`); nothing here makes, renames, moves or deletes a file.
extension AppModel {
  // MARK: The folders behind the rows

  /// A container row's folder on this Mac; nil for a remote microspace's, and the
  /// anonymous macrospace's root, which has none.
  func sidebarURL(of node: MacroSpaceTree.Node) -> URL? {
    switch node.kind {
    case .folder:
      guard anonymous == nil, let root = macrospace?.root else { return nil }
      return node.path == MacroSpaceTree.rootKey ? root : root.appendingPathComponent(node.path)
    case .microspace(let id): return store.microspace(id)?.url
    case .directory(let id, let workdir):
      return store.microspace(id)?.url?.appendingPathComponent(workdir)
    }
  }

  /// A folder's or file's tree key: its path relative to the macrospace (`.` for the
  /// root), or, in the anonymous macrospace, its absolute path inside one of its
  /// microspaces. Nil outside them.
  func fileKey(for url: URL) -> String? {
    let path = SidebarFiles.path(url)
    if anonymous != nil {
      let inside = store.microspaces.contains { microspace in
        guard let base = microspace.url.map(SidebarFiles.path) else { return false }
        return path == base || path.hasPrefix(base + "/")
      }
      return inside ? path : nil
    }
    guard let root = macrospace.map({ SidebarFiles.path($0.root) }) else { return nil }
    if path == root { return MacroSpaceTree.rootKey }
    let prefix = root == "/" ? "/" : root + "/"
    return path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : nil
  }

  /// The keys of the rows above `key`, from its parent up to the root (in the anonymous
  /// macrospace, up to its microspace).
  func sidebarKeys(above key: String) -> [String] {
    guard key != MacroSpaceTree.rootKey else { return [] }
    var keys: [String] = []
    var current = key
    while true {
      let parent = (current as NSString).deletingLastPathComponent
      if parent.isEmpty || parent == "/" || parent == current { break }
      if anonymous != nil, !store.microspaces.contains(where: { microspace in
        guard let base = microspace.url.map(SidebarFiles.path) else { return false }
        return parent == base || parent.hasPrefix(base + "/")
      }) {
        break
      }
      keys.append(parent)
      current = parent
    }
    return keys + [MacroSpaceTree.rootKey]
  }

  /// A folder found on disk inside `parent`: a microspace when it's one of the window's,
  /// a microspace's subdirectory inside one, else a plain folder. Also the selected folder
  /// the harness's tree doesn't list (`navSelectedOnDisk`).
  func childNode(
    named name: String, in parent: MacroSpaceTree.Node, build: SidebarBuild
  ) -> MacroSpaceTree.Node {
    let key = SidebarFiles.childKey(parent.path, name)
    if let id = build.microspaceKeys[key] {
      return MacroSpaceTree.Node(path: key, name: name, kind: .microspace(id))
    }
    switch parent.kind {
    case .microspace(let id):
      return MacroSpaceTree.Node(path: key, name: name, kind: .directory(id, workdir: name))
    case .directory(let id, let workdir):
      return MacroSpaceTree.Node(
        path: key, name: name, kind: .directory(id, workdir: workdir + "/" + name))
    case .folder:
      return MacroSpaceTree.Node(path: key, name: name, kind: .folder)
    }
  }

  /// What orders a row among its siblings: the name it shows, its key there (a folder's or
  /// file's name on disk), and whether it is the shared scratch microspace.
  typealias RowOrderKey = (name: String, key: String, shared: Bool)

  /// One row comes before another under the same folder, as the rows read: the shared
  /// scratch microspace last, the rest in Finder's natural order by the name each row
  /// shows, then by key. Used by `firstMicrospace(under:)`.
  static func listsBefore(_ a: RowOrderKey, _ b: RowOrderKey) -> Bool {
    if a.shared != b.shared { return b.shared }
    return a.name == b.name ? a.key < b.key : naturalOrder(a.name, b.name)
  }

  /// The node is the shared scratch microspace's.
  func isSharedScratch(_ node: MacroSpaceTree.Node) -> Bool {
    if case .microspace(let id) = node.kind { store.microspace(id)?.isSharedScratch == true } else { false }
  }

  /// The key of the first microspace under the group folder `key`, in the rows' order
  /// (item 043404): depth first through the list's frame (`sidebarTree`), each
  /// folder's children ordered by `listsBefore`.
  /// Nil when the folder holds no microspace.
  func firstMicrospace(under key: String) -> String? {
    func find(_ nodes: [MacroSpaceTree.Node]) -> MacroSpaceTree.Node? {
      for node in nodes {
        if node.path == key { return node }
        if key.hasPrefix(node.path + "/"), let found = find(node.children) { return found }
      }
      return nil
    }
    func first(in node: MacroSpaceTree.Node) -> String? {
      func order(_ child: MacroSpaceTree.Node) -> RowOrderKey {
        (child.name, child.folderName, isSharedScratch(child))
      }
      for child in node.children.sorted(by: { Self.listsBefore(order($0), order($1)) }) {
        switch child.kind {
        case .microspace: return child.path
        case .folder: if let path = first(in: child) { return path }
        case .directory: continue
        }
      }
      return nil
    }
    return find(sidebarTree).flatMap(first(in:))
  }

  /// Finder's order: natural, case-insensitive.
  static func naturalOrder(_ a: String, _ b: String) -> Bool {
    switch a.localizedStandardCompare(b) {
    case .orderedAscending: true
    case .orderedDescending: false
    case .orderedSame: a < b
    }
  }

  // MARK: Opening a file (arch, 13 Nov)

  /// A file's row was clicked: it opens in a viewer, whatever the file (macs-9); `other`
  /// (⌥-click) in an editor. Its row becomes the session's, selected.
  func openSidebarFile(_ file: SidebarFile, other: Bool) {
    guard file.opens else { return }
    openLinkedFile(file.url, other: other)
  }

  /// A viewer's row ⌥-clicked: the other kind on the same file (a viewer's editor, an
  /// editor's viewer).
  func openOtherKind(_ id: ViewerSession.ID) {
    // Of the side panel's session: the viewer when the file has one, so this is Edit,
    // which flips the panel to the editor (122511); the panel's editor flips back.
    guard let viewer = viewer(id).map({ frontSession(of: $0) }) else { return }
    switch viewer.kind {
    case .viewer: editViewer(viewer.id)
    case .editor: viewEditor(viewer.id)
    }
  }

  /// Why a file's row doesn't open on a click. None for a link, whose tooltip says where it
  /// leads (macs-22).
  func fileNote(_ file: SidebarFile) -> String? {
    guard !file.opens, file.link == nil else { return nil }
    if fileKey(for: file.url) == nil || viewerPlace(of: file.url) == nil {
      return "Only the files of a microspace open here"
    }
    return "This window's harness doesn't open files"
  }

  // MARK: A selection the tab doesn't show (the human, 13 Nov)

  /// The row standing in for the selection when the tab doesn't show it (a file without
  /// a session, in Active; a hidden file, in Files): its nearest row above, drawn with a
  /// solid outline (the drop target's). Nil when the selection's own row is there, or there's none.
  func sidebarStandIn(in items: [SidebarItem]) -> AnyHashable? {
    guard let selection = sidebarSelection, !items.contains(where: { $0.id == selection })
    else { return nil }
    for id in standInKeys(for: selection) {
      if let item = items.first(where: { $0.id == id }) { return item.id }
    }
    return nil
  }

  /// Where the selection is, deepest first, as row ids: its own key, then each row above
  /// it. A service's is its Services group, then the macrospace row (the old sidebar lists
  /// no top group, so the root stands in there); a group's the macrospace row for the
  /// macrospace's, none for the top one, which is always listed.
  func standInKeys(for selection: AnyHashable) -> [AnyHashable] {
    if let group = selection.base as? ServicesGroupID {
      return group.scope == .macrospace ? [AnyHashable(MacroSpaceTree.rootKey)] : []
    }
    if let scope = Self.servicesScope(of: selection) {
      let group = AnyHashable(ServicesGroupID(scope: scope))
      return [group, AnyHashable(MacroSpaceTree.rootKey)]
    }
    return treeStandInKeys(for: selection).map { AnyHashable($0) }
  }

  /// A tree row's, a viewer's or a session's: its own key, then each key above it.
  private func treeStandInKeys(for selection: AnyHashable) -> [String] {
    var key: String?
    if let tree = selection.base as? String {
      key = tree
    } else if let id = selection.base as? UUID {
      if let viewer = viewer(id), let base = microspaceKey(viewer.microspaceID) {
        key = base + "/" + viewer.path
      } else if let session = store.session(id), let base = microspaceKey(session.microspaceID) {
        key = sidebarPlace(session).map { base + "/" + $0 } ?? base
      }
    }
    guard let key else { return [MacroSpaceTree.rootKey] }
    return [key] + sidebarKeys(above: key)
  }
}

extension MacroSpaceTree.Node {
  /// The microspace the node is, or is in; nil for a folder.
  var microspaceID: MicroSpace.ID? {
    switch kind {
    case .microspace(let id), .directory(let id, _): id
    case .folder: nil
    }
  }
}

/// What one build of the sidebar's rows works out once: the rows open by default, the
/// frame, the window's microspaces by key, and the harness's tree.
@MainActor
struct SidebarBuild {
  let model: AppModel
  let openByDefault: Set<String>
  /// The root's node: its children are the list's frame (`sidebarTree`).
  let root: MacroSpaceTree.Node
  let microspaceKeys: [String: MicroSpace.ID]
  /// The harness's tree, read once, on first use (macs-10).
  private let navBox = SidebarNavBox()

  /// The harness's tree as this build reads it (`AppModel.currentNavTree`).
  var nav: SidebarNav { navBox.nav(of: model, microspaceKeys: microspaceKeys, root: root) }

  init(model: AppModel) {
    self.model = model
    WorkCounts.sidebarBuilds += 1
    openByDefault = model.sidebarOpenByDefault
    root = MacroSpaceTree.Node(
      path: MacroSpaceTree.rootKey, name: model.displayName, kind: .folder,
      children: model.sidebarTree)
    microspaceKeys = model.sidebarMicrospaceKeys
  }

  func isExpanded(_ key: String) -> Bool {
    model.isExpanded(key, openByDefault: openByDefault)
  }

  /// Why a container's row is greyed out: the reason maha's level gives (macs-12).
  func denied(_ node: MacroSpaceTree.Node) -> String? {
    nav.usesLevels ? nav.levels[node.path]?.denied : nil
  }
}
