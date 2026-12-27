import Foundation
import MacroHarness
import Testing

@testable import MacsModel

/// An inactive agent's emergency provider comes from the harness's listing (em-macs-1): a
/// package agent's with its package, an old-store agent's by its stamp, merged into the
/// disk's rows; a running agent's comes from its summary, which the listing never overwrites.
struct EmergencyListingTests {
  private static let stamp = "2026-11-27-100000+1100"
  private static let other = "2026-11-26-090000+1100"
  private static let location = "/tmp/macrospace/space"
  private static let switched = AgentEmergency(on: true, provider: "fireworks")

  private static func item(
    _ stamp: String, package: String? = nil, emergency: Bool = false, provider: String? = nil
  ) -> HarnessConversation {
    HarnessConversation(
      location: location, id: package ?? stamp, stamp: stamp, package: package,
      emergency: emergency, emergencyProvider: provider)
  }

  @Test func anOldStoreAgentTakesTheListingsEmergencyByItsStamp() {
    let emergencies = ConversationIndex.emergencies([
      Self.item(Self.stamp, emergency: true, provider: "fireworks"),
      Self.item(Self.other),
      Self.item("2026-11-25-080000+1100", package: "notes.md.agent", emergency: true),
    ])
    #expect(emergencies == [Self.stamp: Self.switched], "packages and plain agents left out")

    let disk = [Self.stamp, Self.other].map { Conversation(id: $0, lastActive: nil, lock: .free) }
    let merged = ConversationIndex.merged(disk, packages: [], emergencies: emergencies)
    #expect(merged.first { $0.stamp == Self.stamp }?.emergency == Self.switched)
    #expect(merged.first { $0.stamp == Self.other }?.emergency == AgentEmergency())
  }

  @MainActor @Test func anInactiveRowTakesTheListingsEmergencyAndARunningOneKeepsItsOwn() throws {
    let store = MicroSpaceStore()
    let microspace = MicroSpace(url: URL(fileURLWithPath: Self.location))
    store.openMicroSpace(microspace)
    var listed = Conversation(id: Self.stamp, lastActive: nil, lock: .free)
    listed.emergency = Self.switched
    store.reconcile(microspace.id, with: [listed])
    let row = try #require(store.sessions(in: microspace.id).first { $0.kind == .microAgent })
    #expect(row.state == .inactive)
    #expect(row.emergency == Self.switched)

    // Running, its summary's word stands against a listing that says otherwise.
    let running = try #require(store.addSession(to: microspace.id, conversation: Self.other))
    store.recordConversation(running.id, conversation: Self.other, stamp: Self.other)
    store.recordEmergency(running.id, Self.switched)
    store.reconcile(
      microspace.id, with: [listed, Conversation(id: Self.other, lastActive: nil, lock: .free)])
    #expect(store.session(running.id)?.emergency == Self.switched)
  }
}
