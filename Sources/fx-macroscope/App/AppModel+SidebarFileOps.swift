import AppKit
import Foundation
import MacsModel

/// The Explorer's right-click menu on the disk (fx-agents-arch backlog
/// `20261117115236-macs-explorer-right-click-to`, `20261117115540-macs-explorer-right-click-to`):
/// New Text File, New Folder, Duplicate and Move to Bin. The disk work is `SidebarFileOps`;
/// the harness's tree brings the other rows in.
///
/// - **New Text File and New Folder** (the tour's findings 17, 18 and 20): on a folder, in
///   that folder; on a file, in its folder; on the macrospace's root row, in the root. It
///   makes `untitled.txt` or `untitled folder` (or the next free name) at once, selects its
///   row, scrolls to it and starts its rename. The row shows while it stays selected
///   (`navSelectedOnDisk`, until the harness lists it); Active, which lists no files, moves to
///   Inactive. (There is no item on the list's blank space: a List-wide menu can't be made
///   to leave the rows' own menus alone reliably.)
/// - **Duplicate:** a copy beside the file or folder, named as Finder names it. Each agent's
///   package the copy holds (a package itself, or those in a folder) is made a new agent,
///   as a drop's copy is (`newAgentsFromCopies`, macs-13), within the window the menu
///   item came from. A file's agent beside it is not copied: the copy has none.
/// - **Move to Bin:** `FileManager.trashItem`, so Finder can put it back. The item goes
///   first; only when the Bin took it do the viewers and editors on the file, or on a
///   file in the folder, close, so a refusal leaves everything open, with the alert. An
///   editor with edits not yet on disk (a waiting merge or a failed save too) refuses it
///   with an alert ("Save or close it first"): closing one would save its text after the
///   file has gone, and the move is never offered as a discard.
/// - **Left out:** the root, the folders on the way to a microspace and the microspaces
///   themselves offer no Duplicate or Move to Bin; they hold sessions and mail.
extension AppModel {
  // MARK: Where a new file goes

  /// The folder New Text File puts a file in, for a click on `kind`'s row: the folder
  /// itself, or a file's folder; nil where none is on this Mac (a remote microspace, the
  /// scratch heading, a row with no folder).
  func newFileFolder(for kind: SidebarItem.Kind) -> URL? {
    switch kind {
    case .root: macrospaceRootFolder
    case .folder(let node), .directory(let node), .microspace(_, let node):
      sidebarURL(of: node)
    case .file(let file): file.url.deletingLastPathComponent()
    case .viewer(let id): viewer(id)?.fileURL?.deletingLastPathComponent()
    case .fileAgent(let place): place.url?.deletingLastPathComponent()
    case .favourite(let favourite): favourite.url
    case .session, .shell, .reminder, .orphan, .audit, .resuming, .favourites,
      .macromail, .mailNotMoved,
      .pacer, .providers, .mcpServers, .location, .defaultProvider, .notes, .services, .process, .more:
      nil
    }
  }

  /// The selected row (the primary of a multiple selection), as the sidebar lists it.
  var selectedSidebarItem: SidebarItem? {
    guard let selection = sidebarSelection else { return nil }
    return sidebarItems.first { $0.id == selection }
  }

  /// Where File › New Text File and New Folder put it: the selected row's folder as its
  /// own menu would, an agent's row its microspace's; with nothing selected, the root.
  var selectedNewFileFolder: URL? {
    guard let item = selectedSidebarItem else { return macrospaceRootFolder }
    return newFileFolder(of: item)
  }

  /// Where a row's New Text File and New Folder put it: `newFileFolder(for:)`, and an
  /// agent's row its microspace's folder.
  func newFileFolder(of item: SidebarItem) -> URL? {
    if case .session(let id) = item.kind {
      return store.session(id).flatMap { store.microspace($0.microspaceID)?.url }
    }
    return newFileFolder(for: item.kind)
  }

  /// What File › Open with Default App and Show in Finder act on: the selected row, as
  /// its own menu's items would.
  var selectedRevealTarget: SidebarTarget? {
    selectedSidebarItem.map(target(of:))
  }

  /// The macrospace's root folder, where the root row's New Text File goes; nil in the
  /// anonymous macrospace, which has none.
  var macrospaceRootFolder: URL? {
    anonymous == nil ? macrospace?.root : nil
  }

  /// The file or folder Duplicate, Rename… and Move to Bin act on, for `kind`'s row; nil
  /// for a row that is no plain file or folder (see the extension's notes).
  func binnableURL(for kind: SidebarItem.Kind) -> URL? {
    switch kind {
    case .file(let file): return file.url
    case .viewer(let id): return viewer(id)?.fileURL
    case .directory(let node): return sidebarURL(of: node)
    case .folder(let node):
      // One on the way to a microspace has children; a plain folder has none.
      guard node.children.isEmpty, node.path != MacroSpaceTree.rootKey else { return nil }
      return sidebarURL(of: node)
    default: return nil
    }
  }

