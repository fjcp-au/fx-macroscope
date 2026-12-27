import CoreGraphics
import MacsModel
import SwiftUI
import Testing

@testable import fx_macroscope

/// Where the parts of the content tree go (050702): weights, dividers, least sizes, the spill
/// of too narrow a split into tabs, and the tab bar of a leaf with several tabs.
struct ContentTreeLayoutTests {
  private typealias Content = RowColumn.Content
  private let notes = Content.viewer(microspace: "/m", path: "notes.md")
  private let other = Content.viewer(microspace: "/m", path: "other.md")

  private func lay(
    _ tree: ContentTree, width: CGFloat = 1000, height: CGFloat = 600,
    spillFront: [ContentTree.Path: Content] = [:]
  ) -> ContentTreeLayout.Result {
    ContentTreeLayout.layout(
      tree, size: CGSize(width: width, height: height), divider: 4, bar: 30,
      least: { _ in CGSize(width: 200, height: 100) }, spillFront: spillFront)
  }

  @Test func oneLeafFillsThePanelWithNoBar() {
    let result = lay(.single(.conversation))
    #expect(result.leaves.count == 1)
    #expect(result.leaves[0].body == CGRect(x: 0, y: 0, width: 1000, height: 600))
    #expect(result.leaves[0].bar == nil)
    #expect(result.dividers.isEmpty)
  }

  @Test func aRowSharesByWeightWithADividerBetween() {
    let tree = ContentTree.split(
      axis: .row,
      parts: [.init(weight: 3, node: .single(.conversation)), .init(weight: 1, node: .single(notes))])
    let result = lay(tree)
    // 996 left after the divider, three parts to one.
    #expect(result.frame(of: .conversation)?.rect == CGRect(x: 0, y: 0, width: 747, height: 600))
    #expect(result.dividers.map(\.rect) == [CGRect(x: 747, y: 0, width: 4, height: 600)])
    #expect(result.frame(of: notes)?.rect == CGRect(x: 751, y: 0, width: 249, height: 600))
  }

  @Test func aColumnInsideARowStacksItsParts() {
    let tree = ContentTree.split(
      axis: .row,
      parts: [
        .init(node: .single(.conversation)),
        .init(
          node: .split(axis: .column, parts: [.init(node: .single(notes)), .init(node: .single(other))])),
      ])
    let result = lay(tree)
    let top = result.frame(of: notes)?.rect
    let bottom = result.frame(of: other)?.rect
    #expect(top?.minX == bottom?.minX)
    #expect(top?.maxY ?? 0 < bottom?.minY ?? 0)
    #expect(result.dividers.map(\.axis) == [.row, .column])
  }

  @Test func aPartNeverGoesBelowItsLeast() {
    let tree = ContentTree.split(
      axis: .row,
      parts: [.init(weight: 100, node: .single(.conversation)), .init(weight: 1, node: .single(notes))])
    let result = lay(tree)
    #expect(result.frame(of: notes)?.rect.width == 200)
    #expect(result.frame(of: .conversation)?.rect.width == 796)
  }

  @Test func tooNarrowASplitSpillsItsEndIntoTabsOfTheLastThatFits() {
    let tree = ContentTree.spread(.row, [.conversation, notes, other])
    // 500 fits two at 200 (404), not three (608).
    let result = lay(tree, width: 500)
    #expect(result.leaves.count == 2)
    let host = result.leaves[1]
    #expect(host.spilled)
    #expect(host.tabs == [notes, other])
    #expect(host.front == notes)
    #expect(host.bar != nil)
    #expect(result.frame(of: other)?.shown == false)
    #expect(result.frame(of: notes)?.rect == host.body)
    let picked = lay(tree, width: 500, spillFront: [[]: other])
    #expect(picked.leaves[1].front == other)
  }

  @Test func aSpilledLeafIsAsWideAsTheWidestSpilledPart() {
    let tree = ContentTree.spread(.row, [.conversation, notes, other])
    // `other` needs 260: fitting uses each part's least (200, 200, 260 = 668 > 500), the spill
    // leaf must then have at least 260, taking it from the first part's share.
    let result = ContentTreeLayout.layout(
      tree, size: CGSize(width: 500, height: 600), divider: 4, bar: 30,
      least: { CGSize(width: $0 == other ? 260 : 200, height: 100) })
    let host = result.leaves[1]
    #expect(host.rect.width >= 260)
    #expect(result.leaves[0].rect.maxX + 4 == host.rect.minX)
    #expect(host.rect.maxX <= 500)
  }

