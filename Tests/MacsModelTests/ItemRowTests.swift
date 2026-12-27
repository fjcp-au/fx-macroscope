import Foundation
import Testing

@testable import MacsModel

/// An item's one row of columns (153923): the older layout fields fold into it, and a layout
/// without a row still reads, and writes, as before.
struct ItemRowTests {
  private let shell = LayoutColumn.Content.shell(microspace: "/m", stamp: "s1", name: "1")
  private let notes = LayoutColumn.Content.viewer(microspace: "/m", path: "notes.md")

  /// macs/reviewer, A2a fix 1: front nil means the conversation, wherever it stands.
  @Test func theConversationKeepsTheFrontWhenItIsNotFirstThroughAnOldWaySave() {
    var row = ItemRow(columns: [RowColumn(RowColumn.Content(notes)), RowColumn(.conversation)])
    row.front = 1
    let kept = ItemLayout().unfolding(row.normalized)
    #expect(kept.row?.front == nil, "the conversation in front is front nil")
    var changed = kept
    changed.columns[0].width = 300  // a slot's save, the old way
    let synced = changed.syncing(previous: kept)
    #expect(synced.resolvedRow.frontIndex == 1, "still the conversation")
    #expect(ItemRow(columns: [RowColumn(.toolCalls), RowColumn(.conversation)]).frontIndex == 1)
  }

  /// 124023: Tool Calls opens just right of the conversation, wherever it stands.
  @Test func toolCallsOpensJustRightOfTheConversation() {
    var row = ItemRow(columns: [RowColumn(.conversation), RowColumn(RowColumn.Content(shell))])
    row.show(.toolCalls)
    #expect(row.index(of: .toolCalls) == 1)
    #expect(row.frontIndex == 1)
    var late = ItemRow(columns: [RowColumn(RowColumn.Content(notes)), RowColumn(.conversation)])
    #expect(late.toolCallsIndex == 2)
    late.show(.toolCalls)
    #expect(late.index(of: .toolCalls) == 2)
  }

  @Test func aDefaultLayoutFoldsToTheConversationAlone() {
    #expect(ItemLayout().resolvedRow == .conversationOnly)
  }

  @Test func theConversationIsTheFirstColumnWithItsWidth() {
    let row = ItemLayout(conversationWidth: 480).resolvedRow
    #expect(row.columns == [RowColumn(.conversation, width: 480)])
  }

