import AppKit
import Foundation
import MacroHarness
import MacsModel
import MacsSharedCore

/// A file agent's package detached by a drag, and a copied package made a new agent
/// (macs-12; fx-agents-arch's panel drag and filter design, "Detach on drag" and "Copies").
/// `dropVerdict` decides; this does the harness's part.
///
/// - **Detach on drag:** a file agent's package dropped on its own on a folder's row asks
///   "Detach “notes.md”'s agent from its file?". Detach and Move sends `detach-agent` (the
///   package becomes `Untitled N.agent` where it was), then moves it as any drop does.
///   A refusal shows by the row, as a held-back drop's reason does.
/// - **A copy becomes a new agent:** every package a copy made (a copied package, the one
///   beside a copied file, those inside a copied folder) is sent `new-agent-from-copy`.
///   A refusal is an alert; that package stays a copy, with its row's menu item to try again.
/// - **Without the feature** (an older harness): the drops are held back as before macs-12.
/// - **The window:** what follows a harness call runs `within` the window the drop or menu
///   item came from, since nothing holds a `within` across an `await`.
extension AppModel {
  // MARK: Detach on drag

  /// The file `url` is the agent's package of (`notes.md` for `notes.md.agent` beside it);
  /// nil when `url` isn't a file agent's package.
  func fileOfAgentPackage(_ url: URL) -> URL? {
    let name = url.lastPathComponent
    for ending in ["." + SidebarFiles.packageExtension, packageSuffix] {
      guard name.hasSuffix(ending), name.count > ending.count else { continue }
      let file = url.deletingLastPathComponent().appendingPathComponent(String(name.dropLast(ending.count)))
      var isFolder: ObjCBool = false
      if FileManager.default.fileExists(atPath: file.path, isDirectory: &isFolder), !isFolder.boolValue {
        return file
      }
    }
    return nil
  }

  /// The popover's text for a file agent's package dragged with other items.
  static func detachOnItsOwn(_ url: URL) -> String {
    "\u{201C}\(url.lastPathComponent)\u{201D} is a file\u{2019}s agent. Drag it on its own "
      + "to detach it from its file, or drag the file, and its agent goes with it."
  }

  /// The popover's text for a copy of a file agent's package without its file.
  static func fileAgentCopyHeldBack(_ url: URL) -> String {
    "\u{201C}\(url.lastPathComponent)\u{201D} is a file\u{2019}s agent. Copy the file, and "
      + "its agent goes with it."
  }

  /// The sheet before a file agent's package moves on its own: Detach and Move (the
  /// default) or Cancel. A modal alert, as `askKeepBoth` is.
  static func askDetach(_ file: String, into folder: String) -> Bool {
    let alert = NSAlert()
    alert.alertStyle = .warning
    alert.messageText = "Detach \u{201C}\(file)\u{201D}\u{2019}s agent from its file?"
    alert.informativeText =
      "It becomes an agent of its own, named \u{201C}Untitled\u{201D}, and moves into "
      + "\u{201C}\(folder)\u{201D}. The file stays where it is."
    alert.addButton(withTitle: "Detach and Move")
    alert.addButton(withTitle: "Cancel")
    return alert.runModal() == .alertFirstButtonReturn
  }

  /// Detaches the agent whose package is `package` from its file, if `ask` (the file's name
  /// and the folder's) says so, then moves the package, now `Untitled N.agent`, into
  /// `folder` as a drop does (`keepBoth` and `disk` are `performDrop`'s), within `window`.
  /// Returns the text to show by the row when it can't; nil when it went ahead or was
  /// cancelled.
  func detachAndMove(
    _ package: URL, into folder: URL, window: MacroWindow? = nil,
    ask: @MainActor (String, String) -> Bool = AppModel.askDetach(_:into:),
    keepBoth: @MainActor (String, String) -> Bool = AppModel.askKeepBoth(_:in:),
    disk: SidebarDrop.Disk = .fileManager
  ) async -> String? {
    guard let file = fileOfAgentPackage(package) else { return nil }
    let name = file.lastPathComponent
    guard let harness = windowHarness, harness.offersDetach, case let (space, path)? = place(of: file),
      let root = space.url, let location = harness.location(of: root),
      let conversation = fileConversation(path: path, in: space.id)
    else {
      return "\u{201C}\(name)\u{201D}\u{2019}s agent isn\u{2019}t known to this window\u{2019}s "
        + "harness, so it can\u{2019}t be detached. Drag the file, and its agent goes with it."
    }
    guard ask(name, folder.lastPathComponent) else { return nil }
    let result = await harness.detachAgent(Conversation.stamp(of: conversation.id), location: location)
    return within(window) { () -> String? in
      switch result {
      case .failure(let failure):
        return Self.detachRefusal(failure, of: name)
      case .success(let moved):
        guard let moved, !moved.isEmpty else {
          rescanPackages()
          return "\u{201C}\(name)\u{201D}\u{2019}s agent is detached, but its harness didn\u{2019}t "
            + "say where its package is. Drag it from its folder."
        }
        let detached =
          moved.hasPrefix("/")
          ? URL(fileURLWithPath: moved, isDirectory: true)
          : root.appendingPathComponent(moved, isDirectory: true)
        // Stop at a name taken leaves it detached where it was: the rescan lists it there.
        if performDrop([detached], into: folder, operation: .move, keepBoth: keepBoth, disk: disk).isEmpty {
          rescanPackages()
        }
        return nil
      }
    }
  }

