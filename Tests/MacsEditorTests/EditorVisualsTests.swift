import AppKit
import EditorCore
import Foundation
import MicroProtocol
import Testing

@testable import MacsEditor

/// The visualisation (v1.97.0), the Mac's part: what the text view does with what
/// `EditorVisuals` (EditorCore) finds in a text, and that lines never wrap.
@MainActor
struct EditorVisualsTests {
  // MARK: - The text view

  private func textView(_ text: String, width: CGFloat = 400) -> (EditorTextView, NSScrollView, EditorTextComponent.Coordinator, EditorDocument) {
    let document = EditorDocument(prefix: "t")
    document.send = { _ in }
    let json = try! JSONSerialization.data(withJSONObject: [
      "type": "editor-content", "rev": 1, "path": "a.txt", "media_type": "text/plain",
      "size": text.utf8.count, "sha256": "s", "modified": "m", "chunk": 0, "chunks": 1,
      "data": text,
    ])
    for line in [
      #"{"type":"editor-state","state":"ok","rev":1,"saved_rev":1}"#,
      #"{"type":"editor-role","role":"writer"}"#, String(decoding: json, as: UTF8.self),
    ] {
      document.take(EditorEvent(line: line)!)
    }
    let (scroll, textView) = EditorTextBuilder.make()
    scroll.frame = NSRect(x: 0, y: 0, width: width, height: 200)
    let coordinator = EditorTextComponent.Coordinator(document: document)
    coordinator.attach(textView)
    textView.setEditable(true)
    textView.textLayoutManager.ensureLayout(for: textView.textLayoutManager.documentRange)
    scroll.layoutSubtreeIfNeeded()
    return (textView, scroll, coordinator, document)
  }

  private func style(_ textView: EditorTextView, at offset: Int) -> NSParagraphStyle? {
    let storage = (textView.textContentManager as? NSTextContentStorage)?.textStorage
    return storage?.attribute(.paragraphStyle, at: offset, effectiveRange: nil) as? NSParagraphStyle
  }

  @Test func tabsStopEveryFourColumns() {
    let (textView, _, _, _) = textView("\tx\n")
    let paragraph = style(textView, at: 0)
    #expect(paragraph?.tabStops.isEmpty == true)
    #expect(paragraph?.defaultTabInterval == EditorTextBuilder.columnWidth * 4)
    #expect(textView.defaultParagraphStyle.defaultTabInterval == EditorTextBuilder.columnWidth * 4)
  }

  // MARK: - Line height

  @Test func everyLineCarriesTheEditorsLineHeightMultiple() {
    let (textView, _, _, _) = textView("top\n        deep\nend")
    #expect(EditorTextBuilder.lineHeightMultiple > 1, "a little more than the font's own")
    #expect(EditorTextBuilder.lineHeightMultiple <= 1.5, "a modest increase")
    #expect(textView.defaultParagraphStyle.lineHeightMultiple == EditorTextBuilder.lineHeightMultiple)
    for offset in [0, 4, 17] {
      #expect(style(textView, at: offset)?.lineHeightMultiple == EditorTextBuilder.lineHeightMultiple)
    }
  }

  @Test func theLaidOutLinesAreTallerAndStackWithoutGaps() {
    let (textView, _, _, _) = textView("one\ntwo\nthree\n")
    let natural = EditorTextBuilder.font.ascender - EditorTextBuilder.font.descender
    var frames: [CGRect] = []
    textView.textLayoutManager.enumerateTextLayoutFragments(
      from: textView.textLayoutManager.documentRange.location, options: []
    ) { fragment in
      frames.append(fragment.layoutFragmentFrame)
      return true
    }
    #expect(frames.count >= 3)
    for frame in frames.prefix(3) {
      #expect(frame.height > natural * 1.1, "taller than the font's natural line")
    }
    // The line numbers and the caret are placed from these frames, so lines that stack
    // exactly keep them level with their text.
    #expect(abs(frames[1].minY - frames[0].maxY) < 0.5)
    #expect(abs(frames[2].minY - frames[1].maxY) < 0.5)
  }

  @Test func theEndingsAreCountedAndTheHeaderTold() {
    let (textView, _, _, _) = textView("a\r\nb\r\n")
    let controller = EditorTextController()
    controller.attachForTests(textView)
    #expect(textView.endings.note == "CRLF")
    #expect(controller.caret.lineEndings == "CRLF")
    textView.textSelection = NSRange(location: 6, length: 0)
    textView.insertText("c\n", replacementRange: NSRange(location: NSNotFound, length: 0))
    #expect(controller.caret.lineEndings == "Mixed CRLF/LF")
  }

