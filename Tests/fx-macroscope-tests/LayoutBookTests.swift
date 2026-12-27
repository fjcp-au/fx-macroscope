import Foundation
import MacsModel
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// `LayoutBook` (macs-4 part 1): a window's layouts, each agent's Columns or Tabs and each
/// item's columns, in memory until a file is attached, then written there.
@MainActor
@Suite("Layout book")
struct LayoutBookTests {
  let key = AgentLayoutKey(microspace: "/Users/x/proj", stamp: "2026-11-22-125422+0800")

  @Test func columnsByDefault() {
    #expect(LayoutBook().arrangement(for: key) == .columns)
    #expect(LayoutBook().arrangement(for: nil) == .columns)
  }

  @Test func tabsIsKeptPerAgent() {
    let book = LayoutBook()
    book.set(.tabs, for: key)
    #expect(book.arrangement(for: key) == .tabs)
    let other = AgentLayoutKey(microspace: "/Users/x/proj", stamp: "2026-11-22-125423+0800")
    #expect(book.arrangement(for: other) == .columns)
  }

  @Test func columnsAgainRemovesTheEntry() {
    let book = LayoutBook()
    book.set(.tabs, for: key)
    book.set(.columns, for: key)
    #expect(book.arrangement(for: key) == .columns)
    #expect(book.file.items.isEmpty)
  }

  @Test func aNilKeySavesNothing() {
    let book = LayoutBook()
    book.set(.tabs, for: nil)
    #expect(book.file.items.isEmpty)
    #expect(!book.isDirty)
  }

  /// Hiding an agent's Tool Calls tab (design 133730) forgets it was in front; showing it
  /// again starts behind.
  @Test func hidingToolCallsClearsItsFront() {
    let book = LayoutBook()
    book.set(.tabs, for: key)
    book.setToolCalls(true, for: key)
    book.setToolCallsFront(true, for: key)
    book.setToolCallsWidth(360, for: key)
    #expect(book.toolCalls(for: key) && book.toolCallsFront(for: key))
    book.setToolCalls(false, for: key)
    #expect(!book.toolCalls(for: key))
    #expect(!book.toolCallsFront(for: key))
    #expect(book.layout(for: key.item).toolCallsFront == nil)
    #expect(book.toolCallsWidth(for: key) == 360, "the width is kept")
    book.setToolCalls(true, for: key)
    #expect(!book.toolCallsFront(for: key))
  }

  @Test func columnsKeepTheArrangementAndAFrontOutOfRangeGoes() {
    let book = LayoutBook()
    book.set(ItemLayout(view: .tabs, front: 1), for: key.item)
    let shell = LayoutColumn(.shell(microspace: key.microspace, stamp: key.stamp, name: "1"))
    book.setColumns([shell], for: key.item)
    #expect(book.layout(for: key.item) == ItemLayout(view: .tabs, columns: [shell]))
  }

  /// A viewer put straight in a slot (an agent's `file-view`) writes the older fields of an
  /// item with no row; the default's Tool Calls must stay (050702 review).
  @Test func aSlotWriteKeepsTheDefaultsToolCalls() {
    let book = LayoutBook()
    let both = ContentTree.leaf(tabs: [.conversation, .toolCalls], front: nil)
    book.useDefaults(DefaultTrees(trees: [.folderAgent: both]))
    let viewer = LayoutColumn(.viewer(microspace: key.microspace, path: "a.md"))
    book.setColumns([viewer], for: key.item)
    let row = book.row(for: key.item)
    #expect(row.columns.map(\.content) == [.conversation, .toolCalls, .viewer(microspace: key.microspace, path: "a.md")])
  }

  /// A write that changes nothing stores nothing, and the arrangement keeps the default row.
  @Test func aWriteThatChangesNothingStoresNothing() {
    let book = LayoutBook()
    let both = ContentTree.leaf(tabs: [.conversation, .toolCalls], front: nil)
    book.useDefaults(DefaultTrees(trees: [.folderAgent: both]))
    book.setColumns([], for: key.item)
    #expect(book.file.items.isEmpty)
    book.set(.tabs, for: key)
    book.set(.columns, for: key)
    #expect(book.file.items.isEmpty)
    book.set(.tabs, for: key)
    #expect(book.row(for: key.item).index(of: .toolCalls) != nil)
  }

