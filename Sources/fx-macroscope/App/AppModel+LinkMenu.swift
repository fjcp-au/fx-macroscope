import AppKit
import EditorCore
import Foundation
import MacsModel
import MacsShared

/// A link's right-click menu is its row's (021502; fx-agents-arch's
/// `2026-12-02-navigation-rows-design.md`, "A link's menu is its row's").
///
/// - **A link finds its row:** a file with a file agent open on it, the viewer's row; any
///   other file, its file row; a folder, its folder, directory, microspace or root row.
/// - **The menu:** that row's plan for the row alone, without Rename…, then the Link group.
/// - **A link with no row:** a web or mail address has Open Link; a file that exists
///   outside the window, Show in Finder, and Open With ▸ only for a document
///   (`LinkPolicy`, 205003); any other scheme, Copy Link alone.
extension AppModel {
  /// The row a link to `url` stands for, built whatever the filter tab shows; nil for a
  /// missing file, a web address, or a place outside the window.
  func linkRow(for url: URL) -> SidebarItem? {
    guard url.isFileURL else { return nil }
    let url = url.standardizedFileURL
    var isFolder: ObjCBool = false
    guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder),
      let key = fileKey(for: url)
    else { return nil }
    if isFolder.boolValue {
      if key == MacroSpaceTree.rootKey { return SidebarItem(kind: .root, depth: 0, id: key) }
      guard
        let node = listNode(for: key, build: SidebarBuild(model: self)) ?? skeletonNode(for: key)
          ?? directoryNode(for: key)
      else { return nil }
      return SidebarItem(kind: Self.itemKind(node), depth: 0, id: key)
    }
    let place = viewerPlace(of: url)
    if let place,
      let viewer = rowViewers.first(where: { $0.microspaceID == place.microspace && $0.path == place.path })
    {
      return SidebarItem(kind: .viewer(viewer.id), depth: 0, id: viewer.id)
    }
    let file = SidebarFile(
      key: key, name: url.lastPathComponent, url: url,
      opens: place != nil && (offersViewers || offersEditors),
      conversation: place.flatMap { fileConversation(path: $0.path, in: $0.microspace)?.id })
    return SidebarItem(kind: .file(file), depth: 0, id: key)
  }

  /// A folder inside a microspace that the tab doesn't list (the Active tab lists only
  /// those a session works in): its directory node, from the microspace holding it.
  func directoryNode(for key: String) -> MacroSpaceTree.Node? {
    var nodes = sidebarTree
    var holder: MacroSpaceTree.Node?
    while let node = nodes.first(where: { Self.isKey(key, atOrUnder: $0.path) }) {
      holder = node
      nodes = node.children
    }
    guard let holder, case .microspace(let id) = holder.kind, key != holder.path else { return nil }
    let prefix = holder.path == MacroSpaceTree.rootKey ? "" : holder.path + "/"
    guard key.hasPrefix(prefix) else { return nil }
    let workdir = String(key.dropFirst(prefix.count))
    return MacroSpaceTree.Node(
      path: key, name: (key as NSString).lastPathComponent, kind: .directory(id, workdir: workdir))
  }

  /// A link's menu, in groups: its row's plan (`line` is where Open in Content Panel opens the file), or
  /// the design's menu for a link with no row; then the Link group, whose Copy Link
  /// copies `copyText`. The clicks that do the same as its items show in the link's hover
  /// pop-up (085434), not in the menu. `url` is the file or address the link leads to; nil for an anchor
  /// or anything else that leads nowhere.
  func linkMenuPlan(to url: URL?, line: EditorPlace? = nil, copyText: String) -> [[RowMenuEntry]] {
    var plan: [[RowMenuEntry]] = []
    var link: [RowMenuEntry] = []
    if let url, url.isFileURL {
      if let row = linkRow(for: url) {
        plan = rowMenuPlan(for: [target(of: row)], row: row, canRename: false, line: line)
      } else if FileManager.default.fileExists(atPath: url.path) {
        var group: [RowMenuEntry] = []
        if case .defaultApp = LinkPolicy.action(for: url) {
          group.append(
            RowMenuEntry(command: .openWith, title: Self.openWithTitle, run: .submenu(openWithGroups(for: [url]))))
        }
        group.append(RowMenuEntry(command: .showInFinder, title: RevealItems.showInFinderTitle, run: .url(url)))
        plan = [group]
      }
    } else if let url, let scheme = url.scheme?.lowercased(), LinkPolicy.webSchemes.contains(scheme) {
      link.append(RowMenuEntry(command: .openLink, title: "Open Link", run: .url(url)))
    }
    link.append(RowMenuEntry(command: .copyLink, title: "Copy Link", run: .copy(copyText)))
    return plan + [link]
  }

  /// A viewer's document link's menu (`LinkMenu`): a `file:` URL's or a path relative to
  /// the document's (Copy Link copies the file's path), a web or mail address's, or Copy
  /// Link alone, the link as written.
  func viewerLinkMenuPlan(_ url: URL, from viewer: ViewerSession) -> [[RowMenuEntry]] {
    let link = url.absoluteString
    if url.isFileURL {
      return linkMenuPlan(to: url.standardizedFileURL, copyText: url.path)
    }
    if url.scheme != nil, !link.hasPrefix(WikiLink.scheme) {
      return linkMenuPlan(to: url, copyText: link)
    }
    if let file = viewerLinkFile(link, from: viewer) {
      return linkMenuPlan(to: file, copyText: file.path)
    }
    return linkMenuPlan(to: nil, copyText: link)
  }

  /// Puts `text` on the general pasteboard, in place of what was there.
  static func copyToPasteboard(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
  }

  /// The file a viewer's document link leads to, on this Mac: a path relative to the
  /// document (its `#fragment` dropped); nil for a web address, an anchor, or a viewer of a
  /// remote microspace.
  func viewerLinkFile(_ link: String, from viewer: ViewerSession) -> URL? {
    if let wiki = wikiTarget(link, from: viewer) {
      guard case .path(let path) = wiki else { return nil }
      return wikiFileURL(path, from: viewer)
    }
    guard !link.hasPrefix("#"), URL(string: link)?.scheme == nil, let file = viewer.fileURL
    else { return nil }
    let bare = link.split(separator: "#", omittingEmptySubsequences: false).first.map(String.init)
    guard let relative = (bare ?? link).removingPercentEncoding, !relative.isEmpty else { return nil }
    return file.deletingLastPathComponent().appendingPathComponent(relative).standardizedFileURL
  }
}
