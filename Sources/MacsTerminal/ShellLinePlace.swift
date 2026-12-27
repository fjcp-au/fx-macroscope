import SwiftTerm

/// Where a row of a terminal is, counted back from the cursor in logical lines (rows
/// joined by wrapping) (T1, 23 Nov). A reflow keeps it (it moves rows, not lines), and so
/// does the scrollback dropping lines at the top; two emulators fed the same bytes agree
/// on it though one kept less history (a view replays only the last of the shell's
/// bytes) or is another width. A row number does neither.
package struct ShellLinePlace: Hashable, Sendable {
  /// Logical lines above the cursor's (0: the cursor's own line). Negative: a row below
  /// the cursor's, by that many rows (where a finished command's output ends).
  package var linesBack: Int
  /// The row within that logical line (0: its first).
  package var rowInLine: Int

  package init(linesBack: Int, rowInLine: Int = 0) {
    self.linesBack = linesBack
    self.rowInLine = rowInLine
  }

  /// The places of scroll-invariant `rows` of `terminal`'s normal buffer, in one walk up
  /// from the cursor. A row the scrollback has dropped has none.
  package static func places(of rows: some Collection<Int>, in terminal: Terminal) -> [Int: ShellLinePlace] {
    let cursor = cursorRow(of: terminal)
    let top = terminal.buffer.totalLinesTrimmed
    var result: [Int: ShellLinePlace] = [:]
    var above: Set<Int> = []
    for row in rows {
      if row > cursor {
        result[row] = ShellLinePlace(linesBack: cursor - row)
      } else if row >= top {
        above.insert(row)
      }
    }
    guard let lowest = above.min() else { return result }
    var back = 0
    var pending: [Int] = []
    var row = cursor
    while row >= top, let line = terminal.getScrollInvariantLine(row: row) {
      if above.contains(row) { pending.append(row) }
      if !line.isWrapped || row == top {
        for target in pending { result[target] = ShellLinePlace(linesBack: back, rowInLine: target - row) }
        pending.removeAll()
        if row <= lowest { break }
        back += 1
      }
      row -= 1
    }
    return result
  }

  /// The scroll-invariant rows of `places` in `terminal`, in one walk up from the cursor.
  /// A place above the lines it keeps has none; a row past its logical line's last is
  /// that last.
  package static func rows(of places: some Collection<ShellLinePlace>, in terminal: Terminal) -> [ShellLinePlace: Int] {
    let cursor = cursorRow(of: terminal)
    let top = terminal.buffer.totalLinesTrimmed
    var result: [ShellLinePlace: Int] = [:]
    var wanted: [Int: [ShellLinePlace]] = [:]
    for place in places {
      if place.linesBack < 0 {
        result[place] = cursor - place.linesBack
      } else {
        wanted[place.linesBack, default: []].append(place)
      }
    }
    guard let deepest = wanted.keys.max() else { return result }
    var back = 0
    // The first row of the logical line below the one being walked.
    var nextStart = cursor + 1
    var row = cursor
    while row >= top, let line = terminal.getScrollInvariantLine(row: row) {
      if !line.isWrapped || row == top {
        for place in wanted[back] ?? [] {
          result[place] = min(row + place.rowInLine, nextStart - 1)
        }
        if back >= deepest { break }
        back += 1
        nextStart = row
      }
      row -= 1
    }
    return result
  }

  /// The cursor's scroll-invariant row: its line counted from the very first, past those
  /// the scrollback has dropped, however the view is scrolled.
  package static func cursorRow(of terminal: Terminal) -> Int {
    let top = terminal.buffer.totalLinesTrimmed
    return top + max(0, lineCount(of: terminal) - terminal.rows) + terminal.buffer.y
  }

  /// The lines the active buffer holds (scrollback and screen).
  static func lineCount(of terminal: Terminal) -> Int {
    let top = terminal.buffer.totalLinesTrimmed
    func has(_ n: Int) -> Bool { terminal.getScrollInvariantLine(row: top + n) != nil }
    guard has(0) else { return 0 }
    var high = 1
    while has(high) { high *= 2 }
    var low = high / 2
    while high - low > 1 {
      let mid = (low + high) / 2
      if has(mid) { low = mid } else { high = mid }
    }
    return high
  }
}
