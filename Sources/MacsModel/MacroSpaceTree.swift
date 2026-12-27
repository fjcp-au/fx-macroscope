import Foundation
import MacsSharedCore

/// The sidebar's frame (fx-agents-arch's macrospace design, "The sidebar"): the folders,
/// microspaces and directories of the harness's navigation tree (`AppModel.navFrame`,
/// macs-12), nested as maha sends them. The macrospace folder itself is the tree's root,
/// drawn by the sidebar around these nodes.
package enum MacroSpaceTree {
  /// The root's key among the collapsed paths: the macrospace folder itself.
  package static let rootKey = "."

  package struct Node: Equatable, Identifiable {
    package init(path: String, name: String, kind: Kind, children: [Node] = []) {
      self.path = path
      self.name = name
      self.kind = kind
      self.children = children
    }

    package enum Kind: Equatable {
      /// A folder on the way to one or more microspaces.
      case folder
      /// A microspace: its rows are its conversations and shells, then the subdirectories
      /// a session is working in (`directory`), never its other subfolders.
      case microspace(MicroSpace.ID)
      /// A subdirectory of a microspace, shown only while a session is working in it or
      /// below it (`WorkdirTree`, the human, 7 Nov): its rows are the sessions working there,
      /// then its own such subdirectories. `workdir` is its path relative to the
      /// microspace, in `WorkdirForm`'s form.
      case directory(MicroSpace.ID, workdir: String)
    }

    /// Relative to the macrospace root, `/`-separated: the node's identity, and its key
    /// among the collapsed paths.
    package let path: String
    /// The directory's name as on disk.
    package let name: String
    package let kind: Kind
    /// A folder's folders and microspaces, in walk order; a microspace's or directory's
    /// subdirectories in use, in name order.
    package var children: [Node] = []

    package var id: String { path }

    /// The folder's name on disk: the path's last component. `name` is what the row says,
    /// which the scratch window sets to a microspace's title.
    package var folderName: String {
      path.split(separator: "/").last.map(String.init) ?? name
    }

    /// The microspaces at or below this node: what a collapsed folder's attention mark
    /// speaks for. A directory's is its microspace's.
    package var microspaces: [MicroSpace.ID] {
      switch kind {
      case .microspace(let id), .directory(let id, _): [id]
      case .folder: children.flatMap(\.microspaces)
      }
    }
  }

  /// The directory nodes under a microspace's node at `path`, from `WorkdirTree`'s: keyed
  /// as the microspace's path, a `/`, and the directory's path relative to it (a
  /// microspace holds no other, so no key collides with a microspace's).
  package static func directories(
    _ nodes: [WorkdirTree.Node], in id: MicroSpace.ID, under path: String
  ) -> [Node] {
    nodes.map { node in
      Node(
        path: path + "/" + node.path, name: node.name,
        kind: .directory(id, workdir: node.path),
        children: directories(node.children, in: id, under: path))
    }
  }
}
