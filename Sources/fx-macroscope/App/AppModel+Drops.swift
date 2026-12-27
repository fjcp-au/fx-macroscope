import AppKit
import Foundation
import MacsModel
import MacsSharedCore

/// Column 1's tree as a drop target on disk (macs-11, item 084226; fx-agents-arch's panel
/// drag and filter design, "Drops", "What moves with what" and "Who does the work"): which
/// folder a row takes a drop into, what is refused, and the move or copy itself. The
/// controller asks; `SidebarDrop` (MacsModel) does the disk work.
///
/// - **The folder:** a folder or microspace row takes the drop itself; a file or agent row
///   gives it to the folder that holds it. Blank space keeps the window's own drop (D11).
/// - **The operation:** the Finder's (`SidebarDrop.operation`).
/// - **Refused outright:** another macrospace's rows, a drop into the dragged folder or
///   below it, a move to where it already is, a microspace or the macrospace's root, an
///   agent's package into a folder outside every microspace.
/// - **Held back, with a popover by the row:**
///   - a move: an agent carried that is working or waiting on you (D10), unsaved edits, a
///     viewer or editor open on it, a file agent's package dragged with other items, or on
///     its own before a harness that detaches
///   - a copy of a file agent's package without its file, and any copy that carries a
///     package before a harness that makes a copy a new agent
/// - **A file agent's package on its own:** a move asks to detach it first (macs-12,
///   `AppModel+AgentCopies`).
/// - **A copy that carries packages:** each copied package becomes a new agent (macs-12).
/// - **A name taken:** Keep Both or Stop, as the Finder asks (D9); a copy into its own
///   folder is named `… copy` with no question.
/// - **Another microspace:** a moved agent goes with its package; the rescan afterwards
///   has the harness rename it if its name is taken there, and restart it (maha-4, D13).
/// - **Afterwards:** the selection and the root follow a move, both folders are read again,
///   and the harness rescans for packages.
extension AppModel {
  /// The folder a drop on `item`'s row goes into; nil for a row that takes no drop on
  /// disk (a heading, a remote microspace, a shell). `nil` itself is blank space, which
  /// the window's own drop handles.
  func dropFolder(of item: SidebarItem) -> URL? {
    switch item.kind {
    case .root: return macrospaceRootFolder
    case .folder, .directory, .microspace:
      return listFileURL(of: item)
    case .file, .viewer:
      return listFileURL(of: item)?.deletingLastPathComponent()
    case .session(let id):
      guard let session = store.session(id) else { return nil }
      let root = store.microspace(session.microspaceID)?.url
      if let url = packageURL(of: session) {
        // The row's own folder: a package in `agents/` has its row at the folder above (105021).
        if let relative = session.package, !relative.hasPrefix("/"), let root {
          return WorkdirTree.place(package: relative).map {
            root.appendingPathComponent($0, isDirectory: true).standardizedFileURL
          } ?? root
        }
        return url.deletingLastPathComponent()
      }
      return root
    default:
      return nil
    }
  }

  /// What a drop of `urls` into `folder` would do: refuse it, take it with an operation,
  /// or hold a move back with the popover's text. `macrospaces` are the dragged rows' own
  /// (`ListDragItem`; none for a drag from the Finder); `option` and `command` the keys
  /// held.
  func dropVerdict(
    of urls: [URL], into folder: URL, macrospaces: [String], option: Bool, command: Bool
  ) -> ListDropVerdict {
    guard let first = urls.first else { return .refuse }
    let ours = dragMacrospace
    guard macrospaces.allSatisfy({ $0 == ours }) else { return .refuse }
    guard !urls.contains(where: { SidebarDrop.isInside(folder, $0) || isSpaceRoot($0) }) else {
      return .refuse
    }
    let operation = SidebarDrop.operation(
      option: option, command: command, sameVolume: SidebarDrop.sameVolume(first, folder))
    let carried = urls.first { carriesPackage($0) }
    let target = microspace(containing: folder.standardizedFileURL)
    if carried != nil && target == nil { return .refuse }
    guard operation == .move else {
      guard let carried else { return .accept(.copy) }
      if let alone = urls.first(where: { isFileAgentPackage($0) }) {
        return .blocked(.copy, Self.fileAgentCopyHeldBack(alone))
      }
      if windowHarness?.offersNewAgentFromCopy == true { return .accept(.copy) }
      return .blocked(.copy, Self.copyHeldBack(carried))
    }
    guard !urls.allSatisfy({ SidebarDrop.isIn($0, folder) }) else { return .refuse }
    let detaches = windowHarness?.offersDetach == true
    for url in urls {
      let detach = detaches && isFileAgentPackage(url)
      if let why = moveRefusal(of: url, detaching: detach) { return .blocked(.move, why) }
      if detach {
        return urls.count == 1 ? .askDetach(url) : .blocked(.move, Self.detachOnItsOwn(url))
      }
    }
    return .accept(.move)
  }

