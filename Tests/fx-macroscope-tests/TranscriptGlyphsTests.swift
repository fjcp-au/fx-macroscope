import AppKit
import Testing

@testable import fx_macroscope

/// The drawn icons and marks (`TranscriptGlyph`, item 020349): each rendered at 2x, its probe
/// pixels (a disc's middle, a stroke's middle, an empty corner) checked against the mockup's
/// colours (`docs/designs/mockups/2026-12-22-113518-transcript-mockup.svg` in fx-agents-arch).
@MainActor
struct TranscriptGlyphsTests {
  /// One glyph drawn at 2x into a 28 × 28 sRGB bitmap, y down, as a row draws it.
  @MainActor
  struct Drawn {
    let context: CGContext

    init(_ glyph: TranscriptGlyph, color: NSColor = StaticTranscriptStyle.tagInk) throws {
      // One #require at a time: a #require inside another expands recursively.
      let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
      context = try #require(
        CGContext(
          data: nil, width: 28, height: 28, bitsPerComponent: 8, bytesPerRow: 28 * 4,
          space: space,
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
      context.translateBy(x: 0, y: 28)
      context.scaleBy(x: 2, y: -2)
      NSGraphicsContext.saveGraphicsState()
      NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
      glyph.draw(in: CGRect(x: 0, y: 0, width: 14, height: 14), color: color)
      NSGraphicsContext.restoreGraphicsState()
    }

    /// The pixel under the glyph's point (`x`, `y`) in the mockup's 14-point box, as
    /// red, green, blue (unpremultiplied) and alpha, 0 to 255.
    func pixel(_ x: CGFloat, _ y: CGFloat) -> [Int] {
      let bytes = context.data!.assumingMemoryBound(to: UInt8.self)
      let offset = Int(y * 2) * 28 * 4 + Int(x * 2) * 4
      let alpha = Int(bytes[offset + 3])
      guard alpha > 0 else { return [0, 0, 0, 0] }
      return (0..<3).map { Int((Double(bytes[offset + $0]) * 255 / Double(alpha)).rounded()) } + [alpha]
    }
  }

  /// `hex` as red, green, blue, opaque.
  private func rgb(_ hex: Int) -> [Int] { [(hex >> 16) & 0xFF, (hex >> 8) & 0xFF, hex & 0xFF, 255] }

  /// Whether `got` is `want` within 3 per channel.
  private func near(_ got: [Int], _ want: [Int]) -> Bool {
    zip(got, want).allSatisfy { abs($0 - $1) <= 3 }
  }

  private let clear = [0, 0, 0, 0]

  @Test func theTickIsAGreenDiscWithADarkTick() throws {
    let drawn = try Drawn(.markOK)
    #expect(near(drawn.pixel(2, 7), rgb(0x30D158)), "the disc: \(drawn.pixel(2, 7))")
    #expect(near(drawn.pixel(8.05, 7.15), rgb(0x1C1C1E)), "the tick: \(drawn.pixel(8.05, 7.15))")
    #expect(drawn.pixel(0.5, 0.5) == clear, "a corner stays empty")
  }

  @Test func theCrossIsADeepRedDiscWithAWhiteRingAndCross() throws {
    let drawn = try Drawn(.markFailed)
    #expect(near(drawn.pixel(7, 3), rgb(0xC00018)), "the disc: \(drawn.pixel(7, 3))")
    #expect(near(drawn.pixel(7, 7), rgb(0xFFFFFF)), "the cross: \(drawn.pixel(7, 7))")
    #expect(near(drawn.pixel(7, 0.6), rgb(0xFFFFFF)), "the ring: \(drawn.pixel(7, 0.6))")
    #expect(drawn.pixel(0.5, 0.5) == clear, "a corner stays empty")
  }

  @Test func theWaitingMarkIsAYellowDisc() throws {
    let drawn = try Drawn(.markWaiting)
    #expect(near(drawn.pixel(2.5, 7), rgb(0xFFD60A)), "the disc: \(drawn.pixel(2.5, 7))")
    #expect(drawn.pixel(0.5, 0.5) == clear, "a corner stays empty")
  }

  @Test func theDeniedMarkIsAHollowGreyCircleWithASlash() throws {
    let drawn = try Drawn(.markDenied)
    #expect(near(drawn.pixel(7, 0.8), rgb(0xC8C8C8)), "the circle: \(drawn.pixel(7, 0.8))")
    #expect(near(drawn.pixel(7, 7), rgb(0xC8C8C8)), "the slash: \(drawn.pixel(7, 7))")
    #expect(drawn.pixel(4, 10) == clear, "no fill: \(drawn.pixel(4, 10))")
  }

  @Test func anIconIsAnOutlineInTheColourGiven() throws {
    let drawn = try Drawn(.info, color: StaticTranscriptStyle.hex(0xFF0000))
    #expect(near(drawn.pixel(7, 1), rgb(0xFF0000)), "the ring's top: \(drawn.pixel(7, 1))")
    #expect(drawn.pixel(10, 7) == clear, "no fill: \(drawn.pixel(10, 7))")
  }

  @Test func theToolIconDrawsInsideItsBoxInTheColourGiven() throws {
    let drawn = try Drawn(.tool, color: StaticTranscriptStyle.hex(0xFF0000))
    let steps = Array(stride(from: 0.5, to: 14, by: 0.5))
    let inked = steps.contains { x in steps.contains { y in drawn.pixel(x, y)[3] > 0 } }
    #expect(inked, "the symbol draws something")
    let reddish = steps.contains { x in
      steps.contains { y in
        let p = drawn.pixel(x, y)
        return p[3] > 200 && p[0] > 200 && p[1] < 60
      }
    }
    #expect(reddish, "in the colour given")
  }

  @Test func theBadgeIsAYellowTriangle() throws {
    let drawn = try Drawn(.badgeUnsandboxed)
    #expect(near(drawn.pixel(2.7, 7.2), rgb(0xFFD60A)), "the triangle: \(drawn.pixel(2.7, 7.2))")
    #expect(drawn.pixel(12, 2) == clear, "outside it stays empty")
  }

  @Test func theSpinnerTurnsAnEighthAStep() throws {
    let still = try Drawn(.spinner(step: 0))
    #expect(near(still.pixel(7, 2), rgb(0xC8C8C8)), "step 0: the bright spoke is at the top")
    let turned = try Drawn(.spinner(step: 2))
    #expect(near(turned.pixel(12, 7), rgb(0xC8C8C8)), "step 2: the bright spoke is at the right")
    #expect(turned.pixel(7, 2)[3] < 255, "step 2: the top spoke is fainter")
  }

  @Test func everyToolGetsTheOneToolIcon() {
    for name in [
      "run-shell", "swift-test", "edit-file", "read-file", "read-binary", "ask-human", "git-commit",
      "mail-send", "something-unknown",
    ] {
      #expect(TranscriptGlyph.icon(forTool: name) == .tool, "\(name)")
    }
  }
}
