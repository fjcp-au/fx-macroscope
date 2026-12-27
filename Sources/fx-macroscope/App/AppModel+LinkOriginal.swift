import AppKit
import Foundation
import MacroHarness
import MacsModel
import MacsSharedCore

// Links and aliases (macs-22, item 084229; fx-agents-arch's
// `docs/2026-12-05-link-arrow-design.md`): maha says which file rows are links, where each
// leads (`NavLink.to`) and its original's own row (`NavLink.key`); the app reads nothing
// outside the macrospace for them.
//
// - **The row:** the Finder's arrow on the original's icon, or on the generic one without a
//   key; the tooltip says where it leads (`linkLine`).
// - **A click:** with a key, the side panel shows what a click on the original's row shows;
//   without, the tooltip's line and Show in Finder (`linkPlaceholder`), never a viewer.
// - **A double-click** (and File › Open): with a key, what a double-click on the original's
//   row does (`linkOriginalItem`); without, nothing more than the click did.
// - **Show Original** (the row menu): reveals and selects the original's row
//   (`showOriginal(of:)`); greyed without a key.

extension AppModel {
  /// The original's tree key: maha keys a file `file:` and its path from the macrospace's
  /// root, which is the app's tree key for it (`SidebarFiles.childKey`), and a folder or a
  /// microspace by that path alone. Nil without a key (outside the macrospace, or gone).
  static func treeKey(ofOriginal link: NavLink) -> String? {
    guard let key = link.key, !key.isEmpty else { return nil }
    return key.hasPrefix(fileKeyPrefix) ? String(key.dropFirst(fileKeyPrefix.count)) : key
  }

  private static let fileKeyPrefix = "file:"

  /// A link's tooltip line: where it leads, as maha found it, and whether its original is
  /// gone.
  static func linkLine(_ link: NavLink) -> String {
    let to = UntrustedText.display(link.to, max: 1024).map { "Link to " + $0 } ?? "Link"
    return link.gone ? to + "\n" + linkGoneLine : to
  }

  /// The tooltip's line for a link whose original should be inside the macrospace but isn't.
  nonisolated static let linkGoneLine = "Its original isn\u{2019}t on disk"

  /// What a link's icon is drawn from: the original's file when maha keys it (inside the
  /// macrospace), else the generic file's or folder's icon.
  static func linkIcon(_ link: NavLink) -> LinkIcon {
    guard link.key != nil, let to = link.to else { return .generic(folder: link.folder) }
    return .original(URL(fileURLWithPath: to), folder: link.folder)
  }

  // MARK: A click

  /// What a click on a link's row shows: with a key, what a click on its original's row
  /// shows; without, the tooltip's line and Show in Finder (on the link itself).
  func linkPlaceholder(_ file: SidebarFile, link: NavLink) -> RowPlaceholder {
    if let key = Self.treeKey(ofOriginal: link) { return originalPlaceholder(key, folder: link.folder) }
    return .link(file.title ?? file.name, line: Self.linkLine(link), at: file.url)
  }

  /// The original's row's placeholder: the root's, or a folder's or microspace's the whole
  /// tree has, else a folder's or a file's by its name.
  private func originalPlaceholder(_ key: String, folder: Bool) -> RowPlaceholder {
    if key == MacroSpaceTree.rootKey {
      return .space(displayName, isMacrospace: true, isAnonymous: anonymous != nil)
    }
    if let node = listNode(for: key, build: SidebarBuild(model: self)) ?? skeletonNode(for: key) {
      if case .microspace = node.kind { return .space(node.name, isMacrospace: false) }
      return .folder(node.name)
    }
    let name = (key as NSString).lastPathComponent
    return folder ? .folder(name) : .file(name)
  }

  /// A key no row has, which a shown link names as its original: Show Original on a file
  /// no level lists (a `*.agent` package's, a path in `.git/`). The side panel shows the
  /// original, while the nearest row above it stands in (`sidebarStandIn`).
  func unlistedOriginalPlaceholder(_ key: String) -> RowPlaceholder? {
    let linkRow = { (item: SidebarItem) -> NavLink? in
      guard case .file(let file) = item.kind, let link = file.link, Self.treeKey(ofOriginal: link) == key
      else { return nil }
      return link
    }
    let link = listItems.lazy.compactMap(linkRow).first ?? sidebarItems.lazy.compactMap(linkRow).first
    return link.map { originalPlaceholder(key, folder: $0.folder) }
  }

