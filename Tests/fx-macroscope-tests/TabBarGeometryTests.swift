import CoreGraphics
import Testing

@testable import fx_macroscope

/// Where a tab bar's parts go (the Finder tabs design, step 1): the track, the equal
/// shares, the least share, the hairlines, the hover margins, and a bar too small for any.
@Suite("Tab bar geometry")
struct TabBarGeometryTests {
  private static let bar = CGRect(x: 0, y: 0, width: 800, height: ColumnHeaderLook.height)

  @Test func theTrackIsInsetFromTheBar() {
    let geometry = TabBarGeometry(bounds: Self.bar, count: 1, front: 0)
    #expect(geometry.track == CGRect(x: 8, y: 3, width: 784, height: 22))
  }

  @Test func oneTabFillsTheTrack() {
    let geometry = TabBarGeometry(bounds: Self.bar, count: 1, front: 0)
    #expect(geometry.tabs == [geometry.track])
    #expect(geometry.frontLozenge == geometry.track.insetBy(dx: 2, dy: 2))
    #expect(geometry.hairlines.isEmpty)
  }

  /// A fractional width too: an 801.5-point pane gives a 785.5-point track.
  @Test(arguments: [800, 801.5] as [CGFloat])
  func threeTabsShareTheTrackEquallyToThePoint(width: CGFloat) {
    let bar = CGRect(x: 0, y: 0, width: width, height: ColumnHeaderLook.height)
    let geometry = TabBarGeometry(bounds: bar, count: 3, front: 0)
    let tabs = geometry.tabs
    #expect(tabs.count == 3)
    let share = geometry.track.width / 3
    for tab in tabs { #expect(abs(tab.width - share) <= 1, "\(tab.width) is \(share) to the point") }
    #expect(tabs.first?.minX == geometry.track.minX)
    #expect(tabs.last?.maxX == geometry.track.maxX)
    for (left, right) in zip(tabs, tabs.dropFirst()) { #expect(left.maxX == right.minX, "no gap") }
    for tab in tabs { #expect(tab.minY == geometry.track.minY && tab.height == geometry.track.height) }
  }

  @Test func theLeastShareHoldsAndTheTabsRunPastTheTrack() {
    let bar = CGRect(x: 0, y: 0, width: 300, height: ColumnHeaderLook.height)
    let geometry = TabBarGeometry(bounds: bar, count: 10, front: 0)
    #expect(geometry.tabs.allSatisfy { $0.width == TabBarLook.leastShare })
    #expect((geometry.tabs.last?.maxX ?? 0) > geometry.track.maxX)
    #expect(geometry.hairlines.allSatisfy { $0.maxX <= geometry.track.maxX }, "hairlines only inside")
  }

  @Test func noHairlineBesideTheFront() {
    let middle = TabBarGeometry(bounds: Self.bar, count: 3, front: 1)
    #expect(middle.hairlines.isEmpty, "both neighbours are beside the front")
    let first = TabBarGeometry(bounds: Self.bar, count: 4, front: 0)
    #expect(first.hairlines.map { $0.midX } == [first.tabs[1].maxX, first.tabs[2].maxX])
    for line in first.hairlines {
      #expect(line.width == TabBarLook.hairlineWidth)
      #expect(line.height == TabBarLook.hairlineHeight)
      #expect(line.midY == first.track.midY)
    }
    let none = TabBarGeometry(bounds: Self.bar, count: 3, front: nil)
    #expect(none.hairlines.count == 2, "with no front, every neighbour has one")
    #expect(none.frontLozenge == nil)
  }

  @Test func aHoveredTabBehindKeepsItsHairlines() {
    let still = TabBarGeometry(bounds: Self.bar, count: 4, front: 0)
    let hovered = TabBarGeometry(bounds: Self.bar, count: 4, front: 0, hovered: 2)
    #expect(hovered.hairlines == still.hairlines)
    #expect(hovered.hoverFill == hovered.tabs[2].insetBy(dx: 2, dy: 2))
    #expect(still.hoverFill == nil)
    let front = TabBarGeometry(bounds: Self.bar, count: 4, front: 0, hovered: 0)
    #expect(front.hoverFill == nil, "the front tab has its lozenge, not a hover fill")
  }

  @Test(arguments: [1, 3, 10])
  func aTabsGroupNeverOverlapsItsButtons(_ count: Int) {
    let bar = CGRect(x: 0, y: 0, width: 300, height: ColumnHeaderLook.height)
    let geometry = TabBarGeometry(bounds: bar, count: count, front: 0)
    for index in geometry.tabs.indices {
      let tab = geometry.tabs[index]
      let group = geometry.content(index, hasButtons: true)
      let close = geometry.closeButton(index)
      let popOut = geometry.popOutButton(index)
      #expect(!group.intersects(close) && !group.intersects(popOut))
      #expect(close.minX == tab.minX + TabBarLook.buttonInset)
      #expect(popOut.maxX == tab.maxX - TabBarLook.buttonInset)
      #expect(close.midY == tab.midY && popOut.midY == tab.midY)
      #expect(abs(group.midX - tab.midX) < 0.001, "the group is centred in the tab")
      #expect(abs(group.minX - tab.minX - TabBarGeometry.buttonMargin) < 0.001, "a button's room")
      #expect(geometry.content(index, hasButtons: false).width > group.width)
    }
  }

  @Test(arguments: [CGSize(width: 10, height: 28), CGSize(width: 0, height: 0), CGSize(width: 300, height: 4)])
  func aBarTooSmallGivesEmptyRectsNeverNegativeOnes(_ size: CGSize) {
    let geometry = TabBarGeometry(bounds: CGRect(origin: .zero, size: size), count: 3, front: 1, hovered: 0)
    let rects = [geometry.track] + geometry.tabs + (0..<3).flatMap {
      [geometry.content($0, hasButtons: true), geometry.closeButton($0), geometry.popOutButton($0)]
    }
    for rect in rects {
      #expect(rect.isEmpty)
      #expect(rect.width >= 0 && rect.height >= 0)
    }
    #expect(geometry.tabs.count == 3)
    #expect(geometry.frontLozenge == nil && geometry.hoverFill == nil && geometry.hairlines.isEmpty)
  }

  @Test func noTabsLeaveTheTrackAlone() {
    let geometry = TabBarGeometry(bounds: Self.bar, count: 0, front: nil)
    #expect(geometry.tabs.isEmpty && geometry.hairlines.isEmpty && geometry.frontLozenge == nil)
    #expect(!geometry.track.isEmpty)
  }
}
