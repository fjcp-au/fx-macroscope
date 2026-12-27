import Foundation
import MacsTestSupport
import Testing

@testable import MacsModel

/// Per-item layouts' file (UX wave 4, macs-4 part 1, backlog `20261123222005`): the format,
/// the sparse store, pruning, reading and writing, and the first run's migration.
struct LayoutFileTests {
  let scratch: ScratchDir

  init() throws {
    scratch = try ScratchDir()
  }

  private let agent = ItemKey.agent(microspace: "/m/a", stamp: "2026-11-01-090000+1100")
  private func at(_ seconds: Double) -> Date { Date(timeIntervalSince1970: seconds) }

  @Test func anItemWithNoEntryTakesItsDefault() {
    let file = LayoutFile(macrospace: "/m")
    #expect(file.layout(for: agent) == ItemLayout())
    #expect(file.layout(for: .macromail).view == .columns)
    #expect(file.layout(for: .audit).columns.isEmpty)
  }

  @Test func aDefaultLayoutIsNeverStored() {
    var file = LayoutFile(macrospace: "/m")
    file.set(ItemLayout(), for: agent, now: at(1))
    #expect(file.items.isEmpty)
    file.set(ItemLayout(view: .tabs), for: agent, now: at(2))
    #expect(file.items.count == 1)
    file.set(ItemLayout(), for: agent, now: at(3))
    #expect(file.items.isEmpty)
  }

  @Test func settingAgainUpdatesTheEntryAndItsDate() {
    var file = LayoutFile(macrospace: "/m")
    file.set(ItemLayout(view: .tabs), for: agent, now: at(1))
    file.set(ItemLayout(view: .tabs), for: agent, now: at(5))
    #expect(file.items.first?.changed == at(1))
    let shell = LayoutColumn(.shell(microspace: "/m/a", stamp: "s", name: "1"), width: 300)
    file.set(ItemLayout(view: .tabs, columns: [shell]), for: agent, now: at(9))
    #expect(file.items.count == 1)
    #expect(file.items.first?.changed == at(9))
    #expect(file.layout(for: agent).columns == [shell])
  }

  @Test func theLeastRecentlyChangedGoFirstPastTheLimit() {
    var file = LayoutFile(macrospace: "/m")
    for n in 0..<5 {
      file.set(
        ItemLayout(view: .tabs), for: .agent(microspace: "/m/a", stamp: "\(n)"),
        now: at(Double(10 - n)), limit: 3)
    }
    #expect(file.items.map(\.item) == (0..<3).map { .agent(microspace: "/m/a", stamp: "\($0)") })
  }

  @Test func pruningDropsGoneItemsAndTheirWindows() {
    var file = LayoutFile(macrospace: "/m")
    let gone = ItemKey.agent(microspace: "/m/a", stamp: "gone")
    file.set(ItemLayout(view: .tabs), for: agent, now: at(1))
    file.set(ItemLayout(view: .tabs), for: gone, now: at(1))
    file.agentWindows = [
      AgentWindowRecord(item: gone, rect: CGRect(x: 1, y: 2, width: 3, height: 4)),
      AgentWindowRecord(item: agent, rect: CGRect(x: 5, y: 6, width: 7, height: 8)),
    ]
    file.prune { $0 != gone }
    #expect(file.items.map(\.item) == [agent])
    #expect(file.agentWindows.map(\.item) == [agent])
  }

  @Test func itRoundTripsThroughJSON() throws {
    var file = LayoutFile(macrospace: "/m")
    let layout = ItemLayout(
      view: .tabs,
      columns: [
        LayoutColumn(.shell(microspace: "/m/a", stamp: "s", name: "!"), width: 320),
        LayoutColumn(.viewer(microspace: "/m/a", path: "docs/x.md"), pinned: true),
      ], conversationWidth: 600, front: 1)
    for item: ItemKey in [
      agent, .macrospace, .macromail, .audit, .microspace(id: "ssh://far/m/b"),
      .shell(microspace: "/m/a", stamp: "s", name: "1"), .viewer(microspace: "/m/a", path: "y.md"),
    ] {
      file.set(layout, for: item, now: at(1_764_000_000))
    }
    file.agentWindows = [
      AgentWindowRecord(item: agent, rect: CGRect(x: 10, y: 20, width: 800, height: 600))
    ]
    let data = try LayoutFile.encoder().encode(file)
    let back = try LayoutFile.decoder().decode(LayoutFile.self, from: data)
    #expect(back == file)
    #expect(back.agentWindows.first?.rect == CGRect(x: 10, y: 20, width: 800, height: 600))
    let text = String(decoding: data, as: UTF8.self)
    #expect(text.contains(#""version" : 1"#))
    #expect(text.contains(#""view" : "tabs""#))
  }