  @Test func marksInViewAreDrawn() {
    let (textView, scroll, _, _) = textView("\tone\r\ntwo\nthree\u{200B}x\n")
    textView.needsLayout = true
    scroll.layoutSubtreeIfNeeded()
    let items = textView.visualItemsForTests
    #expect(items.contains { if case .tab = $0 { true } else { false } })
    #expect(items.contains { if case .ending("CRLF", _) = $0 { true } else { false } })
    #expect(items.contains { if case .invisible = $0 { true } else { false } })
  }

  // MARK: - No wrap (the human, 17 Nov)

  @Test func aLongLineStaysOnOneRowAndTheTextScrollsSideways() {
    let long = String(repeating: "word ", count: 60)
    let (textView, scroll, _, _) = textView("short\n" + long + "\nend\n", width: 300)
    textView.needsLayout = true
    scroll.layoutSubtreeIfNeeded()
    #expect(scroll.hasHorizontalScroller)
    #expect(textView.isHorizontallyResizable)
    var rows: [Int] = []
    textView.textLayoutManager.enumerateTextLayoutFragments(
      from: textView.textLayoutManager.documentRange.location, options: []
    ) { fragment in
      rows.append(fragment.textLineFragments.filter { !$0.isExtraLineFragment }.count)
      return true
    }
    #expect(rows.prefix(3) == [1, 1, 1], "every line, the long one too, is one row")
    #expect(textView.frame.width > scroll.contentView.bounds.width, "the text runs past the view")
  }

  @Test func aMatchOrCaretFarToTheRightScrollsIntoViewSideways() {
    let long = String(repeating: "word ", count: 80) + "END"
    let (textView, scroll, _, _) = textView("short\n" + long + "\n", width: 300)
    textView.needsLayout = true
    scroll.layoutSubtreeIfNeeded()
    #expect(scroll.contentView.bounds.minX == 0)
    let end = NSRange(location: 6 + (long as NSString).length - 3, length: 3)
    textView.centre(end, onlyNearEdges: true)
    scroll.layoutSubtreeIfNeeded()
    #expect(scroll.contentView.bounds.minX > 0, "scrolled right to the match")
    textView.textSelection = NSRange(location: 0, length: 0)
    textView.centre(NSRange(location: 0, length: 0), onlyNearEdges: true)
    scroll.layoutSubtreeIfNeeded()
    #expect(scroll.contentView.bounds.minX == 0, "and back to the start")
  }

  @Test func findsTicksStopAboveALegacyHorizontalScroller() {
    let long = String(repeating: "word ", count: 80)
    let (_, scroll, _, _) = textView(long + "\n", width: 300)
    scroll.scrollerStyle = .legacy
    scroll.tile()
    scroll.layoutSubtreeIfNeeded()
    guard let editorScroll = scroll as? EditorScrollView, let scroller = scroll.horizontalScroller,
      !scroller.isHidden
    else {
      Issue.record("a legacy horizontal scroller shows for a long line")
      return
    }
    #expect(!editorScroll.ticks.frame.intersects(scroller.frame), "the ticks stop above the scroller")
    #expect(editorScroll.ticks.frame.height > 0)
  }

  @Test func noLineIsIndentedForWrapping() {
    let (textView, _, _, _) = textView("top\n        deep\nend")
    #expect(textView.defaultParagraphStyle.headIndent == 0)
    for offset in [0, 4, 17] {
      #expect(style(textView, at: offset)?.headIndent == 0)
      #expect(style(textView, at: offset)?.firstLineHeadIndent == 0)
    }
  }

  @Test func typingAnIndentDoesNotRestyleTheLine() {
    let (textView, _, _, document) = textView("top\nnext\n")
    textView.textSelection = NSRange(location: 4, length: 0)
    textView.insertText("    ", replacementRange: NSRange(location: NSNotFound, length: 0))
    #expect(document.text == "top\n    next\n")
    #expect(style(textView, at: 4)?.headIndent == 0)
    #expect(style(textView, at: 4)?.defaultTabInterval == EditorTextBuilder.columnWidth * 4)
  }

  @Test func commandLeftOnALongLineGoesToTheFirstNonBlankThenColumnZero() {
    let long = "    " + String(repeating: "word ", count: 60)
    let (textView, _, _, _) = textView(long + "\n", width: 300)
    textView.textSelection = NSRange(location: (long as NSString).length, length: 0)
    textView.moveToLeftEndOfLine(nil)
    #expect(textView.textSelection == NSRange(location: 4, length: 0))
    textView.moveToLeftEndOfLine(nil)
    #expect(textView.textSelection == NSRange(location: 0, length: 0))
  }
}
