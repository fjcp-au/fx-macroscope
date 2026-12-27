import AppKit

/// The SF Symbol beside each of FXMacroscope's own menu items (062014,
/// `docs/designs/menu-item-icons.md`).
///
/// - **One action, one icon:** a row's menu, a link's and the menu bar give the same action
///   the same symbol, `RowCommand.symbol`; the menu bar's items with no row command have
///   theirs here.
/// - **The system's icons stay the system's:** an item AppKit already draws one for (Help,
///   Copy, Close…) keeps it (`hasSystemImage`).
/// - **Set once:** `MainMenu.build` decorates the bar, `RowMenuBuilder` and the SwiftUI
///   plan menus each item; a retitled item is decorated again (Add or Remove from
///   Favourites).
extension RowCommand {
  /// The command's symbol, nil for none.
  var symbol: String? {
    switch self {
    case .openInNavigationPanel: MenuSymbols.navigation
    case .openInContentPanel: "rectangle.split.3x1"
    case .openInNewWindow: "macwindow"
    case .openWith: "arrow.up.forward.app"
    case .newAgent: "sparkles"
    case .newScratchAgent, .newMicrospace, .detach: nil
    case .newShell, .newUnsandboxedShell: "terminal"
    case .newFolder: "folder.badge.plus"
    case .newTextFile: "doc.badge.plus"
    case .start: "play"
    case .restart: "restart"
    case .putToSleep: "moon.zzz"
    case .wake: "sun.max"
    case .stopAfterThisTurn: "stop.circle"
    case .carryOn: "play.circle"
    case .stopNow: "stop.fill"
    case .putIdleAgentsToSleep: "powersleep"
    case .keepAwake: "cup.and.saucer"
    case .receiveMicrospaceMail: "envelope"
    case .showInFinder: "folder"
    case .showOriginal: "arrowshape.turn.up.right"
    case .rename: "pencil"
    case .duplicate: "plus.square.on.square"
    case .copyCommand: "doc.on.doc"
    case .attachToFile, .adoptIntoAgent: "paperclip"
    case .favourite: MenuSymbols.addFavourite
    case .closeShell: MenuSymbols.close
    case .moveToBin: "trash"
    case .archive: "archivebox"
    case .removeFromWindow: "minus.circle"
    case .openLink: "arrow.up.right.square"
    case .copyLink: "link"
    }
  }
}

@MainActor
enum MenuSymbols {
  nonisolated static let navigation = "list.bullet.indent"
  nonisolated static let addFavourite = "star"
  nonisolated static let removeFavourite = "star.slash"
  nonisolated static let close = "xmark"
  nonisolated static let settings = "gearshape"

  /// The menu bar's items with no row command, by their action's name (its colon dropped).
  static let menuBarOnly: [String: String] = [
    // File
    "newWindow": "macwindow.badge.plus",
    "newScratchNote": "note.text.badge.plus",
    // Open Panel in New Window (102328): the panel's window over the first.
    "openPanelInNewWindow": "macwindow.on.rectangle",
    "closeColumn": close,
    "refreshMacrospace": "arrow.clockwise",
    "shareWithPhone": "qrcode",
    // App
    "showSettings": settings,
    // View and Go
    "toggleFavourites": "sidebar.left",
    "toggleNavigation": navigation,
    "toggleFileTranscript": "bubble.left",
    "goBack": "chevron.left",
    "goForward": "chevron.right",
  ]

  /// The menu bar's items that are a row command, by their action's name.
  static let menuBarCommands: [String: RowCommand] = [
    // File
    "newFolder": .newFolder,
    "newTextFile": .newTextFile,
    "openSelection": .openInNavigationPanel,
    "openInContentPanel": .openInContentPanel,
    "openInDefaultApp": .openWith,
    "showInFinder": .showInFinder,
    "showOriginal": .showOriginal,
    "rename": .rename,
    "duplicate": .duplicate,
    "toggleFavourite": .favourite,
    "moveToBin": .moveToBin,
    "archive": .archive,
    "removeFromWindow": .removeFromWindow,
    // Agent
    "newAgentSession": .newAgent,
    "newShell": .newShell,
    "newUnsandboxedShell": .newUnsandboxedShell,
    "pauseInactiveSessions": .putIdleAgentsToSleep,
    "attachAgentMenu": .adoptIntoAgent,
  ]

  static let visibleItems = "line.3.horizontal.decrease"

  /// The row command a menu bar item is, if any.
  static func command(of item: NSMenuItem) -> RowCommand? {
    if let agentItem = item.representedObject as? AgentItem { return agentItem.command }
    return actionName(item).flatMap { menuBarCommands[$0] }
  }

  /// A menu bar item's symbol: its row command's, else its own, else none.
  static func symbol(for item: NSMenuItem) -> String? {
    if item.title == ViewMenuOwner.visibleItemsTitle { return visibleItems }
    if let command = command(of: item) {
      if command == .favourite { return favouriteSymbol(title: item.title) }
      return command.symbol
    }
    return actionName(item).flatMap { menuBarOnly[$0] }
  }

  /// A plan entry's symbol: its command's; none for one of Open With ▸'s apps.
  static func symbol(for entry: RowMenuEntry) -> String? {
    if case .openWithApp = entry.run { return nil }
    if entry.command == .favourite { return favouriteSymbol(title: entry.title) }
    return entry.command.symbol
  }

  /// Add to Favourites' star, or Remove from Favourites' struck one.
  static func favouriteSymbol(title: String) -> String {
    title == NavbarView.removeFavouriteTitle ? removeFavourite : addFavourite
  }

  /// The action's name without its colon: `newShell(_:)` and `newWindow()` alike.
  private static func actionName(_ item: NSMenuItem) -> String? {
    guard let action = item.action else { return nil }
    let name = NSStringFromSelector(action)
    return name.hasSuffix(":") ? String(name.dropLast()) : name
  }

  static func image(_ symbol: String?) -> NSImage? {
    symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
  }

  /// Gives `item` its symbol, unless AppKit draws one of its own (`systemImage`), or it has
  /// none.
  static func decorate(_ item: NSMenuItem, symbol: String?) {
    guard let symbol, !hasSystemImage(item) else { return }
    item.image = image(symbol)
  }

  /// Every item of `menu` and its submenus, as the menu bar's table says.
  static func decorate(_ menu: NSMenu) {
    for item in menu.items {
      decorate(item, symbol: symbol(for: item))
      if let submenu = item.submenu { decorate(submenu) }
    }
  }

  /// Whether AppKit gives `item` an icon itself: since macOS 26, for an item wired to a
  /// standard action (`showHelp:`, `copy:`, `performClose:`…). Asked of a bare item with
  /// the same title and action, since `item` may hold one of ours already.
  static func hasSystemImage(_ item: NSMenuItem) -> Bool {
    guard item.action != nil else { return false }
    let bare = NSMenuItem(title: item.title, action: item.action, keyEquivalent: "")
    let menu = NSMenu()
    menu.addItem(bare)
    return bare.image != nil
  }
}
