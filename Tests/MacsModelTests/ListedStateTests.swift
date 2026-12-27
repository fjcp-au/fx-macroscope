import Foundation
import MacroHarness
import MacsSharedCore
import Testing

@testable import MacsModel

/// An Off agent's state comes from the harness's listing (macs-2; fx-agents-arch
/// `docs/2026-12-01-agent-states-design.md`): its `status` when listed, else the fallback from
/// its listed stop and mail. A running row takes none, as its summary says.
struct ListedStateTests {
  private static let stamp = "2026-12-01-100000+1100"
  private static let other = "2026-11-30-090000+1100"
  private static let location = "/tmp/macrospace/space"
  private static let stopped = AgentStop(state: .stopped, by: "felix")

  private static func item(
    _ stamp: String, package: String? = nil, stop: AgentStop? = nil,
    status: AgentStatus? = nil, mail: Int? = nil
  ) -> HarnessConversation {
    HarnessConversation(
      location: location, id: package ?? stamp, stamp: stamp, package: package, stop: stop,
      status: status, mail: mail)
  }

  @MainActor private static func offRow(
    _ conversation: Conversation
  ) throws -> Session {
    let store = MicroSpaceStore()
    let microspace = MicroSpace(url: URL(fileURLWithPath: location))
    store.openMicroSpace(microspace)
    store.reconcile(microspace.id, with: [conversation])
    return try #require(store.sessions(in: microspace.id).first { $0.kind == .microAgent })
  }

