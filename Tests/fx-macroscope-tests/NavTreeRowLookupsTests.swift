import Foundation
import MacsModel
import MacsTerminal
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// 115939: an agent node finds its row by lookups made once per microspace, with the same
/// answers the filters over the rows gave.
@MainActor
struct NavTreeRowLookupsTests {
  let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
  let space = MicroSpace(url: URL(fileURLWithPath: "/tmp/lookups-ms")).id

  private func row(package: String? = nil, conversation: String? = nil, live: Bool = false)
    -> Session
  {
    var row = Session(
      id: UUID(), microspaceID: space, kind: .microAgent, ordinal: 1, createdAt: Date())
    row.package = package
    row.savedConversation = conversation
    row.state = live ? .running : .inactive
    return row
  }

  @Test func aNodeFindsTheRowOfItsPackageWhateverTheSlash() {
    let wanted = row(package: "agents/one.agent/")
    let other = row(package: "agents/two.agent")
    let lookups = SidebarNav.RowLookups(model: model, rows: [other, wanted])
    let found = lookups.row(for: "agents/one.agent", notIn: [])
    #expect(found?.id == wanted.id)
  }

  @Test func ofTwoRowsForOnePackageTheLiveOneIsTaken() {
    let ended = row(package: "agents/one.agent")
    let live = row(package: "agents/one.agent", live: true)
    let lookups = SidebarNav.RowLookups(model: model, rows: [ended, live])
    #expect(lookups.row(for: "agents/one.agent", notIn: [])?.id == live.id)
    #expect(
      lookups.row(for: "agents/one.agent", notIn: [live.id])?.id == ended.id,
      "a claimed row is passed over")
  }

  @Test func aLiveRowWithNoPackageBeatsAnEndedPackageRowForTheSamePath() {
    let path = "agents/one.agent"
    let ended = row(package: path)
    let live = row(conversation: path, live: true)
    let lookups = SidebarNav.RowLookups(model: model, rows: [ended, live])
    #expect(lookups.row(for: path, notIn: [])?.id == live.id)
  }

  @Test func aRowOfTheOldStoreIsFoundByItsConversationThenItsStamp() {
    let stamp = "2026-11-01-090000+1100"
    let old = row(conversation: stamp + "-x")
    let lookups = SidebarNav.RowLookups(model: model, rows: [old])
    #expect(lookups.row(for: stamp + "-x", notIn: [])?.id == old.id)
    #expect(lookups.row(for: stamp + "-renamed", notIn: [])?.id == old.id, "the same stamp")
    #expect(lookups.row(for: "2026-11-02-090000+1100-x", notIn: []) == nil)
  }

  @Test func aPackageRowIsNeverTakenByConversation() {
    let package = row(package: "agents/one.agent", conversation: "2026-11-01-090000+1100-x")
    let lookups = SidebarNav.RowLookups(model: model, rows: [package])
    #expect(lookups.row(for: "2026-11-01-090000+1100-x", notIn: []) == nil)
  }

  @Test func twoHundredRowsAreEachFoundOnce() {
    let rows = (0..<200).map { row(package: "agents/a\($0).agent") }
    let lookups = SidebarNav.RowLookups(model: model, rows: rows)
    var claimed = Set<Session.ID>()
    for (index, expected) in rows.enumerated() {
      let found = lookups.row(for: "agents/a\(index).agent/", notIn: claimed)
      #expect(found?.id == expected.id)
      if let found { claimed.insert(found.id) }
    }
    #expect(claimed.count == 200)
  }
}
