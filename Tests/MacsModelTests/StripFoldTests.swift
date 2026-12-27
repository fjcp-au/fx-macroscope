import Foundation
import MacsTestSupport
import Testing

@testable import MacsModel

/// 153923's migration: each window's strip columns move into the row of the item it had
/// selected, and the file as it was is kept beside it.
struct StripFoldTests {
  let scratch: ScratchDir
  private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
  private let agent = Placed.item(.agent(microspace: "/m", stamp: "2026-12-01-090000+1100"))
  private let plan = Placed.item(.viewer(microspace: "/m", path: "plan.md"))

  init() throws {
    scratch = try ScratchDir()
  }

  private func file(selection: MacroSpaceSettings.Selection?, columns: [WindowRecord.Column]) -> LayoutFile {
    var record = WindowRecord(id: "w1", selection: selection)
    record.columns = columns
    return LayoutFile(macrospace: "/m", windows: [record])
  }

  private func macromail(_ selection: MacroSpaceSettings.Selection) -> ItemKey? {
    selection.place == .macromail ? .macromail : nil
  }

  @Test func aStripColumnFoldsIntoTheSelectedItemsRow() {
    let old = file(
      selection: .init(place: .macromail),
      columns: [.init(item: agent, front: true), .init(item: plan)])
    let (folded, moved) = old.foldingStrips(now: now, itemOf: macromail)
    #expect(moved == 2)
    #expect(folded.windows[0].columns.isEmpty, "the strip is the row's now")
    let row = folded.layout(for: .macromail).resolvedRow
    #expect(
      row.columns.map(\.content) == [
        .conversation, .item(agent), .viewer(microspace: "/m", path: "plan.md"),
      ], "a viewer is a viewer column; another agent an item column")
    #expect(row.front == 1, "the strip's front tab is the row's front")
    #expect(
      folded.layout(for: .macromail).columns.map(\.content) == [.viewer(microspace: "/m", path: "plan.md")],
      "an older build still reads the viewer")
  }

  /// The old strip could show the selected agent itself (142505's windows): it is the row's
  /// conversation, not a column of its own row.
  @Test func theSelectedItemsOwnColumnIsItsConversation() {
    let key = ItemKey.agent(microspace: "/m", stamp: "2026-12-01-090000+1100")
    let old = file(
      selection: .init(microspace: "/m", conversation: "2026-12-01-090000+1100"),
      columns: [.init(item: agent, front: true), .init(item: plan)])
    let (folded, moved) = old.foldingStrips(now: now) { _ in key }
    #expect(moved == 2)
    #expect(folded.windows[0].columns.isEmpty)
    let row = folded.layout(for: key).resolvedRow
    #expect(row.columns.map(\.content) == [.conversation, .viewer(microspace: "/m", path: "plan.md")])
    #expect(row.front == nil, "its front tab was the agent: the conversation is in front")
  }

  @Test func aColumnTheRowHasIsNotAddedTwice() {
    var old = file(selection: .init(place: .macromail), columns: [.init(item: plan)])
    old.set(ItemLayout(columns: [LayoutColumn(.viewer(microspace: "/m", path: "plan.md"))]), for: .macromail, now: now)
    let (folded, _) = old.foldingStrips(now: now, itemOf: macromail)
    #expect(folded.layout(for: .macromail).resolvedRow.columns.count == 2)
  }

  @Test func aWindowWithNoItemKeepsItsStrip() {
    let old = file(selection: nil, columns: [.init(item: agent)])
    let (folded, moved) = old.foldingStrips(now: now, itemOf: macromail)
    #expect(moved == 0)
    #expect(folded == old)
  }

  @Test func anItemColumnOutlivesAChangeOfTheOlderFields() {
    let row = ItemRow(columns: [RowColumn(.conversation), RowColumn(.item(agent))], front: 1)
    let kept = ItemLayout().unfolding(row)
    var changed = kept
    changed.columns = [LayoutColumn(.viewer(microspace: "/m", path: "plan.md"))]
    let synced = changed.syncing(previous: kept)
    #expect(
      synced.resolvedRow.columns.map(\.content) == [
        .conversation, .item(agent), .viewer(microspace: "/m", path: "plan.md"),
      ])
    #expect(synced.resolvedRow.front == 1, "its front too")
  }

  @Test func theFileAsItWasIsKeptOnceBesideIt() throws {
    let store = LayoutFileStore(url: try scratch.dir("layouts").appending(path: "m.json"))
    let first = file(selection: .init(place: .macromail), columns: [.init(item: agent)])
    try store.backUp(first, before: "153923")
    try store.backUp(LayoutFile(macrospace: "/m"), before: "153923")
    let data = try Data(contentsOf: store.backupURL("153923"))
    #expect(try LayoutFile.decoder().decode(LayoutFile.self, from: data) == first, "not overwritten")
  }
}
