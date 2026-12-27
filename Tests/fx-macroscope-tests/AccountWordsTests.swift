import AppKit
import Foundation
import MacsModel
import MacsSharedCore
import MicroProtocol
import SwiftUI
import Testing

@testable import fx_macroscope

/// The account words' line breaks (umacs-5, backlog 104322). The Pacer pane's Accounts grid
/// is laid out at the column's least width, and each words cell is wide enough for its
/// longest word; laid out with TextKit at that cell's width, in the pane's monospaced font, a
/// line breaks only at a space, never inside a time. Inside the sandbox: no window.
/// `OutsidePacerPaneSnapshotTests` draws the pane at that width for the eye.
struct AccountWordsTests {
  /// The Accounts grid's words font: the body size, monospaced (`.monospaced()`).
  static var font: NSFont {
    NSFont.monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
  }

  /// The snapshot test's pane: account words with times in a pinned time zone.
  @MainActor static func fixturePane() -> PacerPane {
    OutsidePacerPaneSnapshotTests.pane(speed: "on-course")
  }

  /// The words the Pacer pane shows for the snapshot test's accounts.
  @MainActor static func fixtureWords() -> [String] {
    fixturePane().accountRows.flatMap { $0.windows.map(\.words) }
  }

  /// `text`'s lines as TextKit breaks it at `width`.
  static func lines(_ text: String, width: CGFloat) -> [String] {
    let storage = NSTextStorage(string: text, attributes: [.font: font])
    let layout = NSLayoutManager()
    let container = NSTextContainer(
      size: NSSize(width: width, height: .greatestFiniteMagnitude))
    container.lineFragmentPadding = 0
    layout.addTextContainer(container)
    storage.addLayoutManager(layout)
    layout.ensureLayout(for: container)
    var lines: [String] = []
    var glyph = 0
    while glyph < layout.numberOfGlyphs {
      var range = NSRange()
      _ = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: &range)
      let characters = layout.characterRange(forGlyphRange: range, actualGlyphRange: nil)
      lines.append((text as NSString).substring(with: characters))
      glyph = NSMaxRange(range)
    }
    return lines
  }

  /// The lines of `lines` that end inside a word: every line but the last should end in a space.
  static func breaksInsideAWord(_ lines: [String]) -> [String] {
    lines.dropLast().filter { !$0.hasSuffix(" ") }
  }

  /// The widest of `text`'s words, drawn alone.
  static func widestWord(_ text: String) -> CGFloat {
    text.split(separator: " ")
      .map { NSAttributedString(string: String($0), attributes: [.font: font]).size().width }
      .max() ?? 0
  }

  // MARK: The pane's cell

  /// The width the Accounts grid's words cells get in the pane at the column's least width:
  /// the grid drawn by `ImageRenderer` in the room the pane's padding leaves, each cell's
  /// width read through `accountWordsWidths`, and the narrowest returned.
  @MainActor static func wordsCellWidth() -> CGFloat? {
    let widths = AccountWordsWidths()
    let grid = PacerPaneContent(pane: fixturePane()) { EmptyView() }.accountsGrid
      .environment(\.accountWordsWidths, widths)
    let renderer = ImageRenderer(content: grid)
    let room = MainSplitViewController.detailMinimum - 2 * PacerPaneContent<EmptyView>.padding
    renderer.proposedSize = ProposedViewSize(width: room, height: nil)
    _ = renderer.cgImage
    return widths.widths.min()
  }

  /// The human's bug at 300 pt: the cell was about 71 pt, so `11:00+11:00` split at its colon.
  @MainActor @Test func atTheLeastWidthEachTimeStaysOnOneLine() throws {
    let all = Self.fixtureWords()
    #expect(all.contains { $0.contains(":") }, "the words hold a time")
    let cell = try #require(Self.wordsCellWidth(), "the pane records its words cells")
    for words in all {
      #expect(cell >= Self.widestWord(words), "\(words): the \(cell) pt cell is narrower than a word")
      let lines = Self.lines(AccountWords.shown(words), width: cell)
      let inside = Self.breaksInsideAWord(lines)
      #expect(inside.isEmpty, "\(words) in the \(cell) pt cell breaks inside a word: \(lines)")
    }
  }

  // MARK: The breaks

  /// At every width from just past the longest word's to the column's least, the shown words
  /// break only at a space.
  @MainActor @Test func aLineBreaksOnlyAtASpace() {
    let all = Self.fixtureWords()
    #expect(!all.isEmpty, "the accounts have windows")
    var wrapped = false
    for words in all {
      let shown = AccountWords.shown(words)
      let narrowest = Int(Self.widestWord(words).rounded(.up)) + 2
      for width in stride(from: narrowest, through: Int(MainSplitViewController.detailMinimum), by: 1) {
        let lines = Self.lines(shown, width: CGFloat(width))
        wrapped = wrapped || lines.count > 1
        let inside = Self.breaksInsideAWord(lines)
        #expect(inside.isEmpty, "\(words) at \(width) pt breaks inside a word: \(lines)")
        if !inside.isEmpty { return }
      }
    }
    #expect(wrapped, "some width wraps the words, so the breaks are tried")
  }

  // MARK: The joiners

  @Test func aJoinerGoesBetweenEachWordsCharacters() {
    #expect(AccountWords.unbreakable("ab cd") == "a\u{2060}b c\u{2060}d")
    #expect(AccountWords.unbreakable("11:00") == "1\u{2060}1\u{2060}:\u{2060}0\u{2060}0")
  }

  @Test func theSpacesAndTheWordsAreKept() {
    let words = "5-hour  62% · resets 11:00+11:00 (Wed) "
    let joined = AccountWords.unbreakable(words)
    #expect(joined.replacingOccurrences(of: "\u{2060}", with: "") == words)
    #expect(joined.filter { $0 == " " }.count == words.filter { $0 == " " }.count)
    #expect(AccountWords.unbreakable("") == "")
    #expect(AccountWords.unbreakable("a") == "a", "one character needs no joiner")
  }

  @Test func thePanesShowTheUnbreakableWords() {
    #expect(AccountWords.shown("62% · 11:00") == AccountWords.unbreakable("62% · 11:00"))
  }
}
