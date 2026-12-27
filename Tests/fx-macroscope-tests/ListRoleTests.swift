import AppKit
import Foundation
import MacsModel
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// The list's Role column (item 133221): an agent's role name as written; blank for `other`,
/// no role, and every row that isn't an agent.
@MainActor
struct ListRoleTests {
  private func model() -> AppModel {
    let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    model.openMicroSpace(at: URL(fileURLWithPath: "/tmp/list-role-\(UUID())"))
    return model
  }

  private func agent(in model: AppModel) throws -> Session.ID {
    let id = try #require(model.store.microspaces.first?.id)
    return try #require(model.store.addSession(to: id, selecting: false)?.id)
  }

  @Test func theRoleColumnIsLastAfterKind() {
    #expect(ListColumn.allCases.last == .role)
    #expect(ListColumn.allCases.dropLast().last == .kind)
    #expect(ListColumn.role.title == "Role")
    #expect(ListColumn.role.rawValue == "role")
    #expect(ListColumn.role.slot == nil)
  }

  @Test func anAgentShowsItsRoleAsWritten() throws {
    let model = model()
    let id = try agent(in: model)
    #expect(model.listRole(of: .session(id)) == nil, "none known yet")
    model.handle(.role("leadarch"), from: id)
    #expect(model.listRole(of: .session(id)) == "leadarch")
    model.handle(.role("coordinator"), from: id)
    #expect(model.listRole(of: .session(id)) == "coordinator", "a switch of role")
  }

  @Test func otherAndNoRoleAreBlank() throws {
    let model = model()
    let id = try agent(in: model)
    model.handle(.role("other"), from: id)
    #expect(model.listRole(of: .session(id)) == nil)
    model.handle(.role(""), from: id)
    #expect(model.listRole(of: .session(id)) == nil)
    model.handle(.role("engineer"), from: id)
    model.handle(.role(nil), from: id)
    #expect(model.listRole(of: .session(id)) == nil, "a role taken away")
  }

  @Test func rowsThatAreNotAgentsAreBlank() throws {
    let model = model()
    let id = try agent(in: model)
    model.handle(.role("engineer"), from: id)
    #expect(model.listRole(of: .root) == nil)
    #expect(model.listRole(of: .notes) == nil)
    #expect(model.listRole(of: .shell(ShellPlace(owner: id, name: "1"))) == nil, "an agent's shell")
    #expect(model.listRole(of: .session(UUID())) == nil, "a session that has gone")
  }

  /// An inactive agent's row shows the role its conversation listing names.
  @Test func anInactiveAgentShowsItsListingsRole() throws {
    let model = model()
    let space = try #require(model.store.microspaces.first)
    let stamp = "2026-12-01-100000+1100"
    var listed = Conversation(id: stamp, lastActive: nil, lock: .free)
    listed.listedState = ListedAgentState(role: "engineer")
    model.store.reconcile(space.id, with: [listed])
    let row = try #require(
      model.store.sessions(in: space.id).first { $0.kind == .microAgent && $0.state == .inactive })
    #expect(model.listRole(of: .session(row.id)) == "engineer")
  }

  @Test func aFileAndItsViewerAreBlank() throws {
    let scratch = try ScratchDir()
    let model = model()
    let md = scratch.url.appendingPathComponent("plan.md")
    try Data("# Plan\n".utf8).write(to: md)
    let file = AppModel.SidebarFile(key: "plan", name: "plan.md", url: md, opens: true)
    #expect(model.listRole(of: .file(file)) == nil)
    #expect(model.listRole(of: .viewer(UUID())) == nil)
  }

  @Test func theCellShowsTheRoleAndSaysItToVoiceOver() {
    let cell = ListRoleCell(frame: .zero)
    cell.show("designer")
    #expect(cell.textField?.stringValue == "designer")
    #expect(cell.toolTip == "designer")
    #expect(cell.textField?.accessibilityLabel() == "role designer")
    cell.show(nil)
    #expect(cell.textField?.stringValue == "")
    #expect(cell.toolTip == nil)
    #expect(cell.textField?.accessibilityLabel() == nil)
    #expect(ListRoleCell.fittingWidth("coordinator") > ListRoleCell.fittingWidth("engineer"))
  }

  @Test func theColumnOpensWideEnoughForCoordinator() {
    #expect(
      ListNavigatorController.openingWidth(of: .role) >= ListRoleCell.fittingWidth("coordinator"))
  }
}
