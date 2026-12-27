import SwiftUI
import Testing

@testable import fx_macroscope

/// The sharing icon is bright while shared, as the column headings are, with no chip behind
/// it (tour finding 59; the selected tab's grey chip from backlog `20261127133506` until then).
@MainActor
@Suite("Sharing icon")
struct SharingChipTests {
  @Test func aSharedWindowsIconIsBright() {
    #expect(NavbarView.shareIconColor(shared: true) == NavbarView.sharedIconColor)
    #expect(NavbarView.shareIconColor(shared: true) != Color.secondary)
  }

  @Test func anUnsharedWindowsIconIsSecondary() {
    #expect(NavbarView.shareIconColor(shared: false) == Color.secondary)
  }
}
