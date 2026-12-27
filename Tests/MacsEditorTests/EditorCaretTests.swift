import AppKit
import EditorCore
import Foundation
import MacsTestSupport
import MicroProtocol
import Testing

@testable import MacsEditor

/// Where the editor draws its cursor, and where the next key types (item 102720, the human):
/// after the arrow keys, the drawn cursor sat somewhere other than where typing landed.
///
/// At every step of a walk of arrow keys over a text with tabs, wide characters, blank and
/// short lines, a long line and a final newline, the cursor must stand where the next key
/// types: inside the sandbox from the layout alone, outside it from the views really drawn.
@MainActor
enum CaretProbe {
  /// A text with every kind of line the arrows cross.
  static let text = """
    func caret() {
    \tlet wide = "日本語 and 🙂 too"

        short
    a much longer line that runs on past every other line for a while
    \tx

    """

  /// An arrow key.
  enum Move: String, Sendable {
    case down, up, left, right

    /// What the key does, as the key binding sends it.
    @MainActor func perform(on textView: EditorTextView) {
      switch self {
      case .down: textView.moveDown(nil)
      case .up: textView.moveUp(nil)
      case .left: textView.moveLeft(nil)
      case .right: textView.moveRight(nil)
      }
    }

    /// The key's code and its function-key character, for a real key event.
    var key: (code: UInt16, character: Int) {
      switch self {
      case .down: (125, NSDownArrowFunctionKey)
      case .up: (126, NSUpArrowFunctionKey)
      case .left: (123, NSLeftArrowFunctionKey)
      case .right: (124, NSRightArrowFunctionKey)
      }
    }
  }

  /// The walk: into the tab and the wide characters, past the blank and short lines to the
  /// long one, to the end after the final newline, and back up.
  static let moves: [Move] = [
    .right, .right, .right, .down, .right, .right, .right, .right, .right, .right, .down,
    .down, .down, .right, .down, .down, .down, .left, .up, .up, .up, .right, .up, .up,
  ]

  /// How far apart, in points, the cursor and the typed character may be: the cursor is
  /// pixel-aligned, so up to half a point on a 1x screen, and a little to spare.
  static let tolerance: CGFloat = 1

  /// The location `offset` UTF-16 units into the text.
  static func location(_ offset: Int, in textView: EditorTextView) -> NSTextLocation? {
    let content = textView.textContentManager
    return content.location(content.documentRange.location, offsetBy: offset)
  }

  /// The cursor's frame as STTextView draws it (`updateInsertionPointStateAndRestartTimer`):
  /// the standard segment of the empty selection; at the end of the text, as tall as the
  /// last line.
  static func caretFrame(_ textView: EditorTextView) -> CGRect? {
    let selection = textView.textSelection
    guard selection.length == 0, let at = location(selection.location, in: textView) else {
      return nil
    }
    let manager = textView.textLayoutManager
    var frame: CGRect?
    manager.enumerateTextSegments(in: NSTextRange(location: at), type: .standard, options: []) {
      segment, segmentFrame, _, _ in
      guard let segment else { return true }
      frame = segmentFrame
      let document = manager.documentRange
      if !document.isEmpty, segment.location.compare(document.endLocation) == .orderedSame,
        let previous = textView.textContentManager.location(segment.endLocation, offsetBy: -1),
        let line = lineFragment(at: previous, in: textView)
      {
        frame?.size.height = line.line.typographicBounds.height
      }
      return false
    }
    return frame
  }

  /// The layout fragment and line fragment holding `location`, and its index in the line's
  /// string.
  static func lineFragment(at location: NSTextLocation, in textView: EditorTextView) -> (
    fragment: NSTextLayoutFragment, line: NSTextLineFragment, index: Int
  )? {
    guard let fragment = textView.textLayoutManager.textLayoutFragment(for: location) else {
      return nil
    }
    let index = textView.textContentManager.offset(
      from: fragment.rangeInElement.location, to: location)
    let line =
      fragment.textLineFragments.first { NSLocationInRange(index, $0.characterRange) }
      ?? fragment.textLineFragments.last
    guard let line else { return nil }
    return (fragment, line, index)
  }

  /// Where the character at `offset` is laid out: its leading edge, from its line
  /// fragment's glyph positions, and its line's frame. In the coordinates of the text view's
  /// content view, as the cursor's are.
  static func place(of offset: Int, in textView: EditorTextView) -> (x: CGFloat, line: CGRect)? {
    guard let at = location(offset, in: textView), let found = lineFragment(at: at, in: textView)
    else { return nil }
    let frame = found.fragment.layoutFragmentFrame
    let x =
      frame.minX + found.line.typographicBounds.minX
      + found.line.locationForCharacter(at: found.index).x
    return (x, frame)
  }

