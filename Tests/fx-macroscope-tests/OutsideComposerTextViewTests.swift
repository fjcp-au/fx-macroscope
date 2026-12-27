import AppKit
import MacsTestSupport
import MicroProtocol
import SwiftUI
import Testing

@testable import fx_macroscope

/// The composer's text past its cap (M1, backlog `20261123004528`; the human, 23 Nov): the
/// field stops growing at ten lines, and then the wheel and trackpad scroll it, with a
/// scroller. Host-only: it needs a real window.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideComposerTextViewTests {
  /// The composer's text view alone, holding `text`, in a window 320 points wide.
  private func host(_ text: String) async throws -> (NSWindow, NSScrollView) {
    let view = ComposerTextView(
      text: .constant(text), focused: .constant(false), focusRequest: 0,
      placeholder: "Message"
    ) {}
      .frame(width: 300)
      .fixedSize(horizontal: false, vertical: true)
      .padding(10)
    let window = QuietWindow(
      contentRect: NSRect(x: 0, y: 0, width: 320, height: 400),
      styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let hosting = NSHostingView(rootView: view)
    window.contentView = hosting
    window.orderFront(nil)
    try await Task.sleep(for: .milliseconds(400))
    hosting.layoutSubtreeIfNeeded()
    let scroll = try #require(find(in: hosting))
    return (window, scroll)
  }

  private func find(in view: NSView) -> ComposerScrollView? {
    if let scroll = view as? ComposerScrollView { return scroll }
    for child in view.subviews {
      if let found = find(in: child) { return found }
    }
    return nil
  }

  /// A mouse wheel's notch, `dy` lines. A trackpad's phased gesture can't be driven here:
  /// AppKit's gesture scrolling needs the window on a screen, and test windows are off
  /// every screen; both reach the same `scrollWheel(with:)` of the scroll view.
  private func wheel(_ dy: Int32) -> NSEvent {
    let event = CGEvent(
      scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: dy, wheel2: 0,
      wheel3: 0)!
    return NSEvent(cgEvent: event)!
  }

  @Test("a short text: one line, nothing to scroll")
  func shortText() async throws {
    let (window, scroll) = try await host("hello")
    defer { window.close() }
    let line = ComposerTextMetrics.lineHeight(ComposerTextView.font)
    #expect(abs(scroll.frame.height - line) < 1, "\(scroll.frame)")
    #expect(scroll.verticalScroller?.isHidden ?? true, "no scroller for one line")
  }

  /// From macs/reviewer-2's review: the height is measured with TextKit 1 and drawn with
  /// TextKit 2; between one line and the cap, a point's difference would show a hairline
  /// scroller and clip the last line.
  @Test("five lines: five lines high, all shown, no scroller")
  func fiveLines() async throws {
    let text = (1...5).map { "line \($0)" }.joined(separator: "\n")
    let (window, scroll) = try await host(text)
    defer { window.close() }
    let line = ComposerTextMetrics.lineHeight(ComposerTextView.font)
    #expect(abs(scroll.frame.height - line * 5) < 1, "five lines: \(scroll.frame)")
    let document = try #require(scroll.documentView)
    #expect(
      document.frame.height <= scroll.contentView.bounds.height + 0.5,
      "all shown: \(document.frame) in \(scroll.contentView.bounds)")
    #expect(scroll.verticalScroller?.isHidden ?? true, "no scroller under the cap")
  }

  /// From macs/reviewer-2's review: text typed, then replaced from outside (a send
  /// clearing the field): ⌘Z has no stale typing to replay on the new text.
  @Test("typed, then cleared from outside: nothing stale to undo")
  func undoAfterAClear() async throws {
    let box = ComposerTextBox()
    let view = ComposerTextView(
      text: Binding(get: { box.text }, set: { box.text = $0 }), focused: .constant(false),
      focusRequest: 0, placeholder: "Message"
    ) {}
    let window = QuietWindow(
      contentRect: NSRect(x: 0, y: 0, width: 320, height: 200),
      styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    let hosting = NSHostingView(rootView: view.frame(width: 300))
    window.contentView = hosting
    window.orderFront(nil)
    try await Task.sleep(for: .milliseconds(300))
    let scroll = try #require(find(in: hosting))
    let textView = try #require(scroll.documentView as? ComposerNSTextView)
    window.makeFirstResponder(textView)
    textView.insertText("hello there", replacementRange: NSRange(location: NSNotFound, length: 0))
    try await Task.sleep(for: .milliseconds(100))
    #expect(box.text == "hello there")
    let undo = try #require(textView.undoManager)
    #expect(undo.canUndo, "typing is undoable")

    // The send clears the field through the binding.
    box.text = ""
    hosting.rootView = view.frame(width: 300)
    hosting.layoutSubtreeIfNeeded()
    try await Task.sleep(for: .milliseconds(100))
    #expect(textView.string == "")
    #expect(!undo.canUndo, "the old typing's undos are gone")
    if undo.canUndo { undo.undo() }
    #expect(textView.string == "")
  }

  @Test("past ten lines: capped, with a scroller, and the wheel scrolls it")
  func overflowScrolls() async throws {
    let text = (1...30).map { "line \($0)" }.joined(separator: "\n")
    let (window, scroll) = try await host(text)
    defer { window.close() }
    let line = ComposerTextMetrics.lineHeight(ComposerTextView.font)
    #expect(abs(scroll.frame.height - line * 10) < 1, "capped at ten lines: \(scroll.frame)")
    let document = try #require(scroll.documentView)
    #expect(document.frame.height > scroll.contentView.bounds.height + line * 10)
    #expect(scroll.verticalScroller?.isHidden == false, "a scroller shows")

    let before = scroll.contentView.bounds.origin.y
    for _ in 0..<5 {
      scroll.scrollWheel(with: wheel(-3))
      try await Task.sleep(for: .milliseconds(20))
    }
    try await Task.sleep(for: .milliseconds(300))
    #expect(scroll.contentView.bounds.origin.y > before + 50, "scrolled down")
  }

  /// A real key press, sent through the window as AppKit sends a typed key.
  /// Posted, as the keyboard's would be, never sent to the window here: Tab opens AppKit's
  /// completion list, whose own loop waits for the next event, so an Escape sent directly
  /// from the test would never come and the test would hang.
  private func press(_ characters: String, code: UInt16, in window: NSWindow) async throws {
    for type in [NSEvent.EventType.keyDown, .keyUp] {
      let event = try #require(
        NSEvent.keyEvent(
          with: type, location: .zero, modifierFlags: [],
          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
          context: nil, characters: characters, charactersIgnoringModifiers: characters,
          isARepeat: false, keyCode: code))
      NSApp.postEvent(event, atStart: false)
    }
    try await Task.sleep(for: .milliseconds(200))
  }

  /// The windows showing besides `window`: the completion list is one of its own.
  private func others(than window: NSWindow) -> [NSWindow] {
    NSApp.windows.filter { $0 !== window && $0.isVisible }
  }

  /// Item 125656: Tab on a command line opens the completion list; the first Escape closes
  /// it and goes no further, and only the next one is passed up the responder chain (it
  /// interrupts nothing since 061834: only Command-period does). Real Tab and Escape key
  /// presses, so the text view's own key bindings route them.
  @Test("the completion list: Escape closes it first, then goes up the chain")
  func escapeClosesTheList() async throws {
    let box = ComposerTextBox()
    box.text = "/re"
    let ui = MicaHelloUI(completions: ["remember", "rename", "restart"])
    let view = ComposerTextView(
      text: Binding(get: { box.text }, set: { box.text = $0 }), focused: .constant(false),
      focusRequest: 0, placeholder: "Message", slashUI: ui
    ) {}
    let window = EscapeCountingWindow(
      contentRect: NSRect(x: 0, y: 0, width: 320, height: 200),
      styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    let hosting = NSHostingView(rootView: view.frame(width: 300))
    window.contentView = hosting
    window.makeKeyAndOrderFront(nil)
    try await Task.sleep(for: .milliseconds(300))
    let scroll = try #require(find(in: hosting))
    let textView = try #require(scroll.documentView as? ComposerNSTextView)
    window.makeFirstResponder(textView)
    textView.setSelectedRange(NSRange(location: 3, length: 0))
    let before = others(than: window).count

    try await press("\t", code: 48, in: window)
    #expect(textView.completionListOpen, "Tab on /re opens the list")
    #expect(others(than: window).count > before, "the list's window shows")
    #expect(window.firstResponder === textView, "Tab kept the keyboard")
    #expect(box.text.hasPrefix("/re"), "nothing typed: \(box.text)")

    try await press("\u{1b}", code: 53, in: window)
    #expect(!textView.completionListOpen, "the first Escape closes the list")
    #expect(others(than: window).count == before, "its window is gone")
    #expect(window.escapes == 0, "and goes no further")

    try await press("\u{1b}", code: 53, in: window)
    #expect(window.escapes == 1, "the next Escape does")
    #expect(!textView.completionListOpen, "and opens no new list")
  }
}

/// A window that counts the Escapes the responder chain passes up to it.
@MainActor final class EscapeCountingWindow: NSWindow {
  var escapes = 0
  override func cancelOperation(_ sender: Any?) { escapes += 1 }
}

/// The text a test drives the composer with, as a binding over it.
@MainActor final class ComposerTextBox {
  var text = ""
}
