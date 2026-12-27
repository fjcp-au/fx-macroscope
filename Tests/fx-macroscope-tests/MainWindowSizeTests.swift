import AppKit
import Testing

@testable import fx_macroscope

/// The main window's smallest size is the sum of its shown columns' narrowest (104631):
/// each shown left column, its divider, and the narrowest detail. The list's widest is far
/// wider (tour finding 82): the detail's narrowest caps it in a smaller window.
@MainActor
struct MainWindowSizeTests {
  @Test func theColumnLimitsAreSane() {
    let split = MainSplitViewController.self
    #expect(split.sidebarMaximum >= 800, "wide enough for every column (finding 82)")
    #expect(split.favouritesMinimum <= split.favouritesWidth)
    #expect(split.favouritesWidth <= split.favouritesMaximum)
    #expect(split.sidebarMinimum <= split.sidebarWidth)
    #expect(split.sidebarWidth <= split.sidebarMaximum)
    #expect(split.detailMinimum > 0)
  }

  /// 104631: the window's smallest width follows the columns shown.
  @Test func theSmallestWidthFollowsTheColumnsShown() {
    let split = MainSplitViewController.self
    let all = split.smallestContentSize(favouritesHidden: false, navigationHidden: false)
    let noFavourites = split.smallestContentSize(favouritesHidden: true, navigationHidden: false)
    let noList = split.smallestContentSize(favouritesHidden: false, navigationHidden: true)
    let neither = split.smallestContentSize(favouritesHidden: true, navigationHidden: true)
    let fav: CGFloat = split.favouritesMinimum + split.dividerWidth
    let list: CGFloat = split.sidebarMinimum + split.dividerWidth
    let detail: CGFloat = split.detailMinimum
    // Compared within a hair: the heading's width makes Favourites' narrowest fractional.
    #expect(abs(all.width - (detail + fav + list)) < 0.001, "all: \(all.width)")
    #expect(abs(noFavourites.width - (detail + list)) < 0.001, "no favourites: \(noFavourites.width)")
    #expect(abs(noList.width - (detail + fav)) < 0.001, "no list: \(noList.width)")
    #expect(neither.width == detail)
    #expect(neither.height == split.minimumContentHeight)
  }

  /// Tour finding 57: Favourites narrows to its heading with room either side, well below
  /// its old 150, before it hides.
  @Test func favouritesNarrowsToItsHeading() {
    let split = MainSplitViewController.self
    #expect(split.favouritesMinimum > 2 * split.favouritesHeadingInset)
    #expect(split.favouritesMinimum < 120)
  }
}
