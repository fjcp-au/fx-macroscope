import AppKit
import Foundation
import MicroProtocol
import Testing

@testable import MacsEditor

/// Open in New Window for an editor (v1.98.0): two text views of one document, kept in
/// step by `EditorPeers`. Typing in either reaches the document once and lands in the
/// other in place; the process's changes and a whole new text reach both; ⌘Z in either
/// undoes the last edit made in either; the merge's choices are shared.
@MainActor
struct EditorPeersTests {
  final class Sent { var frames: [EditorInput] = [] }

  private func document(_ text: String, sent: Sent) throws -> EditorDocument {
    let document = EditorDocument(prefix: "t")
    document.send = { sent.frames.append($0) }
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

  /// A text view of `document`, among `peers`.
  private func view(_ document: EditorDocument, _ peers: EditorPeers) -> (
    EditorTextComponent.Coordinator, EditorTextView, NSScrollView
  ) {
    let (scroll, textView) = EditorTextBuilder.make()
    scroll.frame = NSRect(x: 0, y: 0, width: 400, height: 160)
    let coordinator = EditorTextComponent.Coordinator(document: document, peers: peers)
    coordinator.attach(textView)
    textView.setEditable(document.canEdit)
    scroll.layoutSubtreeIfNeeded()
    return (coordinator, textView, scroll)
  }

  @Test func typingInOneLandsInTheOther() throws {
    let sent = Sent()
    let document = try document("one\ntwo\n", sent: sent)
    let peers = EditorPeers()
    let (_, a, _) = view(document, peers)
    let (_, b, _) = view(document, peers)
    #expect(b.plainText == "one\ntwo\n")
    b.textSelection = NSRange(location: 8, length: 0)
    a.textSelection = NSRange(location: 4, length: 0)
    a.insertText("new ", replacementRange: NSRange(location: NSNotFound, length: 0))
    #expect(document.text == "one\nnew two\n")
    #expect(b.plainText == "one\nnew two\n", "in step")
    #expect(b.textSelection.location == 12, "the other view's cursor moves with its text")
    #expect(sent.frames.filter { if case .edit = $0 { true } else { false } }.count == 1,
      "one edit to the process, not one per view")
    b.insertText("three\n", replacementRange: NSRange(location: NSNotFound, length: 0))
    #expect(a.plainText == "one\nnew two\nthree\n", "and back")
    #expect(document.text == a.plainText)
  }

  @Test func theProcesssChangesAndANewTextReachBoth() throws {
    let document = try document("abc", sent: Sent())
    let peers = EditorPeers()
    let (_, a, _) = view(document, peers)
    let (_, b, _) = view(document, peers)
    document.take(
      try #require(
        EditorEvent(
          line:
            #"{"type":"editor-changes","rev":2,"base_rev":1,"changes":[{"from":0,"to":0,"text":"x"}],"origin":"disk"}"#
        )))
    #expect(a.plainText == "xabc")
    #expect(b.plainText == "xabc")
    let content = try JSONSerialization.data(withJSONObject: [
      "type": "editor-content", "rev": 5, "path": "a.txt", "media_type": "text/plain",
      "size": 3, "sha256": "s", "modified": "m", "chunk": 0, "chunks": 1, "data": "new",
    ])
    document.take(try #require(EditorEvent(line: String(decoding: content, as: UTF8.self))))
    #expect(a.plainText == "new")
    #expect(b.plainText == "new")
  }

  @Test func undoInEitherUndoesTheLastEditInEither() throws {
    let document = try document("abc", sent: Sent())
    let peers = EditorPeers()
    let (first, a, _) = view(document, peers)
    let (second, b, _) = view(document, peers)
    let undo = try #require(first.undo)
    #expect(second.undo === undo, "one history")
    a.textSelection = NSRange(location: 3, length: 0)
    a.insertText("X", replacementRange: NSRange(location: NSNotFound, length: 0))
    b.breakUndoCoalescing()
    b.textSelection = NSRange(location: 0, length: 0)
    b.insertText("Y", replacementRange: NSRange(location: NSNotFound, length: 0))
    #expect(a.plainText == "YabcX")
    #expect(undo.canUndo)
    // ⌘Z in A undoes B's edit, the last.
    undo.undo()
    #expect(a.plainText == "abcX")
    #expect(b.plainText == "abcX")
    #expect(document.text == "abcX", "the undo reached the process")
    undo.undo()
    #expect(b.plainText == "abc")
    #expect(document.text == "abc")
    undo.redo()
    #expect(a.plainText == "abcX")
    #expect(b.plainText == "abcX")
  }

  @Test func joiningKeepsTheHistoryAndLeavingStartsItAfresh() throws {
    let document = try document("abc", sent: Sent())
    let peers = EditorPeers()
    let (first, a, _) = view(document, peers)
    a.textSelection = NSRange(location: 3, length: 0)
    a.insertText("X", replacementRange: NSRange(location: NSNotFound, length: 0))
    let undo = try #require(first.undo)
    #expect(undo.canUndo)
    let (second, b, _) = view(document, peers)
    #expect(b.plainText == "abcX")
    #expect(undo.canUndo, "a window opening keeps the history")
    #expect(peers.coordinators.count == 2)
    second.detach()
    #expect(peers.coordinators.count == 1)
    #expect(!undo.canUndo, "its steps acted on the view that went")
    // The process confirms the typed step, then the disk changes.
    document.take(
      try #require(
        EditorEvent(
          line:
            #"{"type":"editor-changes","rev":2,"base_rev":1,"changes":[{"from":3,"to":3,"text":"X"}],"origin":"writer"}"#
        )))
    document.take(
      try #require(
        EditorEvent(
          line:
            #"{"type":"editor-changes","rev":3,"base_rev":2,"changes":[{"from":0,"to":0,"text":"z"}],"origin":"disk"}"#
        )))
    #expect(a.plainText == "zabcX", "the one left still follows the document")
    first.detach()
    #expect(document.onChanges == nil, "none left: the document tells no one")
    #expect(document.onReplaced == nil)
  }

  @Test func aReplaceInOneViewsFindReachesTheOther() async throws {
    let document = try document("cat cat", sent: Sent())
    let peers = EditorPeers()
    let (_, a, _) = view(document, peers)
    let (_, b, _) = view(document, peers)
    let controller = EditorTextController()
    controller.attachForTests(b)
    controller.find.show(replace: true)
    controller.find.query = "cat"
    controller.find.replacement = "dog"
    await controller.find.settled()
    #expect(await controller.find.replaceAll() == 2)
    #expect(b.plainText == "dog dog")
    #expect(a.plainText == "dog dog")
    #expect(document.text == "dog dog")
  }
}
