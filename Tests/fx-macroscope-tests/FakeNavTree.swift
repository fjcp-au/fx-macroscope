import Foundation
import MacroHarness
import MacsModel
import MacsSharedCore

@testable import fx_macroscope

/// A stand-in for the harness's navigation tree (macs-12): the sidebar draws from the tree
/// alone, so a test model gets one built from its own store, shaped as maha 1.188.0 builds it
/// (fx-agents-arch's `2026-12-03-maha-builds-the-tree-design.md`, and maha's protocol's
/// Navigation tree). `openTestMacrospace` installs it as `navTreeSource`; a test that sends a
/// tree of its own (`navTree`) wins.
///
/// - **The order:** every list is one list, every kind together, by label in Finder's order
///   (`NavOrder`), ties by key (item 131403).
/// - **Root:** the window's microspaces with the folders on the way to them; the anonymous
///   window's one row each, by path.
/// - **Each microspace:** its named agents, keyed `agent:<ms>|<id>` with the package's path
///   as the id, at the folder of their package alone (macs-1: no home, no working directory;
///   an agent with no package at the root), among the directories
///   and the files a viewer or editor is on or a file agent is about, each file with its
///   agent's node (a viewer's agent counts while it is awake or has a conversation, as maha
///   lists a live agent's conversation).
/// - **Left out:** other files (a test that needs one sends its own tree, or opens levels
///   from the disk, `useDiskLevels`), an orphaned file agent's file with no viewer, named
///   agents with no conversation yet, and terminals, shells and reminders (the window's own
///   rows then put them where `sidebarPlace` says).
/// - **Levels:** with `DiskNavLevels` as the window's channel, each row it holds open; and the
///   outline's directories it calls hidden (a dot name, or git-ignored) marked so.
@MainActor
enum FakeNavTree {
  static func tree(of model: AppModel) -> NavTreeStore {
    var store = NavTreeStore()
    store.apply(.root(nodes: root(of: model)))
    let disk = model.navLevelChannelOverride as? DiskNavLevels
    for microspace in model.store.microspaces {
      guard let key = model.microspaceKey(microspace.id) else { continue }
      var nodes = rows(of: microspace.id, key: key, model: model)
      if let disk { nodes = marked(nodes, hidden: disk.isHidden) }
      store.apply(.microspace(location: key, nodes: nodes))
    }
    if let disk {
      let outline = store
      for key in disk.open { store.apply(.level(disk.level(key, outline: outline, model: model))) }
    }
    return store
  }

  /// The directories `isHidden` names marked hidden, all the way down.
  private static func marked(_ nodes: [NavNode], hidden isHidden: (String) -> Bool) -> [NavNode] {
    nodes.map { node in
      var node = node
      if node.kind == .directory, isHidden(node.key) { node.hidden = true }
      node.children = marked(node.children, hidden: isHidden)
      return node
    }
  }

  // MARK: The root

  private static func root(of model: AppModel) -> [NavNode] {
    let microspaces = model.store.microspaces.filter { $0.url != nil }
    if model.anonymous != nil {
      return
        microspaces.compactMap { microspace -> NavNode? in
          guard let key = model.microspaceKey(microspace.id) else { return nil }
          let label = (key as NSString).lastPathComponent
          return NavNode(key: key, kind: .microspace, label: label, location: key)
        }
        .sorted(by: inOrder)
    }
    let keys = microspaces.compactMap { microspace in
      model.microspaceKey(microspace.id).map { (microspace: microspace, key: $0) }
    }
    .sorted { $0.key.split(separator: "/").lexicographicallyPrecedes($1.key.split(separator: "/")) }
    var nodes: [NavNode] = []
    for (microspace, key) in keys {
      let label =
        model.isScratchWindow && microspace.isScratch
        ? microspace.title : (key as NSString).lastPathComponent
      let components = key.split(separator: "/").map(String.init)
      insert(key: key, label: label, components: components[...], under: "", into: &nodes)
    }
    return ordered(nodes)
  }

  /// Each list in Finder's order, all the way down.
  private static func ordered(_ nodes: [NavNode]) -> [NavNode] {
    nodes.map { node in
      var node = node
      node.children = ordered(node.children)
      return node
    }
    .sorted(by: inOrder)
  }

  /// maha's order (131403): by label in Finder's order, ties by key.
  static func inOrder(_ a: NavNode, _ b: NavNode) -> Bool {
    NavOrder.compare((a.label, a.key), (b.label, b.key))
  }

