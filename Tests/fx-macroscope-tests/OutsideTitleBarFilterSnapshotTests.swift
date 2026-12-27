import AppKit
import Foundation
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// The title bar's Back and Forward and the filter beside it (item 040408), drawn in a real
/// window, light and dark, and saved as `docs/screenshots/title-bar-filter/`: the title bar's
/// strip of the whole window. Since 160821 both are AppKit's own controls, on the toolbar's
/// surrounds.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideTitleBarFilterSnapshotTests {
  static let directory = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("docs/screenshots/title-bar-filter")

  /// Item 040408: the filter is as high as Back and Forward.
  @Test func theFilterIsAsHighAsBackAndForward() throws {
    let (scratch, window, root) = try OutsideFavouritesEdgeTests.makeWindow()
    defer {
      window.close()
      OutsideFavouritesEdgeTests.settle(0.1)
      _ = scratch
    }
    let buttons = try #require(OutsideTitleBarBandTests.historyButtons(in: window), "no Back and Forward")
    let control = try #require(root.toolbar.filterControl)
    let filter = control.convert(control.bounds, to: nil)
    #expect(
      abs(filter.height - buttons.back.height) <= 1,
      "filter \(filter.height) vs Back \(buttons.back.height)")
    #expect(abs(filter.midY - buttons.back.midY) <= 1, "filter and Back on one line")
  }

  @Test func theTitleBarIsDrawnForReview() throws {
    try FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
    for (name, appearance) in OutsideTitleBarBandTests.modes {
      let (scratch, window, _) = try OutsideFavouritesEdgeTests.makeWindow()
      defer {
        window.close()
        OutsideFavouritesEdgeTests.settle(0.1)
        _ = scratch
      }
      window.appearance = NSAppearance(named: appearance)
      OutsideFavouritesEdgeTests.settle(0.5)
      let shot = try OutsideTitleBarBandTests.capture(window)
      let strip = try #require(Self.titleBar(of: shot, window: window))
      let png = try #require(strip.representation(using: .png, properties: [:]))
      try png.write(to: Self.directory.appendingPathComponent("\(name).png"))
      #expect(png.count > 1000)
    }
  }

  /// The title bar's strip of `shot`, the whole window drawn: from the window's top to a
  /// little below the title bar's line.
  static func titleBar(of shot: NSBitmapImageRep, window: NSWindow) -> NSBitmapImageRep? {
    let scale = CGFloat(shot.pixelsWide) / window.frame.width
    let height = Int(((window.frame.height - window.contentLayoutRect.maxY) + 4) * scale)
    let rect = CGRect(x: 0, y: 0, width: shot.pixelsWide, height: min(height, shot.pixelsHigh))
    return shot.cgImage?.cropping(to: rect).map(NSBitmapImageRep.init(cgImage:))
  }
}