  // MARK: New Text File and New Folder (the tour's findings 17, 18 and 20)

  /// Makes `untitled.txt` (or the next free name) in `folder` and starts its rename;
  /// nothing without a folder.
  func askNewTextFile(in folder: URL?) {
    makeUntitled(in: folder, isFolder: false)
  }

  /// Makes `untitled folder` (or the next free name) in `folder` and starts its rename;
  /// nothing without a folder.
  func askNewFolder(in folder: URL?) {
    makeUntitled(in: folder, isFolder: true)
  }

  /// Makes the untitled file or folder, then shows it (`showNewItem`). A disk that refuses
  /// is an alert. Returns the new item.
  @discardableResult
  func makeUntitled(in folder: URL?, isFolder: Bool) -> URL? {
    guard let folder else { return nil }
    let url: URL
    do {
      url =
        try isFolder
        ? SidebarFileOps.createUntitledFolder(in: folder)
        : SidebarFileOps.createUntitledTextFile(in: folder)
    } catch {
      let name = isFolder ? SidebarFileOps.defaultNewFolderName : SidebarFileOps.defaultNewName
      alert = AppAlert(title: "Couldn't make “\(name)”", message: error.localizedDescription)
      return nil
    }
    showNewItem(url)
    return url
  }

  /// Opens the rows above a new item, selects it (which scrolls to it) and starts its
  /// rename; until the harness lists it, the selected row comes from the disk
  /// (`navSelectedOnDisk`).
  func showNewItem(_ url: URL) {
    guard let key = fileKey(for: url) else { return }
    macroWindow.newItemKey = key
    setExpanded(Self.keysAbove(key), true)
    selectTreeRow(key)
    renamingRowID = AnyHashable(key)
  }

  // MARK: Duplicate

  /// What Duplicate copies for `kind`'s row: its plain file or folder (`binnableURL`), or a
  /// folder agent's package, which the harness then makes a new agent (macs-13, macs-15).
  ///
  /// - **Not a file's agent:** its package's copy would name no file.
  func duplicableURL(for kind: SidebarItem.Kind) -> URL? {
    guard case .session(let id) = kind else { return binnableURL(for: kind) }
    guard let session = store.session(id), !session.isFileAgent else { return nil }
    return packageURL(of: session)
  }

  /// Copies the file or folder beside itself, then has the harness make each package in
  /// the copy a new agent; a refusal is an alert. Returns the copy.
  @discardableResult
  func duplicateItem(at url: URL) -> URL? {
    let copy: URL
    do {
      copy = try SidebarFileOps.duplicate(url, packageSuffix: packageSuffix)
    } catch {
      alert = AppAlert(
        title: "Couldn't duplicate “\(url.lastPathComponent)”", message: error.localizedDescription)
      return nil
    }
    // Only a folder's copy can hold a package: a copied file's agent stays with the original.
    if SidebarDrop.isFolder(copy) {
      let window = macroWindow
      Task { @MainActor in await self.newAgentsFromCopies([copy], window: window) }
    }
    return copy
  }

  // MARK: Move to Bin

  /// The viewers and editors (fellows too) on the file at `url`, or on a file inside it
  /// when it's a folder.
  func fileSessions(at url: URL) -> [ViewerSession] {
    let path = url.standardizedFileURL.path
    return viewers.filter { viewer in
      guard let file = viewer.fileURL?.standardizedFileURL.path else { return false }
      return file == path || file.hasPrefix(path + "/")
    }
  }

  /// The editors on `url` (or inside it) holding what isn't on disk yet: edits waiting to
  /// be saved, a failed save, a merge waiting. Closing one saves what waits (the Bin stops
  /// it first, so its edits go with the file); a failed save or a merge it can't.
  func unsavedEditors(at url: URL) -> [ViewerSession] {
    fileSessions(at: url).filter { $0.kind == .editor && $0.editorMark != nil }
  }

  /// The sessions of the files at `url`, or inside it when it's a folder, close (each file's
  /// whole group, its View and Edit tabs).
  func closeViewers(at url: URL) {
    let path = url.standardizedFileURL.path
    let affected = rowViewers.filter { viewer in
      guard let file = viewer.fileURL?.standardizedFileURL.path else { return false }
      return file == path || file.hasPrefix(path + "/")
    }
    for viewer in affected { closeFileSessions(fileGroup(of: viewer)) }
  }

