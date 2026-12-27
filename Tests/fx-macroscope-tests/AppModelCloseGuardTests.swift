import Foundation
import Testing

@testable import fx_macroscope
import MacsModel

/// The row-level guard (Stop Agent, closing a microspace): live sessions ask, exited
/// ones don't, refusals keep them.
@MainActor
struct AppModelCloseGuardTests {
  let factory = FakeSessionPaneFactory()
  let model: AppModel
  let wsA = URL(fileURLWithPath: "/tmp/ws-a")
  let wsB = URL(fileURLWithPath: "/tmp/ws-b")

  init() {
    model = AppModel(factory: factory, validate: { .success($0) })
  }

  private var store: MicroSpaceStore { model.store }

  @Test func aLiveSessionAsksAndARefusalKeepsIt() throws {
    model.openMicroSpace(at: wsA)
    let id = try #require(store.selectedSessionID)
    var asked: [StopSessionQuestion] = []
    model.stopSession(
      id,
      confirm: {
        asked.append($0)
        return false
      })
    #expect(store.session(id) != nil, "a refusal keeps the session")
    #expect(factory.made[0].terminateCount == 0)
    #expect(asked == [StopSessionQuestion.session(Session.newAgentName)])
    #expect(asked[0].confirmButton == "Stop")
    #expect(asked[0].message.hasPrefix("Stopping it makes the agent inactive."))
  }

  @Test func closingAMicroSpaceStillSaysClose() {
    #expect(StopSessionQuestion.microspace("ws", liveCount: 1).confirmButton == "Close")
  }

  @Test func anExitedSessionClosesWithoutAsking() throws {
    model.openMicroSpace(at: wsA)
    let id = try #require(store.selectedSessionID)
    factory.made[0].emit(.exited(code: 0))
    model.stopSession(
      id,
      confirm: { _ in
        Issue.record("asked")
        return false
      })
    #expect(store.sessions.isEmpty)
  }

  @Test func anAcceptedSessionCloseTerminatesThePane() throws {
    model.openMicroSpace(at: wsA)
    let id = try #require(store.selectedSessionID)
    model.stopSession(id, confirm: { _ in true })
    #expect(factory.made[0].terminateCount == 1)
    #expect(store.sessions.isEmpty)
  }

  @Test func closingAMicroSpaceWithLiveSessionsAsksOnceWithTheCount() throws {
    model.openMicroSpace(at: wsA)
    _ = try #require(model.newSessionInCurrentMicroSpace())
    model.openMicroSpace(at: wsB)
    var asked: [StopSessionQuestion] = []
    model.closeMicroSpace(
      MicroSpace(url: wsA).id,
      confirm: {
        asked.append($0)
        return false
      })
    #expect(store.microspaces.map(\.name) == ["ws-a", "ws-b"], "a refusal keeps everything")
    #expect(asked == [StopSessionQuestion.microspace("ws-a", liveCount: 2)])
  }

  @Test func closingAMicroSpaceWithOnlyExitedSessionsNeverAsks() throws {
    model.openMicroSpace(at: wsA)
    model.newSessionInCurrentMicroSpace()
    for pane in factory.made { pane.emit(.exited(code: 0)) }
    model.closeMicroSpace(
      MicroSpace(url: wsA).id,
      confirm: { _ in
        Issue.record("asked")
        return false
      })
    #expect(store.microspaces.isEmpty)
  }

  @Test func anAcceptedMicroSpaceCloseTerminatesAllItsPanes() throws {
    model.openMicroSpace(at: wsA)
    model.newSessionInCurrentMicroSpace()
    model.openMicroSpace(at: wsB)
    model.closeMicroSpace(MicroSpace(url: wsA).id, confirm: { _ in true })
    #expect(factory.made.map(\.terminateCount) == [1, 1, 0])
    #expect(store.microspaces.map(\.name) == ["ws-b"])
  }

  @Test func closingAMicroSpaceWithOneLiveAndOneExitedAsksForTheLiveOne() throws {
    model.openMicroSpace(at: wsA)
    _ = try #require(model.newSessionInCurrentMicroSpace())
    factory.made[0].emit(.exited(code: 0))
    var asked: [StopSessionQuestion] = []
    model.closeMicroSpace(
      MicroSpace(url: wsA).id,
      confirm: {
        asked.append($0)
        return false
      })
    #expect(asked == [StopSessionQuestion.microspace("ws-a", liveCount: 1)])
    #expect(asked[0].title == "\u{201C}ws-a\u{201D} has 1 active agent.")
  }

  @Test func theMicroSpaceQuestionIsWordedForTheCount() {
    #expect(
      StopSessionQuestion.microspace("ws", liveCount: 1).title
        == "\u{201C}ws\u{201D} has 1 active agent.")
    #expect(
      StopSessionQuestion.microspace("ws", liveCount: 2).title
        == "\u{201C}ws\u{201D} has 2 active agents.")
  }

  @Test func aClosedSessionStillAsksUnderItsOwnQuestion() throws {
    // A session whose process exited still carries a title; the session-level question
    // reads it, so wording stays right even when the row is stale on screen.
    model.openMicroSpace(at: wsA)
    let id = try #require(store.selectedSessionID)
    factory.made[0].emit(.titleChanged("⏳ [fxma] ws-a | dev-docs"))
    var asked: [StopSessionQuestion] = []
    model.stopSession(
      id,
      confirm: {
        asked.append($0)
        return false
      })
    #expect(asked == [StopSessionQuestion.session("[fxma] ws-a | dev-docs")])
  }
}
