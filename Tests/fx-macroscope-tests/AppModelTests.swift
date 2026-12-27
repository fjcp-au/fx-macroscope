import Foundation
import Testing

@testable import fx_macroscope
import MacsModel
@testable import MacsTerminal

@MainActor
struct AppModelTests {
  let factory = FakeSessionPaneFactory()
  let model: AppModel
  let wsA = URL(fileURLWithPath: "/tmp/ws-a")
  let wsB = URL(fileURLWithPath: "/tmp/ws-b")

  init() {
    model = AppModel(factory: factory, validate: { .success($0) })
  }

  private var store: MicroSpaceStore { model.store }

  @Test func openingAMicroSpaceStartsAFirstSessionThere() throws {
    model.openMicroSpace(at: wsA)
    #expect(store.microspaces.count == 1)
    let session = try #require(store.selectedSession)
    let pane = try #require(factory.made.first)
    #expect(pane.started.first?.currentDirectory == MicroSpace(url: wsA).url)
    #expect(pane.started.first?.arguments.last == LaunchCommand.newConversation)
    #expect(model.pane(for: session.id) === pane)
  }

  @Test func reopeningAnOpenMicroSpaceSelectsItInsteadOfStartingAnother() throws {
    model.openMicroSpace(at: wsA)
    let a1 = try #require(store.selectedSessionID)
    model.openMicroSpace(at: wsB)
    model.openMicroSpace(at: wsA)
    #expect(factory.made.count == 2)
    #expect(store.selectedSessionID == a1)
  }

  @Test func reopeningAnEmptyOpenMicroSpaceStartsASession() throws {
    model.openMicroSpace(at: wsA)
    model.stopSelectedSession(confirm: { _ in true })
    model.openMicroSpace(at: wsA)
    #expect(store.sessions.count == 1)
  }

  @Test func invalidMicroSpaceRaisesAnAlertAndOpensNothing() {
    let rejecting = AppModel(
      factory: factory, validate: { .failure(.missingMarker($0)) })
    rejecting.openMicroSpace(at: wsA)
    #expect(rejecting.store.microspaces.isEmpty)
    #expect(rejecting.alert?.title.contains("isn't an fx-microharness microspace") == true)
    #expect(rejecting.alert?.message.isEmpty == false)
  }

  @Test func defaultValidatorRejectsANonMicroSpace() {
    let real = AppModel(factory: factory)
    real.openMicroSpace(at: URL(fileURLWithPath: "/definitely/not/here"))
    #expect(real.alert != nil)
  }

  @Test func newSessionInCurrentMicroSpaceUsesTheSelection() throws {
    model.openMicroSpace(at: wsA)
    model.openMicroSpace(at: wsB)
    let id = try #require(model.newSessionInCurrentMicroSpace())
    #expect(store.session(id)?.microspaceID == MicroSpace(url: wsB).id)
    #expect(store.sessions(in: MicroSpace(url: wsB).id).count == 2)
  }

  @Test func newSessionWithNothingOpenDoesNothing() {
    #expect(model.newSessionInCurrentMicroSpace() == nil)
    #expect(model.newSession(in: "/nope") == nil)
    #expect(factory.made.isEmpty)
  }

  @Test func currentMicroSpaceFallsBackToTheOnlyOpenOne() {
    model.openMicroSpace(at: wsA)
    store.select(nil)
    #expect(model.currentMicroSpaceID == MicroSpace(url: wsA).id)
    model.openMicroSpace(at: wsB)
    store.select(nil)
    #expect(model.currentMicroSpaceID == nil)
  }

  @Test func stopSessionTerminatesItsPane() throws {
    model.openMicroSpace(at: wsA)
    let id = try #require(store.selectedSessionID)
    model.stopSession(id, confirm: { _ in true })
    #expect(factory.made[0].terminateCount == 1)
    #expect(store.sessions.isEmpty)
    #expect(model.pane(for: id) == nil)
  }

