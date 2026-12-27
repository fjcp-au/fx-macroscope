import Foundation

/// One name in a folder: names only (the app never reads a file's contents to list it;
/// reading and writing contents stays with fx-microtoolbox's processes).
package struct FileEntry: Hashable, Sendable {
  package init(name: String, isDirectory: Bool) {
    self.name = name
    self.isDirectory = isDirectory
  }

  package let name: String
  package let isDirectory: Bool

  /// A dot file or folder.
  package var isDot: Bool { name.hasPrefix(".") }
}

/// What listing a folder found.
package enum DirectoryListing: Equatable, Sendable {
  /// Its names, folders and files, in no particular order.
  case entries([FileEntry])
  /// macOS refused (a protected folder): the reason.
  case denied(String)
  /// Not there, or not a folder: nothing to list.
  case missing

  package var entries: [FileEntry] {
    if case .entries(let entries) = self { entries } else { [] }
  }
}

/// Helpers for files and their tree keys. The navigation column's files come from the
/// harness's levels (`docs/designs/navigation-levels.md`); FXMacroscope lists a folder
/// itself only where it needs the names for its own work (a scratch folder's notes).
package enum SidebarFiles {
  /// Lists a folder from the disk: its names, each a folder or not (a link to a folder
  /// counts as one). An agent's package (`isHiddenPackage`) is left out: its agent's row
  /// stands for it.
  package static func listFromDisk(_ folder: URL) -> DirectoryListing {
    let manager = FileManager.default
    let names: [String]
    do {
      names = try manager.contentsOfDirectory(atPath: folder.path)
    } catch let error as NSError {
      if error.domain == NSCocoaErrorDomain, error.code == NSFileReadNoPermissionError {
        return .denied(Self.deniedReason)
      }
      if error.domain == NSPOSIXErrorDomain, error.code == Int(EPERM) || error.code == Int(EACCES) {
        return .denied(Self.deniedReason)
      }
      return .missing
    }
    let archived = folder.standardizedFileURL.pathComponents.contains(ConversationIndex.archiveName)
    return .entries(
      names.compactMap { name in
        var isDirectory: ObjCBool = false
        let exists = manager.fileExists(
          atPath: folder.appendingPathComponent(name).path, isDirectory: &isDirectory)
        let entry = FileEntry(name: name, isDirectory: exists && isDirectory.boolValue)
        return isHiddenPackage(entry, archived: archived) ? nil : entry
      })
  }

  /// The extension of an agent's package (fx-microprotocol 6.11.0, `docs/agent-packages.md`).
  package static let packageExtension = "agent"

  /// The folder a home keeps its new agents' packages in (103537).
  package static let agentsFolderName = "agents"

  /// Whether navigation hides `entry`: an agent's package, a folder named `*.agent`, hidden
  /// behind its file (a file agent's, `notes.md.agent`) or shown as its agent's row (a folder
  /// agent's), as fx-agents-arch's agent packages design has it. A package under a
  /// `z_archive` folder (`archived`) is archived, and shows like any file there. The
  /// `agents/` folder new packages are made in is hidden too: it holds only packages and their
  /// `z_archive/`, and the rule is fx-microprotocol's, a folder named `agents` (105021).
  package static func isHiddenPackage(_ entry: FileEntry, archived: Bool) -> Bool {
    guard entry.isDirectory, !archived else { return false }
    if entry.name == agentsFolderName { return true }
    let suffix = "." + packageExtension
    return entry.name.hasSuffix(suffix) && entry.name.count > suffix.count
  }

  /// Why a folder can't be listed.
  package static let deniedReason =
    "macOS doesn't let FXMacroscope list this folder (Privacy & Security › Files and Folders)"

  /// A child's tree key: its name under the root (`.`), else the parent's key, `/`, its
  /// name.
  package static func childKey(_ parent: String, _ name: String) -> String {
    parent == MacroSpaceTree.rootKey ? name : parent + "/" + name
  }

  /// A URL's path, standardized, with no trailing `/`.
  package static func path(_ url: URL) -> String {
    let path = url.standardizedFileURL.path
    return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
  }
}
