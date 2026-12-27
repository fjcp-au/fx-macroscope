import Foundation
import SwiftTerm
import Testing

@testable import MacsTerminal

/// A row's place by logical lines back from the cursor (T1, 23 Nov): kept through a
/// reflow, and the same in an emulator that kept less of the history.
@MainActor
struct ShellLinePlaceTests {
  private final class Quiet: TerminalDelegate {
    func send(source: Terminal, data: ArraySlice<UInt8>) {}
  }

  private static let quiet = Quiet()

  private func terminal(cols: Int, rows: Int = 10) -> Terminal {
    var options = TerminalOptions.default
    options.scrollback = 1000
    let terminal = Terminal(delegate: Self.quiet, options: options)
    terminal.resize(cols: cols, rows: rows)
    return terminal
  }

  private func feed(_ terminal: Terminal, _ text: String) {
    terminal.feed(byteArray: Array(text.utf8))
  }

  private func text(_ terminal: Terminal, row: Int) -> String? {
    terminal.getScrollInvariantLine(row: row)?.translateToString(trimRight: true)
  }

  private static let long = String(repeating: "x", count: 50)

  /// 5 short lines, a 50-character line, "TARGET", another long line, 3 short lines.
  private func fill(_ terminal: Terminal) {
    feed(terminal, (1...5).map { "s\($0)\r\n" }.joined())
    feed(terminal, Self.long + "\r\n")
    feed(terminal, "TARGET\r\n")
    feed(terminal, Self.long + "\r\n")
    feed(terminal, "a\r\nb\r\nc\r\n")
  }

  @Test func aPlaceFindsItsLineAgainAfterAReflow() throws {
    let wide = terminal(cols: 80)
    fill(wide)
    let target = 6
    #expect(text(wide, row: target) == "TARGET")
    let place = try #require(ShellLinePlace.places(of: [target], in: wide)[target])
    #expect(place == ShellLinePlace(linesBack: 5), "c, b, a, the long line, then TARGET; the cursor's line is 0")
    wide.resize(cols: 20, rows: 10)
    let row = try #require(ShellLinePlace.rows(of: [place], in: wide)[place])
    #expect(row != target, "the long line above it now takes three rows")
    #expect(text(wide, row: row) == "TARGET")
  }

  @Test func anotherEmulatorWithLessHistoryAndAnotherWidthAgrees() throws {
    let full = terminal(cols: 80)
    feed(full, (1...40).map { "early \($0)\r\n" }.joined())
    fill(full)
    let target = 46
    #expect(text(full, row: target) == "TARGET")
    let place = try #require(ShellLinePlace.places(of: [target], in: full)[target])
    let late = terminal(cols: 20)
    fill(late)
    let row = try #require(ShellLinePlace.rows(of: [place], in: late)[place])
    #expect(text(late, row: row) == "TARGET")
  }

  @Test func aPlacePastWhatAnEmulatorKeptHasNoRow() throws {
    let full = terminal(cols: 80)
    feed(full, "FIRST\r\n")
    fill(full)
    let place = try #require(ShellLinePlace.places(of: [0], in: full)[0])
    let late = terminal(cols: 80)
    fill(late)
    #expect(ShellLinePlace.rows(of: [place], in: late)[place] == nil)
  }

  @Test func aRowBelowTheCursorKeepsItsDistance() throws {
    let terminal = terminal(cols: 80)
    fill(terminal)
    let cursor = ShellLinePlace.cursorRow(of: terminal)
    let place = try #require(ShellLinePlace.places(of: [cursor + 1], in: terminal)[cursor + 1])
    #expect(place.linesBack == -1)
    #expect(ShellLinePlace.rows(of: [place], in: terminal)[place] == cursor + 1)
  }

  @Test func aWrappedRowKeepsItsRowInItsLine() throws {
    let terminal = terminal(cols: 20)
    fill(terminal)
    // The first long line: rows 5, 6, 7 at 20 columns; its second row.
    #expect(terminal.getScrollInvariantLine(row: 6)?.isWrapped == true)
    let place = try #require(ShellLinePlace.places(of: [6], in: terminal)[6])
    #expect(place.rowInLine == 1)
    #expect(ShellLinePlace.rows(of: [place], in: terminal)[place] == 6)
    terminal.resize(cols: 80, rows: 10)
    #expect(ShellLinePlace.rows(of: [place], in: terminal)[place] == 5, "one row now: its last")
  }

  @Test func theCursorRowIgnoresHowTheViewIsScrolled() {
    let terminal = terminal(cols: 80)
    feed(terminal, (1...30).map { "l\($0)\r\n" }.joined())
    let cursor = ShellLinePlace.cursorRow(of: terminal)
    #expect(cursor == 30)
    terminal.buffer.yDisp = 0
    #expect(ShellLinePlace.cursorRow(of: terminal) == cursor)
  }
}
