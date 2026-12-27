import AppKit
import MacsShared
import SwiftUI
import Testing

@testable import fx_macroscope

/// A row's icon: a symbol, or the macrospace's drawn cubes (the chunkier icons design).
@MainActor
struct ListIconTests {
  @Test func aSymbolIsSFSymbolsOwn() {
    let image = ListIcon.symbol("folder").image(side: 16)
    #expect(image != nil)
    #expect(image?.isTemplate == true)
  }

  @Test func theMacrospaceIsDrawnAtTheSideAsked() {
    for style in [MacrospaceIcon.Style.fill, .outline] {
      let image = ListIcon.macrospace(style).image(side: 14)
      #expect(image?.isTemplate == true, "tinted as a symbol is")
      #expect(image?.size == NSSize(width: 14, height: 14))
    }
    #expect(ListIcon.macrospace(.fill) != .macrospace(.outline))
  }

  /// The sidebar's macrospace icon follows System Settings › Sidebar icon size.
  @Test func theSidebarIconGrowsWithTheRows() {
    #expect(SidebarIcon.side(.small) < SidebarIcon.side(.medium))
    #expect(SidebarIcon.side(.medium) < SidebarIcon.side(.large))
  }
}
