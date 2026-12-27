import EditorCore
import AppKit
import Foundation
import MicroProtocol
import Testing

@testable import MacsEditor

/// The editor's text (`EditorTextComponent`, STTextView), driven without SwiftUI:
/// typing reaches the document (and so the process) as changes; changes from elsewhere
/// land in place, keeping the cursor and the scroll; a whole new text keeps them where
/// they fit; the undo history is the editor's own; a reader's text takes no typing; the
/// file's extension picks its highlighting.
@MainActor
struct EditorTextComponentTests {
  final class Sent {
    var frames: [EditorInput] = []
    /// The edits alone: the place the view sends as it opens is not one.
    var edits: [EditorInput] {
      frames.filter {
        if case .edit = $0 { return true }
        return false
      }
    }
    /// The places sent, in order.
    var places: [EditorSpan] {
      frames.compactMap {
        if case .select(_, let span, _, _) = $0 { return span }
        return nil
      }
    }
  }

  /// A writer's document holding `text` (rev 1), its text view attached.
  private func editor(_ text: String, role: String = "writer", path: String = "a.txt") throws
    -> (
      EditorDocument, EditorTextComponent.Coordinator, EditorTextView, NSScrollView, Sent
    )
  {
    let document = EditorDocument(prefix: "t")
    let sent = Sent()
    document.send = { sent.frames.append($0) }
    let json = try JSONSerialization.data(withJSONObject: [
      "type": "editor-content", "rev": 1, "path": path, "media_type": "text/plain",
      "size": text.utf8.count, "sha256": "s", "modified": "m", "chunk": 0, "chunks": 1,
      "data": text,
    ])
    for line in [
      #"{"type":"editor-state","state":"ok","rev":1,"saved_rev":1}"#,
      #"{"type":"editor-role","role":"\#(role)"}"#, String(decoding: json, as: UTF8.self),
    ] {
      document.take(try #require(EditorEvent(line: line)))
    }
    let (scroll, textView) = EditorTextBuilder.make()
    scroll.frame = NSRect(x: 0, y: 0, width: 400, height: 120)
    let coordinator = EditorTextComponent.Coordinator(document: document)
    coordinator.attach(textView)
    textView.setEditable(document.canEdit)
    textView.textLayoutManager.ensureLayout(for: textView.textLayoutManager.documentRange)
    scroll.layoutSubtreeIfNeeded()
    return (document, coordinator, textView, scroll, sent)
  }

  private static let lines = (1...200).map { "line \($0)\n" }.joined()

  @Test func theDocumentsTextIsShown() throws {
    let (_, _, textView, _, _) = try editor("# Notes\n")
    #expect(textView.plainText == "# Notes\n")
    #expect(textView.isEditable)
    #expect(textView.highlightSelectedLine, "the current line is marked while it takes typing")
    #expect(textView.font == EditorTextBuilder.font)
    #expect(textView.showsLineNumbers)
    #expect(textView.gutterView != nil, "line numbers down the left")
    #expect(!textView.isContinuousSpellCheckingEnabled, "nothing checks what's typed")
    #expect(!textView.textFinder.isIncrementalSearchingEnabled, "find is ours, not the system's")
  }

  /// The cursor rects are the I-beam over the text alone (`resetCursorRects`, which no
  /// longer walks the text for link and cursor attributes): the visible part of the text,
  /// beside the gutter and no taller than the scroll view shows; none for a text that
  /// can't be selected, or with nothing of it showing.
  @Test func theIBeamCoversTheVisibleTextAndNotTheGutter() throws {
    let (_, _, textView, scroll, _) = try editor(Self.lines)
    let area = textView.textArea
    #expect(area.width > 0 && area.height > 0, "some of the text shows: \(area)")
    #expect(area.minX >= (textView.gutterView?.frame.maxX ?? 0), "the gutter is left out: \(area)")
    #expect(area.height <= scroll.contentView.bounds.height, "only what the scroll view shows")
    #expect(area.height < textView.frame.height, "not the whole long text")
    #expect(EditorTextView.iBeamRect(textArea: area, isSelectable: true) == area)
    #expect(EditorTextView.iBeamRect(textArea: area, isSelectable: false) == nil)
    #expect(EditorTextView.iBeamRect(textArea: .zero, isSelectable: true) == nil)
  }

  /// The rect is kept by what it depends on: a scroll and a resize of the editor each
  /// leave the rect last added stale (a resize moves what shows without changing the
  /// text), and a reset makes it current again.
  @Test func theIBeamGoesStaleOnAScrollAndOnAResize() throws {
    let (_, _, textView, scroll, _) = try editor(Self.lines)
    textView.resetCursorRects()
    #expect(!textView.iBeamIsStale)
    let before = textView.textArea

    scroll.contentView.scroll(to: NSPoint(x: 0, y: 300))
    scroll.reflectScrolledClipView(scroll.contentView)
    #expect(textView.textArea.minY > before.minY, "the visible text moved: \(textView.textArea)")
    #expect(textView.iBeamIsStale, "a scroll")
    textView.resetCursorRects()
    #expect(!textView.iBeamIsStale)

    scroll.frame = NSRect(x: 0, y: 0, width: 400, height: 240)
    scroll.layoutSubtreeIfNeeded()
    #expect(textView.textArea.height > before.height, "more of the text shows")
    #expect(textView.iBeamIsStale, "a resize, with the same text")
    textView.resetCursorRects()
    #expect(!textView.iBeamIsStale)

    textView.isSelectable = false
    #expect(textView.iBeamIsStale, "text that can't be selected has no I-beam")
  }

  @Test func typingReachesTheDocumentAsAChange() throws {
    let (document, _, textView, _, sent) = try editor("# Notes\n")
    textView.textSelection = NSRange(location: 8, length: 0)
    textView.insertText("Hello", replacementRange: NSRange(location: 8, length: 0))
    #expect(document.text == "# Notes\nHello")
    guard case .edit(let base, let changes, _, _) = sent.frames.last else {
      Issue.record("no edit sent")
      return
    }
    #expect(base == 1)
    #expect(changes == [EditorChange(from: 8, to: 8, text: "Hello")])
    textView.insertText("Notes!", replacementRange: NSRange(location: 2, length: 5))
    guard case .edit(let base2, let changes2, _, _) = sent.frames.last else { return }
    #expect(base2 == 2, "the next step against the revision it expects")
    let before = NSMutableString(string: "# Notes\nHello")
    #expect(EditorChange.apply(changes2, to: before))
    #expect(before as String == "# Notes!\nHello", "the step makes the text typed")
    #expect(document.text == textView.plainText)
  }

  @Test func theUndoHistoryIsTheEditorsAndUndoIsAnEdit() throws {
    let (document, coordinator, textView, _, sent) = try editor("abc")
    let undo = try #require(coordinator.undo)
    #expect(undo === textView.undoManager, "the text view's own, not a window's")
    undo.groupsByEvent = false
    undo.beginUndoGrouping()
    textView.insertText("X", replacementRange: NSRange(location: 3, length: 0))
    undo.endUndoGrouping()
    #expect(undo.canUndo)
    undo.undo()
    #expect(textView.plainText == "abc")
    #expect(document.text == "abc", "the undo went to the process too")
    #expect(sent.edits.count == 2)
  }

  /// The file's agent hears from the editor as it opens, not at the caret's first move
  /// (MICA counts the editor open from its first view event; 084231).
  @Test func theViewSendsItsPlaceAsItOpens() throws {
    let (_, _, _, _, sent) = try editor("abc")
    guard case .select(let rev, let span, _, _) = sent.frames.first else {
      Issue.record("no place sent as the view opened")
      return
    }
    #expect(rev == 1)
    #expect(span == EditorSpan(from: 0, to: 0))
    #expect(sent.frames.count == 1, "once, at once: no wait for the caret")
  }

  @Test func theTextArrivingAfterTheViewSendsThePlaceOnce() throws {
    let document = EditorDocument(prefix: "t")
    let sent = Sent()
    document.send = { sent.frames.append($0) }
    for line in [
      #"{"type":"editor-state","state":"ok","rev":1,"saved_rev":1}"#,
      #"{"type":"editor-role","role":"writer"}"#,
    ] {
      document.take(try #require(EditorEvent(line: line)))
    }
    let (_, textView) = EditorTextBuilder.make()
    let coordinator = EditorTextComponent.Coordinator(document: document)
    defer { withExtendedLifetime(coordinator) {} }
    coordinator.attach(textView)
    #expect(sent.frames.isEmpty, "no text yet: no place")
    let json = try JSONSerialization.data(withJSONObject: [
      "type": "editor-content", "rev": 1, "path": "a.txt", "media_type": "text/plain",
      "size": 3, "sha256": "s", "modified": "m", "chunk": 0, "chunks": 1, "data": "abc",
    ])
    let content = try #require(EditorEvent(line: String(decoding: json, as: UTF8.self)))
    document.take(content)
    #expect(sent.places == [EditorSpan(from: 0, to: 0)], "sent as the text came")
    document.take(content)
    #expect(sent.places.count == 1, "the same place again is not sent twice")
  }

  @Test func aChangeFromTheDiskKeepsTheCursorAndTheScroll() throws {
    let (document, coordinator, textView, scroll, _) = try editor(Self.lines)
    let clip = scroll.contentView
    clip.scroll(to: NSPoint(x: 0, y: 600))
    scroll.reflectScrolledClipView(clip)
    let origin = clip.bounds.origin
    #expect(origin.y > 0)
    textView.textSelection = NSRange(location: 500, length: 0)
    // Typed history goes: its offsets no longer fit.
    let undo = try #require(coordinator.undo)
    undo.groupsByEvent = false
    undo.beginUndoGrouping()
    undo.registerUndo(withTarget: textView) { _ in }
    undo.endUndoGrouping()
    #expect(undo.canUndo)
    document.take(
      try #require(
        EditorEvent(
          line:
            #"{"type":"editor-changes","rev":2,"base_rev":1,"changes":[{"from":0,"to":0,"text":"new\n"}],"origin":"disk"}"#
        )))
    #expect(textView.plainText == "new\n" + Self.lines)
    #expect(textView.textSelection.location == 504, "the cursor moves with its text")
    #expect(clip.bounds.origin == origin, "the scroll stays")
    #expect(!undo.canUndo)
  }

  @Test func aWholeNewTextKeepsTheCursorAndScrollWhereTheyFit() throws {
    let (document, _, textView, scroll, _) = try editor(Self.lines)
    let clip = scroll.contentView
    clip.scroll(to: NSPoint(x: 0, y: 600))
    scroll.reflectScrolledClipView(clip)
    textView.textSelection = NSRange(location: 500, length: 0)
    let content = try JSONSerialization.data(withJSONObject: [
      "type": "editor-content", "rev": 5, "path": "a.txt", "media_type": "text/plain",
      "size": 9, "sha256": "s", "modified": "m", "chunk": 0, "chunks": 1,
      "data": Self.lines.replacingOccurrences(of: "line 1\n", with: "LINE 1\n"),
    ])
    document.take(try #require(EditorEvent(line: String(decoding: content, as: UTF8.self))))
    #expect(textView.plainText.hasPrefix("LINE 1\n"))
    #expect(textView.textSelection.location == 500)
    #expect(clip.bounds.origin.y == 600)
    document.take(
      try #require(EditorEvent(line: #"{"type":"editor-state","state":"ok","rev":0,"saved_rev":0}"#)))
    #expect(textView.plainText.isEmpty)
    #expect(textView.textSelection.location == 0, "clamped to the text")
  }

  @Test func aReadersTextTakesNoTyping() throws {
    let (document, coordinator, textView, _, sent) = try editor("abc", role: "reader")
    defer { withExtendedLifetime(coordinator) {} }
    #expect(!textView.isEditable)
    #expect(!textView.highlightSelectedLine)
    // Typing that slips through (the role changed under it) is refused.
    textView.replaceCharacters(in: NSRange(location: 0, length: 0), with: "Z")
    #expect(sent.frames.isEmpty)
    #expect(textView.plainText == "abc")
    #expect(document.text == "abc")
  }

  /// The cursor through a change: after it, shifted; before it, still; inside it, to
  /// the change's end.
  @Test func theCursorMovesWithItsText() {
    let at = { (location: Int, length: Int) in NSRange(location: location, length: length) }
    let moved = EditorTextComponent.Coordinator.moved
    #expect(moved(at(10, 2), EditorChange(from: 0, to: 0, text: "abc")) == at(13, 2))
    #expect(moved(at(10, 2), EditorChange(from: 2, to: 5, text: "")) == at(7, 2))
    #expect(moved(at(10, 2), EditorChange(from: 20, to: 21, text: "xyz")) == at(10, 2))
    #expect(moved(at(10, 0), EditorChange(from: 8, to: 12, text: "ab")) == at(10, 0))
    #expect(moved(at(10, 4), EditorChange(from: 11, to: 12, text: "")) == at(10, 3))
  }

  @Test func theDocumentsPathChoosesItsHighlighting() throws {
    let (_, markdown, _, _, _) = try editor("# Notes\n", path: "notes.md")
    #expect(markdown.language == .markdown)
    let (_, plain, _, _, _) = try editor("notes\n", path: "notes.txt")
    #expect(plain.language == nil)
  }

  /// 103302: markdown adds no highlighter plugin; other languages do.
  @Test func markdownIsNotHighlighted() {
    #expect(!EditorLanguage.markdown.isHighlighted)
    #expect(EditorLanguage(path: "main.swift")?.isHighlighted == true)
    #expect(EditorLanguage(path: "tool.py")?.isHighlighted == true)
  }
}