  @Test func aPackageAgentTakesItsListedStateAndMail() {
    let packages = ConversationIndex.packages([
      Self.item(Self.stamp, package: "comms.agent", status: .stoppedHasMail, mail: 2),
      Self.item(Self.other, package: "notes.md.agent"),
    ])
    #expect(
      packages.first { $0.stamp == Self.stamp }?.listedState
        == ListedAgentState(status: .stoppedHasMail, mail: 2))
    #expect(packages.first { $0.stamp == Self.other }?.listedState == ListedAgentState())
  }

  @Test func anOldStoreAgentTakesTheListingsStateByItsStamp() {
    let states = ConversationIndex.states([
      Self.item(Self.stamp, status: .exited, mail: 1),
      Self.item(Self.other),
      Self.item("2026-11-25-080000+1100", package: "notes.md.agent", status: .inactive),
    ])
    #expect(
      states == [Self.stamp: ListedAgentState(status: .exited, mail: 1)],
      "packages and agents that list neither left out")

    let disk = [Self.stamp, Self.other].map { Conversation(id: $0, lastActive: nil, lock: .free) }
    let merged = ConversationIndex.merged(disk, packages: [], states: states)
    #expect(merged.first { $0.stamp == Self.stamp }?.listedState.status == .exited)
    #expect(merged.first { $0.stamp == Self.other }?.listedState == ListedAgentState())
  }

  @MainActor @Test func anOffRowReadsTheListedStatus() throws {
    var listed = Conversation(id: Self.stamp, lastActive: nil, lock: .free)
    listed.listedState = ListedAgentState(status: .exited)
    let row = try Self.offRow(listed)
    #expect(row.state == .inactive)
    #expect(row.agentState == .exited)
    #expect(row.agentLook == AgentStatus.exited.look(sessionRuns: false))
  }

  @MainActor @Test func withNoListedStatusAStopWithMailIsStoppedHasMail() throws {
    var listed = Conversation(id: Self.stamp, lastActive: nil, lock: .free)
    listed.listedStop = Self.stopped
    listed.listedState = ListedAgentState(mail: 3)
    #expect(try Self.offRow(listed).agentState == .stoppedHasMail)

    listed.listedState = ListedAgentState()
    #expect(try Self.offRow(listed).agentState == .stopped)

    let plain = Conversation(id: Self.stamp, lastActive: nil, lock: .free)
    #expect(try Self.offRow(plain).agentState == .inactive)
  }

  @MainActor @Test func aRunningRowTakesNoListedState() throws {
    let store = MicroSpaceStore()
    let microspace = MicroSpace(url: URL(fileURLWithPath: Self.location))
    store.openMicroSpace(microspace)
    let running = try #require(store.addSession(to: microspace.id, conversation: Self.stamp))
    store.recordConversation(running.id, conversation: Self.stamp, stamp: Self.stamp)
    var listed = Conversation(id: Self.stamp, lastActive: nil, lock: .free)
    listed.listedState = ListedAgentState(status: .stoppedHasMail, mail: 1)
    store.reconcile(microspace.id, with: [listed])
    #expect(store.session(running.id)?.listedState == ListedAgentState())
  }

  /// M2-1: a session that exited here reads the listing's word, its exit code only without one.
  @MainActor @Test func anExitedRowTakesTheListedStatusOverItsExitCode() throws {
    let store = MicroSpaceStore()
    let microspace = MicroSpace(url: URL(fileURLWithPath: Self.location))
    store.openMicroSpace(microspace)
    let row = try #require(store.addSession(to: microspace.id, conversation: Self.stamp))
    store.recordConversation(row.id, conversation: Self.stamp, stamp: Self.stamp)
    store.markExited(row.id, code: 0)
    let plain = Conversation(id: Self.stamp, lastActive: nil, lock: .free)
    store.reconcile(microspace.id, with: [plain])
    let ended = try #require(store.session(row.id))
    #expect(ended.agentState == Session.agentState(ended.status), "no listed word: the exit code")

    var listed = plain
    listed.listedState = ListedAgentState(status: .stoppedHasMail, mail: 1)
    store.reconcile(microspace.id, with: [listed])
    #expect(store.session(row.id)?.agentState == .stoppedHasMail)
  }

  /// An Off row active in another app reads so, over a listed stop, with no listed status.
  @Test func activeElsewhereWinsOverAStop() {
    var row = Session(id: UUID(), microspaceID: Self.location, ordinal: 1, createdAt: Date())
    row.state = .inactive
    row.activeElsewhere = true
    row.listedStop = Self.stopped
    row.listedState = ListedAgentState(mail: 2)
    #expect(row.agentState == .activeElsewhere)
  }

  /// 133221: an inactive agent's row shows the role its listing names; `other` is none.
  @MainActor @Test func anOffRowTakesTheListingsRole() throws {
    let listing = HarnessConversation(
      location: Self.location, id: Self.stamp, stamp: Self.stamp, roleName: "reviewer")
    let row = try Self.offRow(Conversation(harness: listing))
    #expect(row.role == "reviewer")
    let plain = HarnessConversation(
      location: Self.location, id: Self.other, stamp: Self.other, roleName: "other")
    #expect(try Self.offRow(Conversation(harness: plain)).role == nil)
  }

  /// A running row keeps the role its summary told, whatever the listing says.
  @MainActor @Test func aRunningRowKeepsItsOwnRole() throws {
    let store = MicroSpaceStore()
    let microspace = MicroSpace(url: URL(fileURLWithPath: Self.location))
    store.openMicroSpace(microspace)
    let running = try #require(store.addSession(to: microspace.id, conversation: Self.stamp))
    store.recordConversation(running.id, conversation: Self.stamp, stamp: Self.stamp)
    store.recordRole(running.id, "coordinator")
    var listed = Conversation(id: Self.stamp, lastActive: nil, lock: .free)
    listed.listedState = ListedAgentState(role: "reviewer")
    store.reconcile(microspace.id, with: [listed])
    #expect(store.session(running.id)?.role == "coordinator")
  }

  @MainActor @Test func startingDropsTheListedState() throws {
    let store = MicroSpaceStore()
    let microspace = MicroSpace(url: URL(fileURLWithPath: Self.location))
    store.openMicroSpace(microspace)
    var listed = Conversation(id: Self.stamp, lastActive: nil, lock: .free)
    listed.listedState = ListedAgentState(status: .exited)
    store.reconcile(microspace.id, with: [listed])
    let row = try #require(store.sessions(in: microspace.id).first { $0.kind == .microAgent })
    store.markStarting(row.id)
    #expect(store.session(row.id)?.listedState == ListedAgentState())
  }
}
