import Foundation
import MacsSharedCore
import Testing

@testable import MacsModel

/// 104435: a starting agent's row pulses Starting until maha's status or the pane's first
/// stated activity arrives; the first output must not turn it Idle.
@MainActor
struct StartingRowTests {
  let store = MicroSpaceStore(now: { Date(timeIntervalSince1970: 1_000_000) })

  private func startedRow() throws -> Session.ID {
    let space = store.openMicroSpace(at: URL(fileURLWithPath: "/tmp/ws-starting"))
    return try #require(store.addSession(to: space.id)).id
  }

  @Test func firstOutputBeforeAnyStatusStillReadsStarting() throws {
    let id = try startedRow()
    store.recordActivity(id)
    #expect(store.session(id)?.agentState == .starting)
  }

  @Test func mahaStatusStartingStaysStartingAfterOutput() throws {
    let id = try startedRow()
    store.recordAgentStatus(id, .starting)
    store.recordActivity(id)
    #expect(store.session(id)?.agentState == .starting)
  }
}
