import AppKit
import Testing

@testable import fx_macroscope

/// The composer field's height (M1, backlog `20261123004528`): whole lines of its text,
/// from one line up to its cap, past which it scrolls.
@MainActor
struct ComposerTextMetricsTests {
  let font = NSFont.systemFont(ofSize: 13)
  var line: CGFloat { ComposerTextMetrics.lineHeight(font) }

  @Test("an empty field is one line tall")
  func emptyIsOneLine() {
    #expect(ComposerTextMetrics.textHeight(of: "", width: 300, font: font) == line)
  }

  @Test("each line break adds a line, a trailing one included")
  func lineBreaksAddLines() {
    let one = ComposerTextMetrics.textHeight(of: "hello", width: 300, font: font)
    let two = ComposerTextMetrics.textHeight(of: "hello\nworld", width: 300, font: font)
    let trailing = ComposerTextMetrics.textHeight(of: "hello\n", width: 300, font: font)
    #expect(one == line)
    #expect(two > one)
    #expect(trailing == two, "the empty line after a trailing newline counts")
  }

  @Test("a long line wraps at the width")
  func longLineWraps() {
    let text = String(repeating: "word ", count: 60)
    #expect(ComposerTextMetrics.textHeight(of: text, width: 120, font: font) > line * 2)
  }

  @Test("the field stops growing at its cap")
  func capped() {
    let text = (1...30).map { "line \($0)" }.joined(separator: "\n")
    let tall = ComposerTextMetrics.textHeight(of: text, width: 300, font: font)
    let field = ComposerTextMetrics.fieldHeight(of: text, width: 300, font: font, maxLines: 10)
    #expect(tall > field)
    #expect(field == line * 10)
    // Under the cap, the field is the text's own height.
    #expect(
      ComposerTextMetrics.fieldHeight(of: "a\nb", width: 300, font: font, maxLines: 10)
        == ComposerTextMetrics.textHeight(of: "a\nb", width: 300, font: font))
  }
}
