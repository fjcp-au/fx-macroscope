import Foundation
import MacroHarness
import MacsModel
import MacsSharedCore

@testable import fx_macroscope

/// A stand-in for maha's levels, read from a test's scratch disk (macs-13: the app no longer
/// lists the disk itself, so a test of the files' rows opens levels as maha would).
///
/// - **Asked for:** it keeps what the app last asked open (`syncLevels`), and answers true on
///   every change, so the app asks again with the tree one step deeper, until nothing changes.
/// - **Each level** (`FakeNavTree.tree(of:)` applies them): the outline's rows of that row (its
///   agents, file agents' files and directories) with the folder's names on disk, by key; a
///   refusal as `denied`.
/// - **Hidden:** a dot name, or a tree key in `ignored` or under one (git's part, given by the
///   test); left out unless the app asked for hidden rows, or the outline has the row (it
///   holds an agent), as maha does.
@MainActor
final class DiskNavLevels: NavLevelChannel {
  let offersNavLevels = true
  /// The tree keys git would ignore (`ms/build`): the test's stand-in for git.
  var ignored: Set<String>
  private(set) var open: Set<String> = []
  private(set) var showsHidden = false

  init(ignored: Set<String> = []) {
    self.ignored = ignored
  }

  func syncLevels(open: Set<String>, showsHidden: Bool) -> Bool {
    guard open != self.open || showsHidden != self.showsHidden else { return false }
    self.open = open
    self.showsHidden = showsHidden
    return true
  }

  /// The level of the row `key`, over `outline` (the tree without levels).
  func level(_ key: String, outline: NavTreeStore, model: AppModel) -> NavLevel {
    var nodes = outline.children(of: key)
    guard let folder = url(of: key, model: model) else { return NavLevel(key: key, nodes: nodes) }
    let listing = SidebarFiles.listFromDisk(folder)
    if case .denied(let reason) = listing { return NavLevel(key: key, nodes: nodes, denied: reason) }
    let owner = owner(of: key, model: model)
    let microspaces = model.sidebarMicrospaceKeys
    for entry in listing.entries {
      let childKey = SidebarFiles.childKey(key, entry.name)
      let hidden = entry.isDot || isIgnored(childKey)
      let path = owner.map { String(childKey.dropFirst($0.count + 1)) } ?? childKey
      let known = nodes.firstIndex { node in
        entry.isDirectory ? node.key == childKey : node.kind == .file && node.path == path
      }
      if let known {
        nodes[known].hidden = nodes[known].hidden || hidden
        continue
      }
      if hidden, !showsHidden { continue }
      if entry.isDirectory {
        let kind: NavKind =
          microspaces[childKey] != nil ? .microspace : owner != nil ? .directory : .folder
        nodes.append(
          NavNode(
            key: childKey, kind: kind, label: entry.name,
            location: kind == .microspace ? childKey : nil, hidden: hidden))
      } else {
        nodes.append(
          NavNode(
            key: "file:" + (owner.map { $0 + "/" + path } ?? path), kind: .file,
            label: entry.name, path: path, hidden: hidden))
      }
    }
    return NavLevel(key: key, nodes: nodes.sorted(by: FakeNavTree.inOrder))
  }

  /// The row `key` is hidden: a dot name, or git-ignored. maha marks the outline's rows so too
  /// (`FakeNavTree`).
  func isHidden(_ key: String) -> Bool {
    (key as NSString).lastPathComponent.hasPrefix(".") || isIgnored(key)
  }

  /// The key is git-ignored, or inside a folder that is.
  private func isIgnored(_ key: String) -> Bool {
    ignored.contains { key == $0 || key.hasPrefix($0 + "/") }
  }

  /// The microspace the row `key` is in, or is: its key; nil above the microspaces.
  private func owner(of key: String, model: AppModel) -> String? {
    model.sidebarMicrospaceKeys.keys
      .filter { key == $0 || key.hasPrefix($0 + "/") }
      .max { $0.count < $1.count }
  }

  /// The row's folder on disk: in its microspace, else under the macrospace's root.
  private func url(of key: String, model: AppModel) -> URL? {
    if let owner = owner(of: key, model: model), let id = model.sidebarMicrospaceKeys[owner],
      let base = model.store.microspace(id)?.url
    {
      return key == owner ? base : base.appendingPathComponent(String(key.dropFirst(owner.count + 1)))
    }
    guard model.anonymous == nil, let root = model.macrospace?.root else { return nil }
    return key == MacroSpaceTree.rootKey ? root : root.appendingPathComponent(key)
  }
}

@MainActor
extension AppModel {
  /// The window's levels from the disk (`DiskNavLevels`), with `ignored` as git's: All Files
  /// lists the scratch macrospace's folders and files.
  @discardableResult
  func useDiskLevels(ignored: Set<String> = []) -> DiskNavLevels {
    let disk = DiskNavLevels(ignored: ignored)
    navLevelChannelOverride = disk
    syncNavLevels()
    return disk
  }
}
