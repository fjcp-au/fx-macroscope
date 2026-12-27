import Foundation
import MacroHarness
import Testing

@testable import fx_macroscope
import MacsModel

/// Who an agent is, under the human's message in its Tool Calls (item 020349's test review,
/// section 4): "Agent" is its address and role, "Working folder" where it works.
@MainActor
struct ToolCallsWhoTests {
  let root = URL(fileURLWithPath: "/tmp/macs-tool-calls-who-root")
  let path = "/tmp/macs-tool-calls-who-root/fx-agents-arch"

  private var microspaceID: MicroSpace.ID { MicroSpace(url: URL(fileURLWithPath: path)).id }

  private func model() -> AppModel {
    let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    model.makeHarness = { root in
      WindowHarness(root: root) { _, deliver in WindowHarnessTests.FakeConnection(deliver: deliver) }
    }
    model.openTestMacrospace(root.path, microspaces: [path], conversations: [path: []])
    model.readMailAddress = { _ in "arch" }
    return model
  }

  @Test func theAgentIsItsAddressAndRoleAndWorksInItsHome() throws {
    let model = model()
    let id = try #require(
      model.store.addSession(
        to: microspaceID, conversation: "2026-12-24-090000+1100-transcript-mockup", selecting: false)?.id)
    model.store.recordRole(id, "designer")
    model.store.recordHome(id, home: ".")
    model.store.recordWorkdir(id, cwd: ".")
    let who = model.toolCallsWho(ofSession: id)
    #expect(
      who
        == ToolCallsWho(
          address: "arch/transcript-mockup", role: "designer", folder: "fx-agents-arch (the agent's home)"))
  }

  @Test func aFolderAwayFromHomeAndNoRoleSayNoMore() throws {
    let model = model()
    let id = try #require(
      model.store.addSession(
        to: microspaceID, conversation: "2026-12-24-090000+1100-transcript-mockup", selecting: false)?.id)
    model.store.recordRole(id, "other")
    model.store.recordHome(id, home: ".")
    model.store.recordWorkdir(id, cwd: "docs")
    let who = model.toolCallsWho(ofSession: id)
    #expect(who.role == nil)
    #expect(who.folder == "fx-agents-arch/docs")
  }

  @Test func noSessionKnowsNothing() {
    #expect(model().toolCallsWho(ofSession: nil) == ToolCallsWho())
    #expect(model().toolCallsWho(ofSession: UUID()) == ToolCallsWho())
  }
}
