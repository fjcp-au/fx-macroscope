import Foundation
import SwiftUI
import Testing

@testable import fx_macroscope

/// A row's slots at each Sidebar icon size the column follows (macs-12, spec 044935).
/// Moved from `NavbarIndentTests` when the old sidebar view's metrics went (macs-17).
@MainActor
struct RowSlotTests {
  static let sizes: [SidebarRowSize] = [.small, .medium, .large]

  @Test func theStateIconGrowsWithTheRow() {
    #expect(RowSlot.stateFrame(.small) == 16)
    #expect(RowSlot.stateFrame(.medium) == 18)
    #expect(RowSlot.stateFrame(.large) == 20)
    #expect(RowSlot.state.width(.large) == 20)
    #expect(RowSlot.state.width == 16)
    // The other slots keep one width.
    #expect(RowSlot.mail.width(.large) == RowSlot.mail.width)
  }

  /// The working cog is 14 / 16 / 18, and the transcript's is the rows' at each size
  /// (item 131522); the transcript's default is the medium size's.
  @Test func theTranscriptsCogIsTheRowsCogAtEachSize() {
    #expect(Self.sizes.map(RowSlot.cog) == [14, 16, 18])
    #expect(StaticWorkingRow.mediumCogSide == RowSlot.cog(.medium))
    for size in Self.sizes {
      let row = StaticMarkdownRows.working(
        working: true, dotTimes: [], banked: 0, rate: nil, cogSide: RowSlot.cog(size))
      _ = row.layout(forWidth: 640)
      #expect(row.subviews.first?.frame.width == RowSlot.cog(size), "\(size)")
    }
  }
}