  /// The agent's Tool Calls tab (design 133730): a file saved before it, with none of its
  /// keys, reads as hidden, with no width and no front; the three keys round trip.
  @Test func theToolCallsKeysRoundTripAndAnOlderFileHasNone() throws {
    var file = LayoutFile(macrospace: "/m")
    file.set(ItemLayout(view: .tabs), for: agent, now: at(1))
    let older = String(decoding: try LayoutFile.encoder().encode(file), as: UTF8.self)
    #expect(!older.contains("toolCalls"), "no tab, no keys")
    let read = try LayoutFile.decoder().decode(LayoutFile.self, from: Data(older.utf8))
    let plain = read.layout(for: agent)
    #expect(plain.view == .tabs)
    #expect(plain.toolCalls == nil && plain.toolCallsWidth == nil && plain.toolCallsFront == nil)

    let shown = ItemLayout(view: .tabs, toolCalls: true, toolCallsWidth: 360, toolCallsFront: true)
    file.set(shown, for: agent, now: at(2))
    let data = try LayoutFile.encoder().encode(file)
    let back = try LayoutFile.decoder().decode(LayoutFile.self, from: data)
    #expect(back == file)
    #expect(back.layout(for: agent) == shown)
  }

  @Test func theFileNameIsTheNameAndAHashOfTheKey() {
    let a = LayoutFileStore.fileName(name: "fx-agents", settingsKey: "/Users/x/fx-agents")
    let b = LayoutFileStore.fileName(name: "fx-agents", settingsKey: "/Users/x/other/fx-agents")
    #expect(a.hasPrefix("fx-agents-"))
    #expect(a.hasSuffix(".json"))
    #expect(a.count == "fx-agents-".count + 8 + ".json".count)
    #expect(a != b)
    #expect(LayoutFileStore.fileName(name: "a/b", settingsKey: "k").hasPrefix("a-b-"))
    #expect(LayoutFileStore.fileName(name: "..", settingsKey: "k").hasPrefix("macrospace-"))
  }

  @Test func theDefaultDirectoryFollowsXDGStateHome() {
    let dir = LayoutFileStore.defaultDirectory(environment: ["XDG_STATE_HOME": "/s"])
    #expect(dir.path == "/s/fx-macroscope/layouts")
    let home = LayoutFileStore.defaultDirectory(environment: [:])
    #expect(home.path.hasSuffix("/.local/state/fx-macroscope/layouts"))
  }

  @Test func aMissingFileIsMissingAndASavedOneLoads() throws {
    let store = LayoutFileStore(
      directory: scratch.url.appending(path: "layouts"), name: "m", settingsKey: "/m")
    #expect(store.load() == .missing)
    var file = LayoutFile(macrospace: "/m")
    file.set(ItemLayout(view: .tabs), for: agent, now: at(1_764_000_000))
    try store.save(file)
    #expect(store.load() == .file(file))
  }

  @Test func anUnreadableFileIsSetAsideNotOverwritten() throws {
    let store = LayoutFileStore(url: try scratch.dir("layouts").appending(path: "m.json"))
    try Data("not json".utf8).write(to: store.url)
    #expect(store.load() == .setAside)
    #expect(!FileManager.default.fileExists(atPath: store.url.path))
    #expect(try String(contentsOf: store.setAsideURL, encoding: .utf8) == "not json")
  }

  @Test func aNewerVersionIsSetAside() throws {
    let store = LayoutFileStore(url: scratch.url.appending(path: "layouts/m.json"))
    var file = LayoutFile(macrospace: "/m")
    file.version = LayoutFile.currentVersion + 1
    try store.save(file)
    #expect(store.load() == .setAside)
    #expect(FileManager.default.fileExists(atPath: store.setAsideURL.path))
  }

  // MARK: Links are refused (061732)

