import AppKit
import Foundation
import ShellMarks
import ShellMarksSwiftTerm
import SwiftTerm
import Testing

@testable import MacsTerminal

/// The two margin tests that need AppKit, so they stay with the drawing (the marks and
/// the row tagging are tested in fx-scopekit).
@MainActor
struct ShellMarginViewTests {
  @Test func theSymbolsAreTemplateImages() {
    let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
    for name in ["sparkles", "exclamationmark.triangle", "arrow.turn.down.right"] {
      #expect(ShellMarginView.symbolImage(name, font: font, color: .tertiaryLabelColor) != nil)
    }
  }

  /// The three visible gaps of a one-character mark (`$`), by the fonts, at several sizes:
  /// the pane's edge to the glyph, the glyph to the hairline, the hairline to the text.
  @Test func theThreeVisibleGapsLookEqualAtEveryFontSize() throws {
    for size in [9.0, 11, 13, 16, 24] {
      let terminalView = TerminalView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
      terminalView.font = NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
      let margin = ShellMarginView(terminalView: terminalView, kinds: nil)
      let font = ShellMarginView.markerFont(for: terminalView)
      let glyph = ("$" as NSString).size(withAttributes: [.font: font]).width
      let inset = (margin.columnWidth - glyph) / 2
      let edgeToGlyph = ShellMarginView.gap + inset
      let glyphToHairline = margin.hairlineX - (ShellMarginView.gap + inset + glyph)
      let hairlineToText =
        margin.frame.width - (margin.hairlineX + ShellMarginView.hairlineLayoutWidth)
      #expect(abs(edgeToGlyph - glyphToHairline) < 1, "size \(size)")
      #expect(abs(edgeToGlyph - hairlineToText) < 1, "size \(size)")
    }
  }

  /// Rendered offscreen: the margin's background shows the same gap from the edge to the
  /// glyph's column, from the column to the hairline, and from the hairline to the
  /// terminal (the margin's own width).
  @Test func theThreeGapsAreEqual() throws {
    let terminalView = TerminalView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
    let emulator = try #require(terminalView.reflectedTerminal)
    let kinds = ShellRowKinds.attach(to: emulator)
    emulator.feed(text: "\u{1B}]7717;kind=command;origin=agent\u{07}" + "echo\r\n")
    kinds.sync()
    let margin = ShellMarginView(terminalView: terminalView, kinds: kinds)
    let gap = ShellMarginView.gap
    margin.frame = NSRect(x: 0, y: 0, width: margin.frame.width, height: 200)
    // The column is the width of the widest mark; the hairline sits one gap after it,
    // and the terminal one `textGap` after the hairline.
    let column = margin.columnWidth
    #expect(column > 0)
    #expect(
      margin.frame.width
        == gap * 2 + column + ShellMarginView.hairlineLayoutWidth + margin.textGap)
    let rep = try #require(margin.bitmapImageRepForCachingDisplay(in: margin.bounds))
    margin.cacheDisplay(in: margin.bounds, to: rep)
    let scale = CGFloat(rep.pixelsWide) / margin.bounds.width
    // The first column of pixels (any row) differing from the background is the glyph's
    // left ink; the hairline is the one at `2 * gap + column`.
    func inked(_ x: Int) -> Bool {
      (0..<rep.pixelsHigh).contains { y in
        (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0
          && rep.colorAt(x: x, y: y) != rep.colorAt(x: 0, y: rep.pixelsHigh - 1)
      }
    }
    if let path = ProcessInfo.processInfo.environment["FX_MACROSCOPE_MARGIN_PNG"],
      let png = rep.representation(using: .png, properties: [:])
    {
      try png.write(to: URL(fileURLWithPath: path))
    }
    let hairlineX = Int((gap * 2 + column) * scale)
    #expect(inked(hairlineX))
    #expect(!inked(hairlineX - 1))
    #expect(!inked(hairlineX + Int(2 * scale)))
    #expect(!inked(Int(scale * (gap - 1))))
  }
}
