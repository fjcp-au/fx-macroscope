import AppKit
import Testing
import MacsTestSupport

@testable import fx_macroscope
import MacsModel

/// ⇧⌘R sits on both Start and Restart in the Agent menu (the agent menus design): only one
/// is enabled at a time, and AppKit fires the enabled one. Outside the sandbox: it needs
/// AppKit's key handling.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs AppKit's key handling; run via swift-test-outside"))
struct OutsideAgentMenuKeyTests {
  /// Stands in for the agent items' target: enables only `enabled`, and records what fires.
  @MainActor final class KeyRecorder: NSObject, NSMenuItemValidation {
    var enabled = ""
    var fired: [String] = []
    @objc func fire(_ sender: NSMenuItem) { fired.append(sender.title) }
    func validateMenuItem(_ item: NSMenuItem) -> Bool { item.title == enabled }
  }

  /// AppKit matches an item's "r" with ⇧ in its mask against the event's characters
  /// ignoring modifiers, "r", and the ⇧ in its flags: an event saying "R" there matches
  /// nothing (measured on macOS 27; the test never passed with it).
  private func shiftCommandR() throws -> NSEvent {
    try #require(
      NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: [.command, .shift], timestamp: 0,
        windowNumber: 0, context: nil, characters: "R", charactersIgnoringModifiers: "r",
        isARepeat: false, keyCode: 15))
  }

  @Test func shiftCommandRFiresWhicheverOfStartAndRestartIsEnabled() throws {
    _ = NSApplication.shared
    let owner = AgentMenuOwner(
      manager: WindowManager(
        notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil)))
    let recorder = KeyRecorder()
    for title in ["Start", "Restart"] {
      let item = try #require(owner.menu.item(withTitle: title))
      item.target = recorder
      item.action = #selector(KeyRecorder.fire(_:))
    }
    recorder.enabled = "Restart"
    #expect(owner.menu.performKeyEquivalent(with: try shiftCommandR()))
    #expect(recorder.fired == ["Restart"])
    recorder.enabled = "Start"
    #expect(owner.menu.performKeyEquivalent(with: try shiftCommandR()))
    #expect(recorder.fired == ["Restart", "Start"])
  }
}
