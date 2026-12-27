import Foundation
import MacroHarness
import MacsSharedCore
import MacsTerminal
import MacsTestSupport
import Testing

@testable import fx_macroscope
import MacsModel

/// The tabs drawn from the harness's tree (fx-agents-arch's
/// `2026-12-03-maha-builds-the-tree-design.md`): maha's rows and order, the app's own rows
/// beside them (macs-10), maha's levels under All Files (macs-13), and no microspace with no
/// tree.
@MainActor
struct NavTreeSidebarTests {
  let factory = FakeSessionPaneFactory()
  let model: AppModel
  let root = "/tmp/nav-tree-ms"

  init() {
    model = AppModel(factory: factory, validate: { .success($0) })
  }

  private func open(filter: AgentFilter, starred: Set<String> = []) {
    model.openTestMacrospace(
      root, microspaces: [root + "/group/a", root + "/c"],
      conversations: [root + "/c": ["x", "y"].map { conversation($0, starred: starred) }],
      filter: filter)
  }

  private func stamp(_ name: String) -> String { "2026-11-01-090000+1100-" + name }

  /// x was active more recently than y, so the builders list x first; maha's tree lists y
  /// first, so a test that sees y first saw the tree.
  private func conversation(_ name: String, starred: Set<String> = []) -> Conversation {
    let lastActive = name == "x" ? Date.now : Date.now.addingTimeInterval(-3600)
    return Conversation(
      id: stamp(name), lastActive: lastActive, lock: .free, isStarred: starred.contains(name))
  }

  private var c: MicroSpace.ID { MicroSpace(url: URL(fileURLWithPath: root + "/c")).id }

  /// maha's tree: `c`'s agents `y`, `x` and `z` (one the app doesn't know), in that order.
  private func sendTree() {
    var tree = NavTreeStore()
    let agents = ["y", "x", "z"].map(agent).joined(separator: ",")
    let lines = [
      #"{"type":"nav-root","nodes":[{"key":"group","kind":"folder","label":"group","children":[{"key":"group/a","kind":"microspace","label":"a","children":[],"location":"group/a"}]},{"key":"c","kind":"microspace","label":"c","children":[],"location":"c"}]}"#,
      #"{"type":"nav-microspace","location":"c","nodes":["# + agents + "]}",
    ]
    for line in lines {
      let message = NavTreeMessage(line: line)
      #expect(message != nil, "scopekit reads the line")
      if let message { tree.apply(message) }
    }
    model.navTree = tree
  }

  private func agent(_ name: String) -> String {
    let id = stamp(name)
    return #"{"key":"agent:\#(id)","kind":"agent","label":"\#(name)","children":[],"id":"\#(id)"}"#
  }

  /// The rows as `depth:label`: a container by its name, an agent by its conversation's last
  /// word, a session with none as `session`; the other rows are left out.
  private func rows() -> [String] {
    model.sidebarItems.compactMap { item in
      let label: String
      switch item.kind {
      case .root: label = "root"
      case .macromail: label = "macromail"
      case .folder(let node): label = node.name + "/"
      case .directory(let node): label = node.name + "/"
      case .microspace(_, let node): label = node.name + "*"
      case .session(let id):
        label = model.store.session(id)?.savedConversation
          .map { String($0.split(separator: "-").last ?? "") } ?? "session"
      default: return nil
      }
      return "\(item.depth):" + label
    }
  }

  /// The rows directly under `c`, as `rows()` gives them.
  private func rowsUnderC() throws -> [String] {
    let rows = rows()
    let index = try #require(rows.firstIndex(of: "1:c*"))
    return Array(rows[(index + 1)...].prefix { $0.hasPrefix("2:") })
  }

  @Test func theAgentsTabListsMahasAgentsInMahasOrder() throws {
    open(filter: .all)
    sendTree()
    #expect(try rowsUnderC().prefix(2) == ["2:y", "2:x"])
  }

  /// 142506: a running agent the tree has no node for yet (a start, or a relaunch before the
  /// tree arrives) must show at its package's folder, never the microspace's own row.
  @Test func anAgentTheTreeLacksShowsAtItsPackagesFolder() throws {
    open(filter: .all)
    sendTree()
    let session = try #require(model.store.addSession(to: c))
    model.store.recordPackage(session.id, package: "sub/dir/lost.agent", notice: nil)
    // Read again after the record: `session` is the value from before it.
    let recorded = try #require(model.store.session(session.id))
    #expect(model.sidebarPlace(recorded) == "sub/dir", "today nil: the microspace's own row")
  }

