import Foundation
import MacsModel
import MacsSharedCore
import Testing

@testable import fx_macroscope

/// 215319 (reversing 023433): an agent that ended cleanly or was stopped leaves the Active
/// filter; it shows under All Agents. A failed one (a non-zero code, none, or a start that
/// failed) has a red icon, so it stays under Active (082750: Active lists every red agent,
/// replacing 215319's rule for these; the human's yes, 2026-12-24).
@MainActor
struct ExitedAgentsFilterTests {
  private func rig() throws -> (AppModel, UUID) {
    let model = AppModel(
      factory: ProtocolPaneFactory(),
      launch: { _, microspace, _ in
        LaunchCommand(
          executable: "/nonexistent/fx-microharness", arguments: [], environment: [:],
          currentDirectory: microspace.url ?? URL(fileURLWithPath: "/tmp"))
      },
      validate: { .success($0) })
    let ws = URL(fileURLWithPath: "/tmp/exited-\(UUID())")
    model.openMicroSpace(at: ws)
    let id = try #require(model.store.sessions(in: ws.path).first?.id)
    // Opening selects the new agent, and a selected one is always kept: deselect it, so
    // only the exit decides.
    model.select(nil)
    #expect(model.store.selectedSessionID != id)
    return (model, id)
  }

  private func facts(_ model: AppModel, _ id: UUID) throws -> SidebarViewMode.Conversation {
    model.sidebarFacts(try #require(model.store.session(id)))
  }

  @Test func aCleanExitIsNotListedUnderActive() throws {
    let (model, id) = try rig()
    model.store.markExited(id, code: 0)
    #expect(try !facts(model, id).hasEnded)
    #expect(try !facts(model, id).isKept, "an agent that ended itself leaves Active")
  }

  @Test func aFailedExitStaysListedUnderActive() throws {
    let (model, id) = try rig()
    model.setAgentFilter(.active)
    model.store.markExited(id, code: 1)
    #expect(try facts(model, id).waitingOnYou, "a failed exit has a red icon")
    #expect(try model.isListed(#require(model.store.session(id))), "a non-zero exit")
    model.store.markExited(id, code: nil)
    #expect(try model.isListed(#require(model.store.session(id))), "no code (a signal)")
  }

  @Test func aSelectedFailedExitStaysUnderActive() throws {
    let (model, id) = try rig()
    model.store.markExited(id, code: 1)
    model.select(id)
    #expect(try facts(model, id).isKept, "a selected agent is always kept")
  }

  @Test func aFailedExitWithMailStaysUnderActive() throws {
    let (model, id) = try rig()
    let session = try #require(model.store.session(id))
    model.store.markExited(id, code: 1)
    let key = MailAlerts.Key(microspace: session.microspaceID, target: .conversation("c"))
    model.mail.stages[key] = .elsewhere(id)
    #expect(try facts(model, id).isKept, "mail keeps a row")
  }

  @Test func aFailedStartWithAHarnessRunStaysListedUnderActive() throws {
    let (model, id) = try rig()
    model.setAgentFilter(.active)
    model.store.attachHarnessRun(id, Session.HarnessRun(session: "h1", status: .starting))
    model.store.markStartFailed(id)
    #expect(try model.isListed(#require(model.store.session(id))), "red, so listed")
  }

  @Test func aStoppedAgentIsNotListedUnderActive() throws {
    let (model, id) = try rig()
    model.setAgentFilter(.active)
    model.store.markInactive(id)
    #expect(try !model.isListed(#require(model.store.session(id))))
  }

  @Test func anArchivedAgentLeavesTheList() throws {
    let (model, id) = try rig()
    model.setAgentFilter(.active)
    model.conversationDeleted(id)
    #expect(model.store.session(id) == nil, "the archive's last step removes the row")
  }

  @Test func aSelectedCleanExitStaysUnderActive() throws {
    let (model, id) = try rig()
    model.store.markExited(id, code: 0)
    model.select(id)
    #expect(try facts(model, id).isKept, "a selected agent is always kept")
  }

  @Test func aStartThatFailedStaysListedUnderActive() throws {
    let (model, id) = try rig()
    model.setAgentFilter(.active)
    model.store.markStartFailed(id)
    #expect(try model.isListed(#require(model.store.session(id))), "red, so listed")
  }
}
