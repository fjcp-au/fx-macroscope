import Foundation
import Testing

@testable import MacsModel

@MainActor
final class TestClock {
  var current = Date(timeIntervalSince1970: 1_000_000)
  func advance(_ seconds: TimeInterval = 1) { current += seconds }
}

@MainActor
struct MicroSpaceStoreTests {
  let clock = TestClock()
  let store: MicroSpaceStore
  let wsA = URL(fileURLWithPath: "/tmp/ws-a")
  let wsB = URL(fileURLWithPath: "/tmp/ws-b")

  init() {
    let clock = self.clock
    store = MicroSpaceStore(now: { clock.current })
  }

  // MARK: MicroSpaces

  @Test func openingTheSameDirectoryTwiceIsIdempotent() {
    let first = store.openMicroSpace(at: wsA)
    let again = store.openMicroSpace(at: URL(fileURLWithPath: "/tmp/ws-a/./"))
    #expect(first == again)
    #expect(store.microspaces.count == 1)
  }

  @Test func microspaceNameIsTheDirectoryName() {
    #expect(store.openMicroSpace(at: wsA).name == "ws-a")
  }

  @Test func microspacesKeepOpeningOrder() {
    store.openMicroSpace(at: wsB)
    store.openMicroSpace(at: wsA)
    #expect(store.microspaces.map(\.name) == ["ws-b", "ws-a"])
  }

  @Test func closingMicroSpaceRemovesItsSessionsAndReturnsThem() throws {
    let a = store.openMicroSpace(at: wsA)
    let b = store.openMicroSpace(at: wsB)
    let a1 = try #require(store.addSession(to: a.id))
    let a2 = try #require(store.addSession(to: a.id))
    let b1 = try #require(store.addSession(to: b.id))
    let removed = store.closeMicroSpace(a.id)
    #expect(Set(removed) == [a1.id, a2.id])
    #expect(store.sessions.map(\.id) == [b1.id])
    #expect(store.microspaces.map(\.id) == [b.id])
    #expect(store.lastActiveSessionID[a.id] == nil)
  }

  @Test func closingSelectedMicroSpaceFallsBackToMostRecentElsewhere() throws {
    let a = store.openMicroSpace(at: wsA)
    let b = store.openMicroSpace(at: wsB)
    let b1 = try #require(store.addSession(to: b.id))
    clock.advance()
    let b2 = try #require(store.addSession(to: b.id))
    clock.advance()
    store.recordActivity(b1.id)
    clock.advance()
    store.addSession(to: a.id)
    store.closeMicroSpace(a.id)
    #expect(store.selectedSessionID == b1.id)
    _ = b2
  }

  @Test func fallbackPrefersLastActivityOverCreationTime() throws {
    let a = store.openMicroSpace(at: wsA)
    let b = store.openMicroSpace(at: wsB)
    let b1 = try #require(store.addSession(to: b.id))
    clock.advance()
    let b2 = try #require(store.addSession(to: b.id))
    clock.advance()
    let b3 = try #require(store.addSession(to: b.id))
    clock.advance()
    store.recordActivity(b2.id)
    clock.advance()
    store.addSession(to: a.id)
    store.closeMicroSpace(a.id)
    #expect(store.selectedSessionID == b2.id)
    _ = (b1, b3)
  }

  @Test func defaultClockIsWallTime() throws {
    let live = MicroSpaceStore()
    let a = live.openMicroSpace(at: wsA)
    let i = try #require(live.addSession(to: a.id))
    #expect(abs(i.createdAt.timeIntervalSinceNow) < 60)
  }

  @Test func closingUnselectedMicroSpaceKeepsSelection() throws {
    let a = store.openMicroSpace(at: wsA)
    let b = store.openMicroSpace(at: wsB)
    store.addSession(to: a.id)
    let b1 = try #require(store.addSession(to: b.id))
    store.closeMicroSpace(a.id)
    #expect(store.selectedSessionID == b1.id)
  }