  /// 105021: a package made in an `agents/` folder shows at the folder above it, not an
  /// `agents` row.
  @Test func anAgentInAnAgentsFolderShowsAtTheFolderAbove() throws {
    open(filter: .all)
    sendTree()
    let session = try #require(model.store.addSession(to: c))
    model.store.recordPackage(session.id, package: "sub/dir/agents/lost.agent", notice: nil)
    let recorded = try #require(model.store.session(session.id))
    #expect(model.sidebarPlace(recorded) == "sub/dir", "today sub/dir/agents")
  }

  @Test func anAgentTheAppDoesNotKnowIsLeftOut() throws {
    open(filter: .all)
    sendTree()
    #expect(try rowsUnderC() == ["2:y", "2:x"], "z has no row")
  }

  @Test func theActiveTabLeavesOutAgentsNotRunning() throws {
    open(filter: .active)
    sendTree()
    _ = try #require(model.newSession(in: c, conversation: stamp("x")))
    #expect(try rowsUnderC() == ["2:x"], "x runs, once; y doesn't")
  }

  /// 135300: Attention lists the agent whose icon is red (a failed start), and no calm one.
  @Test func theAttentionTabListsOnlyTheAgentsWhoseIconIsRed() throws {
    open(filter: .attention)
    sendTree()
    // x is the row the macrospace restored for its conversation (one row per conversation,
    // as in the app: a failed start is that row, not a second one); y is started fresh.
    let x = try #require(
      model.store.sessions(in: c).first { $0.savedConversation == stamp("x") }?.id)
    let y = try #require(model.newSession(in: c, conversation: stamp("y")))
    // A fresh session has no status yet, which is red (unknown): make both calm first.
    model.store.recordAgentStatus(x, .idle)
    model.store.recordAgentStatus(y, .idle)
    // The last one made is the selected row, and the selected row always lists.
    #expect(try rowsUnderC() == ["2:y"], "nothing is red; only the selected y stays")
    model.store.markStartFailed(x)
    #expect(
      try rowsUnderC().sorted() == ["2:x", "2:y"], "x failed, so its icon is red; y is selected")
  }

  /// Each running agent shows once, in the tree's order: the node takes the live row, not
  /// the ended row for the same conversation, which would leave the live one unclaimed.
  @Test func runningAgentsShowOnceInTheTreesOrder() throws {
    open(filter: .active)
    sendTree()
    _ = try #require(model.newSession(in: c, conversation: stamp("x")))
    _ = try #require(model.newSession(in: c, conversation: stamp("y")))
    #expect(try rowsUnderC() == ["2:y", "2:x"])
  }

  @Test func theAppsOwnRowStaysUnderItsMicrospace() throws {
    open(filter: .active)
    sendTree()
    _ = try #require(model.newSession(in: c))
    let rows = rows()
    _ = try #require(rows.firstIndex(of: "1:c*"))
    #expect(!rows.contains("2:session"), "no row until the listing brings it")
  }

  /// maha sends a starred agent first (item 230656): the app's own row, whose name sorts
  /// before it, goes after it, not before.
  @Test func aStarredAgentStaysAheadOfTheAppsOwnRow() throws {
    open(filter: .all, starred: ["y"])
    sendTree()
    _ = try #require(model.newSession(in: c))
    let rows = try rowsUnderC()
    #expect(rows.first == "2:y", "the starred agent is first")
  }

  @Test func theAllFilesTabListsMahasAgentsFirstInMahasOrder() throws {
    open(filter: .allFiles)
    sendTree()
    #expect(try rowsUnderC().prefix(2) == ["2:y", "2:x"])
    #expect(rows().contains("1:group/"), "maha's folder, with no disk behind it")
  }

  /// With no tree (macs-12: the app's builders are gone), the sidebar lists no microspaces.
  @Test func withNoTreeNoMicrospaceIsListed() {
    open(filter: .all)
    model.navTreeSource = nil
    #expect(model.navTree == nil)
    #expect(model.sidebarTree.isEmpty)
    #expect(!rows().contains("1:c*"))
  }

  /// A harness that has gone, or doesn't offer `nav-tree`, takes the copy with it.
  @Test func theTreeGoesWithTheOffer() {
    open(filter: .all)
    sendTree()
    #expect(model.navTree != nil)
    model.navTreeChanged()
    #expect(model.navTree == nil)
  }

  @Test func theTreesContainersStartOpen() {
    open(filter: .all)
    sendTree()
    #expect(model.sidebarOpenByDefault.isSuperset(of: ["group", "group/a", "c"]))
  }

  /// A microspace that arrives after the tree: where the tree puts its agents is worked out
  /// again, so y sits in `docs`, not at `c`'s own row.
  @Test func aMicrospaceArrivingAfterTheTreeGetsItsAgentsPlaces() {
    let a = root + "/group/a"
    let cPath = root + "/c"
    model.openTestMacrospace(root, microspaces: [a], filter: .all)
    let lines = [
      #"{"type":"nav-root","nodes":[{"key":"c","kind":"microspace","label":"c","children":[],"location":"c"}]}"#,
      #"{"type":"nav-microspace","location":"c","nodes":[{"key":"c/docs","kind":"directory","label":"docs","children":["#
        + agent("y") + "]}]}",
    ]
    var tree = NavTreeStore()
    for line in lines {
      let message = NavTreeMessage(line: line)
      #expect(message != nil, "scopekit reads the line")
      if let message { tree.apply(message) }
    }
    model.navTree = tree
    #expect(model.navAgentPlaces[c] == nil, "c isn't the window's yet")
    model.walk = { _ in [a, cPath].map { URL(fileURLWithPath: $0) } }
    model.refresh()
    #expect(model.navAgentPlaces[c]?[stamp("y")] == "docs")
  }

  /// The row keys are worked out once per change of the microspaces (144654): the list's
  /// pass asks once per agent row, and each ask standardized every microspace's URL.
  @Test func theMicrospaceKeysAreWorkedOutOncePerChangeOfMicrospaces() {
    open(filter: .all)
    let before = model.microspaceKeysComputed
    let keys = model.sidebarMicrospaceKeys
    for _ in 0..<50 { #expect(model.sidebarMicrospaceKeys == keys) }
    #expect(model.microspaceKeysComputed - before <= 1, "fifty more asks worked them out at most once")
    #expect(Set(keys.keys) == ["group/a", "c"])
    // A microspace arriving makes them again, with its key.
    let d = root + "/group/d"
    model.walk = { _ in [root + "/group/a", root + "/c", d].map { URL(fileURLWithPath: $0) } }
    model.refresh()
    #expect(Set(model.sidebarMicrospaceKeys.keys) == ["group/a", "c", "group/d"], "the new one has its key")
    let again = model.microspaceKeysComputed
    _ = model.sidebarMicrospaceKeys
    #expect(model.microspaceKeysComputed == again, "and held after")
  }
}

