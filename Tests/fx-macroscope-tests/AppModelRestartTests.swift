import Foundation
import MacsShared
import Testing

@testable import fx_macroscope
import MacsModel
@testable import MacsTerminal

@MainActor
struct AppModelRestartTests {
  let factory = FakeSessionPaneFactory()
  let model: AppModel
  let wsA = URL(fileURLWithPath: "/tmp/ws-a")

  init() {
    model = AppModel(factory: factory, validate: { .success($0) })
  }

  private var store: MicroSpaceStore { model.store }

  /// Opens the microspace and gives its first session a live MICA identity: running,
  /// conversation `dev-docs` announced.
  private func liveSession() throws -> (id: Session.ID, pane: FakeSessionPane) {
    model.openMicroSpace(at: wsA)
    let id = try #require(store.selectedSessionID)
    let pane = try #require(factory.made.first)
    pane.emit(.titleChanged("⏳ [fxma] ws-a | dev-docs"))
    pane.emit(.conversationChanged("dev-docs"))
    return (id, pane)
  }

  @Test func anExitedSessionRestartsAtOnceResumingItsConversation() throws {
    let (id, pane) = try liveSession()
    pane.emit(.exited(code: 255))
    model.restartSession(id)
    #expect(pane.started.count == 2)
    #expect(pane.started.last?.arguments.last == "dev-docs", "the conversation is resumed")
    #expect(store.session(id)?.state == .starting, "the row is live again")
    #expect(store.sessions.count == 1, "the row keeps its place")
    #expect(store.session(id)?.ordinal == 1, "the row keeps its ordinal")
  }

  @Test func restartingClearsAttentionAndStaleActivity() throws {
    let (id, pane) = try liveSession()
    store.recordActivity(id)
    store.markNeedsAttention(id)
    pane.emit(.exited(code: 0))
    model.restartSession(id)
    #expect(store.session(id)?.needsAttention == false)
    #expect(store.lastActivity(id) == nil)
  }

  @Test func aLiveSessionAsksBeforeRestartingAndARefusalKeepsItRunning() throws {
    let (id, pane) = try liveSession()
    var asked: [RestartSessionQuestion] = []
    model.restartSession(
      id,
      confirm: {
        asked.append($0)
        return false
      })
    #expect(pane.started.count == 1, "a refusal launches nothing")
    #expect(pane.terminateCount == 0)
    #expect(store.session(id)?.state == .running, "the refusal keeps the session")
    #expect(
      asked
        == [RestartSessionQuestion.session("[fxma] ws-a | dev-docs", status: .working)])
    #expect(asked[0].confirmButton == "Restart")