  /// Whether `caret` stands at `place`: the same x, and within that line, top to foot.
  static func matches(_ caret: CGRect, _ place: (x: CGFloat, line: CGRect)) -> Bool {
    abs(caret.minX - place.x) <= tolerance && caret.minY >= place.line.minY - tolerance
      && caret.maxY <= place.line.maxY + tolerance && caret.height > 0
  }

  /// The UTF-16 unit at `offset` of the text, as a string.
  static func character(at offset: Int, in textView: EditorTextView) -> String? {
    let text = (textView.text ?? "") as NSString
    guard offset < text.length else { return nil }
    return text.substring(with: NSRange(location: offset, length: 1))
  }

  /// Describes a step that failed, for the test's message.
  static func describe(
    _ step: Int, offset: Int, caret: CGRect, place: (x: CGFloat, line: CGRect)
  ) -> Comment {
    let moves = Self.moves[...step].map(\.rawValue).joined(separator: " ")
    return "after \(moves): offset \(offset), cursor \(caret), typed at x \(place.x) in line \(place.line)"
  }
}

/// The cursor against typing, inside the sandbox: the moves as the key bindings send them,
/// the cursor's frame worked out as STTextView works it out, and a real X typed.
///
/// A guard on the layout, not on the drawn cursor: both sides come from TextKit's layout
/// (the cursor from its text segments, the X from its glyph positions), so it fails only
/// when the two disagree, or the X lands elsewhere. What STTextView's views and the
/// editor's set-up draw is `OutsideEditorCaretTests`' to check.
@MainActor
struct EditorCaretTests {
  /// A writer's document of `text`, at rev 1.
  static func document(_ text: String) -> EditorDocument {
    let document = EditorDocument(prefix: "t")
    document.send = { _ in }
    let json = try! JSONSerialization.data(withJSONObject: [
      "type": "editor-content", "rev": 1, "path": "a.swift", "media_type": "text/plain",
      "size": text.utf8.count, "sha256": "s", "modified": "m", "chunk": 0, "chunks": 1,
      "data": text,
    ])
    for line in [
      #"{"type":"editor-state","state":"ok","rev":1,"saved_rev":1}"#,
      #"{"type":"editor-role","role":"writer"}"#, String(decoding: json, as: UTF8.self),
    ] {
      document.take(EditorEvent(line: line)!)
    }
    return document
  }

  private func textView(_ text: String) -> (
    EditorTextView, NSScrollView, EditorTextComponent.Coordinator, EditorDocument
  ) {
    let document = Self.document(text)
    let (scroll, textView) = EditorTextBuilder.make()
    scroll.frame = NSRect(x: 0, y: 0, width: 400, height: 200)
    let coordinator = EditorTextComponent.Coordinator(document: document)
    coordinator.attach(textView)
    textView.setEditable(true)
    textView.textLayoutManager.ensureLayout(for: textView.textLayoutManager.documentRange)
    scroll.layoutSubtreeIfNeeded()
    return (textView, scroll, coordinator, document)
  }

