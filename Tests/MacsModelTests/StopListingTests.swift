import Foundation
import MacroHarness
import MacsSharedCore
import Testing

@testable import MacsModel

/// An inactive agent's stop mark comes from the harness's listing (110258; fx-agents-arch
/// `docs/2026-11-29-inactive-agent-stop-design.md`): a package agent's with its package, an
/// old-store agent's by its stamp. Its row reads Stopped, a pending stop too; a running row
/// takes no listed stop, as its summary says.
struct StopListingTests {
  private static let stamp = "2026-11-29-100000+1100"
  private static let other = "2026-11-28-090000+1100"
  private static let location = "/tmp/macrospace/space"
  private static let stopped = AgentStop(state: .stopped, by: "felix")

  private static func item(
    _ stamp: String, package: String? = nil, stop: AgentStop? = nil
  ) -> HarnessConversation {
    HarnessConversation(
      location: location, id: package ?? stamp, stamp: stamp, package: package, stop: stop)
  }

  @Test func aPackageAgentTakesItsListedStop() throws {
    let packages = ConversationIndex.packages([
      Self.item(Self.stamp, package: "comms.agent", stop: Self.stopped),
      Self.item(Self.other, package: "notes.md.agent"),
    ])
    #expect(packages.first { $0.stamp == Self.stamp }?.listedStop == Self.stopped)
    #expect(packages.first { $0.stamp == Self.other }?.listedStop == nil)
  }

  @Test func anOldStoreAgentTakesTheListingsStopByItsStamp() {
    let stops = ConversationIndex.stops([
      Self.item(Self.stamp, stop: Self.stopped),
      Self.item(Self.other),
      Self.item("2026-11-25-080000+1100", package: "notes.md.agent", stop: Self.stopped),
    ])
    #expect(stops == [Self.stamp: Self.stopped], "packages and unstopped agents left out")

    let disk = [Self.stamp, Self.other].map { Conversation(id: $0, lastActive: nil, lock: .free) }
    let merged = ConversationIndex.merged(disk, packages: [], stops: stops)
    #expect(merged.first { $0.stamp == Self.stamp }?.listedStop == Self.stopped)
    #expect(merged.first { $0.stamp == Self.other }?.listedStop == nil)
  }

  @MainActor @Test func anInactiveRowWithAListedStopReadsStopped() throws {
    let store = MicroSpaceStore()
    let microspace = MicroSpace(url: URL(fileURLWithPath: Self.location))
    store.openMicroSpace(microspace)
    var listed = Conversation(id: Self.stamp, lastActive: nil, lock: .free)
    listed.listedStop = Self.stopped
    var pending = Conversation(id: Self.other, lastActive: nil, lock: .free)
    pending.listedStop = AgentStop(state: .pending, by: "felix")
    store.reconcile(microspace.id, with: [listed, pending])
    let rows = store.sessions(in: microspace.id).filter { $0.kind == .microAgent }
    let row = try #require(rows.first { $0.stamp == Self.stamp })
    #expect(row.state == .inactive)
    #expect(row.listedStop == Self.stopped)
    #expect(row.status == .stopped)
    #expect(rows.first { $0.stamp == Self.other }?.status == .stopped, "a pending stop too")

    // The mark lifted, the next listing makes it Inactive again.
    store.reconcile(microspace.id, with: [Conversation(id: Self.stamp, lastActive: nil, lock: .free)])
    #expect(store.session(row.id)?.status == .inactive)
  }

  @MainActor @Test func aRunningRowTakesNoListedStop() throws {
    let store = MicroSpaceStore()
    let microspace = MicroSpace(url: URL(fileURLWithPath: Self.location))
    store.openMicroSpace(microspace)
    let running = try #require(store.addSession(to: microspace.id, conversation: Self.stamp))
    store.recordConversation(running.id, conversation: Self.stamp, stamp: Self.stamp)
    var listed = Conversation(id: Self.stamp, lastActive: nil, lock: .free)
    listed.listedStop = Self.stopped
    store.reconcile(microspace.id, with: [listed])
    #expect(store.session(running.id)?.listedStop == nil)
    #expect(store.session(running.id)?.status != .stopped)
  }

  @MainActor @Test func startingDropsTheListedStop() throws {
    let store = MicroSpaceStore()
    let microspace = MicroSpace(url: URL(fileURLWithPath: Self.location))
    store.openMicroSpace(microspace)
    var listed = Conversation(id: Self.stamp, lastActive: nil, lock: .free)
    listed.listedStop = Self.stopped
    store.reconcile(microspace.id, with: [listed])
    let row = try #require(store.sessions(in: microspace.id).first { $0.kind == .microAgent })
    store.markStarting(row.id)
    #expect(store.session(row.id)?.listedStop == nil)
    #expect(store.session(row.id)?.status == .starting)
  }
}