  /// Puts a microspace under its folders, making each folder the first time it's met.
  private static func insert(
    key: String, label: String, components: ArraySlice<String>, under parent: String,
    into nodes: inout [NavNode]
  ) {
    guard let name = components.first else { return }
    let path = parent.isEmpty ? name : parent + "/" + name
    if components.count == 1 {
      nodes.append(NavNode(key: key, kind: .microspace, label: label, location: key))
      return
    }
    if let index = nodes.firstIndex(where: { $0.key == path && $0.kind == .folder }) {
      insert(
        key: key, label: label, components: components.dropFirst(), under: path,
        into: &nodes[index].children)
    } else {
      var folder = NavNode(key: path, kind: .folder, label: name)
      insert(
        key: key, label: label, components: components.dropFirst(), under: path,
        into: &folder.children)
      nodes.append(folder)
    }
  }

  // MARK: A microspace's rows

  /// A row and the folders it sits in, from the microspace's root.
  private typealias Placed = (node: NavNode, session: Session?, place: [String])

  private static func rows(of id: MicroSpace.ID, key: String, model: AppModel) -> [NavNode] {
    var seen = Set<String>()
    var agents: [Placed] = []
    for session in model.store.sessions(in: id) where session.kind == .microAgent {
      // As maha sends it: a package agent's node id is its package's path and it sits in the
      // package's folder, whatever its home or working directory; the running session is
      // named in `session`. An old-store agent (no package) is its conversation's id, at
      // the root.
      guard
        let name = session.package
          ?? (session.savedConversation ?? session.announcedConversation
            ?? session.announcedStamp ?? session.conversationID),
        seen.insert(name).inserted
      else { continue }
      // The package's folder alone places a row; a session with no package is at the root,
      // as maha puts it (the home and the working directory never place a row).
      let place = WorkdirTree.place(package: session.package)
      let node = NavNode(
        key: "agent:\(key)|\(name)", kind: .agent, label: session.title, id: name,
        session: model.harnessSessionID(of: session))
      agents.append((node, session, place.map { $0.split(separator: "/").map(String.init) } ?? []))
    }
    // Each file with an agent and each open file, its agent under it, as maha sends them;
    // an open file's agent is the live one attached to it (103935).
    var agentOf: [String: String] = [:]
    var paths: [String] = []
    for conversation in model.fileConversations[id] ?? [] {
      guard let about = conversation.about, !about.orphaned else { continue }
      if agentOf[about.path] == nil { paths.append(about.path) }
      agentOf[about.path] = agentOf[about.path] ?? conversation.id
    }
    for viewer in model.viewers where viewer.microspaceID == id {
      if !paths.contains(viewer.path) { paths.append(viewer.path) }
      if agentOf[viewer.path] == nil, !model.attachedAgents(ofFile: viewer.path, in: id).isEmpty {
        agentOf[viewer.path] = "live:\(viewer.path)"
      }
    }
    let files: [Placed] = paths.map { path in
      let components = path.split(separator: "/").map(String.init)
      let agent = agentOf[path].map {
        NavNode(key: "agent:\(key)|\($0)", kind: .agent, label: "Agent", id: $0)
      }
      let file = NavNode(
        key: key + "/" + path, kind: .file, label: components.last ?? path,
        children: agent.map { [$0] } ?? [], path: path)
      return (file, nil, Array(components.dropLast()))
    }
    return level(agents + files, depth: 0, under: key)
  }

  /// The rows at one level, in maha's order: the agents and files placed here and a
  /// directory for each next component, together.
  private static func level(_ placed: [Placed], depth: Int, under key: String) -> [NavNode] {
    let here = placed.filter { $0.place.count == depth }.map(\.node)
    var below: [String: [Placed]] = [:]
    for item in placed where item.place.count > depth {
      below[item.place[depth], default: []].append(item)
    }
    let directories = below.keys.map { name in
      let path = key + "/" + name
      return NavNode(
        key: path, kind: .directory, label: name,
        children: level(below[name] ?? [], depth: depth + 1, under: path))
    }
    return (here + directories).sorted(by: inOrder)
  }
}

extension MicroSpaceStore {
  /// Gives a test agent a package in `folder` (a path from the microspace root, "." for the
  /// root), named for its conversation's slug as the folder agents' are: the package puts the
  /// row there, as maha does (macs-1, 142506), where a home or a directory would not.
  func recordPackageIn(_ id: Session.ID, folder: String) {
    let saved = session(id)?.savedConversation
    // Without a conversation, the session's own id keeps two such agents in two packages.
    let slug = saved.flatMap { Conversation.slug(of: $0) } ?? saved ?? "agent-\(id)"
    let name = "\(slug).agent-test"
    recordPackage(id, package: folder == "." ? name : "\(folder)/\(name)", notice: nil)
  }
}
