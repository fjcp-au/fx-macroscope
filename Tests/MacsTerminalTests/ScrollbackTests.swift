import Foundation
import SwiftTerm
import Testing

@testable import MacsTerminal

/// 115728: a shell keeps at most `Scrollback.lines` of history after a long run of
/// output; the measure is the lines it holds, and their cells at the width, beside the
/// 10,000 lines it kept before.
@MainActor
struct ScrollbackTests {
  private final class Quiet: TerminalDelegate {
    func send(source: Terminal, data: ArraySlice<UInt8>) {}
  }

  private static let quiet = Quiet()
  private static let (cols, rows) = (120, 40)

  /// The lines a shell with `scrollback` holds after 20,000 lines of output, and what
  /// their cells weigh, in MB.
  private static func kept(scrollback: Int) -> (lines: Int, megabytes: Int) {
    var options = TerminalOptions.default
    options.scrollback = scrollback
    let terminal = Terminal(delegate: quiet, options: options)
    terminal.resize(cols: cols, rows: rows)
    let line = String(repeating: "x", count: 100)
    terminal.feed(byteArray: Array((0..<20_000).map { "\($0) \(line)\r\n" }.joined().utf8))
    let lines = ShellLinePlace.lineCount(of: terminal)
    return (lines, lines * cols * MemoryLayout<CharData>.stride / 1_000_000)
  }

  @Test func aShellKeepsAtMostItsScrollback() {
    let before = Self.kept(scrollback: 10_000)
    let now = Self.kept(scrollback: Scrollback.lines)
    print(
      "MEASURE: a shell after 20000 lines at \(Self.cols) columns keeps \(now.lines) lines, "
        + "about \(now.megabytes) MB of cells (at 10000: \(before.lines) lines, \(before.megabytes) MB)")
    #expect(now.lines <= 5_000 + Self.rows)
  }
}
