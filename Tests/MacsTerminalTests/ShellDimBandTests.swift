import AppKit
import Foundation
import ShellMarks
import ShellMarksSwiftTerm
import SwiftTerm
import Testing

@testable import MacsTerminal

/// The band (backlog 043352, test A): a filtered command streaming more lines than the
/// screen holds, with no `sent` mark yet, through the emulator a shell view uses. Which
/// screen rows the tagger dims; no drawing, so it runs in the sandbox. The drawing is
/// `OutsideShellDimBandTests`.
@MainActor
struct ShellDimBandTests {
  static func mark(_ fields: String) -> String { "\u{1B}]7717;\(fields)\u{07}" }
  static let sent = mark("sent")
  static let filtered = mark("kind=command;origin=agent;filter=1")

  /// `D` for each screen row dimmed, `.` for the others.
  private static func dimmed(_ kinds: ShellRowKinds, rows: Int) -> String {
    String((0..<rows).map { kinds.isDimmed(visibleRow: $0) ? "D" : "." })
  }

  @Test func aFilteredCommandPastTheScreenWithNoSentMarkDimsEveryRowOnScreen() throws {
    let terminalView = TerminalView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
    let emulator = try #require(terminalView.reflectedTerminal)
    let kinds = ShellRowKinds.attach(to: emulator)
    let rows = terminalView.terminalDimensions.rows
    func feed(_ text: String) {
      emulator.feed(text: text)
      kinds.sync()
    }
    feed(Self.mark("kind=prompt") + "$ ")
    feed(Self.filtered + "grep x\r\n")
    feed(Self.mark("kind=stdout"))
    for line in 1...40 { feed("line \(line)\r\n") }
    #expect(rows < 40, "the output runs past the screen")
    // Every row of output dimmed; the cursor's row below is empty, so its wash wouldn't show.
    let streaming = Self.dimmed(kinds, rows: rows)
    #expect(
      streaming.dropLast() == Substring(String(repeating: "D", count: rows - 1)),
      "streaming: [\(streaming)]")
    #expect(emulator.getLine(row: rows - 1)?.translateToString(trimRight: true) == "")
    // The command ends: the prompt's row is bright, the output above it still dimmed.
    feed(Self.mark("kind=prompt") + "$ ")
    #expect(Self.dimmed(kinds, rows: rows) == String(repeating: "D", count: rows - 1) + ".")
  }

  @Test func theSentLinesOfALongFilteredCommandStayBrightOnScreen() throws {
    let terminalView = TerminalView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
    let emulator = try #require(terminalView.reflectedTerminal)
    let kinds = ShellRowKinds.attach(to: emulator)
    let rows = terminalView.terminalDimensions.rows
    func feed(_ text: String) {
      emulator.feed(text: text)
      kinds.sync()
    }
    feed(Self.mark("kind=prompt") + "$ ")
    feed(Self.filtered + "grep x\r\n")
    feed(Self.mark("kind=stdout"))
    // Every third line sent, as a grep's matches would be.
    for line in 1...40 { feed("line \(line)" + (line % 3 == 0 ? Self.sent : "") + "\r\n") }
    feed(Self.mark("kind=prompt") + "$ ")
    // The screen ends with line 40 and the prompt; line n is on row n - (41 - rows) + 1.
    let first = 41 - (rows - 1)
    let expected = String(
      (first...40).map { $0 % 3 == 0 ? "." : "D" }) + "."
    #expect(Self.dimmed(kinds, rows: rows) == expected)
  }
}
