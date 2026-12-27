import Foundation
import Testing

@testable import fx_macroscope
import MacsModel
import MacsTestSupport

/// Settings… (arch's settings design, macs-a): each pane lists the right files, the target
/// follows the selection of the window last in front, and Open makes a missing file. The
/// Agent pane (macs-b) shows the agent's pins from `meta.json`, and "—" for its live rows
/// while it isn't running. No window is made: the window itself is an `Outside…` suite's.
@MainActor
struct SettingsPaneTests {
  let factory = FakeSessionPaneFactory()
  let model: AppModel
  let root = "/tmp/settings-ms"

  init() {
    model = AppModel(factory: factory, validate: { .success($0) })
  }

  private func open(
    _ conversation: Conversation = Conversation(
      id: "2026-11-01-090000+1100-x", lastActive: .now, lock: .free)
  ) throws -> Session.ID {
    model.readMailAddress = { _ in "code" }
    model.openTestMacrospace(
      root, microspaces: [root + "/group/a", root + "/c"],
      conversations: [root + "/group/a": [conversation]])
    let id = MicroSpace(url: URL(fileURLWithPath: root + "/group/a")).id
    return try #require(model.store.sessions(in: id).first?.id)
  }

  // MARK: The file table

  @Test func theUserPaneListsTheUsersFilesInOrder() {
    let dir = URL(fileURLWithPath: "/tmp/fx-agents", isDirectory: true)
    let files = SettingsFiles.user(directory: dir)
    #expect(
      files.map(\.name)
        == ["macrospace.toml", "macrospace.local.toml", "microspace.toml", "microspace.local.toml"])
    #expect(files.map(\.url.path) == files.map { dir.appendingPathComponent($0.name).path })
    #expect(
      files.map(\.reach) == [
        .everyMacrospace, .everyMacrospaceNotShared, .everyMicrospace, .everyMicrospaceNotShared,
      ])
    #expect(files.map(\.kind) == [.macrospace, .macrospace, .microspace, .microspace])
    #expect(files.map(\.shipped) == [false, false, true, false], "the shipped defaults: no Open")
    #expect(files.map(\.note) == [nil, nil, SettingsFiles.shippedNote, nil])
  }

  /// 003724: each tab's files and small lines, in the design's order (macrospace files
  /// before microspace files, each shared file before its `.local`).
  @Test func eachTabsFilesAndSmallLinesAreInTheDesignsOrder() {
    func rows(_ files: [SettingsFiles.File]) -> [String] {
      files.map { file in
        let name = file.name.split(separator: "/").last.map(String.init) ?? file.name
        return name + ": " + SettingsState.smallLine(file, exists: true)
          + (file.note.map { ", then " + $0 } ?? "")
      }
    }
    let dir = URL(fileURLWithPath: "/tmp/fx-agents", isDirectory: true)
    #expect(
      rows(SettingsFiles.user(directory: dir)) == [
        "macrospace.toml: every macrospace on this Mac",
        "macrospace.local.toml: every macrospace on this Mac, not shared",
        "microspace.toml: every microspace on this Mac, then " + SettingsFiles.shippedNote,
        "microspace.local.toml: every microspace on this Mac, not shared",
      ])
    #expect(
      rows(SettingsFiles.macrospace(root: URL(fileURLWithPath: root, isDirectory: true))) == [
        "config.toml: committed", "config.local.toml: this Mac only",
        "microspace.toml: committed", "microspace.local.toml: this Mac only",
      ])
    #expect(
      rows(SettingsFiles.microspace(root: URL(fileURLWithPath: root + "/c", isDirectory: true)))
        == ["config.toml: committed", "config.local.toml: this Mac only"])
  }

  /// 003724: "not made yet" ends the small line, so it never sits beside the heading.
  @Test func notMadeYetEndsTheSmallLine() {
    let file = SettingsFiles.macrospace(root: URL(fileURLWithPath: root, isDirectory: true))[3]
    #expect(SettingsState.smallLine(file, exists: true) == "this Mac only")
    #expect(SettingsState.smallLine(file, exists: false) == "this Mac only · not made yet")
  }

  @Test func theMacrospacePaneListsItsConfigThenItsMicrospacesDefaults() {
    let files = SettingsFiles.macrospace(root: URL(fileURLWithPath: root, isDirectory: true))
    #expect(
      files.map(\.url.path)
        == [
          root + "/.macrospace/config.toml", root + "/.macrospace/config.local.toml",
          root + "/.macrospace/microspace.toml", root + "/.macrospace/microspace.local.toml",
        ])
    #expect(files.map(\.name).allSatisfy { $0.hasPrefix(".macrospace/") })
    #expect(files.map(\.reach) == [.committed, .thisMac, .committed, .thisMac])
    #expect(files.map(\.kind) == [.macrospace, .macrospace, .microspace, .microspace])
    #expect(!files.contains { $0.shipped })
  }

  @Test func theMicrospacePaneListsItsConfigAndItsLocalOne() {
    let ms = root + "/group/a"
    let files = SettingsFiles.microspace(root: URL(fileURLWithPath: ms, isDirectory: true))
    #expect(
      files.map(\.url.path) == [ms + "/.microspace/config.toml", ms + "/.microspace/config.local.toml"])
    #expect(files.map(\.name) == [".microspace/config.toml", ".microspace/config.local.toml"])
    #expect(files.map(\.reach) == [.committed, .thisMac])
    #expect(files.map(\.kind) == [.microspace, .microspace])
    #expect(files.map(\.note) == [nil, nil], "no recipient note (003724)")
  }

  @Test func eachPaneSaysWhenAChangeApplies() {
    #expect(SettingsFiles.Pane.allCases == [.user, .macrospace, .microspace, .agent])
    #expect(SettingsFiles.Pane.allCases.map(\.title) == ["User", "Macrospace", "Microspace", "Agent"])
    #expect(SettingsFiles.Pane.user.footer == SettingsFiles.Pane.macrospace.footer)
    #expect(SettingsFiles.Pane.microspace.footer?.contains("restart an agent") == true)
    #expect(SettingsFiles.Pane.agent.footer == nil)
  }

  // MARK: The target

  @Test func withNoWindowOnlyTheUserPaneHasATarget() {
    #expect(SettingsTarget.of(nil) == .empty)
    #expect(SettingsTarget.of(model) == .empty, "an empty window: no macrospace")
    let state = SettingsState(userDirectory: URL(fileURLWithPath: "/tmp/fx-agents"))
    #expect(state.headline(for: .user, target: .empty).isSet)
    for pane in [SettingsFiles.Pane.macrospace, .microspace, .agent] {
      #expect(state.headline(for: pane, target: .empty).title == SettingsTarget.noWindow)
      #expect(state.files(for: pane, target: .empty) == nil)
    }
  }

  @Test func theRootRowSetsTheMacrospaceAlone() throws {
    _ = try open()
    model.selectTreeRow(MacroSpaceTree.rootKey)
    let target = SettingsTarget.of(model)
    let space = try #require(target.macrospace.value)
    #expect(space.name == model.displayName)
    #expect(space.root.standardizedFileURL.path == root)
    #expect(target.microspace == .unset(SettingsTarget.selectInMicrospace))
    #expect(target.agent == .unset(SettingsTarget.selectAgent))
  }

  @Test func aFolderOutsideEveryMicrospaceSetsNoMicrospace() throws {
    _ = try open()
    model.selectTreeRow("group")
    let target = SettingsTarget.of(model)
    #expect(target.macrospace.value != nil)
    #expect(target.microspace == .unset(SettingsTarget.selectInMicrospace))
  }

  @Test func aMicrospaceRowSetsItsMicrospaceButNoAgent() throws {
    _ = try open()
    model.selectTreeRow("group/a")
    let target = SettingsTarget.of(model)
    let space = try #require(target.microspace.value)
    #expect(space.name == "code", "named by its mail address")
    #expect(space.root.standardizedFileURL.path == root + "/group/a")
    #expect(target.agent == .unset(SettingsTarget.selectAgent))
  }

  @Test func anAgentRowSetsItsMicrospaceAndItself() throws {
    let id = try open()
    model.select(id)
    let target = SettingsTarget.of(model)
    #expect(target.microspace.value?.root.standardizedFileURL.path == root + "/group/a")
    let agent = try #require(target.agent.value)
    #expect(agent.name == model.store.session(id)?.title)
    #expect(agent.address == "code/x")
  }

  @Test func theTargetFollowsTheWindowLastInFront() throws {
    let id = try open()
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    let state = SettingsState(userDirectory: URL(fileURLWithPath: "/tmp/fx-agents"))
    state.manager = manager
    #expect(state.target == .empty, "no window in front yet")
    manager.noteBecameKey(model)
    model.selectTreeRow("c")
    #expect(state.target.microspace.value?.root.standardizedFileURL.path == root + "/c")
    #expect(state.files(for: .microspace, target: state.target)?.first?.url.path
      == root + "/c/.microspace/config.toml")
    model.select(id)
    #expect(state.target.agent.value?.address == "code/x", "the selection, live")
  }

  // MARK: Open

  @Test func openMakesAMissingFileWithItsHeaderAndLeavesOneThere() throws {
    let scratch = try ScratchDir()
    let controller = SettingsWindowController()
    controller.userDirectory = scratch.url.appendingPathComponent("fx-agents")
    var opened: [URL] = []
    controller.open = { opened.append($0) }
    let files = SettingsFiles.user(directory: controller.userDirectory)
    let mine = files[0]
    #expect(!controller.state.exists(mine))
    controller.openFile(mine)
    #expect(opened == [mine.url])
    #expect(controller.state.exists(mine), "seen at once")
    let text = try String(contentsOf: mine.url, encoding: .utf8)
    #expect(text == SettingsFiles.Kind.macrospace.header)
    #expect(text.hasPrefix("format  = \"\(MacroSpaceConfig.format)\""))
    // A file already there is opened as it is.
    try (text + "# mine\n").write(to: mine.url, atomically: true, encoding: .utf8)
    controller.openFile(mine)
    #expect(try String(contentsOf: mine.url, encoding: .utf8).hasSuffix("# mine\n"))
    #expect(opened.count == 2)
  }

  @Test func aMicroHarnessFileGetsMICAsHeader() throws {
    let scratch = try ScratchDir()
    let file = SettingsFiles.microspace(root: scratch.url)[1]
    #expect(try SettingsFiles.make(file))
    let text = try String(contentsOf: file.url, encoding: .utf8)
    #expect(text == "format  = \"fx-microspace-config\"\nversion = 2\n")
    #expect(try !SettingsFiles.make(file), "made once")
  }

  // MARK: The Agent pane (macs-b)

  /// Writes `meta.json` into a package's `conversation/` under `root`.
  ///
  /// The scratch package is `x.pkg`, not `x.agent`: the sandbox refuses every write under
  /// a `*.agent/` folder, and `AgentPins.read` doesn't look at the suffix.
  private func writeMeta(_ json: String, package: String, in root: URL) throws {
    let dir = root.appendingPathComponent(package).appendingPathComponent("conversation")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try json.write(
      to: dir.appendingPathComponent("meta.json"), atomically: true, encoding: .utf8)
  }

  @Test func aPinnedAgentShowsEachPin() throws {
    let scratch = try ScratchDir()
    try writeMeta(
      #"{"format":"mica-conversation-meta","version":2,"tier":"large","provider":"anthropic","model":"opus"}"#,
      package: "x.pkg", in: scratch.url)
    let pins = AgentPins.read(root: scratch.url, package: "x.pkg", conversation: nil)
    #expect(pins == AgentPins(tier: "large", provider: "anthropic", model: "opus"))
    let rows = SettingsState.agentRows(SettingsTarget.Agent(name: "x", pins: pins))
    #expect(rows.map(\.label) == ["Tier", "Provider", "Model", "Stays awake", "Running now"])
    #expect(rows.prefix(3).map(\.value) == ["large", "anthropic", "opus"])
  }

  @Test func anUnpinnedAgentFollowsTheConfig() throws {
    let scratch = try ScratchDir()
    try writeMeta(
      #"{"format":"mica-conversation-meta","version":2,"name":"x","tier":"","model":7}"#,
      package: "x.pkg", in: scratch.url)
    let pins = AgentPins.read(root: scratch.url, package: "x.pkg", conversation: nil)
    #expect(pins == AgentPins(), "no key, an empty one and a number are all unpinned")
    let rows = SettingsState.agentRows(SettingsTarget.Agent(name: "x", pins: pins))
    #expect(rows.prefix(3).allSatisfy { $0.value == SettingsState.followsConfig })
  }

  @Test func noMetaJsonYetFollowsTheConfig() throws {
    let scratch = try ScratchDir()
    #expect(AgentPins.read(root: scratch.url, package: "x.agent", conversation: nil) == AgentPins())
    #expect(AgentPins.read(root: scratch.url, package: nil, conversation: nil) == AgentPins())
    #expect(
      AgentPins.conversationDirectory(root: scratch.url, package: "x.agent", conversation: nil)?.path
        == scratch.url.appendingPathComponent("x.agent/conversation").path)
  }

  @Test func anInactiveAgentShowsItsPinsAndDashesForTheLiveRows() throws {
    let id = try open()
    model.select(id)
    var asked: [String?] = []
    let target = SettingsTarget.of(model) { _, package, conversation in
      asked = [package, conversation]
      return AgentPins(tier: "large")
    }
    let agent = try #require(target.agent.value)
    #expect(asked == [nil, "2026-11-01-090000+1100-x"], "the old store: by its conversation")
    #expect(agent.pins == AgentPins(tier: "large"))
    #expect(agent.staysAwake == nil)
    #expect(agent.runningNow == nil)
    let rows = SettingsState.agentRows(agent)
    #expect(rows.map(\.value) == [
      "large", SettingsState.followsConfig, SettingsState.followsConfig,
      SettingsState.notRunning, SettingsState.notRunning,
    ])
  }

  @Test func anAgentWithNoPackageHasNoneToShow() throws {
    let id = try open()
    model.select(id)
    let agent = try #require(SettingsTarget.of(model) { _, _, _ in AgentPins() }.agent.value)
    #expect(agent.package == nil, "the pane says \(SettingsState.noPackage), with no button")
  }

  @Test func aPackageAgentIsReadThroughItsPackage() throws {
    let id = try open(
      Conversation(id: "x.agent", lastActive: .now, lock: .free, package: "x.agent"))
    model.select(id)
    var asked: String?
    let target = SettingsTarget.of(model) { _, package, _ in
      asked = package
      return AgentPins()
    }
    let agent = try #require(target.agent.value)
    #expect(asked == "x.agent")
    #expect(agent.package?.standardizedFileURL.path == root + "/group/a/x.agent")
  }

  @Test func theLastPaneChosenIsRemembered() throws {
    let controller = SettingsWindowController()
    let name = "SettingsPaneTests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    controller.defaults = defaults
    #expect(controller.rememberedPane == .user)
    controller.remember(.microspace)
    #expect(controller.rememberedPane == .microspace)
  }
}