  @Test func inMemoryNothingIsWritten() throws {
    let book = LayoutBook()
    book.set(.tabs, for: key)
    #expect(book.isDirty)
    book.saveNow()
    #expect(book.isDirty, "no store, nowhere to write")
  }

  @Test func attachedItReadsAndWritesTheFile() throws {
    let scratch = try ScratchDir()
    let store = LayoutFileStore(directory: scratch.url, name: "m", settingsKey: "local:/m")
    let book = LayoutBook()
    #expect(book.attach(store, macrospace: "/m") == .missing)
    book.set(.tabs, for: key)
    book.saveNow()
    #expect(!book.isDirty)
    let again = LayoutBook()
    #expect(again.attach(store, macrospace: "/m") == .file(book.file))
    #expect(again.arrangement(for: key) == .tabs)
  }

  @Test func aChangeIsWrittenAfterTheDelay() async throws {
    let scratch = try ScratchDir()
    let store = LayoutFileStore(directory: scratch.url, name: "m", settingsKey: "local:/m")
    let book = LayoutBook(delay: .milliseconds(10))
    book.attach(store, macrospace: "/m")
    book.set(.tabs, for: key)
    for _ in 0..<200 where book.isDirty { try await Task.sleep(for: .milliseconds(10)) }
    #expect(!book.isDirty)
    #expect(store.load() == .file(book.file))
  }

  @Test func agentWindowsAreKept() {
    let book = LayoutBook()
    let record = AgentWindowRecord(item: key.item, rect: CGRect(x: 1, y: 2, width: 300, height: 400))
    book.agentWindows = [record]
    #expect(book.agentWindows == [record])
    #expect(book.isDirty)
  }
}

/// `WindowManager.attachLayouts` (macs-4 part 1): a macrospace with no layout file yet takes
/// the old settings into a new one, and they leave the settings only once it is written.
@MainActor
@Suite("Attaching layouts")
struct AttachLayoutsTests {
  let stamp = "2026-11-01-090000+1100"
  let key = "attach-test"

  /// A window on `ms` with microspace `ms/a`, its manager on settings of its own, and
  /// the old settings holding an agent in Tabs and its window.
  private func rig(_ scratch: ScratchDir) throws -> (WindowManager, AppModel, MicroSpace.ID) {
    let root = scratch.url.appendingPathComponent("ms").standardizedFileURL
    try scratch.dir("ms/a")
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.validate = { .success($0) }
    manager.settings = MacroSpaceSettings(
      defaults: UserDefaults(suiteName: "attach-layouts-\(UUID())")!)
    let model = manager.makeModel()
    model.openTestMacrospace(root.path, microspaces: [root.appendingPathComponent("a").path])
    let ms = try #require(model.store.microspaces.first?.id)
    manager.settings.tabsAgents = ["\(ms)\n\(stamp)": 1]
    manager.settings.setWindows(
      [.init(kind: .agent, microspace: ms, item: stamp, frame: CGRect(x: 1, y: 2, width: 300, height: 400))],
      for: key)
    return (manager, model, ms)
  }

  @Test func theOldSettingsMoveIntoTheNewFile() throws {
    let scratch = try ScratchDir()
    let (manager, model, ms) = try rig(scratch)
    manager.layoutsDirectory = try scratch.dir("layouts")
    manager.attachLayouts(of: model, key: key)
    let item = ItemKey.agent(microspace: ms, stamp: stamp)
    #expect(model.layouts.layout(for: item).view == .tabs)
    #expect(model.layouts.agentWindows.map(\.item) == [item])
    #expect(manager.settings.tabsAgents.isEmpty, "gone from the settings")
    #expect(manager.settings.windows(for: key).isEmpty)
    let store = try #require(model.layouts.store)
    guard case .file(let written) = store.load() else {
      Issue.record("the file was written")
      return
    }
    #expect(written.layout(for: item).view == .tabs)
  }

