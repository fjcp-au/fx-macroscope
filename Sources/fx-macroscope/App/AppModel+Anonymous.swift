import Foundation
import MacsModel

/// The "(no macrospace)" window (fx-agents-arch's `open-without-macrospace` item, steps 2
/// and 3): the anonymous macrospace, whose microspaces are the ones (and the plain
/// folders, run as anonymous microspaces) opened from outside every macrospace. Its list and its sidebar's state are this Mac's settings, never a file in
/// the folders. It has no mail mover (so no Mailer row, and mail isn't moved, and no
/// recipient is followed or released). Its sessions, shells and sharing run in an
/// anonymous harness (fx-macroharness 0.14.0's `--anonymous`), kept in step with its
/// folders by `refresh` (`harnessFoldersChanged`).
extension AppModel {
  /// Makes this window the anonymous macrospace, with the folders the settings keep:
  /// lists every conversation (inactive), and starts nothing.
  func openAnonymous() {
    anonymous = settings.anonymous
    let sidebar = settings.anonymousSidebar
    dropAgentFilterChange()
    macroWindow.collapsedFolders = sidebar.collapsed
    macroWindow.expandedFolders = sidebar.expanded
    macroWindow.agentFilter = sidebar.agentFilter
    macroWindow.showsHiddenFiles = sidebar.showsHiddenFiles
    macroWindow.showsServices = sidebar.showsServices
    macroWindow.showsIdleAgents = sidebar.showsIdleAgents
    macroWindow.listRoot = sidebar.root
    refresh()
    // What is open inside each microspace, as it was saved against it (macs-7).
    applyInsideState(of: store.microspaces.map(\.id))
  }

  /// Adds the microspace or plain folder at `url` (outside every macrospace, and not
  /// holding the home folder) to the anonymous macrospace, saved; one already in it
  /// changes nothing.
  func addLoneMicroSpace(_ url: URL) {
    guard let anonymous else { return }
    let added = anonymous.adding(url)
    guard added != anonymous else { return }
    self.anonymous = added
    settings.anonymous = added
    refresh()
  }

  /// The context menu's Remove from Window: the microspace leaves the anonymous
  /// macrospace (and its saved list). Its live sessions end first, after asking, and
  /// then its harness unlists it (`remove-folder`, sent again until the sessions there
  /// have ended); a refusal changes nothing. Its conversations stay on disk, as ever.
  func removeFromWindow(
    _ id: MicroSpace.ID,
    confirm: @escaping @MainActor (StopSessionQuestion) -> Bool = confirmSessionEnd
  ) {
    guard let anonymous, let microspace = store.microspace(id), let url = microspace.url else {
      return
    }
    let live = store.sessions(in: id).count(where: \.state.isLive)
    if live > 0, !confirm(.removing(microspace.name, liveCount: live)) { return }
    closeMicroSpace(id) { _ in true }
    let removed = anonymous.removing(url)
    self.anonymous = removed
    settings.anonymous = removed
    refresh()
  }

  /// Remove from Window is offered: on a microspace of the anonymous macrospace.
  func canRemoveFromWindow(_ id: MicroSpace.ID) -> Bool {
    anonymous != nil && store.microspace(id)?.url != nil
  }

  /// The folders still to show, and the list saved without the rest: one that's gone
  /// leaves (a microspace that lost its `.microspace/` stays, as a plain folder).
  func keptAnonymousFolders(_ anonymous: AnonymousMacroSpace) -> [URL] {
    let kept = anonymous.kept(isFolder: isAnonymousFolder)
    if kept != anonymous {
      self.anonymous = kept
      settings.anonymous = kept
    }
    return kept.folders
  }

  /// Whether the anonymous window's row is a plain folder (no `.microspace/`), run as an
  /// anonymous microspace: its row has the plain folder icon.
  func isPlainFolder(_ id: MicroSpace.ID) -> Bool {
    guard anonymous != nil, let url = store.microspace(id)?.url else { return false }
    return !isMicroSpaceFolder(url)
  }

  /// Whether the anonymous window's microspace has a microbox (read from the disk: there
  /// is no mover to report it), whose mail nothing moves: its row says so.
  func hasUnmovedMail(_ id: MicroSpace.ID) -> Bool {
    guard anonymous != nil, let url = store.microspace(id)?.url else { return false }
    return microboxExists(url)
  }

  /// A plain folder's row's note.
  static let plainFolderNote =
    "A plain folder, run as an anonymous microspace: its conversations are kept in MICA's "
    + "state folder, and nothing is written in it."

  /// The note where the Mailer row would be, and on a microbox's row.
  static let mailNotMovedNote =
    "No Macromail outside a macrospace: these microspaces' mail isn't moved. Open them "
    + "in a macrospace for that."
}
