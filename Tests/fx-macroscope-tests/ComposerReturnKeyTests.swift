import AppKit
import Testing

@testable import fx_macroscope

/// The composer's Return key: a bare Return (or keypad Enter) sends; with any of ⌘ ⇧ ⌥ ⌃,
/// alone or together, it breaks the line; an input method's composition keeps its Return.
struct ComposerReturnKeyTests {
  private static let returnKey = ComposerReturnKey.returnKeyCode
  private static let enterKey = ComposerReturnKey.keypadEnterKeyCode

  @Test(arguments: [UInt16(36), UInt16(76)])
  func aBareReturnIsLeftToSend(keyCode: UInt16) {
    #expect(!ComposerReturnKey.insertsNewline(keyCode: keyCode, modifiers: [], hasMarkedText: false))
  }

  @Test(arguments: [UInt16(36), UInt16(76)])
  func capsLockAndKeypadFlagsDoNotCountAsModifiers(keyCode: UInt16) {
    #expect(
      !ComposerReturnKey.insertsNewline(
        keyCode: keyCode, modifiers: [.capsLock, .numericPad, .function], hasMarkedText: false))
  }

  @Test(arguments: [UInt16(36), UInt16(76)])
  func anyModifierBreaksTheLine(keyCode: UInt16) {
    let each: [NSEvent.ModifierFlags] = [.command, .shift, .option, .control]
    for modifier in each {
      #expect(
        ComposerReturnKey.insertsNewline(keyCode: keyCode, modifiers: modifier, hasMarkedText: false))
    }
  }

  @Test func combinationsBreakTheLineToo() {
    let combinations: [NSEvent.ModifierFlags] = [
      [.command, .shift], [.command, .option], [.control, .shift], [.command, .shift, .option, .control],
      [.option, .numericPad],
    ]
    for modifiers in combinations {
      #expect(
        ComposerReturnKey.insertsNewline(
          keyCode: Self.returnKey, modifiers: modifiers, hasMarkedText: false))
    }
  }

  @Test func composingTextKeepsItsReturn() {
    for modifiers: NSEvent.ModifierFlags in [[], .shift, .option, .command] {
      #expect(
        !ComposerReturnKey.insertsNewline(
          keyCode: Self.returnKey, modifiers: modifiers, hasMarkedText: true))
    }
  }

  @Test func optionReturnAloneQueuesAsNew() {
    #expect(
      ComposerReturnKey.queuesAsNew(
        keyCode: Self.returnKey, modifiers: .option, hasMarkedText: false))
    for modifiers: NSEvent.ModifierFlags in [[], .shift, .command, [.option, .shift]] {
      #expect(
        !ComposerReturnKey.queuesAsNew(
          keyCode: Self.returnKey, modifiers: modifiers, hasMarkedText: false))
    }
    #expect(
      !ComposerReturnKey.queuesAsNew(
        keyCode: Self.returnKey, modifiers: .option, hasMarkedText: true))
  }

  @Test func aMergedQueuedEntryShowsAsOneLine() {
    #expect(QueuedChipText.text("one\n\ntwo\nmore") == "one · two more")
    #expect(QueuedChipText.text("plain") == "plain")
  }

  @Test func otherKeysAreNeverHandled() {
    // A, Space, Tab, Up, Down, Escape.
    for keyCode: UInt16 in [0, 49, 48, 126, 125, 53] {
      #expect(
        !ComposerReturnKey.insertsNewline(
          keyCode: keyCode, modifiers: [.command, .shift], hasMarkedText: false))
    }
  }
}