  @Test func theOldWindowKeysMoveIntoTheNewFile() throws {
    let scratch = try ScratchDir()
    let (manager, model, ms) = try rig(scratch)
    let selection = MacroSpaceSettings.Selection(microspace: ms, conversation: stamp)
    manager.settings.setSidebar(.init(collapsed: ["a"], showsHiddenFiles: true), for: key)
    manager.settings.setSelection(selection, for: key)
    manager.settings.setSidebarWidth(240, for: key)
    manager.layoutsDirectory = try scratch.dir("layouts")
    manager.attachLayouts(of: model, key: key)
    let record = try #require(model.layouts.windows.first)
    #expect(model.layouts.windows.count == 1)
    #expect(record.id == model.macroWindow.id.uuidString)
    #expect(record.collapsed == ["a"] && record.showsHiddenFiles)
    #expect(record.selection == selection && record.navigationWidth == 240)
    #expect(manager.settings.sidebar(for: key) == nil, "gone from the settings")
    #expect(manager.settings.selection(for: key) == nil)
    #expect(manager.settings.sidebarWidth(for: key) == nil)
    guard case .file(let written) = try #require(model.layouts.store).load() else {
      Issue.record("the file was written")
      return
    }
    #expect(written.version == LayoutFile.currentVersion)
    #expect(written.windows == [record])
  }

  /// A file from before macs-22 has no `windows` key; it stays at version 1, keeps its item
  /// layouts and agent windows, and takes one window from the settings (leadarch, 2 Dec).
  @Test func aFileWithoutWindowsTakesOneWindowAndKeepsItsLayouts() throws {
    let scratch = try ScratchDir()
    let (manager, model, ms) = try rig(scratch)
    manager.settings.setWindows([], for: key)
    manager.settings.setSidebarWidth(260, for: key)
    let directory = try scratch.dir("layouts")
    let store = LayoutFileStore(directory: directory, name: model.displayName, settingsKey: key)
    let agent = ItemKey.agent(microspace: ms, stamp: stamp)
    var old = LayoutFile(
      macrospace: "ms", agentWindows: [AgentWindowRecord(item: agent, rect: .zero)])
    old.set(ItemLayout(view: .tabs), for: agent, now: Date())
    old.hasWindowsKey = false
    try store.save(old)
    manager.layoutsDirectory = directory
    manager.attachLayouts(of: model, key: key)
    #expect(model.layouts.windows.map(\.navigationWidth) == [260])
    #expect(model.layouts.file.items.map(\.item) == [agent], "the item layouts kept")
    #expect(model.layouts.file.agentWindows.map(\.item) == [agent])
    #expect(manager.settings.sidebarWidth(for: key) == nil)
    guard case .file(let written) = store.load() else {
      Issue.record("the file was written")
      return
    }
    #expect(written.version == 1 && written.hasWindowsKey && written.windows.count == 1)
    #expect(written.items.map(\.item) == [agent])
  }

  @Test func aFileWithWindowsKeepsThemAndTheSettingsAreLeft() throws {
    let scratch = try ScratchDir()
    let (manager, model, _) = try rig(scratch)
    manager.settings.setWindows([], for: key)
    manager.settings.setSidebarWidth(260, for: key)
    let directory = try scratch.dir("layouts")
    let store = LayoutFileStore(directory: directory, name: model.displayName, settingsKey: key)
    let kept = WindowRecord(id: "kept", navigationWidth: 300)
    try store.save(LayoutFile(macrospace: "ms", windows: [kept]))
    manager.layoutsDirectory = directory
    manager.attachLayouts(of: model, key: key)
    #expect(model.layouts.windows == [kept])
    #expect(manager.settings.sidebarWidth(for: key) == 260, "not read, not deleted")
  }

  @Test func aViewerWindowLeftInTheSettingsMovesIntoAnExistingFile() throws {
    let scratch = try ScratchDir()
    let (manager, model, ms) = try rig(scratch)
    let directory = try scratch.dir("layouts")
    let store = LayoutFileStore(directory: directory, name: model.displayName, settingsKey: key)
    let agent = AgentWindowRecord(item: .agent(microspace: ms, stamp: stamp), rect: .zero)
    try store.save(LayoutFile(macrospace: "ms", agentWindows: [agent]))
    let viewer = MacroSpaceSettings.SavedWindow(
      kind: .viewer, microspace: ms, item: "x.md", frame: CGRect(x: 1, y: 2, width: 300, height: 400))
    manager.settings.setWindows([viewer], for: key)
    manager.layoutsDirectory = directory
    manager.attachLayouts(of: model, key: key)
    #expect(model.layouts.agentWindows == [agent, AgentWindowRecord(viewer)])
    #expect(manager.settings.windows(for: key).isEmpty)
    #expect(model.layouts.agentWindows.compactMap(\.savedWindow).last == viewer)
  }

  @Test func aFileThatCantBeWrittenLeavesTheSettings() throws {
    let scratch = try ScratchDir()
    let (manager, model, _) = try rig(scratch)
    try scratch.file("blocker")
    manager.layoutsDirectory = scratch.url.appending(path: "blocker/layouts")
    manager.attachLayouts(of: model, key: key)
    #expect(manager.settings.tabsAgents.count == 1, "kept, to migrate next time")
    #expect(manager.settings.windows(for: key).count == 1)
  }

  @Test func aFileSetAsideIsNotMigratedOver() throws {
    let scratch = try ScratchDir()
    let (manager, model, ms) = try rig(scratch)
    let directory = try scratch.dir("layouts")
    let store = LayoutFileStore(directory: directory, name: model.displayName, settingsKey: key)
    try Data("not json".utf8).write(to: store.url)
    manager.layoutsDirectory = directory
    manager.attachLayouts(of: model, key: key)
    #expect(FileManager.default.fileExists(atPath: store.setAsideURL.path))
    #expect(model.layouts.layout(for: .agent(microspace: ms, stamp: stamp)).view == .columns)
    #expect(manager.settings.tabsAgents.count == 1, "the settings stay")
  }
}