  /// Each step replays the walk from the top, so the arrows keep their column as they
  /// would; then an X is typed where the cursor stands, measured, and taken out again.
  @Test func theCursorStandsWhereTheNextKeyTypesAtEveryStepOfTheArrows() throws {
    let (textView, scroll, coordinator, document) = textView(CaretProbe.text)
    defer { withExtendedLifetime((scroll, coordinator, document)) {} }
    let manager = textView.textLayoutManager
    for step in CaretProbe.moves.indices {
      manager.ensureLayout(for: manager.documentRange)
      textView.textSelection = NSRange(location: 0, length: 0)
      for move in CaretProbe.moves[...step] { move.perform(on: textView) }
      let offset = textView.textSelection.location
      let caret = try #require(CaretProbe.caretFrame(textView), "no cursor at step \(step)")
      textView.insertText("X", replacementRange: NSRange(location: NSNotFound, length: 0))
      manager.ensureLayout(for: manager.documentRange)
      #expect(
        CaretProbe.character(at: offset, in: textView) == "X",
        "the X typed at the cursor after \(CaretProbe.moves[...step].map(\.rawValue))")
      let typed = try #require(CaretProbe.place(of: offset, in: textView))
      #expect(
        CaretProbe.matches(caret, typed),
        CaretProbe.describe(step, offset: offset, caret: caret, place: typed))
      textView.replaceCharacters(in: NSRange(location: offset, length: 1), with: "")
    }
    #expect(textView.text == CaretProbe.text, "every X taken out again")
  }

  /// The editor context's selection (084231): without the keyboard the arrows tell the
  /// context nothing; a change to the text from elsewhere tells where it moved the
  /// selection (`selectionMoved`), so the one the file's agent gets follows its edits.
  /// With the keyboard, `OutsideEditorCaretTests` has the arrows told.
  @Test func aChangeFromElsewhereTellsWhereItMovedTheSelection() throws {
    let told = SelectionsTold()
    let controller = EditorTextController()
    controller.selectionChanged = { told.changed.append($0) }
    controller.selectionMoved = { told.moved.append($0) }
    let document = Self.document(CaretProbe.text)
    let host = EditorTextHost(document: document, controller: controller, editable: true)
    defer { host.detach() }
    host.scrollView.frame = NSRect(x: 0, y: 0, width: 400, height: 200)
    let textView = try #require(host.scrollView.documentView as? EditorTextView)
    textView.textLayoutManager.ensureLayout(for: textView.textLayoutManager.documentRange)
    host.scrollView.layoutSubtreeIfNeeded()
    textView.textSelection = NSRange(location: 0, length: 0)
    for move in [CaretProbe.Move.right, .right, .down] { move.perform(on: textView) }
    let before = textView.textSelection
    #expect(before.location > 2, "the arrows moved it")
    #expect(told.changed.isEmpty, "no keyboard: nothing told")
    #expect(told.moved.isEmpty, "the text hasn't changed")

    document.take(
      EditorEvent(
        line:
          #"{"type":"editor-changes","rev":2,"base_rev":1,"changes":[{"from":0,"to":0,"text":"// "}],"origin":"disk"}"#
      )!)
    #expect(textView.text?.hasPrefix("// func") == true)
    #expect(told.moved.last == NSRange(location: before.location + 3, length: before.length))
    #expect(told.changed.isEmpty)
  }
}

/// What an editor's controller told of its selection, in order.
@MainActor
final class SelectionsTold {
  var changed: [NSRange] = []
  var moved: [NSRange] = []
}

