import AppKit
import EditorCore
import Foundation
import Testing

@testable import MacsEditor

/// Places (v1.96.0), the Mac's part: where a place lands in the text view. The parsing
/// and the header's position are EditorCore's own, tested in fx-scopekit.
@MainActor
struct EditorPlacesTests {
  // MARK: - In the text view

  @Test func revealSelectsCentresAndFlashes() throws {
    let lines = (1...300).map { "line \($0)" }.joined(separator: "\n")
    let (scroll, textView) = EditorTextBuilder.make()
    scroll.frame = NSRect(x: 0, y: 0, width: 400, height: 200)
    textView.text = lines
    textView.layoutSubtreeIfNeeded()
    let controller = EditorTextController()
    controller.attachForTests(textView)
    #expect(controller.reveal(EditorPlace(line: 150, column: 3)))
    let line150 = (lines as NSString).range(of: "line 150\n")
    #expect(textView.textSelection == NSRange(location: line150.location + 2, length: 0))
    #expect(textView.isFlashing)
    let visible = scroll.contentView.documentVisibleRect
    #expect(visible.minY > 1000, "scrolled down to it: \(visible)")
    #expect(controller.caret.position?.line == 150)
    #expect(controller.caret.position?.column == 3)
  }
}
