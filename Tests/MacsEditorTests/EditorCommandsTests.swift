import AppKit
import Foundation
import MicroProtocol
import MacsTestSupport
import Testing

@testable import MacsEditor

/// Edit's Make Upper Case and Make Lower Case (the human's keys, v1.92.2): the selection, or the word at the cursor,
/// changed as one undoable edit that reaches the document like typing; enabled only for an
/// editor that takes typing.
@MainActor
struct EditorCommandsTests {
  final class Sent {
    var frames: [EditorInput] = []
    /// The edits alone: the place the view sends as it opens is not one.
    var edits: [EditorInput] {
      frames.filter {
        if case .edit = $0 { return true }
        return false
      }
    }
  }

  /// A document of `role` holding `text`, its text view attached.
  private func editor(_ text: String, role: String = "writer") throws -> (
    EditorDocument, EditorTextComponent.Coordinator, EditorTextView, Sent
  ) {
    let document = EditorDocument(prefix: "t")
    let sent = Sent()
    document.send = { sent.frames.append($0) }
    let json = try JSONSerialization.data(withJSONObject: [
      "type": "editor-content", "rev": 1, "path": "a.txt", "media_type": "text/plain",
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
    textView.undoManager?.groupsByEvent = false
    // A private pasteboard: the tests never touch the human's clipboard.
    textView.pasteboard = NSPasteboard(name: .init("fx-macroscope-test-\(UUID().uuidString)"))
    return (document, coordinator, textView, sent)
  }

  /// The transformations' target, acting on `textView` as if it had the focus.
  private func target(_ textView: EditorTextView?) -> EditorCommands {
    let target = EditorCommands()
    target.focused = { textView }
    return target
  }

  @Test func theSelectionChangesCaseAsOneEditThatSaves() throws {
    let (document, _, textView, sent) = try editor("let name = value\n")
    textView.textSelection = NSRange(location: 4, length: 12)
    target(textView).makeUpperCase(nil)
    #expect(textView.plainText == "let NAME = VALUE\n")
    #expect(document.text == textView.plainText, "it reaches the document, which saves it")
    #expect(document.isUnsaved)
    #expect(sent.edits.count == 1, "one edit up to the process")
    #expect(textView.textSelection == NSRange(location: 4, length: 12), "still selected")

    target(textView).makeLowerCase(nil)
    #expect(textView.plainText == "let name = value\n")
  }

  @Test func oneUndoPutsTheTextBack() throws {
    let (document, coordinator, textView, _) = try editor("hello world")
    textView.textSelection = NSRange(location: 0, length: 11)
    target(textView).makeUpperCase(nil)
    #expect(textView.plainText == "HELLO WORLD")
    let undo = try #require(coordinator.undo)
    #expect(undo.undoActionName == "Make Upper Case")
    undo.undo()
    #expect(textView.plainText == "hello world")
    #expect(document.text == "hello world", "the undo is an edit too")
    #expect(!undo.canUndo, "one step, not one per character or word")
  }

  @Test func withNothingSelectedTheWordAtTheCursorChanges() throws {
    let (_, _, textView, _) = try editor("one two three")
    textView.textSelection = NSRange(location: 5, length: 0)
    target(textView).makeUpperCase(nil)
    #expect(textView.plainText == "one TWO three")
  }

  @Test func aLongerResultKeepsItAllSelected() throws {
    let (_, _, textView, _) = try editor("straße")
    textView.textSelection = NSRange(location: 0, length: 6)
    target(textView).makeUpperCase(nil)
    #expect(textView.plainText == "STRASSE")
    #expect(textView.textSelection == NSRange(location: 0, length: 7))
  }

  @Test func theyApplyOnlyToAnEditorThatTakesTyping() throws {
    let (_, _, writer, _) = try editor("abc")
    let (readerDocument, _, reader, _) = try editor("abc", role: "reader")
    let item = NSMenuItem(
      title: "Make Upper Case", action: #selector(EditorCommands.makeUpperCase(_:)),
      keyEquivalent: "u")
    #expect(target(writer).validateMenuItem(item))
    #expect(!target(reader).validateMenuItem(item), "a reader's view takes no typing")
    #expect(!target(nil).validateMenuItem(item), "no editor has the focus")
    reader.textSelection = NSRange(location: 0, length: 3)
    target(reader).makeUpperCase(nil)
    #expect(reader.plainText == "abc")
    #expect(readerDocument.text == "abc")
  }

  // MARK: - The keys (v1.94.0)

  @Test func tabIndentsASelectionAndNeverReplacesIt() throws {
    let (document, coordinator, textView, sent) = try editor("one\ntwo three\n")
    textView.textSelection = NSRange(location: 8, length: 5)  // "three"
    textView.insertTab(nil)
    #expect(textView.plainText == "one\n    two three\n", "indented, the word still there")
    #expect(textView.textSelection == NSRange(location: 12, length: 5), "still on three")
    #expect(document.text == textView.plainText)
    #expect(sent.edits.count == 1, "one edit")
    let undo = try #require(coordinator.undo)
    #expect(undo.undoActionName == "Indent")
    undo.undo()
    #expect(textView.plainText == "one\ntwo three\n")
    #expect(!undo.canUndo, "one undo per press")
  }

  @Test func tabAcrossLinesIndentsEachAndShiftTabOutdents() throws {
    let (_, _, textView, _) = try editor("a\nb\nc\n")
    textView.textSelection = NSRange(location: 0, length: 4)
    textView.insertTab(nil)
    #expect(textView.plainText == "    a\n    b\nc\n")
    #expect(textView.textSelection == NSRange(location: 0, length: 12))
    textView.insertBacktab(nil)
    #expect(textView.plainText == "a\nb\nc\n")
    #expect(textView.textSelection == NSRange(location: 0, length: 4))
  }

  @Test func tabWithNothingSelectedAddsSpacesToTheNextStop() throws {
    let (_, _, textView, _) = try editor("ab")
    textView.textSelection = NSRange(location: 2, length: 0)
    textView.insertTab(nil)
    #expect(textView.plainText == "ab  ")
    #expect(textView.textSelection == NSRange(location: 4, length: 0))
  }

  @Test func theBracketKeysIndentAndOutdentTheCaretsLine() throws {
    let (_, _, textView, _) = try editor("x\n")
    textView.textSelection = NSRange(location: 1, length: 0)
    target(textView).indent(nil)
    #expect(textView.plainText == "    x\n")
    target(textView).outdent(nil)
    #expect(textView.plainText == "x\n")
  }

  @Test func returnKeepsTheIndentInTheView() throws {
    let (document, _, textView, _) = try editor("    foo")
    textView.textSelection = NSRange(location: 7, length: 0)
    textView.insertNewline(nil)
    #expect(textView.plainText == "    foo\n    ")
    #expect(document.text == textView.plainText)
    textView.insertNewline(nil)
    #expect(textView.plainText == "    foo\n\n    ", "the blank line it left is trimmed")
  }

  @Test func commandLeftGoesToTheTextThenColumnZero() throws {
    let (_, _, textView, _) = try editor("    foo\n")
    textView.textSelection = NSRange(location: 7, length: 0)
    textView.moveToLeftEndOfLine(nil)
    #expect(textView.textSelection == NSRange(location: 4, length: 0))
    textView.moveToLeftEndOfLine(nil)
    #expect(textView.textSelection == NSRange(location: 0, length: 0))
    textView.moveToLeftEndOfLine(nil)
    #expect(textView.textSelection == NSRange(location: 4, length: 0))
    textView.textSelection = NSRange(location: 7, length: 0)
    textView.moveToLeftEndOfLineAndModifySelection(nil)
    #expect(textView.textSelection == NSRange(location: 4, length: 3), "selects back to foo")
  }

  @Test func aReadersKeysChangeNothing() throws {
    let (_, _, reader, _) = try editor("  a\n", role: "reader")
    reader.textSelection = NSRange(location: 0, length: 3)
    reader.insertTab(nil)
    reader.insertBacktab(nil)
    reader.insertNewline(nil)
    #expect(reader.plainText == "  a\n")
  }

  @Test func cutAndCopyAreOfferedWithNothingSelected() throws {
    let (_, _, writer, _) = try editor("abc\n")
    let (_, _, reader, _) = try editor("abc\n", role: "reader")
    writer.textSelection = NSRange(location: 1, length: 0)
    reader.textSelection = NSRange(location: 1, length: 0)
    let copy = NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
    let cut = NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
    #expect(target(writer).validateMenuItem(copy), "the whole line")
    #expect(target(writer).validateMenuItem(cut))
    #expect(target(reader).validateMenuItem(copy), "a reader can copy")
    #expect(!target(reader).validateMenuItem(cut), "but not cut")
  }

  @Test func elsewhereCutAndCopyAskTheResponderChain() {
    final class Responder: NSObject, NSMenuItemValidation {
      var answer = false
      func validateMenuItem(_ item: NSMenuItem) -> Bool { answer }
    }
    let responder = Responder()
    let commands = target(nil)
    commands.chainTarget = { _, _ in responder }
    let copy = NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
    #expect(!commands.validateMenuItem(copy))
    responder.answer = true
    #expect(commands.validateMenuItem(copy))
    commands.chainTarget = { _, _ in nil }
    #expect(!commands.validateMenuItem(copy), "nothing to copy from")
  }

  // MARK: - Whole lines on the pasteboard (host only: the sandbox's pasteboard reads nothing)

  @Test(.pasteboard) func copyWithNothingSelectedTakesTheLineAndPastesItAbove() throws {
    let (_, _, textView, _) = try editor("first\nsecond\n")
    textView.textSelection = NSRange(location: 2, length: 0)
    textView.copy(nil)
    #expect(textView.pasteboard.string(forType: .string) == "first\n")
    textView.textSelection = NSRange(location: 9, length: 0)  // in "second"
    textView.paste(nil)
    #expect(textView.plainText == "first\nfirst\nsecond\n", "above the caret's line")
    #expect(textView.textSelection == NSRange(location: 15, length: 0), "still in second")
  }

  @Test(.pasteboard) func cutWithNothingSelectedTakesTheLine() throws {
    let (document, _, textView, _) = try editor("a\nb\nc\n")
    textView.textSelection = NSRange(location: 2, length: 0)
    textView.cut(nil)
    #expect(textView.plainText == "a\nc\n")
    #expect(document.text == "a\nc\n")
    #expect(textView.pasteboard.string(forType: .string) == "b\n")
  }

  @Test(.pasteboard) func otherTextPastesAtTheCaretAsPlainText() throws {
    let (_, _, textView, _) = try editor("ab")
    let board = textView.pasteboard
    board.clearContents()
    board.setString("X", forType: .string)
    textView.textSelection = NSRange(location: 1, length: 0)
    textView.paste(nil)
    #expect(textView.plainText == "aXb")
  }
}
