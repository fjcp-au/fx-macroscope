import Foundation
import MacsTestSupport
import Testing

@testable import fx_macroscope
import MacsModel

/// Multi-window invariants at the manager level, with `spawn` inert so no real windows are
/// created; registration is driven directly, like the lifecycle installer would.
@MainActor
struct WindowManagerTests {
  let manager: WindowManager
  let factory = FakeSessionPaneFactory()
  let wsA = URL(fileURLWithPath: "/tmp/ws-a")
  let wsB = URL(fileURLWithPath: "/tmp/ws-b")

  init() {
    let manager = WindowManager(notifier: nil, factory: factory, hosts: HostStore(fileURL: nil))
    manager.validate = { .success($0) }
    manager.settings = MacroSpaceSettings(defaults: UserDefaults(suiteName: "wm-tests-\(UUID())")!)
    // "Opening" a window registers the model headlessly, like the lifecycle installer
    // would the moment the view lands in the window.
    manager.spawn = { [weak manager] model, _ in manager?.register(model: model, window: nil) }
    // The open URL's questions (205002) are `URLOpenConfirmTests`'; here each says yes.
    manager.confirmURLOpen = { _ in true }
    self.manager = manager
  }

  private func register(_ model: AppModel) -> AppModel {
    manager.register(model: model, window: nil)
    return model
  }

  private func url(_ path: String) -> URL {
    URL(
      string: "fx-macroscope://open?path=\(path)".addingPercentEncoding(
        withAllowedCharacters: .urlQueryAllowed)!)!
  }

  @Test func openWindowReusesAnEmptyWindowInsteadOfSpawningAnother() {
    let first = register(manager.makeModel())
    manager.openWindow()
    #expect(manager.entries.count == 1)
    #expect(manager.entries.first?.model === first)
  }

  @Test func newWindowAlwaysOpensANewOneEvenWhenTheCurrentIsEmpty() {
    let first = register(manager.makeModel())
    let entry = manager.newWindow()
    #expect(manager.entries.count == 2)
    #expect(entry?.model !== first)
  }

  @Test func aPlainLaunchOpensOneEmptyWindow() {
    manager.finishLaunching()
    #expect(manager.entries.count == 1)
    #expect(manager.entries[0].model.store.microspaces.isEmpty)
  }

  /// Every quit that goes on records the open macrospaces once, then stops recording, so
  /// the windows' closing doesn't empty the list the relaunch reopens.
  @Test func prepareToQuitRecordsTheOpenMacrospacesThenStops() {
    register(manager.makeModel()).openMicroSpace(at: wsA)
    manager.settings.openRoots = ["/tmp/stale"]
    manager.prepareToQuit()
    #expect(manager.isTerminating)
    #expect(manager.settings.openRoots == [], "an empty window has no macrospace to reopen")
    manager.settings.openRoots = ["/tmp/kept"]
    manager.recordOpenMacroSpaces()
    #expect(manager.settings.openRoots == ["/tmp/kept"], "nothing recorded while quitting")
  }

  @Test func closingUnregistersTheModelAndStopsItsBadgeFromCounting() {
    let model = register(manager.makeModel())
    #expect(manager.entries.count == 1)
    manager.unregister(model: model)  // the window went away
    #expect(manager.entries.isEmpty)
  }

