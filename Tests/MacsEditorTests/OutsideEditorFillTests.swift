import AppKit
import MacsTestSupport
import Testing

@testable import MacsEditor

/// The editor's text fills its pane at every window size (v1.92.2, the human): STTextView sizes
/// its view to its text, so a short file's view stopped short of the pane's foot, showing
/// the window below it, and a click there missed the text. Host-only: real windows.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideEditorFillTests {
  /// An editor's scroll view in a window of `size`, holding `text`.
  private func window(_ text: String, size: NSSize) async throws -> (
    NSWindow, NSScrollView, EditorTextView
  ) {
    _ = NSApplication.shared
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
    textView.text = text
    window.orderFront(nil)
    try await settle(window)
    return (window, scroll, textView)
  }

  private func settle(_ window: NSWindow) async throws {
    try await Task.sleep(for: .milliseconds(150))
    window.contentView?.layoutSubtreeIfNeeded()
    window.displayIfNeeded()
  }

  private func resize(_ window: NSWindow, to size: NSSize) async throws {
    window.setContentSize(size)
    try await settle(window)
  }

  private func clipHeight(_ scroll: NSScrollView) -> CGFloat { scroll.contentView.bounds.height }

  @Test func aShortFileFillsThePaneAtEverySize() async throws {
    let (window, scroll, textView) = try await window(
      "# Notes\nTwo lines.\n", size: NSSize(width: 600, height: 400))
    defer { window.close() }
    #expect(textView.frame.height >= clipHeight(scroll))
    // Taller: the text view grows with it.
    try await resize(window, to: NSSize(width: 600, height: 800))
    #expect(clipHeight(scroll) > 700)
    #expect(textView.frame.height >= clipHeight(scroll))
    // Shorter: it shrinks too, leaving nothing to scroll.
    try await resize(window, to: NSSize(width: 600, height: 250))
    #expect(abs(textView.frame.height - clipHeight(scroll)) < 1)
    // A click below the last line lands in the text view.
    let below = NSPoint(x: 200, y: 20)  // near the foot of the (unflipped) window
    let hit = try #require(window.contentView?.hitTest(below))
    #expect(hit === textView || hit.isDescendant(of: textView))
    // The scroll view paints the text's background too.
    #expect(scroll.drawsBackground)
    #expect(scroll.backgroundColor == .textBackgroundColor)
  }

  @Test func aLongFileStaysTallerThanThePane() async throws {
    let text = (1...300).map { "line \($0)" }.joined(separator: "\n")
    let (window, scroll, textView) = try await window(text, size: NSSize(width: 600, height: 400))
    defer { window.close() }
    #expect(textView.frame.height > clipHeight(scroll) * 3)
    try await resize(window, to: NSSize(width: 600, height: 800))
    #expect(textView.frame.height > clipHeight(scroll))
  }
}
