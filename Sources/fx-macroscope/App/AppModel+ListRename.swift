import Foundation
import MacsModel

/// Rename… and ⌘⌫ on the list's rows (macs-3, fx-agents-arch's Finder look design, "Rename
/// and Move to Bin" and "Files with an agent").
///
/// - **Rename:** Return, or Rename… on a file, folder or folder agent's row, edits its name
///   in place; an agent's goes through its harness (`AppModel+RenameAgent`).
/// - **Never renamed or binned:** the root, a microspace, a folder on the way to one, and an
///   agent's package: the rows with no Duplicate or Move to Bin (`binnableURL`).
/// - **A file with an agent:** an active agent refuses both, naming the agent. An inactive
///   one refuses the rename until the harness can move its package (item 001946); ⌘⌫ bins
///   the package with its file (`binItem`).
/// - **⌘⌫ or Move to Bin on several rows:** nothing moves while any of them can't go, has
///   unsaved edits or an active agent; otherwise each goes, without asking (the Bin is the
///   undo).
/// - **Rename refuses too:** unsaved edits, an active agent, an open viewer or editor, and
///   a name ending `.agent`.
extension AppModel {
  // MARK: Which rows

  /// The file or folder Rename… acts on, for `kind`'s row; nil for one it refuses.
  func renamableURL(for kind: SidebarItem.Kind) -> URL? {
    guard let url = binnableURL(for: kind), !SidebarFileOps.isPackage(url, suffix: packageSuffix)
    else { return nil }
    return url
  }

  /// The file or folder a selected row's Move to Bin acts on; nil for one it refuses: the
  /// root, a microspace, a folder on the way to one, a package.
  func binnableURL(of target: SidebarTarget) -> URL? {
    let url: URL?
    switch target {
    case .file(let file): url = file.url
    case .viewer(let id): url = viewer(id)?.fileURL
    case .folder(let node):
      guard node.path != MacroSpaceTree.rootKey, let folder = sidebarURL(of: node) else { return nil }
      if let microspace = microspace(containing: folder) {
        // Inside a microspace any folder goes, but never the microspace itself.
        let root = microspace.url?.standardizedFileURL.path
        url = root == folder.standardizedFileURL.path ? nil : folder
      } else {
        // Outside one, a folder with children is on the way to a microspace.
        url = node.children.isEmpty ? folder : nil
      }
    case .microspace, .session, .dormant, .other: url = nil
    }
    guard let url, !SidebarFileOps.isPackage(url, suffix: packageSuffix) else { return nil }
    return url
  }

  /// The name the field starts with: the row's own name, an agent's slug; nil for a row
  /// that can't be renamed.
  func renameStartName(for item: SidebarItem) -> String? {
    if case .session(let id) = item.kind { return renameStartName(forSession: id) }
    return renamableURL(for: item.kind)?.lastPathComponent
  }

  // MARK: Agents in the way

  /// The agent that is running on the file at `url`, or on a file inside it when it's a
  /// folder: its name, for the alert; nil when none is. A live agent attached to an open
  /// file is its file's agent, and so is a conversation held by another app.
  func activeAgentName(at url: URL) -> String? {
    if let viewer = fileSessions(at: url).first(where: isLiveFileAgent) {
      return "the agent of \u{201C}\(viewer.name)\u{201D}"
    }
    if let held = fileConversationsHere(url).first(where: { $0.conversation.lock != .free }) {
      return "the agent of \u{201C}\((held.path as NSString).lastPathComponent)\u{201D}"
    }
    if let session = folderAgentsHere(url).first(where: { $0.state.isLive || $0.activeElsewhere }) {
      return "\u{201C}\(session.title)\u{201D}"
    }
    return nil
  }

  /// Whether an agent's package would be left behind by a rename of `url`: the file's own
  /// package beside it, a file agent's conversation on it or inside it, or a folder
  /// agent's home, folder or package inside it.
  func hasAgent(at url: URL) -> Bool {
    SidebarFileOps.package(of: url, suffix: packageSuffix) != nil
      || !fileConversationsHere(url).isEmpty || !folderAgentsHere(url).isEmpty
  }

