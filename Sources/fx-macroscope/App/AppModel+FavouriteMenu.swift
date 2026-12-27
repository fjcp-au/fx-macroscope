import Foundation
import MacsModel

/// A favourite's right-click menu in the Favourites column (macs-23, fx-agents-arch's menus
/// redesign, "Right-click in the content"): the menu of the row it stands for, with Remove
/// from Favourites.
///
/// - **The row it stands for:** a folder's or file's row as a link to it finds it
///   (`linkRow`), an agent's row, or a place's Services row (the macrospace's is the root).
/// - **Rename Favourite…** (104209) edits the favourite's label in the column, never the
///   target's name; an empty label brings the target's name back.
/// - **Remove from Favourites** removes this favourite's own entry, whatever the row's Add
///   to / Remove from Favourites would have said; it sits in its group, as in the row's menu.
/// - **A row that can't be found** (a missing folder, an agent not listed) has Remove from
///   Favourites alone; an existing folder outside the tree keeps Open With ▸ and Show in
///   Finder, as a link with no row does.
/// - **A place's own items** (Macromail's, the Pace items) are the column's
///   (`FavouritesColumnView.ownItems`), after the plan.
extension AppModel {
  func favouriteMenuPlan(_ favourite: FavouriteRow) -> [[RowMenuEntry]] {
    var entries: [RowMenuEntry] = []
    if let row = favouriteMenuRow(favourite) {
      entries = rowMenuPlan(for: [target(of: row)], row: row, canRename: false).flatMap { $0 }
    } else if case .folder(let folder) = favourite.kind, folder.exists {
      entries = [
        RowMenuEntry(command: .openWith, title: Self.openWithTitle, run: .submenu(openWithGroups(for: [folder.url]))),
        RowMenuEntry(command: .showInFinder, title: RevealItems.showInFinderTitle, run: .url(folder.url)),
      ]
    }
    entries.removeAll { $0.command == .favourite }
    entries.append(
      RowMenuEntry(
        command: .rename, title: Self.renameFavouriteTitle, run: .renameFavourite(favourite.entry)))
    entries.append(
      RowMenuEntry(command: .favourite, title: NavbarView.removeFavouriteTitle, run: .favourite(favourite.entry)))
    return MenuGroup.allCases.compactMap { group in
      let items = entries.filter { $0.command.group == group }
      return items.isEmpty ? nil : items
    }
  }

  static let renameFavouriteTitle = "Rename Favourite…"

  /// Sets a favourite's label and ends the edit.
  func renameFavourite(_ entry: String, to label: String) {
    favourites.setLabel(label, for: entry)
    renamingFavourite = nil
  }

  /// The row a favourite stands for; nil for a missing folder or file, or an agent not
  /// listed.
  func favouriteMenuRow(_ favourite: FavouriteRow) -> SidebarItem? {
    switch favourite.kind {
    case .folder(let folder):
      return folder.exists ? linkRow(for: folder.url) : nil
    case .agent(_, let session):
      return session.map { SidebarItem(kind: .session($0), depth: 0, id: AnyHashable($0)) }
    case .place(let place):
      let (kind, id): (SidebarItem.Kind, AnyHashable) =
        switch place {
        case .macrospace: (.root, AnyHashable(MacroSpaceTree.rootKey))
        case .macromail: (.macromail, AnyHashable(Self.macromailRowID))
        case .pacer: (.pacer, AnyHashable(Self.pacerRowID))
        case .audit: (.audit, AnyHashable(Self.auditRowID))
        case .providers: (.providers, AnyHashable(Self.providersRowID))
        case .mcpServers: (.mcpServers, AnyHashable(Self.mcpServersRowID))
        case .resuming: (.resuming, AnyHashable(Self.resumingRowID))
        case .location: (.location, AnyHashable(Self.locationRowID))
        case .defaultProvider: (.defaultProvider, AnyHashable(Self.defaultProviderRowID))
        }
      return SidebarItem(kind: kind, depth: 0, id: id)
    }
  }
}
