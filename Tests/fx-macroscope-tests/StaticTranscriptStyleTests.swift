import AppKit
import Testing

@testable import fx_macroscope

/// 020349: the colours drawn straight on the column follow the appearance:
/// the mockup's values in dark mode, the system's own in light mode.
@MainActor
@Suite("Static transcript style")
struct StaticTranscriptStyleTests {
  private typealias S = StaticTranscriptStyle

  /// `color` resolved under `name`, as sRGB components.
  private func resolved(_ color: NSColor, under name: NSAppearance.Name) -> [CGFloat] {
    var parts: [CGFloat] = []
    let appearance = NSAppearance(named: name) ?? NSAppearance.currentDrawing()
    appearance.performAsCurrentDrawingAppearance {
      let rgb = color.usingColorSpace(.sRGB) ?? color
      parts = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent, rgb.alphaComponent]
    }
    return parts
  }

  private func matches(_ a: [CGFloat], _ b: [CGFloat]) -> Bool {
    a.count == b.count && zip(a, b).allSatisfy { abs($0 - $1) < 0.004 }
  }

  @Test func darkModeHasTheMockupsValues() {
    let cases: [(NSColor, NSColor)] = [
      (S.columnFill, S.hex(0x1E1E1E)),
      (S.onBackgroundPrimary, S.hex(0xFFFFFF)),
      (S.onBackgroundSecondary, S.hex(0xA0A0A0)),
      (S.backgroundRule, S.hex(0xFFFFFF, alpha: 0.15)),
    ]
    for (index, (color, want)) in cases.enumerated() {
      let got = resolved(color, under: .darkAqua)
      let expected = resolved(want, under: .darkAqua)
      #expect(matches(got, expected), "case \(index): \(got) is not \(expected)")
    }
  }

  @Test func lightModeHasTheSystemsValues() {
    let cases: [(NSColor, NSColor)] = [
      (S.columnFill, .windowBackgroundColor),
      (S.onBackgroundPrimary, .labelColor),
      (S.onBackgroundSecondary, .secondaryLabelColor),
      (S.backgroundRule, S.hex(0x000000, alpha: 0.15)),
    ]
    for (index, (color, want)) in cases.enumerated() {
      let got = resolved(color, under: .aqua)
      let expected = resolved(want, under: .aqua)
      #expect(matches(got, expected), "case \(index): \(got) is not \(expected)")
    }
  }
}