/// All Files and Selected with a tree that has levels (macs-13): the level's rows in maha's
/// order, a gone file adds no row, the app's frame fills in, and Selected reads the disk for
/// the selected file alone.
@MainActor
struct NavTreeFilesTabTests {
  let model: AppModel
  let scratch: ScratchDir
  let root: URL
  let channel = FakeNavLevelChannel()

  /// On disk: microspace `c` with `docs/guide.md`, `src/` and `notes.md`.
  init() throws {
    model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    scratch = try ScratchDir()
    root = scratch.url.appendingPathComponent("ms").standardizedFileURL
    for folder in ["ms/c/docs", "ms/c/src"] { try scratch.dir(folder) }
    for file in ["ms/c/notes.md", "ms/c/docs/guide.md"] { try scratch.file(file) }
  }

  private func stamp(_ name: String) -> String { "2026-11-01-090000+1100-" + name }

  /// x was active more recently than y, so the builders would list x first.
  private func open(filter: AgentFilter, starred: Set<String> = []) {
    let c = root.appendingPathComponent("c").path
    let conversations = ["x", "y"].map { name in
      Conversation(
        id: stamp(name), lastActive: name == "x" ? Date.now : Date.now.addingTimeInterval(-3600),
        lock: .free, isStarred: starred.contains(name))
    }
    model.navLevelChannelOverride = channel
    model.openTestMacrospace(
      root.path, microspaces: [c], conversations: [c: conversations], filter: filter)
    sendTree()
  }

