import Foundation
import Testing

@testable import fx_macroscope

/// Column 1's agent items on one agent's row (macs-13): which agent a row stands for, and
/// the menu item each Agent menu item is there (`AgentItem.command`).
@MainActor
struct RowAgentItemsTests {
  @Test func everyAgentItemIsAMenuItemOfItsOwn() {
    let commands = AgentItem.allCases.map(\.command)
    #expect(Set(commands).count == commands.count)
  }

  @Test func theAgentItemsFallInTheDesignsGroups() {
    #expect(AgentItem.wake.command.group == .run)
    #expect(AgentItem.stopAfterTurn.command.group == .run)
    #expect(AgentItem.keepAwake.command.group == .settings)
    #expect(AgentItem.receiveMail.command.group == .settings)
    #expect(AgentItem.attachToFile.command.group == .attach)
    #expect(AgentItem.detach.command.group == .attach)
    #expect(AgentItem.delete.command.group == .removing)
    #expect(AgentItem.archive.command.group == .removing)
  }

  @Test func anAgentItemAndItsSelectionActionAreOneCommand() {
    let agent: [SidebarTarget] = [.session(UUID())]
    #expect(AgentItem.start.command == SelectionAction.start.command(for: agent))
    #expect(AgentItem.restart.command == SelectionAction.restart.command(for: agent))
    #expect(AgentItem.putToSleep.command == SelectionAction.pause.command(for: agent))
    #expect(AgentItem.stop.command == SelectionAction.stop.command(for: agent))
    #expect(AgentItem.delete.command == SelectionAction.delete.command(for: agent))
  }

  /// An agent's row stands for its agent (084222); the file's own row is its view's. A file's
  /// agent row has no subject of its own: its live attached agent is the model's to find
  /// (`rowAgentSubject(of:)`, 103935; `FileSessionTests`).
  @Test func anAgentsRowAndAFilesAgentRowStandForTheirAgents() {
    let id = UUID()
    #expect(AppModel.agentSubject(of: .session(id)) == .session(id))
    #expect(AppModel.agentSubject(of: .viewer(id)) == nil, "the file's row is its view's")
    func place(_ viewer: ViewerSession.ID?) -> AppModel.FileAgentPlace {
      AppModel.FileAgentPlace(
        fileKey: "plan.md", microspaceID: "/tmp/ms", path: "plan.md", url: nil, viewer: viewer,
        conversation: nil)
    }
    #expect(AppModel.agentSubject(of: .fileAgent(place(id))) == nil, "a file runs no agent of its own")
    #expect(AppModel.agentSubject(of: .fileAgent(place(nil))) == nil, "nothing open")
    #expect(AppModel.agentSubject(of: .root) == nil)
  }
}