  @Test func closingLastMicroSpaceClearsSelection() {
    let a = store.openMicroSpace(at: wsA)
    store.addSession(to: a.id)
    store.closeMicroSpace(a.id)
    #expect(store.selectedSessionID == nil)
    #expect(store.selectedSession == nil)
  }

  @Test func reopeningAClosedMicroSpaceRestartsOrdinals() throws {
    let a = store.openMicroSpace(at: wsA)
    store.addSession(to: a.id)
    store.addSession(to: a.id)
    store.closeMicroSpace(a.id)
    store.openMicroSpace(at: wsA)
    #expect(try #require(store.addSession(to: a.id)).ordinal == 1)
  }

  // MARK: Sessions

  @Test func addSessionSelectsItAndStartsInMicroSpaceDirectory() throws {
    let a = store.openMicroSpace(at: wsA)
    let i = try #require(store.addSession(to: a.id))
    #expect(store.selectedSessionID == i.id)
    #expect(store.selectedMicroSpaceID == a.id)
    #expect(i.state == .starting)
    #expect(store.lastActivity(i.id) == nil)
    #expect(i.createdAt == clock.current)
    #expect(i.title == Session.newAgentName)
  }

  @Test func terminalTitleReplacesTheDefaultTitle() throws {
    let a = store.openMicroSpace(at: wsA)
    let i = try #require(store.addSession(to: a.id))
    store.updateTerminalTitle(i.id, to: "  ❓ [fxma] ws-a | dev-docs\n")
    #expect(
      store.session(i.id)?.title == "[fxma] ws-a | dev-docs",
      "a recognised icon is stripped, live or not")
    store.updateTerminalTitle(i.id, to: "⏳ [fxma] ws-a | other-convo")
    #expect(store.session(i.id)?.title == "[fxma] ws-a | other-convo")
  }

  @Test func anUnrecognisedTitlePassesThroughUntouched() throws {
    let a = store.openMicroSpace(at: wsA)
    let i = try #require(store.addSession(to: a.id))
    store.updateTerminalTitle(i.id, to: "✅ all good")
    #expect(
      store.session(i.id)?.title == "✅ all good",
      "recognised icons, not leading emoji generally")
    store.updateTerminalTitle(i.id, to: "vim notes.md")
    #expect(store.session(i.id)?.title == "vim notes.md")
  }

  @Test func aLoneIconKeepsTheRawTitle() throws {
    let a = store.openMicroSpace(at: wsA)
    let i = try #require(store.addSession(to: a.id))
    store.updateTerminalTitle(i.id, to: "⏳")
    #expect(
      store.session(i.id)?.title == "⏳",
      "empty isn't a displayable title; keep the raw one")
  }

  @Test func blankTerminalTitleFallsBackToNewAgent() throws {
    let a = store.openMicroSpace(at: wsA)
    let i = try #require(store.addSession(to: a.id))
    store.updateTerminalTitle(i.id, to: "dev-docs")
    store.updateTerminalTitle(i.id, to: "   ")
    #expect(store.session(i.id)?.terminalTitle == nil)
    #expect(store.session(i.id)?.title == Session.newAgentName)
  }

  @Test func terminalTitleSurvivesExit() throws {
    let a = store.openMicroSpace(at: wsA)
    let i = try #require(store.addSession(to: a.id))
    store.updateTerminalTitle(i.id, to: "dev-docs")
    store.markExited(i.id, code: 0)
    #expect(store.session(i.id)?.title == "dev-docs")
  }

  @Test func exitedTitleKeepsItsTextButStatesNoActivity() throws {
    let a = store.openMicroSpace(at: wsA)
    let i = try #require(store.addSession(to: a.id))
    store.updateTerminalTitle(i.id, to: "⏳ [fxma] ws-a | dev-docs")
    #expect(store.session(i.id)?.activity == nil, "a title states nothing (v1.23.0)")
    store.markExited(i.id, code: 0)
    #expect(
      store.session(i.id)?.title == "[fxma] ws-a | dev-docs",
      "the icon strips for display, exit or not")
    #expect(store.session(i.id)?.activity == nil)
  }

  /// The enum the pane stated is what the store carries: unchanged on a re-parse-free
  /// read, and cleared with the other runtime signals when the process exits.
  @Test func theStatedActivityIsCarriedAndCleared() throws {
    let a = store.openMicroSpace(at: wsA)
    let i = try #require(store.addSession(to: a.id))
    store.recordActivity(i.id, stated: .approval)
    #expect(store.session(i.id)?.activity == .approval)
    store.markExited(i.id, code: 0)
    #expect(store.session(i.id)?.activity == nil)
    #expect(store.session(i.id)?.statedActivity == nil)
  }

  /// A protocol pane's own statement must not be clobbered by a terminal title's
  /// re-parse (protocol panes never compose one, but the event could arrive from an
  /// older path); and a stated idle survives — the "the words lie" bug stays dead.
  @Test func aStatedActivitySurvivesATitleFromAnotherPath() throws {
    let a = store.openMicroSpace(at: wsA)
    let i = try #require(store.addSession(to: a.id))
    store.recordActivity(i.id, stated: .idle)
    store.updateTerminalTitle(i.id, to: "❓ stale")
    #expect(store.session(i.id)?.activity == .idle)
  }

  @Test func addSessionToUnknownMicroSpaceReturnsNil() {
    #expect(store.addSession(to: "/nope") == nil)
    #expect(store.sessions.isEmpty)
  }

  @Test func ordinalsArePerMicroSpaceAndNeverReused() throws {
    let a = store.openMicroSpace(at: wsA)
    let b = store.openMicroSpace(at: wsB)
    let a1 = try #require(store.addSession(to: a.id))
    let a2 = try #require(store.addSession(to: a.id))
    let b1 = try #require(store.addSession(to: b.id))
    store.removeSession(a2.id)
    let a3 = try #require(store.addSession(to: a.id))
    let ordinals: [Int] = [a1.ordinal, a3.ordinal, b1.ordinal]
    #expect(ordinals == [1, 3, 1])
  }

  @Test func sessionsAreGroupedByMicroSpace() throws {
    let a = store.openMicroSpace(at: wsA)
    let b = store.openMicroSpace(at: wsB)
    let a1 = try #require(store.addSession(to: a.id))
    let b1 = try #require(store.addSession(to: b.id))
    let a2 = try #require(store.addSession(to: a.id))
    #expect(store.sessions(in: a.id).map(\.id) == [a1.id, a2.id])
    #expect(store.sessions(in: b.id).map(\.id) == [b1.id])
  }

  @Test func removingSelectedSessionSelectsNextSibling() throws {
    let a = store.openMicroSpace(at: wsA)
    let a1 = try #require(store.addSession(to: a.id))
    let a2 = try #require(store.addSession(to: a.id))
    let a3 = try #require(store.addSession(to: a.id))
    store.select(a2.id)
    store.removeSession(a2.id)
    #expect(store.selectedSessionID == a3.id)
    #expect(store.lastActiveSessionID[a.id] == a3.id)
    _ = a1
  }

  @Test func removingLastSiblingSelectsPreviousOne() throws {
    let a = store.openMicroSpace(at: wsA)
    let a1 = try #require(store.addSession(to: a.id))
    let a2 = try #require(store.addSession(to: a.id))
    store.removeSession(a2.id)
    #expect(store.selectedSessionID == a1.id)
  }

  @Test func removingOnlySessionInMicroSpaceFallsBackToAnotherMicroSpace() throws {
    let a = store.openMicroSpace(at: wsA)
    let b = store.openMicroSpace(at: wsB)
    let b1 = try #require(store.addSession(to: b.id))
    let a1 = try #require(store.addSession(to: a.id))
    store.removeSession(a1.id)
    #expect(store.selectedSessionID == b1.id)
    #expect(store.lastActiveSessionID[a.id] == nil)
  }

  @Test func removingUnselectedSessionKeepsSelection() throws {
    let a = store.openMicroSpace(at: wsA)
    let a1 = try #require(store.addSession(to: a.id))
    let a2 = try #require(store.addSession(to: a.id))
    store.removeSession(a1.id)
    #expect(store.selectedSessionID == a2.id)
  }

  @Test func removingUnknownSessionIsANoOp() throws {
    let a = store.openMicroSpace(at: wsA)
    let a1 = try #require(store.addSession(to: a.id))
    store.removeSession(UUID())
    #expect(store.sessions.map(\.id) == [a1.id])
  }

  @Test func removingEverythingClearsSelection() throws {
    let a = store.openMicroSpace(at: wsA)
    let a1 = try #require(store.addSession(to: a.id))
    store.removeSession(a1.id)
    #expect(store.selectedSessionID == nil)
  }

  // MARK: Selection

  @Test func selectingTracksLastActivePerMicroSpace() throws {
    let a = store.openMicroSpace(at: wsA)
    let b = store.openMicroSpace(at: wsB)
    let a1 = try #require(store.addSession(to: a.id))
    store.addSession(to: a.id)
    let b1 = try #require(store.addSession(to: b.id))
    store.select(a1.id)
    #expect(store.lastActiveSessionID[a.id] == a1.id)
    #expect(store.lastActiveSessionID[b.id] == b1.id)
  }

  @Test func selectMicroSpaceReturnsToItsLastActiveSession() throws {
    let a = store.openMicroSpace(at: wsA)
    let b = store.openMicroSpace(at: wsB)
    let a1 = try #require(store.addSession(to: a.id))
    store.addSession(to: a.id)
    store.select(a1.id)
    store.addSession(to: b.id)
    store.selectMicroSpace(a.id)
    #expect(store.selectedSessionID == a1.id)
  }

  @Test func selectMicroSpaceWithoutSessionsKeepsSelection() throws {
    let a = store.openMicroSpace(at: wsA)
    let b = store.openMicroSpace(at: wsB)
    let a1 = try #require(store.addSession(to: a.id))
    store.selectMicroSpace(b.id)
    #expect(store.selectedSessionID == a1.id)
  }

  @Test func selectingUnknownSessionIsIgnored() throws {
    let a = store.openMicroSpace(at: wsA)
    let a1 = try #require(store.addSession(to: a.id))
    store.select(UUID())
    #expect(store.selectedSessionID == a1.id)
  }

  @Test func selectingNilClearsSelection() throws {
    let a = store.openMicroSpace(at: wsA)
    store.addSession(to: a.id)
    store.select(nil)
    #expect(store.selectedSessionID == nil)
  }

  // MARK: Session events

  @Test func firstOutputEndsStarting() throws {
    let a = store.openMicroSpace(at: wsA)
    let i = try #require(store.addSession(to: a.id))
    #expect(store.session(i.id)?.state == .starting)
    #expect(store.session(i.id)?.state.isLive == true)
    clock.advance(5)
    store.recordActivity(i.id)
    #expect(store.session(i.id)?.state == .running)
    #expect(store.lastActivity(i.id) == clock.current)
    store.markExited(i.id, code: 3)
    #expect(store.session(i.id)?.state == .exited(code: 3))
    #expect(store.session(i.id)?.state.isLive == false)
  }

  /// Output keeps its time on the session's clock, apart from the sessions, and moves it
  /// once per step; a removed session drops it (115118).
  @Test func outputMovesTheClockOncePerStep() throws {
    clock.current = Date(timeIntervalSinceReferenceDate: 1000)
    let clock = self.clock
    let store = MicroSpaceStore(now: { clock.current }, activityStep: 1)
    let a = store.openMicroSpace(at: wsA)
    let i = try #require(store.addSession(to: a.id))
    store.recordActivity(i.id)
    let first = clock.current
    clock.advance(0.5)
    store.recordActivity(i.id)
    #expect(store.lastActivity(i.id) == first)
    clock.advance(0.5)
    store.recordActivity(i.id)
    #expect(store.lastActivity(i.id) == clock.current)
    store.removeSession(i.id)
    #expect(store.lastActivity(i.id) == nil)
  }

  /// 140642: each move of the clock to a new step is told once, by `activityRevision` and the
  /// session's id; a read inside `untracked` sees the same time.
  @Test func eachNewStepOfOutputIsToldOnce() throws {
    clock.current = Date(timeIntervalSinceReferenceDate: 1000)
    let clock = self.clock
    let store = MicroSpaceStore(now: { clock.current }, activityStep: 1)
    let a = store.openMicroSpace(at: wsA)
    let i = try #require(store.addSession(to: a.id))
    let other = try #require(store.addSession(to: a.id))
    let before = store.activityRevision
    store.recordActivity(i.id)
    #expect(store.activityRevision == before + 1)
    clock.advance(0.5)
    store.recordActivity(i.id)
    #expect(store.activityRevision == before + 1, "the same step tells nothing")
    #expect(store.activityMoved(since: before) == [i.id])
    #expect(store.activityMoved(since: before) == [i.id], "reading leaves the moves for another reader")
    #expect(store.activityMoved(since: store.activityRevision).isEmpty)
    let seen = store.activityRevision
    clock.advance(0.5)
    store.recordActivity(i.id)
    #expect(store.activityMoved(since: seen) == [i.id])
    #expect(store.untracked { store.lastActivity(i.id) } == store.lastActivity(i.id))
    #expect(store.untracked { store.lastActivity(other.id) } == nil)
  }

  @Test func firstTitleEndsStarting() throws {
    let a = store.openMicroSpace(at: wsA)
    let i = try #require(store.addSession(to: a.id))
    store.updateTerminalTitle(i.id, to: "❓ x")
    #expect(store.session(i.id)?.state == .running)
  }

  @Test func lateOutputDoesNotReviveAnExitedSession() throws {
    let a = store.openMicroSpace(at: wsA)
    let i = try #require(store.addSession(to: a.id))
    store.markExited(i.id, code: 0)
    store.recordActivity(i.id)
    store.updateTerminalTitle(i.id, to: "x")
    #expect(store.session(i.id)?.state == .exited(code: 0))
  }

  @Test func eventsForUnknownSessionsAreIgnored() {
    store.recordActivity(UUID())
    store.updateTerminalTitle(UUID(), to: "x")
    store.markNeedsAttention(UUID())
    #expect(store.sessions.isEmpty)
  }

  @Test func liveCountExcludesExitedSessions() throws {
    let a = store.openMicroSpace(at: wsA)
    let i1 = try #require(store.addSession(to: a.id))
    store.addSession(to: a.id)
    #expect(store.liveSessionCount == 2)
    store.markExited(i1.id, code: 0)
    #expect(store.liveSessionCount == 1)
  }

  // MARK: Reordering

  @Test func movingAnSessionReordersItsSiblingsOnly() throws {
    let a = store.openMicroSpace(at: wsA)
    let b = store.openMicroSpace(at: wsB)
    let a1 = try #require(store.addSession(to: a.id))
    let a2 = try #require(store.addSession(to: a.id))
    let a3 = try #require(store.addSession(to: a.id))
    let b1 = try #require(store.addSession(to: b.id))
    store.moveSession(a3.id, to: 0)
    let aIDs: [Session.ID] = [a3.id, a1.id, a2.id]
    #expect(store.sessions(in: a.id).map(\.id) == aIDs)
    let bIDs: [Session.ID] = [b1.id]
    #expect(store.sessions(in: b.id).map(\.id) == bIDs)
    let ordinals = [a1.ordinal, a2.ordinal, a3.ordinal]
    #expect(ordinals == [1, 2, 3], "ordinals are identity")
    #expect(store.selectedSessionID == b1.id, "a move never changes the selection")
  }

  @Test func movingAnSessionToTheEndAndOutOfRange() throws {
    let a = store.openMicroSpace(at: wsA)
    let a1 = try #require(store.addSession(to: a.id))
    let a2 = try #require(store.addSession(to: a.id))
    store.moveSession(a1.id, to: 2)
    let reordered: [Session.ID] = [a2.id, a1.id]
    #expect(store.sessions(in: a.id).map(\.id) == reordered)
    store.moveSession(a1.id, to: 9)
    #expect(store.sessions(in: a.id).map(\.id) == reordered)
    store.moveSession(a1.id, to: -1)
    #expect(store.sessions(in: a.id).map(\.id) == [a2.id, a1.id])
  }

  @Test func movingAMicroSpaceReordersTheSidebar() throws {
    let a = store.openMicroSpace(at: wsA)
    let b = store.openMicroSpace(at: wsB)
    let c = store.openMicroSpace(at: URL(fileURLWithPath: "/tmp/ws-c"))
    store.moveMicroSpace(c.id, to: 0)
    #expect(store.microspaces.map(\.id) == [c.id, a.id, b.id])
    // Array.move semantics, matching SwiftUI's onMove: `to` is an offset into the
    // pre-move order, and the item lands before whatever sits there.
    store.moveMicroSpace(c.id, to: 2)
    let afterMiddle: [MicroSpace.ID] = [a.id, c.id, b.id]
    #expect(store.microspaces.map(\.id) == afterMiddle)
    store.moveMicroSpace(c.id, to: 3)
    let afterEnd: [MicroSpace.ID] = [a.id, b.id, c.id]
    #expect(store.microspaces.map(\.id) == afterEnd)
    store.moveMicroSpace(c.id, to: 9)
    #expect(store.microspaces.map(\.id) == afterEnd, "out of range is a no-op")
  }

  @Test func movingUnknownThingsIsANoOp() {
    store.moveSession(UUID(), to: 0)
    store.moveMicroSpace("/nope", to: 0)
    #expect(store.microspaces.isEmpty)
    #expect(store.sessions.isEmpty)
  }

  // MARK: Attention

  @Test func attentionIsCountedAndClearedByWorkOrExit() throws {
    let a = store.openMicroSpace(at: wsA)
    let i1 = try #require(store.addSession(to: a.id))
    let i2 = try #require(store.addSession(to: a.id))
    store.markNeedsAttention(i1.id)
    store.markNeedsAttention(i2.id)
    #expect(store.attentionCount == 2)
    store.updateTerminalTitle(i1.id, to: "⏳ back to work")
    #expect(store.session(i1.id)?.needsAttention == false)
    store.markExited(i2.id, code: 0)
    #expect(store.attentionCount == 0)
  }

  @Test func waitingTitleKeepsTheFlagAndClearRemovesIt() throws {
    let a = store.openMicroSpace(at: wsA)
    let i = try #require(store.addSession(to: a.id))
    store.markNeedsAttention(i.id)
    store.recordActivity(i.id, stated: .approval)
    store.updateTerminalTitle(i.id, to: "🛑 approve?")
    #expect(store.session(i.id)?.needsAttention == true, "the ask is open; a title never closes it")
    store.clearNeedsAttention(i.id)
    #expect(store.attentionCount == 0)
  }

  @Test func exitedSessionsCanNotNeedAttention() throws {
    let a = store.openMicroSpace(at: wsA)
    let i = try #require(store.addSession(to: a.id))
    store.markExited(i.id, code: 0)
    store.markNeedsAttention(i.id)
    #expect(store.attentionCount == 0)
  }

  // MARK: Custom titles (the human's rename)

  @Test func aCustomTitleBeatsTheTerminalTitleAndTheFallbacks() throws {
    let a = store.openMicroSpace(at: wsA)
    let i = try #require(store.addSession(to: a.id))
    #expect(i.title == Session.newAgentName)
    store.updateTerminalTitle(i.id, to: "⏳ [fxma] ws-a | dev-docs")
    #expect(store.session(i.id)?.title == "[fxma] ws-a | dev-docs")
    store.renameSession(i.id, to: "reviews")
    #expect(store.session(i.id)?.title == "reviews")
    store.updateTerminalTitle(i.id, to: "⏳ [fxma] ws-a | other-docs")
    #expect(store.session(i.id)?.title == "reviews", "MICA repainting its title changes nothing")
    store.renameSession(i.id, to: nil)
    #expect(store.session(i.id)?.title == "[fxma] ws-a | other-docs", "clear falls back")
  }

  @Test func aBlankRenameClears() throws {
    let a = store.openMicroSpace(at: wsA)
    let i = try #require(store.addSession(to: a.id))
    store.renameSession(i.id, to: "   ")
    #expect(store.session(i.id)?.title == Session.newAgentName, "whitespace is no name")
    #expect(store.session(i.id)?.hasCustomTitle == false)
  }

  @Test func startFailedIsTerminalAndClearsAttention() throws {
    let a = store.openMicroSpace(at: wsA)
    let i = try #require(store.addSession(to: a.id))
    store.markNeedsAttention(i.id)
    store.markStartFailed(i.id)
    #expect(store.session(i.id)?.state == .startFailed)
    #expect(store.session(i.id)?.state.isLive == false)
    #expect(store.attentionCount == 0)
    store.recordActivity(i.id)
    store.updateTerminalTitle(i.id, to: "⏳ late title")
    #expect(store.session(i.id)?.state == .startFailed, "late events never revive it")
    #expect(store.session(i.id)?.activity == nil, "a start-failed session has no live activity")
  }

  // MARK: One session's readers (103735)

  private final class Fired: @unchecked Sendable { var value = false }

  /// Whether `step` wakes a reader that watched `read` first.
  private func wakes(_ read: () -> Void, after step: () -> Void) -> Bool {
    let fired = Fired()
    withObservationTracking { read() } onChange: { fired.value = true }
    step()
    return fired.value
  }

  @Test func aSessionsReaderWakesForItsOwnChangeAlone() throws {
    let a = store.openMicroSpace(at: wsA)
    let first = try #require(store.addSession(to: a.id))
    let second = try #require(store.addSession(to: a.id))
    let other = wakes({ _ = store.session(second.id) }, after: { store.recordStarred(first.id, true) })
    #expect(!other, "another session's change leaves this reader asleep")
    let own = wakes({ _ = store.session(first.id) }, after: { store.recordStarred(first.id, false) })
    #expect(own, "its own session's change wakes it")
    let all = wakes({ _ = store.sessions }, after: { store.recordStarred(second.id, true) })
    #expect(all, "a reader of the whole list wakes for any change")
  }

  @Test func aSessionsReaderWakesWhenItIsRemovedOrAppears() throws {
    let a = store.openMicroSpace(at: wsA)
    let kept = try #require(store.addSession(to: a.id))
    let gone = try #require(store.addSession(to: a.id))
    let removed = wakes({ _ = store.session(gone.id) }, after: { store.removeSession(gone.id) })
    #expect(removed)
    let missing = UUID()
    #expect(store.session(missing) == nil)
    let appears = wakes({ _ = store.session(missing) }, after: { _ = store.addSession(to: a.id) })
    #expect(appears, "a reader of an id that is not there wakes when sessions come")
    let added = wakes({ _ = store.session(kept.id) }, after: { _ = store.addSession(to: a.id) })
    #expect(!added, "a new session leaves a reader of another asleep")
  }
}
