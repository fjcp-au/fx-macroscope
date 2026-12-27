import AppKit
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// The Return rule in the composer's text view (175512): Option-, Shift-, Control- and
/// Command-Return break the line in every `ComposerTextView`, the question card's answer
/// box included; a bare Return is left for the delegate's submit. The key monitor itself
/// can't be reached by a test, so `takesReturn(_:)` is called with real key events.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideComposerReturnTests {
  /// A text view first responder in a window, holding `text`.
  private func rig(_ text: String = "ab") -> (NSWindow, ComposerNSTextView) {
    let window = QuietWindow(
      contentRect: NSRect(x: 0, y: 0, width: 300, height: 100),
      styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let textView = ComposerNSTextView(usingTextLayoutManager: true)
    textView.frame = NSRect(x: 0, y: 0, width: 300, height: 100)
    textView.isEditable = true
    window.contentView = textView
    textView.string = text
    textView.setSelectedRange(NSRange(location: text.count, length: 0))
    window.makeFirstResponder(textView)
    return (window, textView)
  }

  private func returnKey(_ flags: NSEvent.ModifierFlags, in window: NSWindow) throws -> NSEvent {
    try #require(
      NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
        windowNumber: window.windowNumber, context: nil, characters: "\r",
        charactersIgnoringModifiers: "\r", isARepeat: false,
        keyCode: ComposerReturnKey.returnKeyCode))
  }

  @Test(arguments: [
    NSEvent.ModifierFlags.option, .shift, .control, .command, [.option, .shift],
  ])
  func aModifiedReturnBreaksTheLine(flags: NSEvent.ModifierFlags) throws {
    let (window, textView) = rig()
    let took = textView.takesReturn(try returnKey(flags, in: window))
    #expect(took)
    #expect(textView.string == "ab\n")
  }

  @Test func aBareReturnIsLeftForSubmit() throws {
    let (window, textView) = rig()
    let took = textView.takesReturn(try returnKey([], in: window))
    #expect(!took)
    #expect(textView.string == "ab")
  }

  @Test func optionReturnGoesToTheHookFirst() throws {
    let (window, textView) = rig()
    var asked = 0
    textView.optionReturn = {
      asked += 1
      return true
    }
    let took = textView.takesReturn(try returnKey(.option, in: window))
    #expect(took)
    #expect(asked == 1)
    #expect(textView.string == "ab")
  }

  @Test func aHookThatDeclinesLetsTheLineBreak() throws {
    let (window, textView) = rig()
    textView.optionReturn = { false }
    #expect(textView.takesReturn(try returnKey(.option, in: window)))
    #expect(textView.string == "ab\n")
  }

  @Test func shiftReturnNeverAsksTheHook() throws {
    let (window, textView) = rig()
    var asked = 0
    textView.optionReturn = {
      asked += 1
      return true
    }
    #expect(textView.takesReturn(try returnKey(.shift, in: window)))
    #expect(asked == 0)
    #expect(textView.string == "ab\n")
  }

  @Test func anotherWindowsOrViewsReturnIsNotTaken() throws {
    let (window, textView) = rig()
    let (other, _) = rig()
    #expect(!textView.takesReturn(try returnKey(.option, in: other)))
    window.makeFirstResponder(nil)
    #expect(!textView.takesReturn(try returnKey(.option, in: window)))
    #expect(textView.string == "ab")
  }
}
