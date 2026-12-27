import CoreGraphics
import Testing

@testable import fx_macroscope

/// Where the columns of an item's row go (153923): the conversation a column like any other,
/// kept widths and shared ones, the spill into tabs when too narrow, and Tabs.
struct ItemRowLayoutTests {
  private let divider: CGFloat = 4
  private let bar: CGFloat = 30

  private func frames(
    _ widths: [CGFloat?], least: [CGFloat]? = nil, tabs: Bool = false, front: Int? = nil,
    spillFront: Int? = nil, total: CGFloat = 1000
  ) -> ItemRowLayout.Frames {
    ItemRowLayout.frames(
      widths: widths, least: least ?? widths.map { _ in 200 }, tabs: tabs, front: front,
      spillFront: spillFront, total: total, height: 600, divider: divider, bar: bar)
  }

  @Test func theConversationAloneFillsTheRow() {
    let row = frames([nil])
    #expect(row.columns == [.init(rect: CGRect(x: 0, y: 0, width: 1000, height: 600), shown: true)])
    #expect(row.tabBar == nil)
    #expect(row.tabs.isEmpty)
  }

  @Test func aKeptWidthStaysAndTheSharingColumnTakesTheRest() {
    let row = frames([nil, 300])
    #expect(row.columns[0].rect.width == 696)
    #expect(row.columns[1].divider == 696)
    #expect(row.columns[1].rect == CGRect(x: 700, y: 0, width: 300, height: 600))
  }

  @Test func theConversationCanSitRightOfAColumn() {
    let row = frames([300, nil])
    #expect(row.columns[0].rect == CGRect(x: 0, y: 0, width: 300, height: 600))
    #expect(row.columns[1].rect.minX == 304)
    #expect(row.columns[1].rect.width == 696)
  }

  @Test func twoSharingColumnsSplitTheRestEvenly() {
    let row = frames([nil, 200, nil])
    #expect(row.columns[0].rect.width == row.columns[2].rect.width)
    #expect(row.columns[0].rect.width == (1000 - 200 - 2 * divider) / 2)
  }

  @Test func withNoSharingColumnTheLastTakesWhatIsLeft() {
    let row = frames([300, 300])
    #expect(row.columns[1].rect.width == 1000 - 300 - divider)
  }

  @Test func tooLittleRoomShrinksKeptWidthsFromTheRight() {
    let row = frames([nil, 400, 400], total: 900)
    // 200 for the conversation, two dividers: 692 for the two, the right one gives first.
    #expect(row.columns[0].rect.width == 200)
    #expect(row.columns[1].rect.width == 400)
    #expect(row.columns[2].rect.width == 292)
  }

  @Test func whatDoesntFitSpillsIntoTabsInTheLastFittingColumnsPlace() {
    let row = frames([nil, 300, 300], total: 500)
    // Two fit at their least (200 + 4 + 200); the third spills into the second's place.
    #expect(row.tabs == [1, 2])
    #expect(row.front == 1)
    #expect(row.columns[1].shown)
    #expect(!row.columns[2].shown)
    #expect(row.columns[1].rect == row.columns[2].rect)
    #expect(row.tabBar == CGRect(x: row.columns[1].rect.minX, y: 0, width: row.columns[1].rect.width, height: bar))
    #expect(row.columns[1].rect.minY == bar)
    #expect(row.columns[2].divider == nil)
  }

  @Test func aSpilledTabCanBeBroughtToTheFront() {
    let row = frames([nil, 300, 300], spillFront: 2, total: 500)
    #expect(row.front == 2)
    #expect(row.columns[2].shown)
    #expect(!row.columns[1].shown)
  }

  @Test func tabsShowOnlyTheFrontColumnUnderOneBar() {
    let row = frames([nil, 300, 300], tabs: true, front: 1)
    #expect(row.tabBar == CGRect(x: 0, y: 0, width: 1000, height: bar))
    #expect(row.tabs == [0, 1, 2])
    #expect(row.columns.map(\.shown) == [false, true, false])
    #expect(row.columns.allSatisfy { $0.rect == CGRect(x: 0, y: bar, width: 1000, height: 570) })
    #expect(row.columns.allSatisfy { $0.divider == nil })
  }

  @Test func aFrontOutOfRangeIsTheFirst() {
    #expect(frames([nil, 300], tabs: true, front: 5).front == 0)
  }

  @Test func aDividerResizesTheKeptSide() {
    #expect(ItemRowLayout.dragged(divider: 1, widths: [nil, 300]) == (1, -1))
    #expect(ItemRowLayout.dragged(divider: 1, widths: [300, nil]) == (0, 1))
  }

  @Test func aDoubleClickSharesTheRoomEvenly() {
    #expect(ItemRowLayout.shared(count: 3, least: [200, 200, 200], room: 900) == [300, 300, 300])
  }
}