  @MainActor @Test func aDividerDragKeepsThePairsWeightAndTheRest() throws {
    let tree = ContentTree.split(
      axis: .row,
      parts: [
        .init(weight: 1, node: .single(.conversation)), .init(weight: 1, node: .single(notes)),
        .init(weight: 2, node: .single(other)),
      ])
    let line = try #require(lay(tree).dividers.first { $0.index == 1 })
    let moved = try #require(
      ItemRowView<EmptyView>.resized(tree, at: line, before: line.before * 1.5, total: line.before + line.after))
    guard case .split(_, let parts) = moved else { Issue.record("not a split"); return }
    #expect(abs(parts[0].weight - 1.5) < 0.0001)
    #expect(abs(parts[1].weight - 0.5) < 0.0001)
    #expect(parts[2].weight == 2)
    let even = try #require(ItemRowView<EmptyView>.evened(moved, at: []))
    guard case .split(_, let same) = even else { Issue.record("not a split"); return }
    #expect(same.map(\.weight) == [1, 1, 1])
  }

  @MainActor @Test func aSpilledPartsDividerScalesTheJoinedPartsTogether() throws {
    let tree = ContentTree.spread(.row, [.conversation, notes, other])
    let line = try #require(lay(tree, width: 500).dividers.first)
    #expect(line.afterSpan == 2)
    let moved = try #require(
      ItemRowView<EmptyView>.resized(tree, at: line, before: line.before * 2, total: line.before + line.after))
    guard case .split(_, let parts) = moved else { Issue.record("not a split"); return }
    #expect(abs(parts[1].weight - parts[2].weight) < 0.0001, "the spilled parts keep their share")
    #expect(abs(parts.reduce(0) { $0 + $1.weight } - 3) < 0.0001)
  }

  @Test func aLeafWithSeveralTabsHasABarAndOnlyTheFrontShows() {
    let tree = ContentTree.leaf(tabs: [.conversation, notes], front: 1)
    let result = lay(tree)
    #expect(result.leaves[0].bar == CGRect(x: 0, y: 0, width: 1000, height: 30))
    #expect(result.frame(of: notes)?.rect == CGRect(x: 0, y: 30, width: 1000, height: 570))
    #expect(result.frame(of: notes)?.shown == true)
    #expect(result.frame(of: .conversation)?.shown == false)
  }

  @Test func theLeastOfASplitAddsAlongItsAxisAndTakesTheLargestAcross() {
    let tree = ContentTree.spread(.row, [.conversation, notes])
    #expect(ContentTreeLayout.along(.row, of: tree, divider: 4, least: { _ in CGSize(width: 200, height: 100) }) == 404)
    #expect(ContentTreeLayout.along(.column, of: tree, divider: 4, least: { _ in CGSize(width: 200, height: 100) }) == 100)
  }

  // MARK: Drops on a leaf's edge

  private func edge(_ x: CGFloat, _ y: CGFloat, in tree: ContentTree) -> (Content, ContentTree.Axis, ContentTree.Side)? {
    ContentTreeLayout.dropEdge(at: CGPoint(x: x, y: y), in: lay(tree).leaves).map { ($0.anchor, $0.axis, $0.side) }
  }

  @Test func theEdgesOfALeafSplitItAlongTheNearestSide() {
    let tree = ContentTree.single(.conversation)
    #expect(edge(10, 300, in: tree)?.1 == .row && edge(10, 300, in: tree)?.2 == .before)
    #expect(edge(990, 300, in: tree)?.1 == .row && edge(990, 300, in: tree)?.2 == .after)
    #expect(edge(500, 10, in: tree)?.1 == .column && edge(500, 10, in: tree)?.2 == .before)
    #expect(edge(500, 590, in: tree)?.1 == .column && edge(500, 590, in: tree)?.2 == .after)
    #expect(edge(500, 300, in: tree) == nil, "the middle of a leaf takes no split")
    #expect(edge(10, 10, in: tree)?.1 == .row, "a corner goes to the left or right edge")
  }

  @Test func theLeafUnderThePointIsTheOneSplit() {
    let tree = ContentTree.spread(.row, [.conversation, notes])
    #expect(edge(10, 300, in: tree)?.0 == .conversation)
    #expect(edge(990, 300, in: tree)?.0 == notes)
    #expect(edge(2000, 300, in: tree) == nil, "outside every leaf")
  }
}
