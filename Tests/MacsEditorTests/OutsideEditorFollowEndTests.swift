import AppKit
import EditorCore
import Foundation
import MacsTestSupport
import MicroProtocol
import Testing

@testable import MacsEditor

/// An open editor follows the end of a growing file (20 Nov, the human: his dictation's
/// transcript, written as he speaks): a change from the disk that arrives while the view
/// shows its bottom (a text that fits counts) scrolls to the new end; any other keeps the
/// cursor and the scroll as they were, wherever the caret is, and so does typing in another
/// window of the document (an echo). Host-only: real windows.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideEditorFollowEndTests {
  private static let lines = (1...200).map { "line \($0)\n" }.joined()

  /// A writer's document holding `text` (rev 1).
  private func document(_ text: String) throws -> EditorDocument {
    let document = EditorDocument(prefix: "t")
    document.send = { _ in }
    let json = try JSONSerialization.data(withJSONObject: [
      "type": "editor-content", "rev": 1, "path": "a.txt", "media_type": "text/plain",
      "size": text.utf8.count, "sha256": "s", "modified": "m", "chunk": 0, "chunks": 1,
      "data": text,
    ])
    for line in [
      #"{"type":"editor-state","state":"ok","rev":1,"saved_rev":1}"#,
      #"{"type":"editor-role","role":"writer"}"#, String(decoding: json, as: UTF8.self),
    ] {
      document.take(try #require(EditorEvent(line: line)))
    }
    return document
  }

  /// A text view of `document` among `peers`, in a short window.
  private func shown(_ document: EditorDocument, peers: EditorPeers = EditorPeers()) async throws
    -> (NSWindow, EditorTextView, NSScrollView)
  {
    _ = NSApplication.shared
    let size = NSSize(width: 400, height: 120)
    let window = QuietWindow(
      contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .resizable],
      backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let (scroll, textView) = EditorTextBuilder.make()
    scroll.autoresizingMask = [.width, .height]
    scroll.frame = NSRect(origin: .zero, size: size)
    let content = NSView(frame: NSRect(origin: .zero, size: size))
    content.addSubview(scroll)
    window.contentView = content
    let coordinator = EditorTextComponent.Coordinator(document: document, peers: peers)
    coordinator.attach(textView)
    textView.setEditable(document.canEdit)
    window.orderFront(nil)
    try await settle(window)
    return (window, textView, scroll)
  }

  private func settle(_ window: NSWindow) async throws {
    try await Task.sleep(for: .milliseconds(150))
    window.contentView?.layoutSubtreeIfNeeded()
    window.displayIfNeeded()
  }

  /// Scrolls to `y`, clamped to the document as a user's scroll is.
  private func scrolled(_ scroll: NSScrollView, toY y: CGFloat) {
    let clip = scroll.contentView
    let wanted = NSRect(origin: NSPoint(x: 0, y: y), size: clip.bounds.size)
    clip.scroll(to: clip.constrainBoundsRect(wanted).origin)
    scroll.reflectScrolledClipView(clip)
  }

  private func atBottom(_ scroll: NSScrollView) -> Bool {
    let clip = scroll.contentView
    return clip.bounds.maxY >= clip.documentRect.maxY - 1
  }

  /// The disk appends `tail` to the text (its length so far, `at`).
  private func append(_ document: EditorDocument, at: Int, rev: Int, _ tail: String) throws {
    let line =
      #"{"type":"editor-changes","rev":\#(rev),"base_rev":\#(rev - 1),"changes":[{"from":\#(at),"to":\#(at),"text":"\#(tail)"}],"origin":"disk"}"#
    document.take(try #require(EditorEvent(line: line)))
  }

  @Test func aViewAtItsBottomFollowsTheGrowingFile() async throws {
    let document = try document(Self.lines)
    let (window, textView, scroll) = try await shown(document)
    defer { window.close() }
    let length = (Self.lines as NSString).length
    textView.textSelection = NSRange(location: 10, length: 0)
    scrolled(scroll, toY: 1_000_000)
    #expect(atBottom(scroll), "the view starts at its bottom")
    let before = scroll.contentView.bounds.origin.y
    try append(document, at: length, rev: 2, "tail\\n" + String(repeating: "more\\n", count: 20))
    try await settle(window)
    #expect(textView.plainText.hasPrefix(Self.lines + "tail\n"))
    #expect(scroll.contentView.bounds.origin.y > before, "the view moved on with the text")
    #expect(atBottom(scroll), "and shows the new end")
    #expect(textView.textSelection == NSRange(location: 10, length: 0), "the caret stays")
  }

  @Test func aCaretAtTheEndWithTheViewScrolledUpHolds() async throws {
    let document = try document(Self.lines)
    let (window, textView, scroll) = try await shown(document)
    defer { window.close() }
    let length = (Self.lines as NSString).length
    textView.textSelection = NSRange(location: length, length: 0)
    scrolled(scroll, toY: 0)
    #expect(!atBottom(scroll))
    let origin = scroll.contentView.bounds.origin
    try append(document, at: length, rev: 2, "tail\\n")
    try await settle(window)
    #expect(textView.plainText == Self.lines + "tail\n")
    #expect(textView.textSelection == NSRange(location: length + 5, length: 0), "the caret moves with its text")
    #expect(scroll.contentView.bounds.origin == origin, "rereading isn't interrupted")
  }

  @Test func aCaretAndViewElsewhereStayWhereTheyWere() async throws {
    let document = try document(Self.lines)
    let (window, textView, scroll) = try await shown(document)
    defer { window.close() }
    let length = (Self.lines as NSString).length
    textView.textSelection = NSRange(location: 500, length: 0)
    scrolled(scroll, toY: 600)
    let origin = scroll.contentView.bounds.origin
    #expect(!atBottom(scroll))
    try append(document, at: length, rev: 2, "tail\\n")
    try await settle(window)
    #expect(textView.plainText == Self.lines + "tail\n")
    #expect(textView.textSelection == NSRange(location: 500, length: 0))
    #expect(scroll.contentView.bounds.origin == origin, "the scroll stays")
  }

  @Test func typingInAnotherWindowDoesNotMoveAViewAtItsBottom() async throws {
    let document = try document(Self.lines)
    let peers = EditorPeers()
    let (typedIn, typed, _) = try await shown(document, peers: peers)
    let (window, textView, scroll) = try await shown(document, peers: peers)
    defer {
      typedIn.close()
      window.close()
    }
    scrolled(scroll, toY: 1_000_000)
    #expect(atBottom(scroll))
    let origin = scroll.contentView.bounds.origin
    typed.textSelection = NSRange(location: 0, length: 0)
    typed.insertText(
      String(repeating: "new\n", count: 50), replacementRange: NSRange(location: NSNotFound, length: 0))
    try await settle(window)
    #expect(textView.plainText.hasPrefix("new\n"), "the other window shows the typing")
    #expect(scroll.contentView.bounds.origin == origin, "an echo leaves the scroll alone")
  }
}
