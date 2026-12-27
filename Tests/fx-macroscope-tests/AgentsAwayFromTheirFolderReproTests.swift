import Foundation
import MacroHarness
import MacsModel
import MacsSharedCore
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// Reproduction for arch item 20261207142506 (investigator-i; a test, not a fix): agents
/// show in the tree away from their package's folder, often at the microspace's own row.
///
/// maha sends a package agent's node with its package's path as its `id`
/// (`sub/fresh.agent`) and the harness session running it as its `session`. A running row
/// goes by its saved conversation, its announced short id and its announced stamp
/// (`claimSessions`, `navAgentPlace`); none of these is the package's path unless the row
/// was resumed from an inactive listing row, and `Conversation.same(stamp, path)` is false
/// (`stamp(of:)` leaves a package id whole). So a new agent's row, or a restarted one's, is
/// claimed by no node and `placeOwnRows` puts it at the microspace's row.
///
/// Each test asserts what should hold: a failure today is the reproduction.
@MainActor
struct AgentsAwayFromTheirFolderReproTests {
  let model: AppModel
  let root = "/tmp/repro-142506-ms"
  let package = "sub/fresh.agent"
  let stamp = "2026-12-07-230000+0800"

  init() {
    model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    model.openTestMacrospace(root, microspaces: [root + "/c"], filter: .all)
  }

  private var c: MicroSpace.ID { MicroSpace(url: URL(fileURLWithPath: root + "/c")).id }

  /// maha's tree as it builds it: `c` holds `sub/`, which holds the agent's node, keyed and
  /// identified by its package's path, with the harness session running it.
  private func sendTree() {
    let agent =
      #"{"key":"agent:c|\#(package)","kind":"agent","label":"fresh","children":[],"id":"\#(package)","session":"hub-session-1"}"#
    let lines = [
      #"{"type":"nav-root","nodes":[{"key":"c","kind":"microspace","label":"c","children":[],"location":"c"}]}"#,
      #"{"type":"nav-microspace","location":"c","nodes":[{"key":"c/sub","kind":"directory","label":"sub","children":["#
        + agent + "]}]}",
    ]
    var tree = NavTreeStore()
    for line in lines {
      let message = NavTreeMessage(line: line)
      #expect(message != nil, "scopekit reads the line")
      if let message { tree.apply(message) }
    }
    model.navTree = tree
  }

  /// A running agent row as MICA leaves it: started, its conversation announced (the short
  /// id and the stamp, never the package's path), its package from its summary.
  private func running(conversation: String? = nil) throws -> Session.ID {
    let session = try #require(model.newSession(in: c, conversation: conversation))
    model.store.markStarting(session)
    model.store.recordConversation(session, conversation: "fresh", stamp: stamp)
    model.store.recordPackage(session, package: package, notice: nil)
    return session
  }

  private func place(_ session: Session.ID) throws -> String? {
    model.sidebarPlace(try #require(model.store.session(session)))
  }

  /// The control: maha's node sits in `sub`, as `navAgentPlaces` reads it.
  @Test func theTreePutsTheAgentsNodeInItsPackagesFolder() {
    sendTree()
    #expect(model.navAgentPlaces[c]?[package] == "sub")
  }

  /// The control: a row resumed from the listing names the package's path, so it is found.
  @Test func aResumedAgentsRowIsInItsPackagesFolder() throws {
    let session = try running(conversation: package)
    sendTree()
    #expect(try place(session) == "sub")
  }

  /// The bug, case 1: a new agent (no saved conversation) is drawn at `c`'s row.
  @Test func aNewAgentsRowIsInItsPackagesFolder() throws {
    let session = try running()
    sendTree()
    #expect(try place(session) == "sub", "today: nil, the microspace's row")
  }

  /// The bug, case 2: a restart saves the stamp (`prepareRestart`), and the row goes to `c`'s
  /// row though it sat in `sub` before.
  @Test func aRestartedAgentsRowStaysInItsPackagesFolder() throws {
    let session = try running(conversation: package)
    sendTree()
    #expect(try place(session) == "sub", "before the restart")
    model.store.prepareRestart(session)
    model.store.recordConversation(session, conversation: "fresh", stamp: stamp)
    #expect(try place(session) == "sub", "today: nil after the restart")
  }

  /// The bug, case 3: when the new agent ends, the listing merge (`reconcile`) names its
  /// inactive row by its package's path, and it "moves back" to `sub`: the row moved.
  @Test func aNewAgentsRowDoesNotMoveWhenItEnds() throws {
    let session = try running()
    sendTree()
    let before = try place(session)
    model.store.markInactive(session)
    var listed = Conversation(id: package, lastActive: .now, lock: .free)
    listed.package = package
    listed.listedStamp = stamp
    listed.listedShort = "fresh"
    listed.listedSlug = "fresh"
    model.store.reconcile(c, with: [listed])
    #expect(model.store.session(session)?.savedConversation == package, "the merge names it")
    #expect(try place(session) == before, "today: nil while running, sub once inactive")
  }
}