  /// The file conversations (not orphaned) whose file is `url`, or inside it, with each
  /// one's path from its microspace's root.
  private func fileConversationsHere(_ url: URL) -> [(conversation: Conversation, path: String)] {
    guard let (microspace, relative) = place(of: url) else { return [] }
    return (fileConversations[microspace.id] ?? []).compactMap { conversation in
      guard let about = conversation.about, !about.orphaned,
        Self.isKey(about.path, atOrUnder: relative)
      else { return nil }
      return (conversation, about.path)
    }
  }

  /// The folder agents whose package, home or working folder is inside the folder `url`
  /// (never for the microspace's root, which isn't renamed).
  private func folderAgentsHere(_ url: URL) -> [Session] {
    guard let (microspace, relative) = place(of: url), relative != MacroSpaceTree.rootKey else {
      return []
    }
    return store.sessions(in: microspace.id).filter { session in
      [session.package, session.home, session.workdir].contains { path in
        guard let path, !path.isEmpty, path != MacroSpaceTree.rootKey else { return false }
        return Self.isKey(path, atOrUnder: relative)
      }
    }
  }

  /// The microspace holding `url`, and `url`'s path from its root (`.` for the root).
  func place(of url: URL) -> (MicroSpace, String)? {
    let url = url.standardizedFileURL
    guard let microspace = microspace(containing: url), let base = microspace.url?.standardizedFileURL.path
    else { return nil }
    let path = url.path
    return (microspace, path == base ? MacroSpaceTree.rootKey : String(path.dropFirst(base.count + 1)))
  }

  // MARK: Rename

  /// Why `url` can't be renamed to `name` now; nil when it can (or the name is unchanged).
  /// The reasons ⌘⌫ gives come first, in its order: unsaved edits, then an active agent;
  /// then a viewer or editor open on it, which would go on reading or saving the old path.
  func renameRefusal(of url: URL, to name: String) -> String? {
    let newName: String
    do {
      guard let checked = try SidebarFileOps.validatedRename(name, of: url) else { return nil }
      newName = checked
    } catch {
      return error.localizedDescription
    }
    if SidebarFileOps.isPackage(URL(fileURLWithPath: newName), suffix: packageSuffix) {
      return "A name ending \u{201C}.\(SidebarFiles.packageExtension)\u{201D} is an agent\u{2019}s package."
    }
    if !unsavedEditors(at: url).isEmpty {
      return "It has unsaved changes in an editor. Save or close it first."
    }
    if let agent = activeAgentName(at: url) {
      return "Its agent, \(agent), is active, and an active agent\u{2019}s package is never moved under it."
    }
    if !fileSessions(at: url).isEmpty {
      return "It is open in a viewer or editor, which would lose it. Close it first."
    }
    if hasAgent(at: url) {
      return "Its agent\u{2019}s package would be left behind, and FXMacroscope can\u{2019}t move it with the file yet (item 001946)."
    }
    return nil
  }

  /// Starts editing `item`'s name in place, when the row can be renamed; false when not.
  @discardableResult
  func beginRename(_ item: SidebarItem) -> Bool {
    guard renameStartName(for: item) != nil else { return false }
    renamingRowID = item.id
    return true
  }

  /// The field's Return on `item`'s row: an agent is renamed by its harness, a file or
  /// folder on disk.
  func commitRename(_ item: SidebarItem, to name: String) {
    if case .session(let id) = item.kind {
      renameAgent(id, to: name)
    } else if let url = renamableURL(for: item.kind) {
      renameItem(at: url, to: name)
    } else {
      cancelRename()
    }
  }

  /// The field's Return: renames the row's item to `name`. A name that can't be used, an
  /// agent in the way or a disk that refuses is an alert, and nothing moves. Returns the
  /// new URL, or nil when nothing moved. `move` is the disk's (a stand-in in tests).
  @discardableResult
  func renameItem(
    at url: URL, to name: String,
    move: ((URL, URL) throws -> Void)? = nil
  ) -> URL? {
    renamingRowID = nil
    if let why = renameRefusal(of: url, to: name) {
      alert = AppAlert(title: "\u{201C}\(url.lastPathComponent)\u{201D} wasn\u{2019}t renamed", message: why)
      return nil
    }
    guard let newName = try? SidebarFileOps.validatedRename(name, of: url) else { return nil }
    do {
      let renamed = try SidebarFileOps.rename(url, to: newName, move: move)
      if let old = fileKey(for: url), let new = fileKey(for: renamed) {
        followRenamedRoot(from: old, to: new)
      }
      followRename(from: url, to: renamed)
      return renamed
    } catch {
      alert = AppAlert(
        title: "\u{201C}\(url.lastPathComponent)\u{201D} wasn\u{2019}t renamed",
        message: error.localizedDescription)
      return nil
    }
  }

