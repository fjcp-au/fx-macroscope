import Foundation
import Testing

@testable import MacsModel

/// The content area as a tree of splits (050702): the pure rules and the stored form.
struct ContentTreeTests {
  private typealias Content = RowColumn.Content
  private let shell = Content.shell(microspace: "/m", stamp: "s1", name: "1")
  private let notes = Content.viewer(microspace: "/m", path: "notes.md")
  private let other = Content.viewer(microspace: "/m", path: "other.md")

  private func roundTrip(_ tree: ContentTree) throws -> ContentTree {
    try JSONDecoder().decode(ContentTree.self, from: JSONEncoder().encode(tree))
  }

  @Test func splittingThreeLevelsDeepThenClosingBackToOneLeaf() throws {
    var tree = ContentTree.single(.conversation)
    tree = try #require(tree.splitting([], along: .row, with: notes))
    tree = try #require(tree.splitting([1], along: .column, with: shell))
    tree = try #require(tree.splitting([1, 1], along: .row, with: other))
    #expect(tree.contents == [.conversation, notes, shell, other])
    #expect(tree.leafPaths == [[0], [1, 0], [1, 1, 0], [1, 1, 1]])
    tree = try #require(tree.closing([1, 1, 1]))
    tree = try #require(tree.closing([1, 1]))
    tree = try #require(tree.closing([1]))
    #expect(tree == .single(.conversation))
    #expect(tree.closing([]) == nil, "the only leaf stays")
  }

  @Test func aSplitInsideASplitOfTheSameAxisJoinsIt() throws {
    var tree = ContentTree.single(.conversation)
    tree = try #require(tree.splitting([], along: .row, with: notes))
    tree = try #require(tree.splitting([1], along: .row, with: shell))
    guard case .split(.row, let parts) = tree else { Issue.record("not a row"); return }
    #expect(parts.count == 3)
    #expect(abs(parts.reduce(0) { $0 + $1.weight } - 2) < 0.0001, "the halves keep their share")
  }

  @Test func theConversationsLastLeafRefusesToClose() throws {
    let tree = try #require(ContentTree.single(.conversation).splitting([], along: .row, with: notes))
    #expect(tree.closing([0], keeping: .conversation) == nil)
    #expect(tree.closing([1], keeping: .conversation) == .single(.conversation))
  }

  @Test func oneContentHasOnePlace() throws {
    var tree = try #require(ContentTree.single(.conversation).splitting([], along: .row, with: notes))
    tree = try #require(tree.placing(shell, in: [1]))
    tree = try #require(tree.placing(other, in: [1]))
    #expect(tree[[1]]?.frontContent == other)
    // Placing or splitting with what is shown reveals it, and adds nothing.
    let again = try #require(tree.placing(notes, in: [0]))
    #expect(again.contents.count == 4)
    #expect(again[[1]]?.frontContent == notes)
    let splitAgain = try #require(tree.splitting([0], along: .column, with: shell))
    #expect(splitAgain.contents.count == 4)
  }

  @Test func removingAContentClosesItsEmptyLeaf() throws {
    let tree = try #require(ContentTree.single(.conversation).splitting([], along: .row, with: notes))
    #expect(tree.removing(notes) == .single(.conversation))
    #expect(tree.removing(.conversation) == .single(notes))
    #expect(ContentTree.single(notes).removing(notes) == nil)
  }

