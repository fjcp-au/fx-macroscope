import MacsModel
import MacsSharedCore
import SwiftUI

/// The titles, notes and icons the old SwiftUI sidebar defined, which the list navigator,
/// the menus and the menu bar still use. The view itself went in macs-17 (002333): column 1
/// is `ListNavigatorController`. The name stays, so its many callers don't change.
@MainActor enum NavbarView {
  /// A directory row's New Agent (agent home, macs-7): the folder becomes the agent's home,
  /// where its row stays wherever it works.
  /// "New Agent", as a microspace's (the agent-menus design; "New Agent with This Home
  /// Folder" until macs-13).
  static let newAgentHereTitle = "New Agent"

  /// No ellipsis: it makes `untitled.txt` at once, then starts its rename (finding 17).
  static let newTextFileTitle = "New Text File"

  /// Beside New Text File wherever it is (the human, 22 Nov, backlog `20261122045346`); makes
  /// `untitled folder` at once (finding 20).
  static let newFolderTitle = "New Folder"

  nonisolated static let addFavouriteTitle = "Add to Favourites"
  static let removeFavouriteTitle = "Remove from Favourites"

  /// A file row's submenu of the agents that can attach to it, in every row menu (macs-15).
  static let adoptTitle = "Attach Agent"
  nonisolated static let duplicateTitle = "Duplicate"

  /// A favourite's tooltip when its folder is gone (its menu then hides the Finder pair).
  static let folderGoneNote = "Its folder isn't on disk"

  /// The sharing icon's colour: bright while shared (the text colour, white in Dark Mode, as
  /// the column headings are), else the secondary grey; no chip behind it (tour finding 59).
  static func shareIconColor(shared: Bool) -> Color {
    shared ? sharedIconColor : .secondary
  }

  static let sharedIconColor = Color(nsColor: .textColor)

  /// Why the share button is greyed out: the window has no harness to share through.
  static func noShareNote(hasMacroSpace: Bool) -> String {
    hasMacroSpace
      ? "Sharing with the phone needs the macrospace's harness, and this window has none"
      : "Only a macrospace's window can be shared with the phone"
  }
}
