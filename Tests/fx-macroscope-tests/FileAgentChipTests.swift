import Foundation
import MicroProtocol
import Testing

@testable import fx_macroscope

/// A file agent's editor chip (084231, macs-7): its words, and its ✕, which holds until the
/// selection or the text's `rev` moves on.
struct FileAgentChipTests {
  private let text = "one\ntwo\nthree\n"

  private func context(_ location: Int, _ length: Int = 0, rev: Int = 1) throws -> EditorContext {
    try #require(
      EditorContext.editor(
        path: "docs/notes.txt", text: text, selected: NSRange(location: location, length: length),
        rev: rev))
  }

  @Test func theWordsSayTheCursorOrTheSelection() throws {
    #expect(FileAgentChip.words(try context(4)) == "line 2")
    #expect(FileAgentChip.words(try context(4, 3)) == "line 2 selected")
    #expect(FileAgentChip.words(try context(4, 9)) == "lines 2–3 selected")
    let long = String(repeating: "a line of text\n", count: 400)
    let tooLong = try #require(
      EditorContext.editor(
        path: "big.txt", text: long, selected: NSRange(location: 0, length: (long as NSString).length)))
    #expect(tooLong.text == nil)
    #expect(FileAgentChip.words(tooLong) == "400 lines selected (too long to send)")
  }

  @Test func theXHoldsUntilTheSelectionMoves() throws {
    var chip = FileAgentChip()
    let here = try context(4)
    #expect(chip.shown(here) == here)
    chip.dismiss(here)
    #expect(chip.shown(here) == nil, "dismissed: nothing sent, no chip")
    chip.note(here)
    #expect(chip.shown(here) == nil, "the same cursor: still dismissed")
    chip.note(nil)
    #expect(chip.shown(here) == nil, "View in front and back: still dismissed")

    let moved = try context(8)
    chip.note(moved)
    #expect(chip.shown(moved) == moved, "the cursor moved: the chip is back")
    chip.note(here)
    #expect(chip.shown(here) == here, "and back where it was: still shown")

    chip.dismiss(here)
    let edited = try context(4, rev: 2)
    chip.note(edited)
    #expect(chip.shown(edited) == edited, "the text was edited: the chip is back")

    chip.dismiss(edited)
    let selected = try context(4, 3, rev: 2)
    chip.note(selected)
    #expect(chip.shown(selected) == selected, "a selection: the chip is back")
  }
}
