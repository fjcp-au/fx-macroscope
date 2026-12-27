import Foundation
import Testing

@testable import MacsModel

/// Splitting off a content that is already in the tree, and Tab View and Column View (050702, macs-4).
struct ContentTreeMovingTests {
  private typealias Content = RowColumn.Content
  private let shell = Content.shell(microspace: "/m", stamp: "s1", name: "1")
  private let notes = Content.viewer(microspace: "/m", path: "notes.md")
  private let other = Content.viewer(microspace: "/m", path: "other.md")

  /// The conversation with notes and a shell as back tabs, as a row that gained them draws.
  private var tabbed: ContentTree {
    .leaf(tabs: [.conversation, notes, shell], front: nil)
  }

  @Test func aTabMovesToItsOwnLeafBesideTheOneItLeft() throws {
    let tree = try #require(tabbed.moving(notes, beside: [], along: .row))
    #expect(tree.leafPaths == [[0], [1]])
    #expect(tree[[0]] == .leaf(tabs: [.conversation, shell], front: nil))
    #expect(tree[[1]] == .single(notes))
  }

  @Test func theNewLeafGoesBeforeWhenAsked() throws {
    let tree = try #require(tabbed.moving(shell, beside: [], along: .column, side: .before))
    guard case .split(.column, let parts) = tree else { Issue.record("not a column"); return }
    #expect(parts[0].node == .single(shell))
    #expect(parts[1].node == .leaf(tabs: [.conversation, notes], front: nil))
  }

  @Test func aLeafsOnlyTabCannotSplitBesideItself() {
    #expect(ContentTree.single(.conversation).moving(.conversation, beside: [], along: .row) == nil)
  }

  @Test func aTabMovedFromAnotherLeafLeavesItsLeafBehindClosed() throws {
    let start = ContentTree.spread(.row, [.conversation, notes, shell])
    // Notes moves to a new leaf below the shell: its own old leaf closes.
    let tree = try #require(start.moving(notes, beside: [2], along: .column))
    #expect(tree.contents == [.conversation, shell, notes])
    #expect(tree.leafPaths.count == 3)
    guard case .split(.row, let parts) = tree else { Issue.record("not a row"); return }
    #expect(parts.count == 2)
    #expect(parts[1].node == .split(axis: .column, parts: [.init(node: .single(shell)), .init(node: .single(notes))]))
  }

  @Test func aPathThatIsNotALeafMovesNothing() {
    let start = ContentTree.spread(.row, [.conversation, notes])
    #expect(start.moving(shell, beside: [], along: .row) == nil, "the root is a split")
    #expect(start.moving(shell, beside: [5], along: .row) == nil)
  }

  @Test func aContentNotInTheTreeJustSplitsOff() throws {
    let tree = try #require(ContentTree.single(.conversation).moving(other, beside: [], along: .row))
    #expect(tree.contents == [.conversation, other])
  }

  @Test func theFrontTabStaysFrontInTheLeafLeft() throws {
    let start = ContentTree.leaf(tabs: [.conversation, notes, shell], front: 2)
    let tree = try #require(start.moving(notes, beside: [], along: .row))
    #expect(tree[[0]]?.frontContent == shell)
  }

  @Test func tabViewGathersEveryLeafWithTheConversationInFront() {
    let start = ContentTree.spread(.row, [notes, .conversation, shell])
    let tree = start.gatheredAsTabs
    #expect(tree == .leaf(tabs: [notes, .conversation, shell], front: 1))
    #expect(tree.frontContent == .conversation)
  }

  @Test func columnViewSpreadsEveryTabIntoItsOwnLeafInARow() {
    let tree = tabbed.spreadAsColumns
    #expect(tree.leafPaths == [[0], [1], [2]])
    #expect(tree.contents == [.conversation, notes, shell])
    guard case .split(.row, let parts) = tree else { Issue.record("not a row"); return }
    #expect(parts.allSatisfy { $0.weight == 1 })
  }

  @Test func tabViewThenColumnViewKeepsEveryContent() {
    let start = ContentTree.spread(.row, [.conversation, notes, shell])
    #expect(start.gatheredAsTabs.spreadAsColumns.contents == start.contents)
    #expect(ContentTree.single(.conversation).spreadAsColumns == .single(.conversation))
  }
}