  @Test func normalizingMergesDropsAndKeepsTheFrontInside() {
    let messy = ContentTree.split(
      axis: .row,
      parts: [
        .init(weight: 0, node: .leaf(tabs: [.conversation, .conversation, notes], front: 9)),
        .init(weight: 2, node: .leaf(tabs: [], front: nil)),
        .init(weight: 1, node: .split(axis: .column, parts: [.init(node: .single(shell))])),
      ])
    #expect(
      messy.normalized
        == .split(
          axis: .row,
          parts: [
            .init(weight: 1, node: .leaf(tabs: [.conversation, notes], front: nil)),
            .init(weight: 1, node: .single(shell)),
          ]))
  }

  @Test func theStoredFormRoundTripsAndSkipsWhatItCantRead() throws {
    var tree = try #require(ContentTree.single(.conversation).splitting([], along: .row, with: notes))
    tree = try #require(tree.splitting([1], along: .column, with: shell))
    #expect(try roundTrip(tree) == tree)
    let json = #"""
      {"split":{"axis":"row","parts":[{"weight":1,"node":{"leaf":{"tabs":[{"conversation":{}},{"hologram":{}}]}}},\#
      {"weight":1,"node":{"leaf":{"tabs":[{"toolCalls":{}}],"front":0}}}]}}
      """#
    let read = try JSONDecoder().decode(ContentTree.self, from: Data(json.utf8))
    #expect(read.contents == [.conversation, .toolCalls], "the unknown kind is skipped")
  }

  @Test func loadingReturnsTheNormalFormWhenAnUnknownKindEmptiesALeaf() throws {
    let json = #"""
      {"split":{"axis":"row","parts":[{"weight":1,"node":{"leaf":{"tabs":[{"hologram":{}}]}}},\#
      {"weight":1,"node":{"leaf":{"tabs":[{"toolCalls":{}}]}}}]}}
      """#
    let read = try JSONDecoder().decode(ContentTree.self, from: Data(json.utf8))
    #expect(read == .single(.toolCalls))
    let allGone = #"{"split":{"axis":"row","parts":[{"weight":1,"node":{"split":{"axis":"column","parts":[]}}}]}}"#
    #expect(try JSONDecoder().decode(ContentTree.self, from: Data(allGone.utf8)) == .leaf(tabs: [], front: nil))
  }

  @Test func reconcilingHoldsExactlyTheRowsContents() throws {
    var tree = try #require(ContentTree.single(.conversation).splitting([], along: .row, with: notes))
    tree = try #require(tree.splitting([1], along: .column, with: shell))
    // The row dropped `shell` and gained `other`: it joins the conversation's leaf, behind.
    let now = tree.reconciled(with: [.conversation, notes, other])
    #expect(now.contents == [.conversation, other, notes])
    #expect(now[[0]]?.frontContent == .conversation)
    // Nothing left in common: all of the row's become one leaf.
    #expect(ContentTree.single(notes).reconciled(with: [.conversation]) == .single(.conversation))
    #expect(tree.reconciled(with: []) == .leaf(tabs: [], front: nil))
    #expect(tree.reconciled(with: tree.contents) == tree)
  }

  @Test func aLayoutWithoutATreeStillReadsAndWritesNoTree() throws {
    let old = #"{"view":"columns","columns":[]}"#
    let layout = try JSONDecoder().decode(ItemLayout.self, from: Data(old.utf8))
    #expect(layout.tree == nil)
    var kept = layout
    kept.tree = .single(.conversation)
    let back = try JSONDecoder().decode(ItemLayout.self, from: JSONEncoder().encode(kept))
    #expect(back.tree == .single(.conversation))
  }

  @Test func todaysRowBecomesATree() {
    let row = ItemRow(
      columns: [RowColumn(.conversation, width: 600), RowColumn(.toolCalls, width: 300), RowColumn(notes)],
      front: 2)
    let columns = ContentTree(row: row, view: .columns)
    #expect(columns.contents == [.conversation, .toolCalls, notes])
    guard case .split(.row, let parts) = columns else { Issue.record("not a row"); return }
    #expect(parts.map(\.weight) == [600, 300, 450], "an unset width takes the average")
    let tabs = ContentTree(row: row, view: .tabs)
    #expect(tabs == .leaf(tabs: [.conversation, .toolCalls, notes], front: 2))
  }

  @Test func resizingAPartKeepsTheRest() throws {
    let tree = try #require(ContentTree.single(.conversation).splitting([], along: .row, with: notes))
    let wider = try #require(tree.weighting([], part: 0, 3))
    guard case .split(_, let parts) = wider else { Issue.record("not a split"); return }
    #expect(parts.map(\.weight) == [3, 1])
    #expect(tree.weighting([], part: 5, 3) == nil)
    #expect(tree.weighting([], part: 0, 0) == nil)
  }
}
