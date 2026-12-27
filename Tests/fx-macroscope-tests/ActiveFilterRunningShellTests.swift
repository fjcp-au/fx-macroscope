import Foundation
import MacroHarness
import MacsModel
import MacsTerminal
import MicroProtocol
import Testing

@testable import fx_macroscope

/// 111100: under Active, an agent with a running shell stays listed, as one with a reminder
/// does, even asleep and not selected.
@MainActor
struct ActiveFilterRunningShellTests {
  /// Two agents; `other` is selected, the first (returned) is asleep, with a pane whose
  /// shell `1` is `busy`.
  private func rig(busy: Bool) throws -> (AppModel, Session, ProtocolPane) {
    let model = AppModel(
      factory: ProtocolPaneFactory(),
      launch: { _, microspace, _ in
        LaunchCommand(
          executable: "/nonexistent/fx-microharness", arguments: [], environment: [:],
          currentDirectory: microspace.url ?? URL(fileURLWithPath: "/tmp"))
      },
      validate: { .success($0) })
    model.openMicroSpace(at: URL(fileURLWithPath: "/tmp/active-shell-\(UUID())"))
    let ms = try #require(model.store.microspaces.first?.id)
    let id = try #require(model.newSession(in: ms, conversation: "2026-12-11-100000+0800"))
    let other = try #require(model.newSession(in: ms, conversation: "2026-12-11-100100+0800"))
    model.select(other)
    let pane = try #require(model.pane(for: id) as? ProtocolPane)
    pane.shells.update([HarnessShell(name: "1", busy: busy)])
    model.store.markStarting(id)
    model.store.recordActivity(id, stated: .away)
    model.setAgentFilter(.active)
    return (model, try #require(model.store.session(id)), pane)
  }

  @Test func anAsleepAgentWithARunningShellListsInActive() throws {
    let (model, session, _) = try rig(busy: true)
    #expect(model.isListed(session))
  }

  @Test func anAsleepAgentWithAnIdleShellStaysOutOfActive() throws {
    let (model, session, _) = try rig(busy: false)
    #expect(!model.isListed(session))
  }

  @Test func theShellEndingDropsItAgain() throws {
    let (model, session, pane) = try rig(busy: true)
    pane.shells.update([HarnessShell(name: "1", busy: false)])
    #expect(!model.isListed(session))
  }
}