  /// A `detach-agent` refusal as the popover says it: the codes the design names, in a
  /// held-back drop's words; the harness's own message for the rest.
  static func detachRefusal(_ failure: HarnessCallFailure, of file: String) -> String {
    let quoted = "\u{201C}\(file)\u{201D}\u{2019}s agent"
    switch failure.reason {
    case "agent-busy": return "\(quoted) is busy. It can be detached when its turn ends."
    case "held-elsewhere": return "\(quoted) is open elsewhere. It can be detached when it is closed there."
    default: return "\(quoted) wasn\u{2019}t detached: \(failure.message)"
    }
  }

  // MARK: A copy becomes a new agent

  /// The packages among a copy's results: each that is a package, the package beside a
  /// copied file, and every package inside a copied folder (not inside a package, nor in
  /// `PackageScan.skipped`).
  func packages(in copies: [URL]) -> [URL] {
    var found: [URL] = []
    for url in copies {
      if SidebarFileOps.isPackage(url, suffix: packageSuffix) {
        found.append(url)
        continue
      }
      if let beside = SidebarFileOps.package(of: url, suffix: packageSuffix) { found.append(beside) }
      guard SidebarDrop.isFolder(url),
        let walk = FileManager.default.enumerator(
          at: url, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsPackageDescendants])
      else { continue }
      for case let inner as URL in walk {
        if PackageScan.skipped.contains(inner.lastPathComponent) {
          walk.skipDescendants()
          continue
        }
        guard SidebarFileOps.isPackage(inner, suffix: packageSuffix), SidebarDrop.isFolder(inner) else {
          continue
        }
        found.append(inner)
        walk.skipDescendants()
      }
    }
    return found
  }

  /// Has the window's harness make each package among `copies` (a drop's copies) a new
  /// agent, then lists the packages afresh, within `window`. Nothing without the feature.
  /// Refusals are one alert; each refused package stays a copy.
  func newAgentsFromCopies(_ copies: [URL], window: MacroWindow? = nil) async {
    guard let harness = windowHarness, harness.offersNewAgentFromCopy else { return }
    var refused: [String] = []
    var made: [MicroSpace.ID] = []
    for package in packages(in: copies) {
      guard case let (space, path)? = place(of: package), let root = space.url,
        let location = harness.location(of: root)
      else { continue }
      if let why = await harness.newAgentFromCopy(location: location, path: path) {
        refused.append("\u{201C}\(package.lastPathComponent)\u{201D}: \(why)")
      } else if !made.contains(space.id) {
        made.append(space.id)
      }
    }
    within(window) {
      if !made.isEmpty { listPackageAgents(in: made) }
      if !refused.isEmpty {
        alert = AppAlert(
          title: refused.count == 1 ? "A copied agent stays a copy" : "Some copied agents stay copies",
          message: refused.joined(separator: "\n"))
      }
    }
  }

  /// What a copy's pane says, and the alert when one is started (the menus redesign,
  /// macs-14): Make a New Agent from This Copy is gone from the menu bar and the pane.
  nonisolated static let copyNote =
    "This agent is a copy of another and won\u{2019}t start. Ask an agent to give it a new id."

  // MARK: Make a New Agent from This Copy

  /// Whether a copy's row can be made a new agent: the window's harness offers it, and the
  /// copy's package is known.
  func canMakeNewAgentFromCopy(_ id: Session.ID) -> Bool {
    guard let session = store.session(id), session.packageNotice == .copy else { return false }
    return windowHarness?.offersNewAgentFromCopy == true && copyPlace(of: session) != nil
  }

  /// Why Make a New Agent from This Copy is greyed out; empty when it isn't.
  func newAgentFromCopyNote(_ id: Session.ID) -> String {
    guard let session = store.session(id), session.packageNotice == .copy else { return "" }
    if windowHarness?.offersNewAgentFromCopy != true {
      return "This window\u{2019}s harness can\u{2019}t make a new agent from a copy"
    }
    return copyPlace(of: session) == nil ? "Its package isn\u{2019}t known yet" : ""
  }

  /// A copy's row's Make a New Agent from This Copy: the harness gives the package a stamp
  /// of its own, and the list is read again; a refusal is an alert, in the window it was
  /// chosen in.
  func makeNewAgentFromCopy(_ id: Session.ID) {
    guard let session = store.session(id), let harness = windowHarness,
      case let (location, path)? = copyPlace(of: session)
    else { return }
    let title = session.title
    let microspace = session.microspaceID
    let window = macroWindow
    Task { @MainActor [weak self] in
      let why = await harness.newAgentFromCopy(location: location, path: path)
      guard let self else { return }
      self.within(window) {
        if let why {
          self.alert = AppAlert(title: "\(title) stays a copy", message: why)
        } else {
          self.listPackageAgents(in: [microspace])
        }
      }
    }
  }

  /// A copy's package as the harness names it: its microspace's location, and its path
  /// from the microspace's root.
  private func copyPlace(of session: Session) -> (String, String)? {
    guard let package = packageURL(of: session), case let (space, path)? = place(of: package),
      let root = space.url, let location = windowHarness?.location(of: root)
    else { return nil }
    return (location, path)
  }
}
