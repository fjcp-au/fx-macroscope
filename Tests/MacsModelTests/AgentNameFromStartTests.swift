import Foundation
import Testing

@testable import MacsModel

/// Items 113130 and 142507 (macs-1; fx-agents-arch's `docs/designs/2026-12-07-142505-agents-
/// tree-windows-layouts-design.md`): a starting agent goes by its package folder's name from
/// the start, never "Agent 1" or a number. With no package and nothing else, it is `new-agent`,
/// the name the harness gives a nameless package. Opening a package picks the live agent over
/// a failed start of the same name.
@MainActor
struct AgentNameFromStartTests {
  private static let location = "/tmp/macrospace/name-from-start"

  private func store() -> (MicroSpaceStore, MicroSpace) {
    let store = MicroSpaceStore()
    let microspace = MicroSpace(url: URL(fileURLWithPath: Self.location))
    store.openMicroSpace(microspace)
    return (store, microspace)
  }

  @Test func aSessionGivenOnlyItsPackageIsNamedByItBeforeAnyConversation() throws {
    let (store, microspace) = store()
    let new = try #require(store.addSession(to: microspace.id))
    store.recordPackage(new.id, package: "engineer.agent", notice: nil)
    let session = try #require(store.session(new.id))
    #expect(session.title == "engineer")
  }

  @Test func aPackageTheHarnessNumberedIsNamedByItsFolder() throws {
    let (store, microspace) = store()
    let new = try #require(store.addSession(to: microspace.id))
    store.recordPackage(new.id, package: "apps/new-agent-2.agent", notice: nil)
    #expect(store.session(new.id)?.title == "new-agent-2", "the folder is the name")
  }

  @Test func anAgentWithNoPackageYetIsNewAgentNeverANumber() throws {
    let (store, microspace) = store()
    let new = try #require(store.addSession(to: microspace.id))
    #expect(store.session(new.id)?.title == Session.newAgentName)

    store.recordConversation(new.id, conversation: "2026-12-07-020000+0800", stamp: "2026-12-07-020000+0800")
    let session = try #require(store.session(new.id))
    #expect(session.title == Session.newAgentName, "a stamp is no name: not '020000' either")
  }

  @Test func aStartThatFailedBeforeItsNameIsNewAgentToo() throws {
    let (store, microspace) = store()
    let new = try #require(store.addSession(to: microspace.id))
    store.markStartFailed(new.id)
    #expect(store.session(new.id)?.title == Session.newAgentName)
  }

  @Test func openingAPackagePicksTheLiveAgentOverAFailedStartOfTheSameName() throws {
    let (store, microspace) = store()
    let root = URL(fileURLWithPath: Self.location)
    let failed = try #require(store.addSession(to: microspace.id))
    store.recordPackage(failed.id, package: "engineer.agent", notice: nil)
    store.markStartFailed(failed.id)
    let live = try #require(store.addSession(to: microspace.id))
    store.recordPackage(live.id, package: "engineer.agent", notice: nil)

    let rows = store.sessions(in: microspace.id)
    let row = AgentPackageOpen.row(for: root.appendingPathComponent("engineer.agent"), root: root, in: rows)
    #expect(row?.id == live.id, "the live agent, not the older failed start")

    store.markExited(live.id, code: 0)
    let ended = AgentPackageOpen.row(
      for: root.appendingPathComponent("engineer.agent"), root: root, in: store.sessions(in: microspace.id))
    #expect(ended?.id == failed.id, "none live: the first match, as before")
  }
}