  @Test func aLinkAtTheLayoutFileIsSetAsideAndItsTargetLeftAlone() throws {
    let target = try scratch.file("elsewhere.json")
    try Data("theirs".utf8).write(to: target)
    let store = LayoutFileStore(url: try scratch.dir("layouts").appending(path: "m.json"))
    try FileManager.default.createSymbolicLink(at: store.url, withDestinationURL: target)
    #expect(store.load() == .setAside)
    #expect(try FileManager.default.destinationOfSymbolicLink(atPath: store.setAsideURL.path) == target.path)
    #expect(try String(contentsOf: target, encoding: .utf8) == "theirs")
  }

  @Test func aSaveThroughALinkedLayoutsFolderIsRefused() throws {
    let elsewhere = try scratch.dir("elsewhere")
    try FileManager.default.createSymbolicLink(
      at: scratch.url.appending(path: "layouts"), withDestinationURL: elsewhere)
    let store = LayoutFileStore(url: scratch.url.appending(path: "layouts/m.json"))
    #expect(throws: LinkRefused.self) { try store.save(LayoutFile(macrospace: "/m")) }
    #expect(try FileManager.default.contentsOfDirectory(atPath: elsewhere.path).isEmpty)
  }

  @Test func aSaveOverALinkIsRefusedAndItsTargetLeftAlone() throws {
    let target = try scratch.file("elsewhere.json")
    let store = LayoutFileStore(url: try scratch.dir("layouts").appending(path: "m.json"))
    try FileManager.default.createSymbolicLink(at: store.url, withDestinationURL: target)
    #expect(throws: LinkRefused.self) { try store.save(LayoutFile(macrospace: "/m")) }
    #expect(try Data(contentsOf: target).isEmpty)
  }

