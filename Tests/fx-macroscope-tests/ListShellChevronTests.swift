import AppKit
import MacroHarness
import Testing
import MacsTestSupport

@testable import fx_macroscope
import MacsModel

/// An agent's row in column 1's outline has a chevron exactly while it has shells (item
/// 102437): the chevron follows the shells when they come or go after the outline first
/// listed the row, not only when the rows' shape changes.
@MainActor
struct ListShellChevronTests {
  /// A model with one agent (a protocol pane that never really starts), its row shown in a
  /// loaded list that is in no window.
  private func agentInList() throws -> (AppModel, Session.ID, ProtocolPane, ListNavigatorController) {
    let model = AppModel(
      factory: ProtocolPaneFactory(),
      launch: { _, microspace, _ in
        LaunchCommand(
          executable: "/nonexistent/fx-microharness", arguments: [], environment: [:],
          currentDirectory: microspace.url ?? URL(fileURLWithPath: "/tmp"))
      },
      validate: { .success($0) })
    let root = "/tmp/shell-chevron-\(UUID())"
    let ms = root + "/ms"
    model.openTestMacrospace(root, microspaces: [ms])
    let id = try #require(model.newSession(in: MicroSpace(url: URL(fileURLWithPath: ms)).id))
    // The tree lists an agent by its package (maha's way): a bare new session has none.
    model.store.recordPackageIn(id, folder: ".")
    let session = try #require(model.store.session(id))
    let pane = try #require(model.pane(for: id) as? ProtocolPane)
    model.setExpanded(model.treeKeys(down: session), true)
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    let list = ListNavigatorController(model: model, manager: manager)
    _ = list.view
    list.refresh()
    return (model, session.id, pane, list)
  }

  /// The agent's node in the outline.
  private func node(of id: Session.ID, in list: ListNavigatorController) throws -> ListNode {
    let outline = list.outline
    return try #require(
      (0..<outline.numberOfRows).lazy.compactMap { outline.item(atRow: $0) as? ListNode }
        .first { $0.item.id == AnyHashable(id) },
      "the agent's row is listed, among \(list.model.listItems.map(\.id))")
  }

  /// Shells that open after the list first showed the agent give its row a chevron
  /// (comms's row had none, with a live shell).
  @Test func shellsOpenedLaterGiveTheRowAChevron() throws {
    let (model, id, pane, list) = try agentInList()
    #expect(!list.outline.isExpandable(try node(of: id, in: list)), "no shells yet, no chevron")
    pane.shells.update([HarnessShell(name: "1")])
    #expect(model.hasShellRows(id))
    list.refresh()
    #expect(list.outline.isExpandable(try node(of: id, in: list)), "a shell opened: a chevron")
  }

  /// A row that had shells keeps its chevron in step through a restart: none while the new
  /// run has listed none, and back when it lists its shells (leadarch's, after a relaunch).
  @Test func theChevronFollowsTheShellsThroughARestart() throws {
    let (_, id, pane, list) = try agentInList()
    pane.shells.update([HarnessShell(name: "1")])
    list.refresh()
    #expect(list.outline.isExpandable(try node(of: id, in: list)))
    pane.shells.reset()
    list.refresh()
    #expect(!list.outline.isExpandable(try node(of: id, in: list)), "shells gone: no chevron")
    pane.shells.update([HarnessShell(name: "now-wave")])
    list.refresh()
    #expect(list.outline.isExpandable(try node(of: id, in: list)), "the new run's shell: a chevron")
  }
}
