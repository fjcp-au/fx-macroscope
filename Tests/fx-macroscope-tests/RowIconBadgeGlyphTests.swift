import AppKit
import MacsShared
import MacsSharedCore
import Testing

/// Every state badge on the Mac shows its glyph (backlog 023241): a disc badge has its symbol
/// cut out of it, and the unsandboxed shell's yellow triangle (091434) has its "!", so neither is
/// a blank silhouette.
@MainActor
struct RowIconBadgeGlyphTests {
  /// The icon's side, in points, and the screen's scale: big enough that a glyph is many pixels.
  private let side = 48.0
  private let scale: CGFloat = 2

  /// The looks whose badge holds a glyph inside its outline: the disc badges and the triangle.
  /// The triangle is the one bare badge with a knocked-out glyph; the other bare badges (the
  /// hand, the lock, the moon) are their symbol's silhouette, with no inside.
  private var glyphLooks: [(String, RowIconLook)] {
    let states = AgentStatus.allCases.map { ("agent \($0)", $0.look()) }
      + WorkerStatus.allCases.map { ("worker \($0)", $0.look) }
    let discs = states.filter { $0.1.badge?.style == .disc }
    let triangle = ("unsandboxed shell", WorkerStatus.idle.look.unsandboxed())
    return discs + [triangle]
  }

  @Test func theLooksIncludeDiscsAndTheTriangle() {
    let badges = glyphLooks.compactMap { $0.1.badge }
    #expect(badges.contains { $0.style == .disc })
    #expect(
      badges.contains { $0.style == .bare && $0.symbol == "exclamationmark.triangle.fill" })
  }

  @Test func everyDiscAndTriangleBadgeShowsItsGlyph() throws {
    for (name, look) in glyphLooks {
      let image = try #require(badgeImage(look), "\(name): no badge bitmap")
      let pixels = try #require(Alpha(image), "\(name): unreadable bitmap")
      let box = try #require(pixels.opaqueBounds(), "\(name): the badge is empty")
      let holes = pixels.holeShare(inCentreOf: box)
      #expect(holes > 0.03, "\(name): no glyph in the badge (\(holes) of its centre is clear)")
    }
  }

  /// The hole count is zero for a blank mark, so the glyph check can't pass on an outline alone:
  /// a filled triangle, apex up, and a filled disc, with nothing cut out of either.
  @Test func aBlankTriangleOrDiscHasNoHoles() throws {
    let blanks: [(String, (CGContext, CGRect) -> Void)] = [
      (
        "triangle",
        { ctx, r in
          ctx.move(to: CGPoint(x: r.minX, y: r.minY))
          ctx.addLine(to: CGPoint(x: r.maxX, y: r.minY))
          ctx.addLine(to: CGPoint(x: r.midX, y: r.maxY))
          ctx.closePath()
          ctx.fillPath()
        }
      ),
      ("disc", { ctx, r in ctx.fillEllipse(in: r) }),
    ]
    for (name, fill) in blanks {
      let image = try #require(Self.blank(fill), "\(name): no bitmap")
      let pixels = try #require(Alpha(image), "\(name): unreadable bitmap")
      let box = try #require(pixels.opaqueBounds(), "\(name): empty")
      #expect(pixels.holeShare(inCentreOf: box) == 0, "\(name): a blank mark has holes")
    }
  }

  /// A 96-pixel bitmap with `fill` drawn in black inside an 8-pixel margin.
  private static func blank(_ fill: (CGContext, CGRect) -> Void) -> CGImage? {
    let side = 96
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
      let ctx = CGContext(
        data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }
    ctx.setFillColor(CGColor(gray: 0, alpha: 1))
    fill(ctx, CGRect(x: 8, y: 8, width: side - 16, height: side - 16))
    return ctx.makeImage()
  }

  @Test func everyBareBadgeIsDrawn() throws {
    let states = AgentStatus.allCases.map { ("agent \($0)", $0.look()) }
      + WorkerStatus.allCases.map { ("worker \($0)", $0.look) }
    for (name, look) in states where look.badge?.style == .bare {
      let image = try #require(badgeImage(look), "\(name): no badge bitmap")
      let pixels = try #require(Alpha(image), "\(name): unreadable bitmap")
      #expect(pixels.opaqueBounds() != nil, "\(name): the badge is empty")
    }
  }

  /// The badge's bitmap, as the row draws it.
  private func badgeImage(_ look: RowIconLook) -> CGImage? {
    let layer = RowIconLayer()
    layer.bounds = CGRect(x: 0, y: 0, width: side, height: side)
    layer.contentsScale = scale
    layer.look = look
    layer.layoutIfNeeded()
    guard let contents = layer.badgeLayer.contents else { return nil }
    return (contents as! CGImage)
  }
}

/// A bitmap's alpha channel, row by row.
private struct Alpha {
  let width: Int
  let height: Int
  let values: [UInt8]

  init?(_ image: CGImage) {
    let width = image.width
    let height = image.height
    self.width = width
    self.height = height
    guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB) else {
      return nil
    }
    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
      guard
        let ctx = CGContext(
          data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
          bytesPerRow: width * 4, space: space,
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
      else { return false }
      ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
      return true
    }
    guard drawn else { return nil }
    values = stride(from: 3, to: bytes.count, by: 4).map { bytes[$0] }
  }

  func alpha(_ x: Int, _ y: Int) -> UInt8 { values[y * width + x] }

  /// The smallest box holding every pixel more than half opaque, or nil when there is none.
  func opaqueBounds() -> (minX: Int, minY: Int, maxX: Int, maxY: Int)? {
    var box: (minX: Int, minY: Int, maxX: Int, maxY: Int)?
    for y in 0..<height {
      for x in 0..<width where alpha(x, y) > 127 {
        if let b = box {
          box = (min(b.minX, x), min(b.minY, y), max(b.maxX, x), max(b.maxY, y))
        } else {
          box = (x, y, x, y)
        }
      }
    }
    return box
  }

  /// The share of the pixels in the middle half of `box` (each way) that are holes: less than
  /// half opaque, with a more than half opaque pixel to their left and to their right on the
  /// same row, inside the box. That is a glyph cut out of a filled mark, and zero for a blank
  /// one of any outline: the clear corners beside a triangle's slanted sides have nothing
  /// opaque on their outer side, so they don't count.
  func holeShare(inCentreOf box: (minX: Int, minY: Int, maxX: Int, maxY: Int)) -> Double {
    let w = box.maxX - box.minX + 1
    let h = box.maxY - box.minY + 1
    let xs = (box.minX + w / 4)..<(box.maxX + 1 - w / 4)
    let ys = (box.minY + h / 4)..<(box.maxY + 1 - h / 4)
    guard !xs.isEmpty, !ys.isEmpty else { return 0 }
    var clear = 0
    for y in ys {
      let opaque = (box.minX...box.maxX).filter { alpha($0, y) > 127 }
      guard let left = opaque.first, let right = opaque.last else { continue }
      for x in xs where x > left && x < right && alpha(x, y) < 128 { clear += 1 }
    }
    return Double(clear) / Double(xs.count * ys.count)
  }
}