  /// How long to wait for a stopped editor's session to end: past the harness's own
  /// `endTimeout`, which lets go of a session that never reports it.
  static let editorStopWait: Duration = .seconds(8)

  /// Moves the item to the Bin (never a hard delete), and only then closes the sessions on
  /// the rest of it. An editor on the item (or inside it) holding edits not yet saved is
  /// stopped first and waited for (the stop saves its edits into the file, and never
  /// recreates a file that has gone), so the edits go to the Bin with the file. A refusal
  /// is an alert, with every other viewer and editor left open: an editor whose save has
  /// failed or whose merge waits (a stop would not save it either), a stop whose save
  /// failed all the same, and the Bin itself. `trash` is the move: the Bin by default, a
  /// stand-in in tests. Returns whether it went; an item already on its way to the Bin
  /// (chosen again while it waits) returns false at once, with no alert.
  @discardableResult
  func moveToBin(_ url: URL, trash: ((URL) throws -> Void)? = nil) async -> Bool {
    let key = url.standardizedFileURL.path
    if !itemsBeingBinned.insert(key).inserted { return false }
    defer { itemsBeingBinned.remove(key) }
    let unsaved = unsavedEditors(at: url)
    if unsaved.contains(where: { $0.editorMark != .unsaved }) {
      alert = AppAlert(
        title: "“\(url.lastPathComponent)” has unsaved changes in an editor",
        message: "Save or close it first, then move it to the Bin.")
      return false
    }
    // A file's agent that is running keeps its package where it is (macs-3).
    if let agent = activeAgentName(at: url) {
      alert = AppAlert(
        title: "“\(url.lastPathComponent)” wasn’t moved to the Bin",
        message: "Its agent, \(agent), is active. Stop it first, then move it to the Bin.")
      return false
    }
    if !unsaved.isEmpty, let why = await stopEditors(unsaved) {
      alert = AppAlert(
        title: "Couldn't save “\(url.lastPathComponent)” before moving it to the Bin",
        message: why)
      return false
    }
    do {
      try binItem(url, trash: trash)
    } catch {
      alert = AppAlert(
        title: "Couldn't move “\(url.lastPathComponent)” to the Bin",
        message: error.localizedDescription)
      return false
    }
    closeViewers(at: url)
    return true
  }

  /// Stops each editor and waits until its session has ended (the harness saves what waits
  /// first). Returns why not, or nil when every one ended and none holds a failed save or
  /// a merge.
  private func stopEditors(_ editors: [ViewerSession]) async -> String? {
    let documents = editors.compactMap(\.editor)
    for editor in editors {
      let ended = await stopped(editor)
      if !ended {
        return "The editor on “\(editor.name)” is still stopping, so its edits may not be saved yet. Nothing was moved; try again in a moment."
      }
    }
    for document in documents {
      switch document.state {
      case .saveFailed:
        return (document.detail.message ?? "The file couldn't be written.") + " Nothing was moved."
      case .merging:
        return "The file changed on disk while its edits waited, so they weren't saved. Nothing was moved."
      default: break
      }
    }
    return nil
  }

  /// Closes the editor's session (a stop, for every watcher, the phone too: never a
  /// detach) and returns once it has ended, the row going as it does at any end; false
  /// if it took too long.
  private func stopped(_ editor: ViewerSession) async -> Bool {
    let handle = editor.handle
    if handle.isFinished { return true }
    let wait = SessionEndWait()
    return await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
      wait.continuation = continuation
      let rowGoes = handle.onEnded
      handle.onEnded = {
        rowGoes?()
        wait.finish(true)
      }
      wait.timeout = Task { @MainActor in
        try? await Task.sleep(for: Self.editorStopWait)
        wait.finish(false)
      }
      handle.stopForEveryone()
    }
  }

  /// The item, and a file's agent package with it (macs-3: Put Back brings the pair back).
  /// A stand-in `trash` says nothing of where an item went, so a package isn't put back.
  private func binItem(_ url: URL, trash: ((URL) throws -> Void)?) throws {
    let package = SidebarFileOps.package(of: url, suffix: packageSuffix)
    if let trash {
      try SidebarFileOps.moveToBin(url, package: package, trash: { item in
        try trash(item)
        return nil
      })
    } else {
      try SidebarFileOps.moveToBin(url, package: package)
    }
  }

}

/// One wait for a session to end, resumed once: by its end, or by the time running out.
@MainActor
private final class SessionEndWait {
  var continuation: CheckedContinuation<Bool, Never>?
  var timeout: Task<Void, Never>?

  func finish(_ ended: Bool) {
    timeout?.cancel()
    timeout = nil
    continuation?.resume(returning: ended)
    continuation = nil
  }
}
