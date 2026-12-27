import Foundation
import MacsSharedCore
import Testing

@testable import MacsModel

/// An agent the harness is resuming (queued or starting in its resume queue) has no session
/// yet; its row reads Starting, the pulsing icon, not Off (104435).
@MainActor struct ResumingRowTests {
  private static let stamp = "2026-12-01-100000+1100"
  private static let other = "2026-11-30-090000+1100"
  private static let location = "/tmp/ws-resuming"

  @Test func aResumingConversationReadsStartingAndOthersStayOff() throws {
    let disk = [Self.stamp, Self.other].map { Conversation(id: $0, lastActive: nil, lock: .free) }
    let merged = ConversationIndex.merged(disk, packages: [], resuming: [Self.stamp])

    let store = MicroSpaceStore()
    let microspace = MicroSpace(url: URL(fileURLWithPath: Self.location))
    store.openMicroSpace(microspace)
    store.reconcile(microspace.id, with: merged)
    let rows = store.sessions(in: microspace.id).filter { $0.kind == .microAgent }
    let resuming = try #require(rows.first { $0.conversationID.map { Conversation.same($0, Self.stamp) } ?? false })
    let idle = try #require(rows.first { $0.id != resuming.id })

    #expect(resuming.state == .inactive)
    #expect(resuming.agentState == .starting)
    #expect(resuming.agentLook == AgentStatus.starting.look(sessionRuns: false))
    #expect(idle.agentState == .inactive)
  }
}
