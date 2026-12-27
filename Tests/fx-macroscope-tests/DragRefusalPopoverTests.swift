import AppKit
import Testing

@testable import fx_macroscope

/// 103108: the drag-refusal bubble showed only its arrow, because its content view had a
/// zero size. The content now has a real size and holds the words.
@MainActor
@Suite struct DragRefusalPopoverTests {
  private static let text =
    "\u{201C}notes.md\u{201D} is open in a viewer or editor, which would lose it. Close it first."

  @Test func theContentHasASizeAndHoldsTheWords() throws {
    let content = ListNavigatorController.dragRefusalContent(Self.text)
    let view = content.view
    #expect(view.frame.width > 24)
    #expect(view.frame.height > 20)
    #expect(content.preferredContentSize == view.frame.size)
    let label = try #require(view.subviews.first as? NSTextField)
    #expect(label.stringValue == Self.text)
    #expect(label.frame.width > 0)
    #expect(label.frame.height > 0)
  }

  @Test func aLongerTextIsTallerNotWider() {
    let short = ListNavigatorController.dragRefusalContent("Close it first.").view.frame
    let long = ListNavigatorController.dragRefusalContent(
      String(repeating: "Close it first. ", count: 12)
    ).view.frame
    #expect(long.height > short.height)
    #expect(long.width <= 260 + 24)
  }
}