  /// The popover's text for a copy that carries a package, before a harness that makes a
  /// copy a new agent (`new-agent-from-copy`).
  static func copyHeldBack(_ url: URL) -> String {
    "\u{201C}\(url.lastPathComponent)\u{201D} carries an agent, and a copy can\u{2019}t "
      + "become a new agent yet. Copy it in the Finder, or leave the agent out."
  }

  /// Whether `url` is an agent's package, has a file agent's package beside it, or is a
  /// folder holding a package anywhere inside (a folder agent's, as the store knows it, or
  /// any on disk). A folder's search on disk is kept for a few seconds, since a drag asks
  /// on every move of the pointer; a folder too big to search counts as carrying one.
  func carriesPackage(_ url: URL) -> Bool {
    if SidebarFileOps.isPackage(url, suffix: packageSuffix) { return true }
    if SidebarFileOps.package(of: url, suffix: packageSuffix) != nil { return true }
    guard SidebarDrop.isFolder(url) else { return false }
    if !packagedAgents(under: url).isEmpty { return true }
    let key = url.standardizedFileURL.path + "\n" + packageSuffix
    if let kept = PackageScan.kept[key], Date().timeIntervalSince(kept.at) < PackageScan.keepFor {
      return kept.found
    }
    let found = PackageScan.holdsPackage(url, suffix: packageSuffix)
    PackageScan.keep(found, for: key)
    return found
  }

  /// Why `url` may not move now: the popover's text; nil when it may. `detaching`: a file
  /// agent's package that may move once detached from its file.
  func moveRefusal(of url: URL, detaching: Bool = false) -> String? {
    if let blocker = dragBlockers(at: url).first { return blocker.text }
    let quoted = "\u{201C}\(url.lastPathComponent)\u{201D}"
    if !unsavedEditors(at: url).isEmpty {
      return "\(quoted) has unsaved changes in an editor. Save or close it first."
    }
    if !fileSessions(at: url).isEmpty {
      return "\(quoted) is open in a viewer or editor, which would lose it. Close it first."
    }
    if !detaching, isFileAgentPackage(url) {
      return "\(quoted) is a file\u{2019}s agent. Drag the file, and its agent goes with it."
    }
    return nil
  }

  /// Whether `url` is a microspace's root, holds one, or is the macrospace's root: none of
  /// them moves or copies by a drop, nor moves out of the app.
  func isSpaceRoot(_ url: URL) -> Bool {
    let path = url.standardizedFileURL.path
    if path == macrospace?.root.standardizedFileURL.path { return true }
    return store.microspaces.contains { space in
      guard let root = space.url?.standardizedFileURL.path else { return false }
      return root == path || root.hasPrefix(path + "/")
    }
  }

  /// Whether `url` is a file agent's package: a package beside the file it is named for.
  func isFileAgentPackage(_ url: URL) -> Bool { fileOfAgentPackage(url) != nil }

  // MARK: The drop

