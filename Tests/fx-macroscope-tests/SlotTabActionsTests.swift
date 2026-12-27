import AppKit
import Testing

@testable import fx_macroscope

/// A tab's hover buttons, Close and Pop Out, reached without the pointer (153335): as
/// VoiceOver's actions on the tab, and as keys on a focused tab.
@MainActor
@Suite("Slot tab actions")
struct SlotTabActionsTests {
  /// What a tab's closures were called for.
  final class Calls {
    var names: [String] = []
  }

  private func tab(close: Bool, popOut: Bool, calls: Calls) -> PanelTabView {
    PanelTabView(
      PanelTabView.Model(
        title: "shell", symbol: nil, isSelected: false, help: "shell", accessibility: "shell",
        progress: nil,
        popOut: popOut ? { calls.names.append("popOut") } : nil,
        close: close ? { calls.names.append("close") } : nil,
        select: { calls.names.append("select") }))
  }

  private func key(_ characters: String, _ modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
    try #require(
      NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0,
        context: nil, characters: characters, charactersIgnoringModifiers: characters,
        isARepeat: false, keyCode: 0))
  }

  private static let delete = "\u{7F}"
  private static let forwardDelete = String(Character(UnicodeScalar(NSDeleteFunctionKey)!))

  @Test("the actions follow the model: none, either or both", arguments: [
    (false, false), (true, false), (false, true), (true, true),
  ])
  func theActionsFollowTheModel(close: Bool, popOut: Bool) {
    let calls = Calls()
    let actions = tab(close: close, popOut: popOut, calls: calls).accessibilityCustomActions() ?? []
    var expected: [String] = []
    if close { expected.append(SlotHeader.closeTitle) }
    if popOut { expected.append(ColumnHeaderLook.popOutTitle) }
    #expect(actions.map(\.name) == expected)
  }

  @Test("each action calls its closure")
  func eachActionCallsItsClosure() throws {
    let calls = Calls()
    let actions = tab(close: true, popOut: true, calls: calls).accessibilityCustomActions() ?? []
    for action in actions {
      #expect(action.handler?() == true)
    }
    #expect(calls.names == ["close", "popOut"])
  }

  @Test("each key calls its closure")
  func eachKeyCallsItsClosure() throws {
    let calls = Calls()
    let view = tab(close: true, popOut: true, calls: calls)
    #expect(view.performKey(try key(" ")))
    #expect(view.performKey(try key(Self.delete)))
    #expect(view.performKey(try key(Self.forwardDelete)))
    #expect(view.performKey(try key("\r", .option)))
    #expect(calls.names == ["select", "close", "close", "popOut"])
  }

  @Test("a key does nothing when its closure isn't set")
  func aKeyDoesNothingWithoutItsClosure() throws {
    let calls = Calls()
    let view = tab(close: false, popOut: false, calls: calls)
    #expect(!view.performKey(try key(Self.delete)))
    #expect(!view.performKey(try key(Self.forwardDelete)))
    #expect(!view.performKey(try key("\r", .option)))
    #expect(calls.names.isEmpty)
  }

  @Test("other keys and modifiers go on up the chain")
  func otherKeysGoOn() throws {
    let calls = Calls()
    let view = tab(close: true, popOut: true, calls: calls)
    #expect(!view.performKey(try key("\r")))
    #expect(!view.performKey(try key(" ", .command)))
    #expect(!view.performKey(try key(Self.delete, .command)))
    #expect(!view.performKey(try key("a")))
    #expect(calls.names.isEmpty)
  }

  @Test("Tab reaches a tab only with keyboard navigation on")
  func tabReachesATabOnlyWithKeyboardNavigation() {
    let saved = PanelTabView.keyboardNavigation
    defer { PanelTabView.keyboardNavigation = saved }
    let view = tab(close: true, popOut: true, calls: Calls())
    PanelTabView.keyboardNavigation = { false }
    #expect(!view.acceptsFirstResponder)
    #expect(!view.canBecomeKeyView)
    PanelTabView.keyboardNavigation = { true }
    #expect(view.acceptsFirstResponder)
    #expect(view.canBecomeKeyView)
  }

  @Test("a closed tab's keyboard goes to the tab at its place, else the last, else none",
    arguments: [
      (focused: 1, count: 2, expected: Optional(1)),
      (focused: 0, count: 2, expected: Optional(0)),
      (focused: 2, count: 2, expected: Optional(1)),
      (focused: 0, count: 0, expected: nil),
    ])
  func focusGoesToTheNeighbour(focused: Int, count: Int, expected: Int?) {
    #expect(PanelTabStrip.focusIndex(focused: focused, count: count) == expected)
  }
}