  /// maha's tree for `c`: agents `y` and `x`, directory `docs` with a file node on
  /// `docs/guide.md`, a file node on `notes.md` and a gone one on `old.md`; with `c`'s level
  /// (those, and `src`) and `c/docs`'s (`guide.md`).
  private func sendTree() {
    func agent(_ name: String) -> String {
      let id = stamp(name)
      return #"{"key":"agent:\#(id)","kind":"agent","label":"\#(name)","children":[],"id":"\#(id)"}"#
    }
    func file(_ path: String, gone: Bool = false) -> String {
      let name = (path as NSString).lastPathComponent
      let mark = gone ? #","gone":true"# : ""
      return #"{"key":"file:\#(path)","kind":"file","label":"\#(name)","children":[],"path":"\#(path)"\#(mark)}"#
    }
    let docs =
      #"{"key":"c/docs","kind":"directory","label":"docs","children":["# + file("docs/guide.md") + "]}"
    let nodes = [agent("y"), agent("x"), docs, file("notes.md"), file("old.md", gone: true)]
    let lines = [
      #"{"type":"nav-root","nodes":[{"key":"c","kind":"microspace","label":"c","children":[],"location":"c"}]}"#,
      #"{"type":"nav-microspace","location":"c","nodes":["# + nodes.joined(separator: ",") + "]}",
    ]
    var tree = NavTreeStore()
    for line in lines {
      let message = NavTreeMessage(line: line)
      #expect(message != nil, "scopekit reads the line")
      if let message { tree.apply(message) }
    }
    func directory(_ key: String) -> NavNode {
      NavNode(key: key, kind: .directory, label: (key as NSString).lastPathComponent)
    }
    func fileNode(_ path: String, gone: Bool = false) -> NavNode {
      NavNode(
        key: "file:c/" + path, kind: .file, label: (path as NSString).lastPathComponent,
        path: path, gone: gone)
    }
    let agents = ["y", "x"].map { name in
      NavNode(key: "agent:c|" + stamp(name), kind: .agent, label: name, id: stamp(name))
    }
    tree.apply(
      .level(
        NavLevel(
          key: "c",
          nodes: agents + [
            directory("c/docs"), fileNode("notes.md"), fileNode("old.md", gone: true),
            directory("c/src"),
          ])))
    tree.apply(.level(NavLevel(key: "c/docs", nodes: [fileNode("docs/guide.md")])))
    model.navTree = tree
    model.syncNavLevels()
  }

  /// The rows as `depth:label`: a container by its name, a file as `file:<name>`, an agent by
  /// its conversation's last word; the other rows are left out.
  private func rows() -> [String] {
    model.sidebarItems.compactMap { item in
      let label: String
      switch item.kind {
      case .root: label = "root"
      case .folder(let node), .directory(let node): label = node.name + "/"
      case .microspace(_, let node): label = node.name + "*"
      case .file(let file): label = "file:" + file.name
      case .orphan(let orphan): label = "orphan:" + orphan.name
      case .session(let id):
        label = model.store.session(id)?.savedConversation
          .map { String($0.split(separator: "-").last ?? "") } ?? "session"
      default: return nil
      }
      return "\(item.depth):" + label
    }
  }

  /// The rows under `c` at `depth`, whatever is open below them.
  private func rowsUnderC(depth: Int = 2) throws -> [String] {
    let rows = rows()
    let index = try #require(rows.firstIndex(of: "1:c*"))
    return rows[(index + 1)...].prefix { !$0.hasPrefix("0:") && !$0.hasPrefix("1:") }
      .filter { $0.hasPrefix("\(depth):") }
  }

  @Test func allFilesListsTheLevelInMahasOrder() throws {
    open(filter: .allFiles)
    #expect(
      try rowsUnderC() == ["2:y", "2:x", "2:docs/", "2:file:notes.md", "2:src/"],
      "maha's order, each row once; old.md gone")
  }

  @Test func anOpenDirectoryListsItsLevel() throws {
    open(filter: .allFiles)
    model.setExpanded("c/docs", true)
    #expect(try rowsUnderC(depth: 3) == ["3:file:guide.md"], "once")
  }

  /// 135300: Attention lists no file, so a favourite file's click widens from Active, as it
  /// did from Selected, until the file's row is listed.
  @Test func aFavouriteFilesClickAtAttentionListsItsRow() throws {
    open(filter: .attention)
    #expect(!rows().contains("2:file:notes.md"), "Attention lists no file")
    let favourite = AppModel.Favourite(
      key: "c/notes.md", name: "notes.md",
      url: root.appendingPathComponent("c/notes.md"), isFolder: false)
    model.openFavouriteFile(favourite)
    #expect(rows().contains("2:file:notes.md"), "the file's row is listed")
    #expect(model.macroWindow.agentFilter != .attention)
  }

  @Test func selectedListsOnlyTheSelectedFile() throws {
    open(filter: .allFiles)
    #expect(rows().contains("2:file:notes.md"))
    model.selectTreeRow("c/notes.md")
    model.setAgentFilter(.selected)
    #expect(try rowsUnderC() == ["2:file:notes.md"], "no agent, folder or other file")
  }
}