  /// Moves or copies `urls` into `folder`, each file with its agent's package; returns the
  /// new URLs. A name taken asks `keepBoth` (the name and the folder's): Keep Both numbers
  /// it, Stop ends the drop there. A disk that refuses is an alert, and the rest stop.
  /// `disk` is the disk's (a stand-in in tests).
  @discardableResult
  func performDrop(
    _ urls: [URL], into folder: URL, operation: SidebarDrop.Operation,
    keepBoth: @MainActor (String, String) -> Bool = AppModel.askKeepBoth(_:in:),
    disk: SidebarDrop.Disk = .fileManager
  ) -> [URL] {
    var done: [URL] = []
    for url in urls {
      let here = SidebarDrop.isIn(url, folder)
      if operation == .move && here { continue }
      let package =
        SidebarFileOps.isPackage(url, suffix: packageSuffix)
        ? nil : SidebarFileOps.package(of: url, suffix: packageSuffix)
      let name: String
      if here {
        name = SidebarDrop.copyName(of: url, hasPackage: package != nil, suffix: packageSuffix)
      } else if SidebarDrop.clashes(
        url.lastPathComponent, hasPackage: package != nil, suffix: packageSuffix, in: folder)
      {
        guard keepBoth(url.lastPathComponent, folder.lastPathComponent) else { break }
        name = SidebarDrop.keepBothName(
          of: url, hasPackage: package != nil, suffix: packageSuffix, in: folder)
      } else {
        name = url.lastPathComponent
      }
      do {
        let moved = try SidebarDrop.transfer(
          url, package: package, into: folder, as: name, suffix: packageSuffix,
          operation: operation, disk: disk)
        if operation == .move {
          if let old = fileKey(for: url), let new = fileKey(for: moved) {
            followRenamedRoot(from: old, to: new)
          }
          followRename(from: url, to: moved)
        }
        done.append(moved)
      } catch {
        let verb = operation == .move ? "moved" : "copied"
        alert = AppAlert(
          title: "\u{201C}\(url.lastPathComponent)\u{201D} wasn\u{2019}t \(verb)",
          message: error.localizedDescription)
        break
      }
    }
    if !done.isEmpty { rescanPackages() }
    return done
  }

  /// The Finder's question for a name taken: Keep Both (the default) or Stop. A modal
  /// alert, for the reason `confirmModal` is one.
  static func askKeepBoth(_ name: String, in folder: String) -> Bool {
    let alert = NSAlert()
    alert.alertStyle = .warning
    alert.messageText =
      "An item named \u{201C}\(name)\u{201D} already exists in \u{201C}\(folder)\u{201D}."
    alert.informativeText = "Keep Both gives the one you\u{2019}re dropping a number, as the Finder does."
    alert.addButton(withTitle: "Keep Both")
    alert.addButton(withTitle: "Stop")
    return alert.runModal() == .alertFirstButtonReturn
  }
}

/// What a drop on a row of column 1 would do (`AppModel.dropVerdict`).
enum ListDropVerdict: Equatable {
  /// No drop here: the cursor shows none.
  case refuse
  /// The drop goes ahead, with this operation.
  case accept(SidebarDrop.Operation)
  /// A drop held back: the cursor shows its operation, and letting go shows this text by
  /// the row.
  case blocked(SidebarDrop.Operation, String)
  /// A file agent's package on its own: the cursor shows a move, and letting go asks to
  /// detach it from its file first (`AppModel.detachAndMove`, macs-12).
  case askDetach(URL)
}

/// The search for a package inside a dragged folder, and its answers kept for a moment.
/// It runs on the main thread while a drag goes on, so it is bounded.
@MainActor
enum PackageScan {
  static let keepFor: TimeInterval = 5
  /// The most entries a search reads before it gives up.
  static let cap = 3000
  /// Folders never searched: git's own, and SwiftPM's build tree, which hold no agent.
  /// Hidden folders in general are searched, since packages live under `.microspace/`;
  /// other big trees meet the cap.
  static let skipped: Set<String> = [".git", ".build"]
  private(set) static var kept: [String: (found: Bool, at: Date)] = [:]

  /// Keeps `found` for `key`, and drops the answers that have expired.
  static func keep(_ found: Bool, for key: String, now: Date = Date()) {
    kept = kept.filter { now.timeIntervalSince($0.value.at) < keepFor }
    kept[key] = (found, now)
  }

  /// Whether `folder` holds a package (`.agent`, or `suffix`) at any depth; a package's
  /// own contents aren't searched. A folder with more than `cap` entries counts as holding
  /// one, so the drop is held back rather than lose an agent.
  static func holdsPackage(_ folder: URL, suffix: String, cap: Int = PackageScan.cap) -> Bool {
    guard
      let walk = FileManager.default.enumerator(
        at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsPackageDescendants])
    else { return false }
    var read = 0
    for case let url as URL in walk {
      read += 1
      if read > cap { return true }
      if skipped.contains(url.lastPathComponent) {
        walk.skipDescendants()
        continue
      }
      guard SidebarFileOps.isPackage(url, suffix: suffix) else { continue }
      if SidebarDrop.isFolder(url) { return true }
    }
    return false
  }
}
