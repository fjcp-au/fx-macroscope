import AppKit
import Foundation
import Testing

@testable import fx_macroscope
import MacsModel

/// Space in the list (153440, macs-5): Quick Look is gone, so the list leaves Space to the
/// outline's type-select, as it does any typed letter.
@MainActor
struct ListSpaceKeyTests {
  /// A list, loaded but in no window.
  private func loadedList() -> ListNavigatorController {
    let manager = WindowManager(notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.validate = { .success($0) }
    let list = ListNavigatorController(model: manager.makeModel(), manager: manager)
    _ = list.view
    return list
  }

  private func key(_ characters: String, code: UInt16) throws -> NSEvent {
    try #require(
      NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
        context: nil, characters: characters, charactersIgnoringModifiers: characters,
        isARepeat: false, keyCode: code))
  }

  @Test func spaceAndEscapeGoOnToTheOutline() throws {
    let list = loadedList()
    #expect(!list.handleKey(try key(" ", code: 49)), "Space is type-select's")
    #expect(!list.handleKey(try key("\u{1b}", code: 53)), "Escape is the outline's")
  }
}