  @Test func toolCallsThenTheColumnsFollowInOrder() {
    let layout = ItemLayout(
      columns: [LayoutColumn(shell, width: 300), LayoutColumn(notes, pinned: true)],
      toolCalls: true, toolCallsWidth: 250)
    #expect(
      layout.resolvedRow.columns == [
        RowColumn(.conversation), RowColumn(.toolCalls, width: 250),
        RowColumn(.shell(microspace: "/m", stamp: "s1", name: "1"), width: 300),
        RowColumn(.viewer(microspace: "/m", path: "notes.md"), pinned: true),
      ])
  }

  @Test func theFrontTabFollowsItsColumn() {
    var layout = ItemLayout(view: .tabs, columns: [LayoutColumn(shell), LayoutColumn(notes)])
    layout.front = 1
    #expect(layout.resolvedRow.front == 2, "the viewer, after the conversation and shell")
    layout.front = nil
    #expect(layout.resolvedRow.front == nil, "the conversation")
    layout.toolCalls = true
    layout.toolCallsFront = true
    layout.front = 1
    #expect(layout.resolvedRow.front == 1, "Tool Calls in front of the column tab")
  }

  @Test func aSavedRowWinsOverTheOlderFields() {
    let kept = ItemRow(columns: [RowColumn(.viewer(microspace: "/m", path: "a.md")), RowColumn(.conversation)])
    let layout = ItemLayout(columns: [LayoutColumn(shell)], row: kept)
    #expect(layout.resolvedRow == kept)
  }

  @Test func aLayoutWithoutARowReadsAndKeepsNoRow() throws {
    let old = #"{"view":"tabs","columns":[],"front":null}"#
    let layout = try JSONDecoder().decode(ItemLayout.self, from: Data(old.utf8))
    #expect(layout.row == nil)
    #expect(layout.view == .tabs)
  }

  @Test func showingAddsAtTheEndAndBringsAnExistingColumnToTheFront() {
    var row = ItemRow.conversationOnly
    row.show(.toolCalls)
    row.show(.viewer(microspace: "/m", path: "a.md"))
    #expect(row.columns.map(\.content).count == 3)
    #expect(row.frontIndex == 2)
    row.show(.conversation)
    #expect(row.frontIndex == 0)
    #expect(row.columns.count == 3, "no second conversation")
  }

  @Test func theConversationMovesLikeAnyColumnAndTheFrontFollowsIt() {
    var row = ItemRow.conversationOnly
    row.show(.toolCalls)
    row.show(.conversation)
    row.move(from: 0, to: 1)
    #expect(row.columns.first?.content == .toolCalls)
    #expect(row.columns.last?.content == .conversation)
    #expect(row.frontIndex == 1)
  }

  @Test func movingAColumnAcrossTheFrontKeepsTheFrontOnItsColumn() {
    let a = RowColumn.Content.viewer(microspace: "/m", path: "a.md")
    var row = ItemRow(columns: [RowColumn(.conversation), RowColumn(.toolCalls), RowColumn(a)], front: 1)
    row.move(from: 2, to: 0)
    #expect(row.columns.map(\.content) == [a, .conversation, .toolCalls])
    #expect(row.frontIndex == 2, "still Tool Calls")
    let closed = row.close(at: 0)
    #expect(closed)
    #expect(row.frontIndex == 1, "still Tool Calls after a column left of it closes")
  }

  @Test func aSavedRowIsNormalized() {
    let a = RowColumn.Content.viewer(microspace: "/m", path: "a.md")
    let none = ItemLayout(row: ItemRow(columns: [RowColumn(a)], front: 7)).resolvedRow
    #expect(none.columns.map(\.content) == [.conversation, a], "a conversation added")
    #expect(none.front == nil, "a front past the end dropped")
    let twice = ItemLayout(
      row: ItemRow(columns: [RowColumn(a), RowColumn(.conversation), RowColumn(a), RowColumn(.conversation)], front: 1)
    ).resolvedRow
    #expect(twice.columns.map(\.content) == [a, .conversation])
    #expect(twice.front == nil, "the conversation in front is front nil")
    #expect(twice.frontIndex == 1)
  }

  @Test func theConversationNeverClosesAndKeepsItsPlaceAndWidth() {
    let plan = RowColumn.Content.viewer(microspace: "/m", path: "plan.md")
    var row = ItemRow(columns: [RowColumn(plan), RowColumn(.conversation, width: 420)])
    let closed = row.close(at: 1)
    #expect(!closed, "the conversation")
    #expect(row.columns == [RowColumn(plan), RowColumn(.conversation, width: 420)])
  }

  @Test func closingTheFrontOntoTheConversationIsFrontNil() {
    let plan = RowColumn.Content.viewer(microspace: "/m", path: "plan.md")
    var row = ItemRow(columns: [RowColumn(.conversation), RowColumn(plan)], front: 1)
    row.close(at: 1)
    #expect(row.front == nil)
    #expect(row == row.normalized)
  }

  @Test func closingKeepsThePinnedAndTheLastColumn() {
    var row = ItemRow(columns: [RowColumn(.conversation), RowColumn(.toolCalls, pinned: true)])
    let pinned = row.close(at: 1)
    #expect(!pinned, "pinned")
    row.columns[1].pinned = false
    let closed = row.close(at: 1)
    #expect(closed)
    let last = row.close(at: 0)
    #expect(!last, "the last one")
    #expect(row.columns.count == 1)
  }

  @Test func aReplacedColumnKeepsItsPlaceWidthAndFront() {
    let fresh = RowColumn.Content.item(.item(.newAgent(session: "s")))
    let agent = RowColumn.Content.item(.item(.agent(microspace: "/m", stamp: "2026-12-08-185500+0800")))
    let notes = RowColumn.Content.viewer(microspace: "/m", path: "notes.md")
    let row = ItemRow(columns: [RowColumn(.conversation), RowColumn(fresh, width: 300), RowColumn(notes)], front: 1)
    let next = row.replacing(fresh, with: agent)
    #expect(next.columns.map(\.content) == [.conversation, agent, notes])
    #expect(next.columns[1].width == 300)
    #expect(next.front == 1)
    let twice = ItemRow(columns: [RowColumn(.conversation), RowColumn(fresh), RowColumn(agent)], front: 2)
      .replacing(fresh, with: agent)
    #expect(twice.columns.map(\.content) == [.conversation, agent], "the row had it: the old one just leaves")
    #expect(twice.front == 1)
    let removed = row.removing { $0 == fresh }
    #expect(removed.columns.map(\.content) == [.conversation, notes])
    #expect(removed.front == nil)
  }

  @Test func widthsAreSetPerColumn() {
    var row = ItemRow(columns: [RowColumn(.conversation), RowColumn(.toolCalls)])
    row.setWidth(320, at: 0)
    #expect(row.columns[0].width == 320)
    #expect(row.columns[1].width == nil)
  }

  @Test func aRowWritesTheOlderFieldsSoAnOlderBuildReadsTheSameColumns() {
    let a = RowColumn.Content.viewer(microspace: "/m", path: "a.md")
    let row = ItemRow(
      columns: [RowColumn(a, width: 200), RowColumn(.conversation, width: 400), RowColumn(.toolCalls, width: 150)],
      front: 0)
    let layout = ItemLayout(row: row).syncing(previous: ItemLayout())
    #expect(layout.row == row)
    #expect(layout.conversationWidth == 400)
    #expect(layout.toolCalls == true)
    #expect(layout.toolCallsWidth == 150)
    #expect(layout.columns == [LayoutColumn(notesA, width: 200)])
    #expect(layout.front == 0)
    #expect(layout.toolCallsFront == nil)
  }
  private let notesA = LayoutColumn.Content.viewer(microspace: "/m", path: "a.md")

  @Test func theOlderFieldsChangedReachTheRowKeepingItsOrder() {
    let a = RowColumn.Content.viewer(microspace: "/m", path: "a.md")
    let previous = ItemLayout(row: ItemRow(columns: [RowColumn(a), RowColumn(.conversation)]))
      .syncing(previous: ItemLayout())
    var next = previous
    next.columns.append(LayoutColumn(shell, width: 90))
    next.toolCalls = true
    let synced = next.syncing(previous: previous)
    #expect(
      synced.row?.columns.map(\.content) == [
        a, .conversation, .toolCalls, .shell(microspace: "/m", stamp: "s1", name: "1"),
      ])
    #expect(synced.row?.columns.last?.width == 90)
    var closed = synced
    closed.columns = []
    #expect(closed.syncing(previous: synced).row?.columns.map(\.content) == [.conversation, .toolCalls])
  }

  @Test func aLayoutWithNoRowIsLeftAsItIs() {
    let layout = ItemLayout(columns: [LayoutColumn(shell)])
    #expect(layout.syncing(previous: ItemLayout()) == layout)
  }

  @Test func aRowRoundTripsThroughTheFile() throws {
    let row = ItemRow(
      columns: [RowColumn(.conversation), RowColumn(.viewer(microspace: "/m", path: "a.md"), width: 200)],
      front: 1)
    let layout = ItemLayout(view: .tabs, row: row)
    let data = try JSONEncoder().encode(layout)
    #expect(try JSONDecoder().decode(ItemLayout.self, from: data).resolvedRow == row)
  }
}