  /// The root follows a rename of itself or of a folder above it, and so does every Back
  /// and Forward stop's root, so none of them falls back to the enclosing folder (the
  /// folder-root design).
  func followRenamedRoot(from oldKey: String, to newKey: String) {
    guard oldKey != MacroSpaceTree.rootKey, oldKey != newKey else { return }
    func moved(_ key: String) -> String {
      Self.isKey(key, atOrUnder: oldKey) ? newKey + key.dropFirst(oldKey.count) : key
    }
    macroWindow.places.rewrite { stop in Stop(stop.place, root: moved(stop.root)) }
    let root = moved(macroWindow.listRoot)
    if root != macroWindow.listRoot { applyListRoot(root) }
  }

  /// The selection (and a new item's place, finding 17) follows a renamed row; the row
  /// itself comes back from the harness under its new name.
  func followRename(from old: URL, to new: URL) {
    guard let oldKey = fileKey(for: old), let newKey = fileKey(for: new) else { return }
    if macroWindow.newItemKey == oldKey { macroWindow.newItemKey = newKey }
    if macroWindow.selectedTreeKey == oldKey { selectTreeRow(newKey) }
  }

  /// The field let go without Return (Escape, or a click elsewhere): nothing changes.
  func cancelRename() {
    renamingRowID = nil
  }

  // MARK: ⌘⌫

  /// ⌘⌫ and the selection's Move to Bin: every row goes, without asking, or none does and
  /// an alert names the row in the way. False when nothing was started.
  @discardableResult
  func binSelection(_ targets: [SidebarTarget], trash: ((URL) throws -> Void)? = nil) -> Bool {
    guard !targets.isEmpty else { return false }
    if let refusal = binRefusal(of: targets) {
      alert = refusal
      return false
    }
    let urls = targets.compactMap(binnableURL(of:))
    Task { await binItems(urls, trash: trash) }
    return true
  }

  /// Why the rows can't go to the Bin: first a row that never goes (the root, a
  /// microspace, a folder on the way to one, a package), then `binRefusal`'s reasons; nil
  /// when they all can.
  func binRefusal(of targets: [SidebarTarget]) -> AppAlert? {
    if let stuck = targets.first(where: { binnableURL(of: $0) == nil }) {
      return AppAlert(
        title: "\u{201C}\(name(of: stuck))\u{201D} can\u{2019}t be moved to the Bin",
        message: "The list\u{2019}s root, a microspace, a folder holding one and an agent\u{2019}s package stay where they are. Nothing was moved.")
    }
    return binRefusal(targets.compactMap(binnableURL(of:)))
  }

  /// Why the items can't go to the Bin, naming the one in the way: unsaved edits first,
  /// then an active agent; nil when they all can.
  func binRefusal(_ urls: [URL]) -> AppAlert? {
    for url in urls where !unsavedEditors(at: url).isEmpty {
      return AppAlert(
        title: "\u{201C}\(url.lastPathComponent)\u{201D} has unsaved changes in an editor",
        message: "Save or close it first, then move it to the Bin. Nothing was moved.")
    }
    for url in urls {
      if let agent = activeAgentName(at: url) {
        return AppAlert(
          title: "\u{201C}\(url.lastPathComponent)\u{201D} wasn\u{2019}t moved to the Bin",
          message: "Its agent, \(agent), is active. Stop it first. Nothing was moved.")
      }
    }
    return nil
  }

  /// ⌘⌫: moves every item to the Bin, without asking, or none of them (an alert names the
  /// one in the way). A file's agent package goes with its file. Returns those that went.
  @discardableResult
  func binItems(_ urls: [URL], trash: ((URL) throws -> Void)? = nil) async -> [URL] {
    guard !urls.isEmpty else { return [] }
    if let refusal = binRefusal(urls) {
      alert = refusal
      return []
    }
    var moved: [URL] = []
    for url in urls where await moveToBin(url, trash: trash) {
      moved.append(url)
    }
    return moved
  }
}