  @Test func theMigrationCarriesTabsOfThisMacrospaceOnlyAndEveryWindow() {
    let tabs: [String: Double] = [
      "/m/a\ns1": 100, "/m/b\ns2": 200, "/elsewhere/c\ns3": 300, "malformed": 400,
    ]
    let windows = [
      MacroSpaceSettings.SavedWindow(
        kind: .agent, microspace: "/m/a", item: "s1", frame: CGRect(x: 1, y: 2, width: 3, height: 4)),
      MacroSpaceSettings.SavedWindow(
        kind: .viewer, microspace: "/m/a", item: "docs/x.md",
        frame: CGRect(x: 5, y: 6, width: 7, height: 8)),
    ]
    let result = LayoutMigration.migrate(
      root: "/m", tabsAgents: tabs, windows: windows,
      belongs: { LayoutMigration.lies($0, under: "/m") })
    #expect(result.took == ["/m/a\ns1", "/m/b\ns2"])
    #expect(result.file.layout(for: .agent(microspace: "/m/a", stamp: "s1")).view == .tabs)
    #expect(result.file.layout(for: .agent(microspace: "/m/b", stamp: "s2")).view == .tabs)
    #expect(result.file.layout(for: .agent(microspace: "/elsewhere/c", stamp: "s3")).view == .columns)
    #expect(result.file.items.first { $0.item == .agent(microspace: "/m/b", stamp: "s2") }?.changed == at(200))
    #expect(
      result.file.agentWindows == [
        AgentWindowRecord(
          item: .agent(microspace: "/m/a", stamp: "s1"), rect: CGRect(x: 1, y: 2, width: 3, height: 4)),
        AgentWindowRecord(
          item: .viewer(microspace: "/m/a", path: "docs/x.md"),
          rect: CGRect(x: 5, y: 6, width: 7, height: 8)),
      ])
    #expect(result.file.agentWindows.compactMap(\.savedWindow) == windows)
    #expect(result.file.macrospace == "/m")
  }

  @Test func viewerWindowsLeftInTheSettingsJoinAnExistingFileOnce() {
    let agent = AgentWindowRecord(
      item: .agent(microspace: "/m/a", stamp: "s1"), rect: CGRect(x: 1, y: 2, width: 3, height: 4))
    var file = LayoutFile(macrospace: "/m", agentWindows: [agent])
    let viewer = MacroSpaceSettings.SavedWindow(
      kind: .viewer, microspace: "/m/a", item: "docs/x.md", frame: CGRect(x: 5, y: 6, width: 7, height: 8))
    LayoutMigration.carry([viewer], into: &file)
    LayoutMigration.carry([viewer], into: &file)
    #expect(file.agentWindows == [agent, AgentWindowRecord(viewer)])
  }

  @Test func aShellRecordIsNoSessionWindow() {
    let record = AgentWindowRecord(
      item: .shell(microspace: "/m/a", stamp: "s1", name: "1"), rect: .zero)
    #expect(record.savedWindow == nil)
  }

  @Test func agentWindowsBecomeWindowsBehindTheRestShowingTheirItems() {
    let rect = CGRect(x: 1, y: 2, width: 3, height: 4)
    var file = LayoutFile(
      macrospace: "/m",
      agentWindows: [
        AgentWindowRecord(item: .agent(microspace: "/m/a", stamp: "s1"), rect: rect),
        AgentWindowRecord(item: .shell(microspace: "/m/a", stamp: "s1", name: "1"), rect: rect),
        AgentWindowRecord(item: .viewer(microspace: "/m/a", path: "docs/x.md"), rect: rect),
      ])
    file.windows = [WindowRecord(id: "main")]
    #expect(LayoutMigration.retireAgentWindows(in: &file))
    #expect(file.agentWindows.isEmpty)
    #expect(file.windows.map(\.id).first == "main")
    let moved = Array(file.windows.dropFirst())
    #expect(
      moved.map(\.selection) == [
        .init(microspace: "/m/a", conversation: "s1"),
        .init(microspace: "/m/a", place: .file, file: "docs/x.md"),
      ])
    #expect(moved.allSatisfy { $0.navigationHidden && $0.favouritesHidden == true })
    #expect(moved.allSatisfy { $0.rect == rect && !$0.isEmptyAndHidden })
    #expect(!LayoutMigration.retireAgentWindows(in: &file))
  }

  @Test func theOtherWindowsLetGoOfASubWindowsItem() {
    let stamp = "2026-11-01-090000+1100"
    let agent = ItemKey.agent(microspace: "/m/a", stamp: stamp)
    let viewer = ItemKey.viewer(microspace: "/m/a", path: "docs/x.md")
    var file = LayoutFile(
      macrospace: "/m",
      agentWindows: [
        AgentWindowRecord(item: agent, rect: .zero), AgentWindowRecord(item: viewer, rect: .zero),
      ])
    let other = ItemKey.agent(microspace: "/m/a", stamp: "2026-11-02-090000+1100")
    file.windows = [
      WindowRecord(
        id: "main", selection: .init(microspace: "/m/a", conversation: stamp + "-slug"),
        selectedRows: [.init(selection: .init(microspace: "/m/a", place: .file, file: "docs/x.md"))]),
      WindowRecord(
        id: "middle", selection: .init(microspace: "/m/a", place: .file, file: "docs/x.md"),
        columns: [.init(item: .item(agent)), .init(item: .item(other)), .init(item: .item(viewer))]),
    ]
    LayoutMigration.retireAgentWindows(in: &file)
    #expect(file.windows.map(\.id).prefix(2) == ["main", "middle"])
    #expect(file.windows[0].selection == .init(microspace: "/m/a"), "the agent falls back to its microspace")
    #expect(
      file.windows[0].selectedRows == [.init(selection: .init(microspace: "/m/a", place: .file, file: "docs/x.md"))],
      "a viewer's file, shown in any number of places, stays selected")
    #expect(file.windows[1].selection == .init(microspace: "/m/a", place: .file, file: "docs/x.md"))
    #expect(
      file.windows[1].columns.map(\.item) == [.item(other), .item(viewer)],
      "the agent's column dropped; a viewer's kept")
    #expect(file.windows.dropFirst(2).map(\.selection?.conversation) == [stamp, nil])
  }

  @Test func aFileWithNoWindowsKeepsAPlainMainWindowFirst() {
    var file = LayoutFile(
      macrospace: "/m",
      agentWindows: [AgentWindowRecord(item: .agent(microspace: "/m/a", stamp: "s1"), rect: .zero)])
    LayoutMigration.retireAgentWindows(in: &file)
    #expect(file.windows.count == 2)
    #expect(file.windows.first.map { !$0.navigationHidden && $0.selection == nil } == true)
  }

  // MARK: The macrospace's windows (macs-22)

  private func record(_ id: String) -> WindowRecord {
    WindowRecord(
      id: id, frame: NSStringFromRect(CGRect(x: 10, y: 20, width: 800, height: 600)),
      sidebar: .init(collapsed: ["a"], expanded: ["b/c"], showsHiddenFiles: true, root: "b"),
      selection: .init(microspace: "/m/a", conversation: "2026-11-01-090000+1100"),
      selectedRows: [.init(tree: "b/c"), .init(selection: .init(place: .macromail))],
      favouritesHidden: true, navigationHidden: false, navigationWidth: 240, favouritesWidth: 180)
  }

  @Test func theWindowsRoundTripThroughJSON() throws {
    let file = LayoutFile(macrospace: "/m", windows: [record("one"), WindowRecord(id: "two")])
    let back = try LayoutFile.decoder().decode(
      LayoutFile.self, from: LayoutFile.encoder().encode(file))
    #expect(back == file)
    #expect(back.windows.first?.rect == CGRect(x: 10, y: 20, width: 800, height: 600))
    #expect(back.windows.first?.sidebar.root == "b")
    #expect(back.windows.first?.sidebar.collapsed == ["a"])
    #expect(back.windows.first?.selectedRows?.count == 2)
  }

  /// Show Services round-trips, and a window saved before it reads as on (item 133730).
  @Test func showServicesRoundTripsAndAnOldWindowReadsAsOn() throws {
    var off = record("one")
    off.showsServices = false
    let file = LayoutFile(macrospace: "/m", windows: [off])
    let data = try LayoutFile.encoder().encode(file)
    let back = try LayoutFile.decoder().decode(LayoutFile.self, from: data)
    #expect(back.windows.first?.sidebar.showsServices == false)
    var json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    var windows = try #require(json["windows"] as? [[String: Any]])
    #expect(windows[0].removeValue(forKey: "showsServices") != nil)
    json["windows"] = windows
    let old = try LayoutFile.decoder().decode(
      LayoutFile.self, from: JSONSerialization.data(withJSONObject: json))
    #expect(old.windows.first?.showsServices == true)
    #expect(old.windows.first?.sidebar.showsHiddenFiles == true, "the rest still reads")
  }

  @Test func aWindowsMonitorAndFullScreenRoundTrip() throws {
    var onMonitor = record("one")
    onMonitor.display = "37D8832A-2D66-02CA-B9F7-8F30A301B230"
    onMonitor.displayName = "Studio Display"
    onMonitor.relativeFrame = NSStringFromRect(CGRect(x: 10, y: 20, width: 800, height: 600))
    onMonitor.fullScreen = true
    let file = LayoutFile(macrospace: "/m", windows: [onMonitor])
    let back = try LayoutFile.decoder().decode(
      LayoutFile.self, from: LayoutFile.encoder().encode(file))
    #expect(back == file)
    #expect(back.windows.first?.relativeRect == CGRect(x: 10, y: 20, width: 800, height: 600))
    #expect(back.version == LayoutFile.currentVersion, "the new fields are optional: no new version")
  }

  @Test func aVersion1FileHasNoWindows() throws {
    let text = #"{"version": 1, "macrospace": "/m", "items": [], "agentWindows": []}"#
    let file = try LayoutFile.decoder().decode(LayoutFile.self, from: Data(text.utf8))
    #expect(file.version == 1)
    #expect(file.windows.isEmpty && !file.hasWindowsKey)
    let again = try LayoutFile.decoder().decode(
      LayoutFile.self, from: LayoutFile.encoder().encode(file))
    #expect(!again.hasWindowsKey, "written back without the key")
    #expect(LayoutFile(macrospace: "/m").hasWindowsKey && LayoutFile.currentVersion == 1)
  }

  @Test func aWindowRecordReadsLeniently() throws {
    let text = #"{"id": "w", "navigationHidden": true, "selection": {"place": "gone"}}"#
    let record = try JSONDecoder().decode(WindowRecord.self, from: Data(text.utf8))
    #expect(record.id == "w" && record.navigationHidden)
    #expect(record.selection == nil, "a place this build doesn't know is no selection")
    #expect(record.sidebar == .init())
    #expect(record.frame == nil && record.favouritesHidden == nil && record.navigationWidth == nil)
    #expect(record.selectedRows == nil, "a record from before several rows were kept")
    #expect(record.display == nil && record.relativeRect == nil && !record.fullScreen)
    #expect(record.isEmptyAndHidden)
    #expect(!WindowRecord(id: "x", navigationHidden: false).isEmptyAndHidden)
  }

  /// The strip's columns (macs-26) round trip, a record before them has none, and a column
  /// this build can't read is left out, not the record.
  @Test func aWindowsColumnsRoundTripAndReadLeniently() throws {
    let agent = Placed.item(.agent(microspace: "/ms", stamp: "s1"))
    let viewer = Placed.item(.viewer(microspace: "/ms", path: "a.md"))
    var withColumns = record("one")
    withColumns.columns = [.init(item: agent), .init(item: viewer)]
    let file = LayoutFile(macrospace: "/m", windows: [withColumns])
    let back = try LayoutFile.decoder().decode(LayoutFile.self, from: LayoutFile.encoder().encode(file))
    #expect(back == file)
    #expect(back.version == LayoutFile.currentVersion, "the columns are optional: no new version")
    #expect(WindowRecord(id: "x").columns.isEmpty)

    let encoded = try JSONEncoder().encode(withColumns)
    var object = try #require(try JSONSerialization.jsonObject(with: encoded) as? [String: Any])
    var columns = try #require(object["columns"] as? [Any])
    let unknown: [String: Any] = ["item": ["hologram": [String: Any]()]]
    columns.insert(unknown, at: 1)
    object["columns"] = columns
    let read = try JSONDecoder().decode(
      WindowRecord.self, from: JSONSerialization.data(withJSONObject: object))
    #expect(read.columns.map(\.item) == [agent, viewer])

    var hidden = WindowRecord(id: "h", navigationHidden: true)
    hidden.columns = [.init(item: agent)]
    #expect(!hidden.isEmptyAndHidden, "a window showing columns is opened again")
  }

  /// A column's front mark and a fresh agent (macs-33) round trip; a column saved before
  /// them reads with no mark.
  @Test func theFrontTabAndAFreshAgentRoundTrip() throws {
    let fresh = Placed.item(.freshAgent(microspace: "/ms", folder: "docs/a"))
    let editor = Placed.editor(microspace: "/ms", path: "a.md")
    var saved = record("one")
    saved.columns = [.init(item: fresh), .init(item: editor, front: true)]
    let encoded = try JSONEncoder().encode(saved)
    let back = try JSONDecoder().decode(WindowRecord.self, from: encoded)
    #expect(back == saved)
    #expect(back.columns.map(\.front) == [nil, true])

    var older = saved
    older.columns = [.init(item: editor)]
    let text = String(decoding: try JSONEncoder().encode(older), as: UTF8.self)
    #expect(!text.contains("front"), "no mark, no key")
    let read = try JSONDecoder().decode(WindowRecord.self, from: Data(text.utf8))
    #expect(read.columns.map(\.front) == [nil])
  }

  @Test func aWindowsRecordIsReplacedInPlaceAndANewOneGoesInFront() {
    var file = LayoutFile(macrospace: "/m", windows: [WindowRecord(id: "a"), WindowRecord(id: "b")])
    file.setWindow(record("b"))
    #expect(file.windows.map(\.id) == ["a", "b"])
    #expect(file.windows[1] == record("b"))
    file.setWindow(WindowRecord(id: "c"))
    #expect(file.windows.map(\.id) == ["c", "a", "b"])
    file.bringWindowToFront(id: "b")
    #expect(file.windows.map(\.id) == ["b", "c", "a"])
    file.bringWindowToFront(id: "gone")
    file.removeWindow(id: "c")
    #expect(file.windows.map(\.id) == ["b", "a"])
  }

  @Test func aMicrospaceLiesUnderItsRootOnly() {
    #expect(LayoutMigration.lies("/m/a", under: "/m"))
    #expect(LayoutMigration.lies("/m/a", under: "/m/"))
    #expect(LayoutMigration.lies("/m", under: "/m"))
    #expect(!LayoutMigration.lies("/mm/a", under: "/m"))
    #expect(!LayoutMigration.lies("/m/a", under: ""))
    #expect(LayoutMigration.lies("ssh://far/m/a", under: "ssh://far/m"))
  }
}