/// The sidebar's copy of the tree through a real window harness (over a fake connection):
/// it comes with the harness's `nav-tree` lines, and goes when the harness exits.
@MainActor
struct NavTreeHarnessTests {
  typealias FakeConnection = WindowHarnessTests.FakeConnection

  private final class Made { var value: [FakeConnection] = [] }

  private func settle() async {
    for _ in 0..<3 {
      await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
    }
  }

  @Test func theTreeGoesWhenTheHarnessExits() async throws {
    let scratch = try ScratchDir()
    let root = scratch.url.appendingPathComponent("ms").standardizedFileURL
    try scratch.dir("ms/a")
    let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    let made = Made()
    model.makeHarness = { root in
      WindowHarness(root: root) { _, deliver in
        let connection = FakeConnection(deliver: deliver)
        made.value.append(connection)
        return connection
      }
    }
    model.openTestMacrospace(
      root.path, microspaces: [root.appendingPathComponent("a").path], filter: .all)
    try #require(model.windowHarness).start()
    let connection = try #require(made.value.last)
    connection.feed(
      #"{"type":"hello","protocol":1,"version":"0.9.0","kinds":["agent","mover","terminal","viewer","editor"],"root":"\#(root.path)","client":1,"features":["nav-tree"]}"#
    )
    await settle()
    // The hello copies the harness's empty tree: nothing to draw until its lines come.
    #expect(model.navTree?.isEmpty != false, "no tree before its lines")
    connection.feed(
      #"{"type":"nav-root","nodes":[{"key":"a","kind":"microspace","label":"a","children":[],"location":"a"}]}"#
    )
    connection.feed(#"{"type":"nav-microspace","location":"a","nodes":[]}"#)
    await settle()
    #expect(model.navTree?.isEmpty == false, "the harness's tree is copied")
    connection.deliver(.exited(1))
    await settle()
    #expect(model.navTree == nil, "the copy goes with the harness")
  }
}

/// 135300: at Attention a shell is listed only when its own icon is red (`isWaitingOnYou`).
@MainActor
struct NavTreeShellAttentionTests {
  let model = AppModel(
    factory: ProtocolPaneFactory(),
    launch: { _, microspace, _ in
      LaunchCommand(
        executable: "/nonexistent/fx-microharness", arguments: [], environment: [:],
        currentDirectory: microspace.url ?? URL(fileURLWithPath: "/tmp"))
    },
    validate: { .success($0) })
  let root = "/tmp/nav-tree-shell-attention"

  @Test func aRedAgentListsItsRedShellAndNotItsCalmOne() throws {
    model.openTestMacrospace(root, microspaces: [root + "/c"], filter: .attention)
    let stamp = "2026-11-01-090000+1100-x"
    func shell(_ name: String) -> String {
      #"{"key":"shell:x/\#(name)","kind":"shell","label":"\#(name)","children":[],"shell":"\#(name)"}"#
    }
    let lines = [
      #"{"type":"nav-root","nodes":[{"key":"c","kind":"microspace","label":"c","children":[],"location":"c"}]}"#,
      #"{"type":"nav-microspace","location":"c","nodes":[{"key":"agent:\#(stamp)","kind":"agent","label":"x","children":["#
        + shell("1") + "," + shell("2") + #"],"id":"\#(stamp)"}]}"#,
    ]
    var tree = NavTreeStore()
    for line in lines {
      let message = NavTreeMessage(line: line)
      #expect(message != nil, "scopekit reads the line")
      if let message { tree.apply(message) }
    }
    model.navTree = tree
    let c = MicroSpace(url: URL(fileURLWithPath: root + "/c")).id
    let x = try #require(model.newSession(in: c, conversation: stamp))
    model.store.recordAgentStatus(x, .failed)
    let pane = try #require(model.pane(for: x) as? ProtocolPane)
    pane.shells.update([
      HarnessShell(name: "1", status: .needsApproval), HarnessShell(name: "2", status: .idle),
    ])
    let listed = SidebarBuild(model: model).nav.listed
    #expect(listed.contains("agent:" + stamp), "the agent is red")
    #expect(listed.contains("shell:x/1"), "the red shell is listed")
    #expect(!listed.contains("shell:x/2"), "the calm shell is not")
  }
}