/// The cursor against typing in a real window, outside the sandbox: real arrow-key events
/// to the text view as first responder, and the insertion point view STTextView really
/// draws, measured after each key against where the next key would type in the fragment
/// view really drawing its line. Both are found by their type names (STTextView's own,
/// internal to it) and measured in the text view's coordinates, so the editor's set-up
/// (the gutter, insets, the scroll view) counts.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideEditorCaretTests {
  private func settle(_ window: NSWindow) async throws {
    try await Task.sleep(for: .milliseconds(50))
    window.contentView?.layoutSubtreeIfNeeded()
    window.displayIfNeeded()
  }

  /// Sends a key down to the text view, as the window would.
  private func press(_ characters: String, code: UInt16, flags: NSEvent.ModifierFlags = [],
    to textView: EditorTextView) throws
  {
    let event = try #require(
      NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
        windowNumber: textView.window?.windowNumber ?? 0, context: nil, characters: characters,
        charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
    textView.keyDown(with: event)
  }

  private func press(_ move: CaretProbe.Move, to textView: EditorTextView) throws {
    let key = move.key
    try press(
      String(Character(UnicodeScalar(UInt32(key.character))!)), code: key.code,
      flags: [.function, .numericPad], to: textView)
  }

  /// The views under `view` of STTextView's type `name`.
  private func views(named name: String, in view: NSView) -> [NSView] {
    view.subviews.flatMap { sub in
      String(describing: type(of: sub)) == name ? [sub] : views(named: name, in: sub)
    }
  }

  /// Where the character at `offset` is drawn: its leading edge and its line, from the
  /// `STTextLayoutFragmentView` drawing its layout fragment (which draws it at its own
  /// origin), in the text view's coordinates.
  private func drawnPlace(of offset: Int, in textView: EditorTextView) -> (
    x: CGFloat, line: CGRect
  )? {
    guard let at = CaretProbe.location(offset, in: textView),
      let found = CaretProbe.lineFragment(at: at, in: textView)
    else { return nil }
    let drawing = views(named: "STTextLayoutFragmentView", in: textView).first { view in
      Mirror(reflecting: view).children.contains {
        $0.label == "layoutFragment" && ($0.value as AnyObject) === found.fragment
      }
    }
    guard let drawing else { return nil }
    let frame = drawing.convert(drawing.bounds, to: textView)
    let x =
      frame.minX + found.line.typographicBounds.minX
      + found.line.locationForCharacter(at: found.index).x
    return (x, frame)
  }

  /// The arrows, pressed with the keyboard in the text, tell the editor context where
  /// they took the selection (`selectionChanged`, 084231), key by key.
  @Test func theArrowKeysTellTheSelectionAsTheyMoveIt() async throws {
    _ = NSApplication.shared
    let size = NSSize(width: 600, height: 300)
    let window = QuietWindow(
      contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .resizable],
      backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    let told = SelectionsTold()
    let controller = EditorTextController()
    controller.selectionChanged = { told.changed.append($0) }
    controller.selectionMoved = { told.moved.append($0) }
    let host = EditorTextHost(
      document: EditorCaretTests.document(CaretProbe.text), controller: controller,
      editable: true)
    defer { host.detach() }
    host.scrollView.frame = NSRect(origin: .zero, size: size)
    let content = NSView(frame: NSRect(origin: .zero, size: size))
    content.addSubview(host.scrollView)
    window.contentView = content
    let textView = try #require(host.scrollView.documentView as? EditorTextView)
    window.orderFront(nil)
    #expect(window.makeFirstResponder(textView))
    textView.textSelection = NSRange(location: 0, length: 0)
    try await settle(window)
    for move in [CaretProbe.Move.right, .right, .down, .down, .left] {
      try press(move, to: textView)
      try await settle(window)
      #expect(told.changed.last == textView.textSelection, "told after \(move)")
    }
    #expect(told.changed.last?.location ?? 0 > 0, "the arrows moved it")
    #expect(told.moved.isEmpty, "with the keyboard, every place is told as a change")
  }

  @Test func theDrawnCursorFollowsTheArrowKeysToWhereTypingLands() async throws {
    _ = NSApplication.shared
    let size = NSSize(width: 600, height: 300)
    // The text draws its cursor only in the key window; a quiet window never is one.
    let window = KeyQuietWindow(
      contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .resizable],
      backing: .buffered, defer: false)
    window.actsAsKey = true
    window.isReleasedWhenClosed = false
    defer { window.close() }
    let (scroll, textView) = EditorTextBuilder.make()
    scroll.frame = NSRect(origin: .zero, size: size)
    let content = NSView(frame: NSRect(origin: .zero, size: size))
    content.addSubview(scroll)
    window.contentView = content
    textView.text = CaretProbe.text
    textView.setEditable(true)
    window.orderFront(nil)
    #expect(window.makeFirstResponder(textView))
    textView.textSelection = NSRange(location: 0, length: 0)
    try await settle(window)
    #expect(textView.inputContext != nil, "keys reach the text through its input context")

    var offset = 0
    var caret = CGRect.null
    for (step, move) in CaretProbe.moves.enumerated() {
      try press(move, to: textView)
      try await settle(window)
      offset = textView.textSelection.location
      let drawn = views(named: "STInsertionPointView", in: textView)
      #expect(drawn.count == 1, "one cursor drawn at step \(step), not \(drawn.count)")
      let view = try #require(drawn.first, "no cursor drawn at step \(step)")
      caret = view.convert(view.bounds, to: textView)
      // Where the next key types: the leading edge of the character the cursor stands
      // before (a newline at a line's end); at the very end there is none until one is typed.
      guard offset < (CaretProbe.text as NSString).length else { continue }
      let next = try #require(
        drawnPlace(of: offset, in: textView), "no line drawn for offset \(offset) at step \(step)")
      #expect(
        CaretProbe.matches(caret, next),
        CaretProbe.describe(step, offset: offset, caret: caret, place: next))
    }

    // A real key typed where the walk ends lands where the cursor was drawn.
    try press("X", code: 7, to: textView)
    try await settle(window)
    #expect(textView.textSelection.location == offset + 1, "the cursor past the X")
    #expect(CaretProbe.character(at: offset, in: textView) == "X", "the X typed at the cursor")
    let typed = try #require(drawnPlace(of: offset, in: textView), "no line drawn for the X")
    #expect(
      CaretProbe.matches(caret, typed),
      CaretProbe.describe(CaretProbe.moves.count - 1, offset: offset, caret: caret, place: typed))
  }
}