  @Test func stopSelectedSessionWithNoSelectionIsANoOp() {
    model.stopSelectedSession()
    model.closeCurrentMicroSpace()
    #expect(store.microspaces.isEmpty)
  }

  @Test func closeMicroSpaceTerminatesAllItsPanes() throws {
    model.openMicroSpace(at: wsA)
    model.newSessionInCurrentMicroSpace()
    model.openMicroSpace(at: wsB)
    model.closeMicroSpace(MicroSpace(url: wsA).id, confirm: { _ in true })
    #expect(factory.made.map(\.terminateCount) == [1, 1, 0])
    #expect(store.microspaces.map(\.name) == ["ws-b"])
  }

  @Test func closeCurrentMicroSpaceClosesTheSelectedOnesMicroSpace() {
    model.openMicroSpace(at: wsA)
    model.openMicroSpace(at: wsB)
    model.closeCurrentMicroSpace(confirm: { _ in true })
    #expect(store.microspaces.map(\.name) == ["ws-a"])
  }

  @Test func shutDownTerminatesEverything() {
    model.openMicroSpace(at: wsA)
    model.openMicroSpace(at: wsB)
    model.shutDown(.quit)
    #expect(factory.made.allSatisfy { $0.terminateCount == 1 })
  }

  @Test func paneEventsFlowIntoTheStore() throws {
    model.openMicroSpace(at: wsA)
    let id = try #require(store.selectedSessionID)
    let pane = factory.made[0]
    #expect(store.session(id)?.state == .starting)
    pane.emit(.output)
    #expect(store.session(id)?.state == .running)
    #expect(store.lastActivity(id) != nil)
    pane.emit(.titleChanged("⏳ [fxma] ws-a | dev-docs"))
    #expect(
      store.session(id)?.title == "[fxma] ws-a | dev-docs",
      "icon stripped; the state word carries the activity")
    pane.emit(.exited(code: 0))
    #expect(store.session(id)?.state == .exited(code: 0))
    #expect(store.sessions.count == 1, "exited sessions stay listed until closed")
  }

  @Test func failedLaunchMarksStartFailedAndAlerts() throws {
    model.openMicroSpace(at: wsA)
    let id = try #require(store.selectedSessionID)
    factory.made[0].emit(.failedToStart(reason: "boom"))
    #expect(store.session(id)?.state == .startFailed)
    #expect(model.alert == AppAlert(title: "Couldn't start FXMacroscope", message: "boom"))
  }

  @Test func eventsAfterCloseAreHarmless() throws {
    model.openMicroSpace(at: wsA)
    let pane = factory.made[0]
    model.stopSelectedSession(confirm: { _ in true })
    pane.emit(.exited(code: 0))
    #expect(store.sessions.isEmpty)
  }

  // MARK: The macrospace

  private let root = "/tmp/ms"
  private let msA = "/tmp/ms/a"
  private let msB = "/tmp/ms/b"
  private let older = "2026-11-01-090000+1100-older"
  private let newer = "2026-11-05-090000+1100-newer"

  private func conversation(_ id: String, at seconds: Double?, lock: Conversation.Lock = .free)
    -> Conversation
  {
    Conversation(id: id, lastActive: seconds.map(Date.init(timeIntervalSince1970:)), lock: lock)
  }

  private func openMacrospace(_ onDisk: [String: [Conversation]] = [:]) {
    model.openTestMacrospace(root, microspaces: [msA, msB], conversations: onDisk)
  }

  private func id(_ path: String) -> MicroSpace.ID { MicroSpace(url: URL(fileURLWithPath: path)).id }

  @Test func openingAMacrospaceListsItsConversationsAndStartsNothing() {
    openMacrospace([msA: [conversation(older, at: 1), conversation(newer, at: 2)]])
    #expect(model.displayName == "ms")
    #expect(store.microspaces.map(\.name) == ["a", "b"])
    #expect(store.sessions(in: id(msA)).map(\.savedConversation) == [newer, older], "newest first")
    #expect(store.sessions.allSatisfy { $0.state == .inactive })
    #expect(factory.made.isEmpty)
  }

  @Test func aConversationHeldByAnotherAppSaysSo() {
    openMacrospace([msA: [conversation(newer, at: 2, lock: .held(pid: 99999))]])
    #expect(store.sessions(in: id(msA)).first?.activeElsewhere == true)
  }

  @Test func refreshPicksUpNewConversationsAndKeepsLiveOnes() throws {
    var onDisk = [msA: [conversation(older, at: 1)]]
    model.walk = { _ in [URL(fileURLWithPath: self.msA)] }
    model.listConversations = { onDisk[$0.path] ?? [] }
    model.readLock = { _ in .free }
    model.open(macrospace: .test(root))
    let row = try #require(store.sessions.first)
    #expect(model.startConversation(row.id))
    onDisk[msA] = [conversation(newer, at: 2), conversation(older, at: 1)]
    model.refresh()
    #expect(store.sessions(in: id(msA)).map(\.savedConversation) == [newer, older])
    #expect(store.session(row.id)?.state.isLive == true, "the started one keeps its session")
  }

  @Test func startingAConversationResumesItByName() throws {
    openMacrospace([msA: [conversation(newer, at: 2)]])
    let row = try #require(store.sessions.first)
    #expect(model.startConversation(row.id))
    #expect(factory.made.first?.started.first?.arguments.last == LaunchCommand.resumeArgument(newer))
    #expect(store.selectedSessionID == row.id)
  }

  @Test func aConversationHeldElsewhereWontStart() throws {
    openMacrospace([msA: [conversation(newer, at: 2)]])
    model.readLock = { _ in .held(pid: 99999) }
    let row = try #require(store.sessions.first)
    #expect(!model.startConversation(row.id))
    #expect(model.alert?.title.contains("active in another app") == true)
    #expect(factory.made.isEmpty)
  }

  @Test func closingAConversationsSessionLeavesItsRowInactive() throws {
    openMacrospace([msA: [conversation(newer, at: 2)]])
    let row = try #require(store.sessions.first)
    model.startConversation(row.id)
    model.stopSession(row.id, confirm: { _ in true })
    #expect(store.session(row.id)?.state == .inactive)
    #expect(factory.made[0].terminateCount == 1)
  }

  @Test func aConversationStoppedOnThePhoneLeavesItsRowInactiveNotExited() throws {
    openMacrospace([msA: [conversation(newer, at: 2)]])
    let row = try #require(store.sessions.first)
    #expect(model.startConversation(row.id))
    let pane = try #require(factory.made.first)
    // The harness's `session-ended` with reason `stopped` (item 20261121102005).
    pane.emit(.stopped)
    #expect(store.session(row.id)?.state == .inactive)
    #expect(model.pane(for: row.id) == nil)
    #expect(pane.terminateCount == 1)
    // The exit that follows is stale: the row stays inactive.
    pane.emit(.exited(code: 0))
    #expect(store.session(row.id)?.state == .inactive)
    #expect(factory.made.count == 1, "nothing starts in its place")
  }

  @Test func aDeletedConversationsRowGoesAndTheMicroSpaceIsSelected() throws {
    var onDisk = [msA: [conversation(newer, at: 2), conversation(older, at: 1)]]
    model.openTestMacrospace(root, microspaces: [msA, msB], conversations: onDisk)
    model.listConversations = { onDisk[$0.standardizedFileURL.path] ?? [] }
    let row = try #require(model.conversationRow(named: newer, in: id(msA)))
    #expect(model.startConversation(row.id))
    let pane = try #require(factory.made.first)
    // MICA deleted it (`/delete-convo`): its directory is gone by the time the harness
    // says so.
    onDisk[msA] = [conversation(older, at: 1)]
    pane.emit(.conversationDeleted)
    #expect(store.session(row.id) == nil, "no ended row, no Restart")
    #expect(model.pane(for: row.id) == nil)
    #expect(pane.terminateCount == 1)
    let left = try #require(model.conversationRow(named: older, in: id(msA)))
    // The microspace's own row: since item 233029 (30 Nov) it no longer shares its row with
    // its one conversation.
    #expect(model.sidebarSelection == model.microspaceKey(id(msA)).map(AnyHashable.init))
    #expect(model.sidebarSelection != AnyHashable(left.id))
    #expect(store.sessions(in: id(msA)).map(\.savedConversation) == [older])
    // The exit that follows finds no row to end, and nothing starts in its place.
    pane.emit(.exited(code: 0))
    model.refresh()
    #expect(store.sessions(in: id(msA)).map(\.savedConversation) == [older])
    #expect(factory.made.count == 1)
  }

  @Test func aDeletedConversationThatWasntSelectedLeavesTheSelection() throws {
    openMacrospace([msA: [conversation(newer, at: 2)], msB: [conversation(older, at: 1)]])
    let deleted = try #require(model.conversationRow(named: newer, in: id(msA)))
    let other = try #require(model.conversationRow(named: older, in: id(msB)))
    #expect(model.startConversation(deleted.id))
    model.select(other.id)
    try #require(factory.made.first).emit(.conversationDeleted)
    #expect(store.session(deleted.id) == nil)
    #expect(model.sidebarSelection == AnyHashable(other.id))
  }

  @Test func openPathWithAConversationStartsIt() throws {
    openMacrospace([msA: [conversation(older, at: 1), conversation(newer, at: 2)]])
    model.openPath(URL(fileURLWithPath: msA), conversation: "older")
    let row = try #require(model.conversationRow(named: older, in: id(msA)))
    #expect(row.state != .inactive)
    #expect(store.selectedSessionID == row.id)
  }

  /// macs-11 (N1): a package agent's id is its package's path, so its row is found by the
  /// short id, slug and stamp listed beside it too, as a restored pane or a link names it
  /// (the stamp: the `CODE/STAMP` form `controlAddress` builds; macs-9).
  @Test func aPackageAgentsRowIsFoundByItsListedSlug() throws {
    var comms = conversation("comms.agent", at: 2)
    comms.package = "comms.agent"
    comms.listedStamp = "2026-11-20-093512+1100"
    comms.listedShort = "comms"
    comms.listedSlug = "comms"
    openMacrospace([msA: [comms]])
    let row = try #require(model.conversationRow(named: "comms.agent", in: id(msA)))
    #expect(model.conversationRow(named: "comms", in: id(msA))?.id == row.id)
    #expect(model.conversationRow(named: "2026-11-20-093512+1100", in: id(msA))?.id == row.id)
  }

  @Test func openPathResumesTheNewestConversation() throws {
    openMacrospace([msA: [conversation(older, at: 1), conversation(newer, at: 2)]])
    model.openPath(URL(fileURLWithPath: msA + "/sub"))
    #expect(factory.made.first?.started.first?.arguments.last == LaunchCommand.resumeArgument(newer))
  }

  @Test func openPathWithNoConversationStartsANewOne() {
    openMacrospace()
    model.openPath(URL(fileURLWithPath: msB))
    #expect(factory.made.first?.started.first?.arguments.last == LaunchCommand.newConversation)
  }

  @Test func anUnknownConversationAlerts() {
    openMacrospace()
    model.openPath(URL(fileURLWithPath: msA), conversation: "nope")
    #expect(model.alert?.title == "No such agent")
    #expect(factory.made.isEmpty)
  }

  @Test func theSelectionSavesAndRestoresWithoutStarting() throws {
    openMacrospace([msA: [conversation(newer, at: 2)]])
    let row = try #require(store.sessions.first)
    model.select(row.id)
    let saved = try #require(model.selectionToSave)
    #expect(saved == .init(microspace: msA, conversation: newer))
    model.select(nil)
    model.restoreSelection(saved)
    #expect(store.selectedSessionID == row.id)
    #expect(factory.made.isEmpty)
  }

  @Test func aDirectoryReportIsRecordedButNotShownForAnAgent() {
    model.openMicroSpace(at: wsA)
    let micaID = try! #require(model.store.selectedSessionID)
    factory.made[0].emit(.directoryChanged("/tmp/anywhere"))
    #expect(
      model.store.session(micaID)?.currentDirectory == "/tmp/anywhere")
    #expect(
      SessionRowPresentation.directoryLabel(model.store.session(micaID)!) == "$/",
      "a MICA row shows its conversation's working directory instead (the root, untold)")
  }

  /// An agent session's launch subdirectory (the picker's pick) shows in the row even
  /// though MICA never reports a cwd.
  @Test func anAgentSessionsLaunchSubdirectoryShows() {
    model.openMicroSpace(at: wsA)
    let id = try! #require(
      model.newSession(in: model.store.microspaces[0].id, directory: "/tmp/ws-a/deep"))
    #expect(model.store.session(id)?.savedDirectory == "/tmp/ws-a/deep")
    #expect(
      SessionRowPresentation.directoryLabel(model.store.session(id)!) == "deep",
      "the row shows where inside the microspace the agent runs")
  }

  /// A subdirectory row's New Agent Session (the human, 17 Nov): a session in the row's
  /// microspace, working in that folder, saved for restarts and resumes.
  @Test func aSubdirectoryRowStartsAnAgentSessionInThatFolder() throws {
    model.openMicroSpace(at: wsA)
    let microspace = model.store.microspaces[0].id
    let node = MacroSpaceTree.Node(
      path: "ws-a/deep", name: "deep", kind: .directory(microspace, workdir: "deep"))
    let id = try #require(model.newAgentSession(on: node))
    let session = try #require(model.store.session(id))
    #expect(session.microspaceID == microspace)
    #expect(session.kind == .microAgent)
    #expect(session.savedDirectory == "/tmp/ws-a/deep")
    let deeper = MacroSpaceTree.Node(
      path: "ws-a/deep/er", name: "er", kind: .directory(microspace, workdir: "deep/er"))
    let nested = try #require(model.newAgentSession(on: deeper))
    #expect(model.store.session(nested)?.savedDirectory == "/tmp/ws-a/deep/er")
  }

  /// Only a subdirectory row starts one: a microspace's own row has New Agent Session at
  /// its root, and a folder outside any microspace has none.
  @Test func onlyASubdirectoryRowStartsOneOnTheFolder() {
    model.openMicroSpace(at: wsA)
    let microspace = model.store.microspaces[0].id
    let before = model.store.sessions.count
    #expect(
      model.newAgentSession(
        on: MacroSpaceTree.Node(path: "ws-a", name: "ws-a", kind: .microspace(microspace)))
        == nil)
    #expect(
      model.newAgentSession(on: MacroSpaceTree.Node(path: "x", name: "x", kind: .folder)) == nil)
    #expect(model.store.sessions.count == before)
  }

  // MARK: The active agents a close would stop

  @Test func anExitedSessionIsNoActiveAgent() throws {
    model.openMicroSpace(at: wsA)
    factory.made[0].emit(.exited(code: 0))
    #expect(model.activeAgentCount() == 0)
  }

  @Test func eachLiveSessionIsAnActiveAgent() {
    model.openMicroSpace(at: wsA)
    model.newSessionInCurrentMicroSpace()
    #expect(model.activeAgentCount() == 2)
  }

  // MARK: Open in Finder / Open with Default App

  /// A real directory under the test temp dir: finder targets must exist on disk.
  private var fixtureRoot: URL {
    URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "fxma-finder-tests")
  }

  private func makeFixture(_ subpath: String) -> URL {
    let url = fixtureRoot.appending(path: subpath)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
  }

  @Test func finderTargetPrefersTheReportedDirectoryOverTheMicrospaceRoot() throws {
    let sub = makeFixture("ws-a/sub")
    model.openMicroSpace(at: makeFixture("ws-a"))
    let session = try #require(store.selectedSession)
    store.recordDirectory(session.id, path: sub.path)
    #expect(model.finderTarget(for: session.id)?.path == sub.path)
  }

  @Test func finderTargetFallsBackToTheMicrospaceRoot() throws {
    model.openMicroSpace(at: makeFixture("ws-root"))
    let session = try #require(store.selectedSession)
    #expect(model.finderTarget(for: session.id)?.path == makeFixture("ws-root").path)
  }

  @Test func finderTargetIgnoresAReportedDirectoryThatNoLongerExists() throws {
    model.openMicroSpace(at: makeFixture("ws-gone-check"))
    let session = try #require(store.selectedSession)
    store.recordDirectory(session.id, path: fixtureRoot.appending(path: "deleted-forever").path)
    #expect(
      model.finderTarget(for: session.id)?.path == makeFixture("ws-gone-check").path)
  }

  @Test func finderTargetIsNilForARemoteSession() throws {
    let host = SSHHost(name: "home laptop", destination: "user@home.local")
    model.openRemoteMicroSpace(on: host, at: "/srv/proj")
    let session = try #require(store.selectedSession)
    #expect(model.finderTarget(for: session.id) == nil)
  }

  /// Open with Default App on a microspace row opens its root folder, as a double-click in
  /// the Finder would: the plain file URL, nothing of our own.
  @Test func aMicrospaceRowOpensItsRootWithTheDefaultApp() throws {
    let root = makeFixture("ws-default-app")
    model.openMicroSpace(at: root)
    var opened: [URL] = []
    model.openInDefaultApp = { opened.append($0) }
    let id = try #require(store.microspaces.first?.id)
    model.openMicroSpaceInDefaultApp(id)
    #expect(opened.map(\.path) == [root.path])
    #expect(opened.allSatisfy { $0.isFileURL })
  }

  /// A session row's opens its working directory (`finderTarget`).
  @Test func aSessionRowOpensItsDirectoryWithTheDefaultApp() throws {
    let sub = makeFixture("ws-default-app-session/sub")
    model.openMicroSpace(at: makeFixture("ws-default-app-session"))
    let session = try #require(store.selectedSession)
    store.recordDirectory(session.id, path: sub.path)
    var opened: [URL] = []
    model.openInDefaultApp = { opened.append($0) }
    model.openSessionInDefaultApp(session.id)
    #expect(opened.map(\.path) == [sub.path])
  }

  /// A remote microspace or session has nothing on this Mac to open.
  @Test func aRemoteRowOpensNothingWithTheDefaultApp() throws {
    model.openRemoteMicroSpace(
      on: SSHHost(name: "home laptop", destination: "user@home.local"), at: "/srv/proj")
    var opened: [URL] = []
    model.openInDefaultApp = { opened.append($0) }
    let id = try #require(store.microspaces.first?.id)
    let session = try #require(store.selectedSession)
    model.openMicroSpaceInDefaultApp(id)
    model.openSessionInDefaultApp(session.id)
    #expect(opened.isEmpty)
  }

  @Test func finderTargetUsesASavedDirectoryWhenNothingIsReportedYet() throws {
    let restoredDir = makeFixture("ws-restored/inner")
    model.openMicroSpace(at: makeFixture("ws-restored"))
    model.stopSelectedSession(confirm: { _ in true })
    let microspaceID = try #require(store.microspaces.first?.id)
    let restored = try #require(
      store.addSession(to: microspaceID, directory: restoredDir.path))
    store.select(restored.id)
    #expect(model.finderTarget(for: restored.id)?.path == restoredDir.path)
  }
}