  // MARK: A double-click

  /// What a double-click on the link's original's row opens: a folder or microspace, by its
  /// tree key, or a file that opens here. Nil without a key, or for a file that doesn't
  /// open here.
  func linkOriginalItem(_ link: NavLink) -> NewWindowItem? {
    guard let key = Self.treeKey(ofOriginal: link) else { return nil }
    if link.folder || key == MacroSpaceTree.rootKey || skeletonNode(for: key) != nil {
      return .folder(key)
    }
    guard offersViewers || offersEditors,
      let url = link.to.map(URL.init(fileURLWithPath:)) ?? macrospace?.root.appendingPathComponent(key),
      viewerPlace(of: url) != nil
    else { return nil }
    return .file(SidebarFile(key: key, name: url.lastPathComponent, url: url, opens: true))
  }

  /// A link's double-click in `opener`: its original's, a folder becoming the root and a
  /// file opening alone in a new window. Nothing without a key: the click showed the line.
  func doubleClickLink(_ link: NavLink, from opener: MacroWindow) {
    switch linkOriginalItem(link) {
    case .folder(let key)?: within(opener) { setListRoot(key) }
    case let item?:
      _ = openInNewMacroWindow(item, from: opener, leavingOpener: firstClickShowed(item, in: opener))
    case nil: break
    }
  }

  /// File › Open (⌘↓) on a link: its original, in this window. False, doing nothing,
  /// without one.
  func openLinkOriginal(_ link: NavLink) -> Bool {
    guard canOpenLinkOriginal(link) else { return false }
    switch linkOriginalItem(link) {
    case .folder(let key)?: setListRoot(key)
    case .file(let file)?: openSidebarFile(file, other: false)
    default: return false
    }
    return true
  }

  /// Whether `openLinkOriginal` does something (File › Open's enablement): not for a
  /// folder that is the root already.
  func canOpenLinkOriginal(_ link: NavLink) -> Bool {
    switch linkOriginalItem(link) {
    case .folder(let key)?: key != shownListRoot
    case .some: true
    case nil: false
    }
  }

  /// The original file Open in Content Panel opens for a link, in a column, on its row's
  /// menu and on File's (macs-16). Nil for a link to a folder (Open in Navigation Panel), or
  /// to a file a column can't show (`canOpenInSideColumn(url:)`, as a plain file's). A click
  /// still shows it in the side panel (`openLinkOriginal`).
  func linkOriginalFileURL(_ link: NavLink) -> URL? {
    guard case .file(let original)? = linkOriginalItem(link), canOpenInSideColumn(url: original.url)
    else { return nil }
    return original.url
  }

  // MARK: Show Original

  /// Show Original's title, as the Finder's.
  nonisolated static let showOriginalTitle = "Show Original"

  /// Why Show Original is greyed: the original is gone, or not in the macrospace.
  static func noOriginalReason(_ link: NavLink) -> String {
    link.gone ? linkGoneLine : "Its original isn\u{2019}t in this macrospace"
  }

  /// Show Original: reveals and selects the original's row as a favourite's is revealed
  /// (`revealFavourite`): the rows above open, and under All Files a hidden row turns Show
  /// Hidden Files on. A key no level lists is selected all the same: the nearest row above
  /// stands in, and the side panel shows the original (`unlistedOriginalPlaceholder`).
  /// False, doing nothing, without a key.
  @discardableResult
  func showOriginal(of link: NavLink) -> Bool {
    guard let key = Self.treeKey(ofOriginal: link) else { return false }
    revealFavourite(key)
    return true
  }
}

extension AppModel.RowPlaceholder {
  /// A link's row with no original here: where it leads, and Show in Finder on the link.
  static func link(_ name: String, line: String, at url: URL) -> Self {
    Self(name: name, symbol: "arrow.up.right.square", caption: line, finderURL: url)
  }
}