/// `AgentLayoutKey`: a microspace and a conversation's stamp.
@Suite("Agent layout key")
struct AgentLayoutKeyTests {
  @Test func localAndRemoteKeysDifferForOnePath() {
    let local = AgentLayoutKey(microspace: "/Users/x/proj", conversation: "2026-11-22-125422+0800")
    let remote = AgentLayoutKey(
      microspace: "ssh://5A0C9D0E-0000-0000-0000-000000000000/Users/x/proj",
      conversation: "2026-11-22-125422+0800")
    #expect(local != nil)
    #expect(local != remote)
    #expect(local?.rawValue != remote?.rawValue)
    #expect(local?.item != remote?.item)
  }

  @Test func aRenamedConversationKeepsItsKey() {
    let plain = AgentLayoutKey(microspace: "/m", conversation: "2026-11-22-125422+0800")
    let renamed = AgentLayoutKey(microspace: "/m", conversation: "2026-11-22-125422+0800-my-slug")
    #expect(plain == renamed)
    #expect(plain?.stamp == "2026-11-22-125422+0800")
  }

  @Test func theStampOfANameWithNoSlugIsTheWholeName() {
    #expect(AgentLayoutKey.stamp(ofDirectory: "2026-11-22-125422+0800") == "2026-11-22-125422+0800")
    #expect(AgentLayoutKey.stamp(ofDirectory: "2026-11-22-125422-0300") == "2026-11-22-125422-0300")
  }

  @Test func aShortIdOrNothingHasNoKey() {
    #expect(AgentLayoutKey.stamp(ofDirectory: "125422") == nil)
    #expect(AgentLayoutKey.stamp(ofDirectory: "my-slug") == nil)
    #expect(AgentLayoutKey.stamp(ofDirectory: "2026-11-22-125422+0800x") == nil)
    #expect(AgentLayoutKey(microspace: "/m", conversation: nil) == nil)
    #expect(AgentLayoutKey(microspace: "/m", conversation: "125422") == nil)
  }
}
