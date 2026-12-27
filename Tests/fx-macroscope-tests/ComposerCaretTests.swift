import Testing

@testable import fx_macroscope

/// `ComposerCaret`'s logical-line rule: a newline between the caret and the text's edge
/// means the arrow moves the caret; none means it may walk the history (wrapping, which
/// needs a laid-out field, is `OutsideComposerArrowTests`').
struct ComposerCaretTests {
  @Test(arguments: [
    ("one\ntwo", 0, true), ("one\ntwo", 3, true), ("one\ntwo", 4, false), ("one\ntwo", 7, false),
    ("single line", 5, true), ("", 0, true),
  ])
  func upWalksOnlyFromTheFirstLine(text: String, caret: Int, walks: Bool) {
    #expect(ComposerCaret.isOnEdgeLogicalLine(text, caret: caret, up: true) == walks)
  }

  @Test(arguments: [
    ("one\ntwo", 0, false), ("one\ntwo", 3, false), ("one\ntwo", 4, true), ("one\ntwo", 7, true),
    ("ends in a newline\n", 3, false), ("single line", 5, true),
  ])
  func downWalksOnlyFromTheLastLine(text: String, caret: Int, walks: Bool) {
    #expect(ComposerCaret.isOnEdgeLogicalLine(text, caret: caret, up: false) == walks)
  }

  @Test func aCaretPastEitherEndIsClamped() {
    #expect(ComposerCaret.isOnEdgeLogicalLine("a\nb", caret: 99, up: false))
    #expect(ComposerCaret.isOnEdgeLogicalLine("a\nb", caret: -1, up: true))
  }
}
