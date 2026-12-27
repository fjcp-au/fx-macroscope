import Foundation
import Testing

@testable import fx_macroscope

/// The right column's width (backlog `20261121041238`): within its minimum and what the
/// main column leaves it, hidden when the window is too narrow.
@MainActor
struct SideColumnLayoutTests {
  /// What the main column keeps: a file session's two sides at their least, and a divider.
  private let main = 2 * FileSessionLayout.minimumWidth + SideColumnLayout.divider

  @Test func theKeptWidthStandsWhenItFits() {
    #expect(SideColumnLayout.width(stored: 380, in: 1200) == 380)
  }

  @Test func theMainColumnKeepsItsLeast() {
    let total: CGFloat = 1200
    #expect(SideColumnLayout.width(stored: 1000, in: total) == total - SideColumnLayout.divider - main)
  }

  @Test func theColumnKeepsItsOwnLeast() {
    #expect(SideColumnLayout.width(stored: 100, in: 1200) == SideColumnLayout.minimumWidth)
  }

  @Test func tooNarrowAWindowHidesTheColumn() {
    let least = main + SideColumnLayout.divider + SideColumnLayout.minimumWidth
    #expect(SideColumnLayout.width(stored: 380, in: least - 1) == nil)
    #expect(SideColumnLayout.width(stored: 380, in: least) == SideColumnLayout.minimumWidth)
  }

  @Test func aDragSetsTheWidthFromTheRightEdge() {
    let total: CGFloat = 1200
    let x = total - 400 - SideColumnLayout.divider / 2
    #expect(SideColumnLayout.width(dragTo: x, in: total) == 400)
    #expect(SideColumnLayout.width(dragTo: total, in: total) == SideColumnLayout.minimumWidth)
    #expect(SideColumnLayout.width(dragTo: 0, in: total) == total - SideColumnLayout.divider - main)
  }

  @Test func theWidthIsKeptInTheDefaults() throws {
    let defaults = try #require(UserDefaults(suiteName: "SideColumnLayoutTests-\(UUID())"))
    #expect(SideColumnLayout.storedWidth(defaults) == SideColumnLayout.defaultWidth)
    SideColumnLayout.store(512, in: defaults)
    #expect(SideColumnLayout.storedWidth(defaults) == 512)
  }
}