  @Test func badgeAggregatesAcrossWindows() throws {
    let notifier = FakeAttentionNotifier()
    let manager = WindowManager(notifier: notifier)
    manager.validate = { .success($0) }
    manager.spawn = { [weak manager] model, _ in manager?.register(model: model, window: nil) }
    let register = { (manager: WindowManager, model: AppModel) in
      manager.register(model: model, window: nil)
      return model
    }
    // The fake factory: a real one launches real processes, whose statements would
    // race the synthetic ones this test drives.
    let a = register(manager, manager.makeModel(factory: factory))
    let b = register(manager, manager.makeModel(factory: factory))
    a.openMicroSpace(at: wsA)
    a.openMicroSpace(at: wsB)
    a.isKey = { false }  // background windows leave their waiting unseen
    b.isKey = { false }
    // MICA sessions: the gate note banners. (A shell title states nothing — v1.23.0.)
    let waiting = try #require(a.newSession(in: MicroSpace(url: wsA).id))
    a.handle(.activityChanged(.working), from: waiting)
    a.handle(.notificationReceived(title: "", body: "approve? git push"), from: waiting)
    #expect(notifier.badge == 1)
    b.openMicroSpace(at: URL(fileURLWithPath: "/tmp/ws-c"))
    let waitingB = try #require(
      b.newSession(in: MicroSpace(url: URL(fileURLWithPath: "/tmp/ws-c")).id))
    b.handle(.activityChanged(.working), from: waitingB)
    b.handle(.notificationReceived(title: "", body: "May I push?"), from: waitingB)
    #expect(notifier.badge == 2)  // the aggregate across both windows
  }

  @Test func aNotificationClickRoutesToTheWindowThatHasTheSession() throws {
    // The regression: every model used to re-claim the shared callback in its `init`, so
    // the newest window's model answered clicks meant for an older window's session.
    let notifier = FakeAttentionNotifier()
    let manager = WindowManager(notifier: notifier)
    manager.validate = { .success($0) }
    manager.spawn = { [weak manager] model, _ in manager?.register(model: model, window: nil) }
    // Registered directly on this manager — the fixture's `register` helper would put
    // them on the fixture's own notifier-less manager instead.
    let a = manager.makeModel()
    let b = manager.makeModel()
    manager.register(model: a, window: nil)
    manager.register(model: b, window: nil)
    a.openMicroSpace(at: wsA)
    let waiting = try #require(a.store.sessions.first).id
    // A second session is auto-selected, so the click must move the selection to prove
    // it landed in `a` — a no-op in `b` would leave `a`'s selection alone.
    _ = try #require(a.newSessionInCurrentMicroSpace())
    a.isKey = { false }
    a.handle(.titleChanged("⏳ [fxma] ws-a | first"), from: waiting)  // working first…
    a.handle(.titleChanged("🛑 [fxma] ws-a | first"), from: waiting)  // …then waiting
    b.openMicroSpace(at: URL(fileURLWithPath: "/tmp/ws-b"))  // b registers last
    notifier.onActivate?(AttentionClick(session: waiting))
    #expect(a.store.selectedSessionID == waiting)
    #expect(b.store.selectedSessionID != waiting)
  }

  @Test func aClickForASessionThatHasGoneFindsItsAgentOrSaysSo() throws {
    // After any relaunch a session has a new id, so an older notification names none: the
    // click used to do nothing at all.
    let notifier = FakeAttentionNotifier()
    let manager = WindowManager(notifier: notifier)
    manager.validate = { .success($0) }
    manager.spawn = { [weak manager] model, _ in manager?.register(model: model, window: nil) }
    var said: [AppAlert] = []
    manager.presentWindowlessAlert = { said.append($0) }
    // The fake factory, and MICA sessions: only an agent has a conversation.
    let a = manager.makeModel(factory: factory)
    let b = manager.makeModel(factory: factory)
    manager.register(model: a, window: nil)
    manager.register(model: b, window: nil)
    a.openMicroSpace(at: wsA)
    b.openMicroSpace(at: wsB)
    let agent = try #require(b.newSession(in: MicroSpace(url: wsB).id))
    // A later session is selected, so the click must move the selection to prove it landed.
    let other = try #require(b.newSession(in: MicroSpace(url: wsB).id))
    b.handle(.conversationChanged("2026-11-21-190000+1100-asks"), from: agent)
    #expect(b.store.selectedSessionID == other)

    // The session wins while it is there, whatever conversation the notification names.
    b.select(agent)
    notifier.onActivate?(AttentionClick(session: other, conversation: "2026-11-21-190000+1100"))
    #expect(b.store.selectedSessionID == other)
    #expect(said.isEmpty)

    // By its conversation, in whichever window has the agent; any name of it will do.
    notifier.onActivate?(
      AttentionClick(session: UUID(), conversation: "2026-11-21-190000+1100", isApproval: true))
    #expect(b.store.selectedSessionID == agent)
    #expect(said.isEmpty)

    // Neither the session nor the agent: said, never nothing.
    notifier.onActivate?(
      AttentionClick(session: UUID(), conversation: "2026-01-01-000000+1100", isApproval: true))
    notifier.onActivate?(AttentionClick(session: UUID()))
    #expect(said.map(\.title) == ["That approval has gone", "That request has gone"])
    #expect(b.store.selectedSessionID == agent)

    // A click made while that is up (a modal alert still runs the main queue) stacks none.
    said = []
    manager.presentWindowlessAlert = { alert in
      said.append(alert)
      notifier.onActivate?(AttentionClick(session: UUID()))
    }
    notifier.onActivate?(AttentionClick(session: UUID()))
    #expect(said.count == 1)
  }

  @Test func twoAgentsStartedInTheSameSecondAreToldApartByTheirMicrospace() throws {
    // A conversation's stamp is to the second, and arch starts agents in blocks.
    let notifier = FakeAttentionNotifier()
    let manager = WindowManager(notifier: notifier)
    manager.validate = { .success($0) }
    manager.spawn = { [weak manager] model, _ in manager?.register(model: model, window: nil) }
    var said: [AppAlert] = []
    manager.presentWindowlessAlert = { said.append($0) }
    let a = manager.makeModel(factory: factory)
    let b = manager.makeModel(factory: factory)
    manager.register(model: a, window: nil)
    manager.register(model: b, window: nil)
    a.openMicroSpace(at: wsA)
    b.openMicroSpace(at: wsB)
    let inA = try #require(a.newSession(in: MicroSpace(url: wsA).id))
    let inB = try #require(b.newSession(in: MicroSpace(url: wsB).id))
    _ = try #require(a.newSession(in: MicroSpace(url: wsA).id))
    _ = try #require(b.newSession(in: MicroSpace(url: wsB).id))
    a.handle(.conversationChanged("2026-11-21-190000+1100-reviewer"), from: inA)
    b.handle(.conversationChanged("2026-11-21-190000+1100-helper"), from: inB)

    notifier.onActivate?(
      AttentionClick(
        session: UUID(), conversation: "2026-11-21-190000+1100-helper",
        microspace: MicroSpace(url: wsB).id))
    #expect(b.store.selectedSessionID == inB)
    #expect(a.store.selectedSessionID != inA)

    // The stamp in a microspace that has no such agent finds nothing, and says so.
    notifier.onActivate?(
      AttentionClick(
        session: UUID(), conversation: "2026-11-21-190000+1100", microspace: "/tmp/ws-none"))
    #expect(a.store.selectedSessionID != inA)
    #expect(said.count == 1)

    // A notification with no microspace falls back to the stamp alone.
    notifier.onActivate?(AttentionClick(session: UUID(), conversation: "2026-11-21-190000+1100"))
    #expect(a.store.selectedSessionID == inA)
  }

  @Test func aBannerCarriesItsAgentsConversation() throws {
    let notifier = FakeAttentionNotifier()
    let manager = WindowManager(notifier: notifier)
    manager.validate = { .success($0) }
    manager.spawn = { [weak manager] model, _ in manager?.register(model: model, window: nil) }
    let a = manager.makeModel(factory: factory)
    manager.register(model: a, window: nil)
    a.openMicroSpace(at: wsA)
    a.isKey = { false }
    let waiting = try #require(a.newSession(in: MicroSpace(url: wsA).id))
    a.handle(.conversationChanged("2026-11-21-190000+1100-asks"), from: waiting)
    a.handle(.activityChanged(.working), from: waiting)
    a.handle(.notificationReceived(title: "", body: "approve? git push"), from: waiting)
    #expect(notifier.conversations[waiting] == "2026-11-21-190000+1100-asks")
    #expect(notifier.microspaces[waiting] == MicroSpace(url: wsA).id)
  }

  // MARK: Macrospaces

  /// A real macrospace in a scratch dir, with microspaces `a` and `b` (and `a/sub`).
  private func macrospace() throws -> (scratch: ScratchDir, root: URL) {
    let scratch = try ScratchDir()
    try scratch.dir("ms/.macrospace")
    try Data("format = \"fx-macrospace-config\"\nversion = 2\n".utf8)
      .write(to: scratch.url.appendingPathComponent("ms/.macrospace/config.toml"))
    try scratch.dir("ms/a/.microspace")
    try scratch.dir("ms/a/sub")
    try scratch.dir("ms/b/.microspace")
    let root = scratch.url.appendingPathComponent("ms").standardizedFileURL
      .resolvingSymlinksInPath()
    return (scratch, root)
  }

  @Test func aMacrospaceOpensInItsOwnWindowWithEverythingInactive() throws {
    let (scratch, root) = try macrospace()
    let model = try #require(manager.openMacroSpace(at: root))
    #expect(manager.entries.count == 1)
    #expect(model.macrospace?.root.path == root.path)
    #expect(model.displayName == "ms")
    #expect(model.store.microspaces.map(\.name) == ["a", "b"])
    #expect(factory.made.isEmpty, "nothing starts on open")
    _ = scratch
  }

  @Test func theEmptyWindowTakesTheMacrospace() throws {
    let (scratch, root) = try macrospace()
    let empty = register(manager.makeModel())
    #expect(manager.openMacroSpace(at: root) === empty)
    #expect(manager.entries.count == 1)
    _ = scratch
  }

  @Test func openingAnOpenMacrospaceRaisesItsWindow() throws {
    let (scratch, root) = try macrospace()
    let first = manager.openMacroSpace(at: root)
    #expect(manager.openMacroSpace(at: root) === first)
    #expect(manager.entries.count == 1)
    _ = scratch
  }

  @Test func aFolderThatIsntAMacrospaceAlerts() throws {
    let scratch = try ScratchDir()
    var alerts: [AppAlert] = []
    manager.presentWindowlessAlert = { alerts.append($0) }
    #expect(manager.openMacroSpace(at: scratch.url) == nil)
    #expect(alerts.first?.title == "Couldn't open macrospace")
    #expect(manager.entries.isEmpty)
  }

  @Test func aFolderInsideAMacrospaceOpensIt() throws {
    let (scratch, root) = try macrospace()
    manager.handleFolder(root.appendingPathComponent("a/sub"))
    #expect(manager.entries.first?.model.macrospace?.root.path == root.path)
    #expect(factory.made.count == 1, "the microspace's work resumes, as a bare mica would")
    _ = scratch
  }

  @Test func aPlainFolderOutsideEveryMacrospaceOpensInTheAnonymousWindow() throws {
    let scratch = try ScratchDir()
    // Only where the temp dir sits outside every macrospace and microspace: under MICA
    // it may be the workspace's tmp/, inside fx-agents/, and handling it would open
    // The human's real macrospace (walking it and listing its conversations) from a test.
    guard MacroSpaceFolder.root(containing: scratch.url) == nil,
      AnonymousMacroSpace.microspace(containing: scratch.url) == nil
    else { return }
    var alerts: [AppAlert] = []
    manager.presentWindowlessAlert = { alerts.append($0) }
    manager.handleFolder(scratch.url)
    #expect(alerts.isEmpty)
    let model = try #require(manager.entries.first?.model)
    #expect(model.anonymous != nil)
    #expect(model.store.microspaces.compactMap(\.url) == [scratch.url.resolvingSymlinksInPath()])
  }

  // MARK: Several folders at once (File › Open…'s selection, a Dock drop)

  @Test func severalFoldersOpenEachMacrospaceOnce() throws {
    let (scratch1, one) = try macrospace()
    let (scratch2, two) = try macrospace()
    manager.handleFolders([
      one.appendingPathComponent("a"), one.appendingPathComponent("b"), two,
      one.appendingPathComponent("a"),  // chosen twice
    ])
    #expect(manager.entries.count == 2, "a window per macrospace, once each")
    #expect(manager.entries.compactMap(\.model.macrospace?.root.path) == [one.path, two.path])
    #expect(factory.made.count == 2, "a's and b's work resume, once each; the root starts nothing")
    _ = (scratch1, scratch2)
  }

  @Test func aFileAmongThemMeansItsFolder() throws {
    let (scratch, root) = try macrospace()
    let a = root.appendingPathComponent("a")
    let notes = a.appendingPathComponent("notes.txt")
    try Data("x".utf8).write(to: notes)
    manager.handleFolders([notes, a])
    #expect(manager.entries.count == 1)
    #expect(factory.made.count == 1, "the file and its folder are one folder")
    _ = scratch
  }

  @Test func theFoldersAreEachOnceInOrderAFileAsItsFolder() throws {
    let scratch = try ScratchDir()
    let a = try scratch.dir("a").resolvingSymlinksInPath()
    let b = try scratch.dir("b").resolvingSymlinksInPath()
    let file = a.appendingPathComponent("f.txt")
    try Data("x".utf8).write(to: file)
    let gone = scratch.url.appendingPathComponent("gone").resolvingSymlinksInPath()
    let folders = OpenRequest.folders([
      b, file, a.appendingPathComponent("."), b.appendingPathComponent("../b"), gone,
    ])
    #expect(folders.map(\.path) == [b.path, a.path, gone.path], "a missing path stays, to alert")
  }

  // MARK: Folders dropped on the sidebar (v1.30.30)

  @Test func aDroppedFolderOfThisWindowSelectsItsRowAndOpensNothing() throws {
    let (scratch, root) = try macrospace()
    try scratch.dir("ms/group/c/.microspace")
    let model = try #require(manager.openMacroSpace(at: root))
    model.setExpanded([MacroSpaceTree.rootKey, "group"], false)
    let drop = { (path: String) in
      self.manager.handleDrop([root.appendingPathComponent(path)], on: model)
    }
    drop("a")
    #expect(model.sidebarSelection == AnyHashable("a"), "its microspace")
    #expect(model.isExpanded(MacroSpaceTree.rootKey), "the rows above it open")
    drop("a/sub")
    #expect(model.sidebarSelection == AnyHashable("a/sub"), "Files: a folder inside, its own row")
    #expect(model.isExpanded("a"), "its microspace opens")
    model.setAgentFilter(.active)
    model.selectTreeRow(MacroSpaceTree.rootKey)
    drop("a/sub")
    // Active lists the selected row and its folders (034051): the filter stays, the row is its own.
    #expect(model.macroWindow.agentFilter == .active)
    #expect(model.sidebarSelection == AnyHashable("a/sub"))
    drop("a")
    #expect(model.sidebarSelection == AnyHashable("a"))
    drop("group")
    // A top folder is a row like any other since 1.256.0 (bug 032702): Active lists it, as
    // the folder down to its microspace, so it is selected as `a/sub` was. (One the filter
    // doesn't list reveals its first microspace instead, 043404.)
    #expect(model.sidebarSelection == AnyHashable("group"), "its own row")
    drop("group/c")
    #expect(model.sidebarSelection == AnyHashable("group/c"))
    #expect(model.isExpanded("group"))
    drop("")
    #expect(model.sidebarSelection == AnyHashable(MacroSpaceTree.rootKey), "the root")
    #expect(manager.entries.count == 1)
    #expect(factory.made.isEmpty, "nothing starts")
  }

  /// Active lists the selected row and its folders (034051), so a drop of an idle
  /// microspace stays in Active, and Show Hidden Files stays off.
  @Test func aDropOfAnIdleMicrospaceInActiveStaysInActive() throws {
    let (scratch, root) = try macrospace()
    let model = try #require(manager.openMacroSpace(at: root))
    model.setAgentFilter(.active)
    #expect(!model.sidebarItems.contains { $0.id == AnyHashable("a") }, "idle: not listed")
    manager.handleDrop([root], on: model)
    #expect(model.macroWindow.agentFilter == .active, "a row already shown changes nothing")
    manager.handleDrop([root.appendingPathComponent("a")], on: model)
    #expect(model.macroWindow.agentFilter == .active && !model.macroWindow.showsHiddenFiles)
    #expect(model.sidebarSelection == AnyHashable("a"))
    #expect(model.sidebarItems.contains { $0.id == AnyHashable("a") }, "selected: listed")
    _ = scratch
  }

  @Test func aDroppedFolderOfAnotherMacrospaceOpensItThere() throws {
    let (scratch1, one) = try macrospace()
    let (scratch2, two) = try macrospace()
    let model = try #require(manager.openMacroSpace(at: one))
    manager.handleDrop([two.appendingPathComponent("b")], on: model)
    #expect(manager.entries.compactMap(\.model.macrospace?.root.path) == [one.path, two.path])
    #expect(model.sidebarSelection == nil, "this window's selection stays")
    #expect(factory.made.count == 1, "b's work resumes in its own window, as a Dock drop")
    _ = (scratch1, scratch2)
  }

  @Test func severalDroppedAtOnceEachGoWhereTheyBelong() throws {
    let (scratch1, one) = try macrospace()
    let (scratch2, two) = try macrospace()
    let model = try #require(manager.openMacroSpace(at: one))
    let notes = one.appendingPathComponent("b/notes.txt")
    try Data("x".utf8).write(to: notes)
    manager.handleDrop(
      [one.appendingPathComponent("a"), two, notes, one.appendingPathComponent("a")], on: model)
    #expect(manager.entries.count == 2)
    #expect(model.sidebarSelection == AnyHashable("b"), "the last of this window's: a file's folder")
    #expect(factory.made.isEmpty, "this window's select; the other's root starts nothing")
    _ = (scratch1, scratch2)
  }

  @Test func aMissingDroppedPathAlertsRatherThanSelecting() throws {
    let (scratch, root) = try macrospace()
    let model = try #require(manager.openMacroSpace(at: root))
    manager.handleDrop([root.appendingPathComponent("gone")], on: model)
    #expect(model.alert?.title == "No such file or folder")
    #expect(model.sidebarSelection == nil)
    _ = scratch
  }

  // MARK: New Macrospace…

  /// A folder `new` inside a macrospace `outer` the test controls, so the question is
  /// known whatever the scratch dir sits in.
  private func folderInsideAMacrospace() throws -> (scratch: ScratchDir, new: URL) {
    let scratch = try ScratchDir()
    try scratch.dir("outer/.macrospace")
    try Data("format = \"fx-macrospace-config\"\nversion = 2\n".utf8)
      .write(to: scratch.url.appendingPathComponent("outer/.macrospace/config.toml"))
    try scratch.dir("outer/new/space/.microspace")
    return (scratch, scratch.url.appendingPathComponent("outer/new"))
  }

  @Test func newMacrospaceInsideOneAsksAndARefusalWritesNothing() throws {
    let (scratch, new) = try folderInsideAMacrospace()
    var asked: [NestMacroSpaceQuestion] = []
    let model = manager.newMacroSpace(
      at: new,
      confirm: {
        asked.append($0)
        return false
      })
    #expect(model == nil)
    #expect(asked == [.inside("new", macrospace: "outer")])
    #expect(!MacroSpaceFolder.hasMarker(new))
    #expect(manager.entries.isEmpty)
    _ = scratch
  }

  @Test func newMacrospaceWritesTheConfigAndOpensItsWindow() throws {
    let (scratch, new) = try folderInsideAMacrospace()
    let made = manager.newMacroSpace(at: new, confirm: { _ in true })
    let model = try #require(made)
    #expect(model.displayName == "new")
    #expect(model.store.microspaces.map(\.name) == ["space"])
    let written = try String(
      contentsOf: new.appendingPathComponent(".macrospace/config.toml"), encoding: .utf8)
    #expect(written == MacroSpaceFolder.defaultConfigText)
    _ = scratch
  }

  @Test func newMacrospaceOnAMacrospaceJustOpensIt() throws {
    let (scratch, root) = try macrospace()
    let before = try Data(contentsOf: root.appendingPathComponent(".macrospace/config.toml"))
    let model = manager.newMacroSpace(
      at: root,
      confirm: { _ in
        Issue.record("asked")
        return false
      })
    #expect(model?.macrospace?.root.path == root.path)
    #expect(try Data(contentsOf: root.appendingPathComponent(".macrospace/config.toml")) == before)
    _ = scratch
  }

  @Test func aFolderHoldingAMacrospaceAsksAboutIt() throws {
    let (scratch, root) = try macrospace()
    let holder = root.deletingLastPathComponent()
    // Only where nothing above the scratch dir is a macrospace (under MICA it sits in
    // fx-agents/, and the inside question comes first).
    guard MacroSpaceFolder.root(above: holder) == nil else { return }
    #expect(
      WindowManager.nestQuestion(for: holder)
        == .holding(holder.lastPathComponent, macrospace: "ms"))
    _ = scratch
  }

  @Test func theOpenMacrospacesAndTheirSelectionsComeBackAtLaunch() throws {
    let (scratch, root) = try macrospace()
    let model = try #require(manager.openMacroSpace(at: root))
    #expect(manager.settings.openRoots == [root.path])
    let agent = try #require(model.newSession(in: model.store.microspaces[1].id))
    model.select(agent)
    manager.recordSelection(of: model)
    #expect(
      manager.settings.selection(for: "local:" + root.path)
        == .init(microspace: root.appendingPathComponent("b").path, conversation: nil))
    _ = scratch
  }

  /// Item 20261124230219: a closed window's sessions ending must not save over the
  /// selection it closed with.
  @Test func aClosedWindowKeepsTheSelectionItClosedWith() async throws {
    let (scratch, root) = try macrospace()
    let model = try #require(manager.openMacroSpace(at: root))
    let agent = try #require(model.newSession(in: model.store.microspaces[1].id))
    model.select(agent)
    manager.unregister(model: model)
    let saved = manager.settings.selection(for: "local:" + root.path)
    #expect(saved == .init(microspace: root.appendingPathComponent("b").path, conversation: nil))
    model.store.select(nil)
    await Task.yield()
    try await Task.sleep(for: .milliseconds(50))
    #expect(manager.settings.selection(for: "local:" + root.path) == saved)
    _ = scratch
  }

  /// The answers a close asks for, always Close Now.
  private func closeNowAnswers() -> @MainActor (EndQuestion, @escaping @MainActor (EndAnswer) -> Void) -> Void {
    { _, answered in answered(.now) }
  }

  /// Item 074020: the close goes through `mayCloseWindow`, which stops the agents before the
  /// window's `unregister`: what the stop does to the rows must not be what the next open
  /// finds.
  @Test func closingThroughTheCloseFlowKeepsTheSelectionItClosedWith() async throws {
    let (scratch, root) = try macrospace()
    let model = try #require(manager.openMacroSpace(at: root))
    let part = model.macroWindow
    let agent = try #require(model.newSession(in: model.store.microspaces[1].id))
    model.select(agent)
    let ask = closeNowAnswers()
    let again: @MainActor () -> Void = { [manager] in
      _ = manager.mayCloseWindow(model, part, ask: ask, closeAgain: {})
      manager.unregister(model: model, part)
    }
    if manager.mayCloseWindow(model, part, ask: ask, closeAgain: again) {
      manager.unregister(model: model, part)
    }
    #expect(manager.entries.isEmpty)
    model.store.select(nil)
    await Task.yield()
    try await Task.sleep(for: .milliseconds(50))
    #expect(
      manager.settings.selection(for: "local:" + root.path)
        == .init(microspace: root.appendingPathComponent("b").path, conversation: nil))
    _ = scratch
  }

  /// Item 074020: once the close has saved and the agents stop, nothing records the model.
  @Test func aCloseRecordsNothingOnceItsAgentsStop() async throws {
    let (scratch, root) = try macrospace()
    let model = try #require(manager.openMacroSpace(at: root))
    let part = model.macroWindow
    let agent = try #require(model.newSession(in: model.store.microspaces[1].id))
    model.select(agent)
    let ask = closeNowAnswers()
    // The close is let through, the window not yet unregistered, as in the flow's middle.
    _ = manager.mayCloseWindow(
      model, part, ask: ask,
      closeAgain: { _ = manager.mayCloseWindow(model, part, ask: ask, closeAgain: {}) })
    #expect(manager.isClosing(model))
    #expect(!model.recordsWindows())
    let saved = manager.settings.selection(for: "local:" + root.path)
    #expect(saved == .init(microspace: root.appendingPathComponent("b").path, conversation: nil))
    model.store.select(nil)
    await Task.yield()
    try await Task.sleep(for: .milliseconds(50))
    #expect(manager.settings.selection(for: "local:" + root.path) == saved)
    _ = scratch
  }

  /// macs-3 (142505): the close saves the selection before the agents stop, naming the agent
  /// by its stamp. (The expanded folders are saved in the window's record, in the layout file:
  /// headless there is none, so `HeldWindowRestoreTests` covers the held record.)
  @Test func aClosedMacrospaceWindowSavesItsSelectionByTheAgentsStamp() async throws {
    let (scratch, root) = try macrospace()
    let model = try #require(manager.openMacroSpace(at: root))
    let part = model.macroWindow
    let agent = try #require(model.newSession(in: model.store.microspaces[1].id))
    // The agent has a conversation, as a running one does (its stamp announced).
    let stamp = "2026-12-07-100000+0800"
    model.store.recordConversation(agent, conversation: "\(stamp)-kept", stamp: stamp)
    model.select(agent)
    let ask = closeNowAnswers()
    let again: @MainActor () -> Void = { [manager] in
      _ = manager.mayCloseWindow(model, part, ask: ask, closeAgain: {})
      manager.unregister(model: model, part)
    }
    if manager.mayCloseWindow(model, part, ask: ask, closeAgain: again) {
      manager.unregister(model: model, part)
    }
    #expect(manager.entries.isEmpty)
    // What the close saved names the agent by its stamp (the announced one wins).
    #expect(
      manager.settings.selection(for: "local:" + root.path)
        == .init(microspace: root.appendingPathComponent("b").path, conversation: stamp),
      "the selected agent was saved")
    _ = scratch
  }

  @Test func aSelectionIsDescribedForTheLog() {
    #expect(WindowManager.describe(nil) == "none")
    #expect(WindowManager.describe(.init(place: .macromail)) == "macromail")
    #expect(WindowManager.describe(.init(microspace: "/a", conversation: nil)) == "microspace")
    #expect(WindowManager.describe(.init(microspace: "/a", conversation: "c")) == "conversation")
  }

  @Test func aLaunchReopensWhatWasOpen() throws {
    let (scratch, root) = try macrospace()
    manager.settings.openRoots = [root.path, "/gone/away"]
    manager.finishLaunching()
    #expect(manager.entries.count == 1, "the gone one is skipped, and no empty window is added")
    #expect(manager.entries[0].model.macrospace?.root.path == root.path)
    _ = scratch
  }

  // MARK: The scratch macrospace (19 Nov)

  /// A scratch folder that doesn't exist yet, set as the manager's.
  private func scratchFolder() throws -> (scratch: ScratchDir, folder: URL) {
    let scratch = try ScratchDir()
    let folder = scratch.url.appendingPathComponent("state/scratch")
    manager.scratchFolder = folder
    return (scratch, folder)
  }

  @Test func theScratchMacrospaceOpensInAWindowOfItsOwnMadeWhenMissing() throws {
    let (scratch, folder) = try scratchFolder()
    let other = register(manager.makeModel())
    let (otherScratch, root) = try macrospace()
    defer { _ = otherScratch }
    #expect(manager.openMacroSpace(at: root) === other, "the empty window takes the first")
    let model = try #require(manager.openScratchMacroSpace())
    #expect(model !== other, "never shares a window")
    #expect(model.isScratchWindow)
    #expect(MacroSpaceFolder.hasMarker(folder), "made on the way")
    #expect(manager.entries.count == 2)
    #expect(manager.settings.openRoots.contains(model.macrospace?.root.path ?? "?"))
    _ = scratch
  }

  @Test func openingTheScratchMacrospaceAgainRaisesItsWindow() throws {
    let (scratch, _) = try scratchFolder()
    let first = manager.openScratchMacroSpace()
    #expect(manager.openScratchMacroSpace() === first)
    #expect(manager.entries.count == 1)
    _ = scratch
  }

  @Test func withNoScratchFolderNothingOpensAndNothingIsOffered() {
    #expect(!manager.canMakeScratch)
    #expect(manager.openScratchMacroSpace() == nil)
    #expect(manager.entries.isEmpty)
  }

  @Test func aLaunchMakesTheScratchMacrospaceWithoutOpeningItsWindow() throws {
    let (scratch, folder) = try scratchFolder()
    manager.finishLaunching()
    #expect(MacroSpaceFolder.hasMarker(folder))
    #expect(manager.entries.count == 1, "just the empty window")
    #expect(manager.entries[0].model.macrospace == nil)
    _ = scratch
  }

  @Test func aLaunchReopensTheScratchWindowWhenItWasOpenAtQuit() throws {
    let (scratch, folder) = try scratchFolder()
    let (otherScratch, root) = try macrospace()
    defer { _ = otherScratch }
    try ScratchSpace.ensureMacrospace(at: folder)
    manager.settings.openRoots = [root.path, folder.standardizedFileURL.resolvingSymlinksInPath().path]
    manager.finishLaunching()
    #expect(manager.entries.count == 2)
    #expect(manager.entries.contains { $0.model.isScratchWindow })
    _ = scratch
  }

  // MARK: URL handoffs (`macs`)

  @Test func aURLOpensThePathsMacrospaceAndResumesItsMicrospace() throws {
    let (scratch, root) = try macrospace()
    manager.handleURL(url(root.appendingPathComponent("b").path))
    let model = try #require(manager.entries.first?.model)
    #expect(model.macrospace?.root.path == root.path)
    #expect(model.store.selectedSession?.microspaceID == model.store.microspaces[1].id)
    #expect(factory.made.first?.started.first?.arguments.last == LaunchCommand.newConversation)
    manager.finishLaunching()
    #expect(manager.entries.count == 1, "launch adds no second window")
    _ = scratch
  }

  /// An older shim's `shell=1` (plain shells went in v1.105.0) starts no shell.
  @Test func anOldShellURLStartsNoShell() throws {
    let (scratch, root) = try macrospace()
    let path = root.appendingPathComponent("a/sub").path
    manager.handleURL(try #require(URL(string: "fx-macroscope://open?path=\(path)&shell=1")))
    let model = try #require(manager.entries.first?.model)
    #expect(model.store.sessions.map(\.kind) == [.microAgent])
    _ = scratch
  }

  @Test func aURLOfTheRootJustOpensTheMacrospace() throws {
    let (scratch, root) = try macrospace()
    manager.handleURL(url(root.path))
    #expect(manager.entries.count == 1)
    #expect(factory.made.isEmpty)
    _ = scratch
  }

  @Test func aURLOfAMissingPathAlertsWithoutOpeningAWindow() {
    var alerts: [AppAlert] = []
    manager.presentWindowlessAlert = { alerts.append($0) }
    manager.handleURL(url("/definitely/not/here"))
    #expect(manager.entries.isEmpty)
    #expect(alerts.first?.title == "No such file or folder")
    manager.finishLaunching()
    #expect(manager.entries.count == 1, "launch still opens a window")
  }

  @Test func aURLOfAMissingPathAlertsInTheCurrentWindow() {
    let model = register(manager.makeModel())
    manager.handleURL(url("/definitely/not/here"))
    #expect(model.alert != nil)
    #expect(manager.entries.count == 1)
  }

  @Test func foreignURLsAreIgnored() {
    manager.handleURL(URL(string: "https://example.com/open?path=/tmp")!)
    manager.handleURL(URL(string: "fx-macroscope://destroy?path=/tmp")!)
    #expect(manager.entries.isEmpty)
  }

}
