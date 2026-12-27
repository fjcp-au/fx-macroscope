import AppKit
import Testing

@testable import fx_macroscope

/// The tab bar drawn (the Finder tabs design, step 3), in dark mode, where the look is
/// tuned: bitmaps at 2x, so a hairline is whole pixels.
@MainActor
@Suite("Tab bar painting")
struct TabBarPainterTests {
  /// Four tabs of 96 points in a 400-point bar: the track runs 8 to 392, the edges are at
  /// 104, 200 and 296.
  private static let size = NSSize(width: 400, height: ColumnHeaderLook.height)

  /// `draw` into a 2x bitmap `size` big, in dark mode.
  static func render(_ size: NSSize, _ draw: () -> Void) throws -> NSBitmapImageRep {
    let rep = try #require(
      NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Int(size.width) * 2, pixelsHigh: Int(size.height) * 2,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
    rep.size = size
    let dark = try #require(NSAppearance(named: .darkAqua))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    dark.performAsCurrentDrawingAppearance { draw() }
    NSGraphicsContext.restoreGraphicsState()
    return rep
  }

  /// The brightness at `point`, in points from the bottom left.
  static func brightness(_ rep: NSBitmapImageRep, at point: CGPoint) -> CGFloat {
    let x = Int(point.x * 2)
    let y = Int((rep.size.height - point.y) * 2)
    return rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB)?.brightnessComponent ?? -1
  }

  /// The bar's opaque fill, then `geometry` painted on it.
  private static func paint(_ geometry: TabBarGeometry) throws -> NSBitmapImageRep {
    try render(size) {
      NSColor.windowBackgroundColor.setFill()
      NSRect(origin: .zero, size: size).fill()
      TabBarPainter.paint(geometry)
    }
  }

  private static func at(_ x: CGFloat) -> CGPoint { CGPoint(x: x, y: size.height / 2) }

  @Test func theFrontTabIsLighterThanATabBehind() throws {
    let rep = try Self.paint(TabBarGeometry(bounds: CGRect(origin: .zero, size: Self.size), count: 4, front: 0))
    let front = Self.brightness(rep, at: Self.at(20))
    let behind = Self.brightness(rep, at: Self.at(150))
    #expect(front > behind + 0.05, "front \(front), behind \(behind)")
  }

  @Test func aHairlineShowsBetweenTwoTabsBehindButNoneBesideTheFront() throws {
    let rep = try Self.paint(TabBarGeometry(bounds: CGRect(origin: .zero, size: Self.size), count: 4, front: 0))
    let track = Self.brightness(rep, at: Self.at(150))
    let between = Self.brightness(rep, at: Self.at(200))
    let besideFront = Self.brightness(rep, at: Self.at(104))
    #expect(between > track + 0.02, "the hairline between two tabs behind: \(between) on \(track)")
    #expect(Self.brightness(rep, at: Self.at(296)) > track + 0.02, "and the next")
    #expect(besideFront <= track + 0.005, "no hairline beside the front: \(besideFront) on \(track)")
  }

  @Test func aHoveredTabBehindIsFilledFaintly() throws {
    let rep = try Self.paint(
      TabBarGeometry(bounds: CGRect(origin: .zero, size: Self.size), count: 4, front: 0, hovered: 2))
    let front = Self.brightness(rep, at: Self.at(20))
    let hovered = Self.brightness(rep, at: Self.at(250))
    let behind = Self.brightness(rep, at: Self.at(150))
    #expect(hovered > behind + 0.01, "hovered \(hovered), behind \(behind)")
    #expect(hovered < front, "fainter than the front")
  }

  @Test func nothingIsPaintedPastTheTrack() throws {
    let bar = TabBarGeometry(bounds: CGRect(origin: .zero, size: Self.size), count: 4, front: 3)
    let rep = try Self.render(Self.size) { TabBarPainter.paint(bar) }
    for x in [2, 398] as [CGFloat] {
      #expect((rep.colorAt(x: Int(x * 2), y: Int(Self.size.height))?.alphaComponent ?? 1) == 0, "nothing at \(x)")
    }
    #expect((rep.colorAt(x: 2 * 200, y: 1)?.alphaComponent ?? 1) == 0, "nothing above the track")
  }

  @Test func theTrackAndTheFrontAreCapsules() {
    #expect(TabBarLook.capsuleRadius(CGRect(x: 0, y: 0, width: 384, height: 22)) == 11)
    #expect(TabBarLook.capsuleRadius(CGRect(x: 0, y: 0, width: 92, height: 18)) == 9, "concentric, 2 points in")
    #expect(TabBarLook.capsuleRadius(CGRect(x: 0, y: 0, width: 6, height: 18)) == 3, "a sliver, never past its width")
  }
}