    model.restartSession(id, confirm: { _ in true })
    #expect(pane.terminateCount == 1, "an acceptance ends the process")
    #expect(pane.started.count == 1, "the relaunch waits for the exit event")
    pane.emit(.exited(code: 0))
    #expect(pane.started.count == 2)
    #expect(pane.started.last?.arguments.last == "dev-docs")
    #expect(store.session(id)?.state == .starting)
  }

  @Test func aRestartResetsThePaneAndReplaysNothingItself() throws {
    // MICA replays a resumed conversation on its own (protocol 2); a shell starts empty.
    let a = store.openMicroSpace(at: wsA)
    let i = try #require(store.addSession(to: a.id, conversation: "dev-docs"))
    model.startPendingSessions()
    let pane = try #require(factory.made.first)
    pane.emit(.exited(code: 0))
    model.restartSession(i.id)
    #expect(pane.started.count == 2)
    #expect(pane.resetCount == 1, "the reused view is reset, so the dead screen never stacks")
    #expect(pane.started.last?.arguments.last == "dev-docs", "MICA resumes, and replays")
    #expect(pane.sent.isEmpty, "nothing is typed into the fresh session")
  }

  @Test func aRestartAlreadyInProgressIsRefusedWithoutAsking() throws {
    let (id, pane) = try liveSession()
    model.restartSession(id, confirm: { _ in true })
    var asked = 0
    #expect(
      model.restart(
        id,
        confirm: { _ in
          asked += 1
          return true
        }) == false)
    #expect(asked == 0)
    #expect(pane.terminateCount == 1)
  }

  /// Agent › Restart's enablement: what a row's menu offers Restart for.
  @Test func canRestartIsALiveOrEndedSessionNotAlreadyRestarting() throws {
    let (id, pane) = try liveSession()
    #expect(model.canRestartSession(id), "live")
    model.restartSession(id, confirm: { _ in true })
    #expect(!model.canRestartSession(id), "already restarting")
    pane.emit(.exited(code: 0))
    #expect(model.canRestartSession(id), "relaunched")
    pane.emit(.exited(code: 1))
    #expect(model.canRestartSession(id), "ended")
    model.stopSession(id, confirm: { _ in true })
    #expect(!model.canRestartSession(id), "an inactive conversation starts, not restarts")
    #expect(!model.canRestartSession(Session.ID()), "unknown")
  }

  @Test func restartingAClosedSessionIsANoOp() throws {
    let (id, pane) = try liveSession()
    model.stopSession(id, confirm: { _ in true })
    model.restartSession(id)
    #expect(store.sessions.allSatisfy { $0.state == .inactive }, "its conversation's row stays, inactive")
    #expect(pane.started.count == 1)
  }

  @Test func aRestartOutlivedByItsMicroSpaceCloseDoesNotRelaunch() throws {
    let (id, pane) = try liveSession()
    model.restartSession(id, confirm: { _ in true })
    model.closeMicroSpace(MicroSpace(url: wsA).id, confirm: { _ in true })
    pane.emit(.exited(code: 0))
    #expect(pane.started.count == 1, "nothing relaunches into a closed microspace")
    #expect(store.sessions.isEmpty)
  }

  @Test func closingMidRestartForgetsIt() throws {
    let (id, _) = try liveSession()
    model.restartSession(id, confirm: { _ in true })
    #expect(model.restarting == [id])
    model.stopSession(id, confirm: { _ in true })
    #expect(model.restarting.isEmpty)
  }

  @Test func closingTheMicroSpaceMidRestartForgetsIt() throws {
    let (id, _) = try liveSession()
    model.restartSession(id, confirm: { _ in true })
    model.closeMicroSpace(MicroSpace(url: wsA).id, confirm: { _ in true })
    #expect(model.restarting.isEmpty)
    _ = id
  }

  @Test func aRestartWhoseExitNeverComesEndsTheRow() async throws {
    model.restartTimeout = .milliseconds(20)
    let (id, pane) = try liveSession()
    model.restartSession(id, confirm: { _ in true })
    #expect(store.session(id)?.state == .starting)
    await waitUntil { store.session(id)?.state != .starting }
    #expect(store.session(id)?.state == .exited(code: nil), "not Starting forever")
    #expect(model.restarting.isEmpty)
    pane.emit(.exited(code: 0))  // a straggling exit doesn't relaunch
    #expect(pane.started.count == 1)
  }

  @Test func shutDownDetachesEveryPane() throws {
    let (id, pane) = try liveSession()
    model.shutDown(.windowClose)
    #expect(pane.terminateCount == 1)
    pane.emit(.exited(code: 0))
    #expect(store.session(id)?.state == .running, "nothing reaches a model shutting down")
  }

  @Test(arguments: [
    (Session.Status.approval, "\u{201C}x\u{201D} is waiting for approval."),
    (.waiting, "\u{201C}x\u{201D} is waiting for you."),
    (.working, "\u{201C}x\u{201D} is still active."),
    (.running, "\u{201C}x\u{201D} is still active."),
    (.paused, "\u{201C}x\u{201D} is still active."),
    (.starting, "\u{201C}x\u{201D} is still active."),
  ])
  func theRestartQuestionIsWordedForTheStatus(status: Session.Status, title: String) throws {
    let question = try #require(RestartSessionQuestion.session("x", status: status))
    #expect(question.title == title)
    #expect(question.message.contains("asked again") == (status == .waiting || status == .approval))
  }

  @Test func prepareRestartRefreshesResumeAndKeepsIdentity() throws {
    let a = store.openMicroSpace(at: wsA)
    let i = try #require(store.addSession(to: a.id))
    store.recordConversation(i.id, conversation: "new-convo")
    store.renameSession(i.id, to: "build")
    store.markNeedsAttention(i.id)
    store.recordActivity(i.id)
    store.prepareRestart(i.id)
    let resumed = store.resume(of: i.id)
    #expect(
      resumed.conversation == "new-convo", "the announced conversation beats the save-time ID")
    #expect(resumed.directory == nil, "a MICA session has no shell directory")
    #expect(store.session(i.id)?.state == .starting)
    #expect(store.session(i.id)?.needsAttention == false)
    #expect(store.lastActivity(i.id) == nil)
    #expect(store.session(i.id)?.ordinal == 1)
    #expect(store.session(i.id)?.title == "build", "the name is kept")
  }

  @Test func resumeOfAnUnknownSessionIsFresh() {
    #expect(store.resume(of: UUID()) == .fresh)
  }

  @Test func anAnnouncedConversationBeatsTheTitle() throws {
    let (id, pane) = try liveSession()
    pane.emit(.conversationChanged("renamed-conv"))
    #expect(store.session(id)?.conversationID == "renamed-conv")
    #expect(store.session(id)?.announcedConversation == "renamed-conv")
    // And a later switch re-announces, never going stale:
    pane.emit(.conversationChanged("other-conv"))
    #expect(store.session(id)?.conversationID == "other-conv")
    // A title repaint alone can't overwrite the announcement:
    pane.emit(.titleChanged("⏳ [fxma] ws-a | stale-from-title"))
    #expect(store.session(id)?.conversationID == "other-conv")
  }

  @Test func anAnnouncementRidesTheRowAndTheRestart() throws {
    let (id, pane) = try liveSession()
    pane.emit(.conversationChanged("switched"))
    #expect(store.session(id)?.conversationID == "switched", "the row prefers it")
    pane.emit(.exited(code: 0))
    model.restartSession(id)
    #expect(pane.started.last?.arguments.last == "switched", "so does the restart")
  }

  @Test func theStampIsKeptAndRelaunchedWhileTheShortIDIsShown() throws {
    let (id, pane) = try liveSession()
    pane.emit(.conversationChanged("093512", stamp: "2026-10-31-093512+1100"))
    #expect(store.session(id)?.announcedConversation == "093512", "shown as it arrives")
    #expect(store.session(id)?.conversationID == "2026-10-31-093512+1100")
    pane.emit(.exited(code: 0))
    model.restartSession(id)
    #expect(pane.started.last?.arguments.last == "2026-10-31-093512+1100")
  }

  @Test func anAnnouncementWithoutAStampClearsTheOldOne() throws {
    let (id, pane) = try liveSession()
    pane.emit(.conversationChanged("tabs", stamp: "2026-10-29-090000+1100"))
    pane.emit(.conversationChanged("older-mica"))
    #expect(store.session(id)?.conversationID == "older-mica", "falls back to the ID")
    pane.emit(.conversationChanged("blank", stamp: " "))
    #expect(store.session(id)?.conversationID == "blank", "a blank stamp is no stamp")
  }

  /// A restored MICA session resuming `conversation`, launched and not yet heard from.
  private func restoredSession(
    conversation: String = "2026-10-31-093512+1100"
  ) throws -> (id: Session.ID, pane: FakeSessionPane) {
    let a = store.openMicroSpace(at: wsA)
    let session = try #require(store.addSession(to: a.id, conversation: conversation))
    model.startPendingSessions()
    let pane = try #require(factory.made.last)
    #expect(pane.started.last?.arguments.last == conversation)
    return (session.id, pane)
  }

  @Test func aSavedConversationThatsGoneStartsANewOneInTheSameRow() throws {
    let (id, pane) = try restoredSession()
    pane.emit(.exited(code: 2))
    #expect(pane.started.count == 2)
    #expect(pane.started.last?.arguments.last == LaunchCommand.newConversation)
    #expect(pane.notes.count == 1, "MACS says why, under MICA's own error")
    #expect(store.session(id)?.savedConversation == nil, "the dead name is dropped")
    #expect(store.session(id)?.state == .starting)
    #expect(store.sessions.count == 1, "the same row")
  }

  /// 220501: exit 2 with the agent's package on disk is MICA's refusal (in use, a copy), not
  /// a lost conversation: no fresh agent, and the saved conversation stays.
  /// Race (S2): when the hub's list doesn't yet show the other run at the exit 2, the row
  /// ends with the refusal rather than as stopped; the test has no harness, so it is that case.
  @Test func anExit2WithThePackageOnDiskMakesNoFreshAgent() throws {
    let (id, pane) = try restoredSession()
    store.recordPackage(id, package: FileManager.default.currentDirectoryPath, notice: nil)
    pane.emit(.exited(code: 2))
    #expect(pane.started.count == 1, "no relaunch")
    #expect(pane.notes.isEmpty)
    #expect(store.session(id)?.savedConversation != nil, "the saved conversation is kept")
    #expect(store.session(id)?.state == .exited(code: 2), "the refusal ends the row")
  }

  /// 220501: a package set but gone from disk is a lost conversation: relaunch as today.
  @Test func anExit2WithThePackageGoneStartsANewOne() throws {
    let (id, pane) = try restoredSession()
    store.recordPackage(id, package: "/tmp/macs-no-such-package.agent", notice: nil)
    pane.emit(.exited(code: 2))
    #expect(pane.started.count == 2)
    #expect(pane.started.last?.arguments.last == LaunchCommand.newConversation)
  }

  @Test func aSecondFailureEndsTheRowInsteadOfLooping() throws {
    let (id, pane) = try restoredSession()
    pane.emit(.exited(code: 2))
    pane.emit(.exited(code: 2))
    #expect(pane.started.count == 2)
    #expect(store.session(id)?.state == .exited(code: 2))
  }

  @Test func anExitAfterTheConversationOpenedIsAnOrdinaryExit() throws {
    let (id, pane) = try restoredSession()
    pane.emit(.conversationChanged("093512", stamp: "2026-10-31-093512+1100"))
    pane.emit(.exited(code: 2))
    #expect(pane.started.count == 1)
    #expect(store.session(id)?.state == .exited(code: 2))
  }

  @Test func otherExitCodesAndFreshLaunchesAreLeftAlone() throws {
    let (id, pane) = try restoredSession()
    pane.emit(.exited(code: 1))
    #expect(pane.started.count == 1)
    #expect(store.session(id)?.state == .exited(code: 1))
    // A brand-new session exiting 2 has no saved conversation to give up on.
    model.openMicroSpace(at: URL(fileURLWithPath: "/tmp/ws-b"))
    let freshPane = try #require(factory.made.last)
    freshPane.emit(.exited(code: 2))
    #expect(freshPane.started.count == 1)
  }

  @Test func announcementsForUnknownSessionsAreIgnored() throws {
    let (id, pane) = try liveSession()
    store.recordConversation(UUID(), conversation: "nobody")
    pane.emit(.conversationChanged(""))
    #expect(
      store.session(id)?.announcedConversation == "dev-docs", "an empty ID is not an announcement")
  }
}
