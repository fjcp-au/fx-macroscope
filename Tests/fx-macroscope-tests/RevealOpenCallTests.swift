import Foundation
import MacsModel
import MacsSharedCore
import Testing

@testable import fx_macroscope

/// Item 114833: a Tool running agent's summary names its oldest open call; the State
/// column says it, and a click on the cell asks its transcript to show that call.
@MainActor
struct RevealOpenCallTests {
  let factory = FakeSessionPaneFactory()
  let model: AppModel
  let wsA = URL(fileURLWithPath: "/tmp/ws-a")

  init() {
    model = AppModel(factory: factory, validate: { .success($0) })
  }

  private func workingAgent() throws -> Session.ID {
    let ws = model.store.openMicroSpace(at: wsA).id
    let id = try #require(model.newSession(in: ws))
    // The fake pane announces no stamp, so the row has no layout key until one is recorded.
    model.store.recordConversation(
      id, conversation: "2026-12-07-100000+0800-tabs", stamp: "2026-12-07-100000+0800")
    factory.made[0].emit(.activityChanged(.working))
    return id
  }

  /// The summary's call reaches the row: its words name it, its click asks for its row.
  @Test func theNamedCallReachesTheRowAndItsClick() throws {
    let id = try workingAgent()
    factory.made[0].emit(.toolCall(true))
    factory.made[0].emit(.openCall(OpenCall(tool: "release-gate", call: "c1", more: 1)))
    let state = try #require(model.listState(of: .session(id)))
    #expect(state.openCall == OpenCall(tool: "release-gate", call: "c1", more: 1))
    let places = TranscriptPlaces()
    #expect(model.revealOpenCall(of: .session(id), places: places))
    let key = try #require(model.layoutKey(of: id))
    // The transcript does not hold the call yet: the click leaves the audit's "Show in Tool
    // Calls" reveal, which opens the Tool Calls tab when the transcript finds the call.
    #expect(
      places.takeReveal(for: TranscriptPlaces.key(key)) == CallLink(callID: "c1", toolCalls: true))
  }

  /// No call named, or the call closed: the click asks for nothing.
  @Test func noOpenCallMeansNoReveal() throws {
    let id = try workingAgent()
    let places = TranscriptPlaces()
    #expect(!model.revealOpenCall(of: .session(id), places: places))
    factory.made[0].emit(.toolCall(true))
    factory.made[0].emit(.openCall(OpenCall(tool: "release-gate", call: "c1")))
    factory.made[0].emit(.toolCall(false))
    #expect(!model.revealOpenCall(of: .session(id), places: places))
    let key = try #require(model.layoutKey(of: id))
    #expect(!places.hasReveal(for: TranscriptPlaces.key(key)))
  }
}
