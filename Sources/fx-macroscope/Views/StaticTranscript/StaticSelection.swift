import AppKit
import MacsShared
import MacsSharedCore
import MicroProtocol

// Selecting and copying the static transcript's text (backlog 20261121114157): the types
// and the pure rules. The rows stay images and take no events; the selection controller
// (`StaticSelectionController`) asks them what text they drew and where, and draws the
// selection in one overlay of its own.

/// One run of drawn text, in its row's own flipped coordinates: exactly the string and
/// rect the row passes to `draw(with:options:)`.
struct StaticTextPiece {
  /// What goes before this piece when it is copied after another of its row.
  enum Joiner: Equatable {
    case none, space, tab, newline, paragraph

    var text: String {
      switch self {
      case .none: ""
      case .space: " "
      case .tab: "\t"
      case .newline: "\n"
      case .paragraph: "\n\n"
      }
    }
  }

  let string: NSAttributedString
  let rect: CGRect
  let joiner: Joiner

  init(_ string: NSAttributedString, _ rect: CGRect, joiner: Joiner = .newline) {
    self.string = string
    self.rect = rect
    self.joiner = joiner
  }

  var length: Int { string.length }
}

/// A row whose text can be selected a character at a time: it lists its text pieces in
/// reading order.
@MainActor
protocol StaticSelectableRow: StaticTranscriptRow {
  var selectionPieces: [StaticTextPiece] { get }
}

/// How a row takes part in a selection.
enum StaticSelectionUnit {
  /// Neither highlighted nor copied (the working line, a divider, a turn's usage).
  case skipped
  /// Selected whole or not at all, copying this text (a tool call, a `$` line, progress).
  case atomic(String)
  /// Selected by character; no pieces is skipped.
  case pieces([StaticTextPiece])
}

/// A place in the transcript's text: a row (by id, so it stays put as rows come in above
/// or below), a piece of it, and a UTF-16 offset in that piece. An atomic or skipped row
/// has piece 0 and offset 0 (its start) or 1 (its end).
struct StaticTextPosition: Equatable {
  var row: TranscriptRowID
  var piece: Int
  var offset: Int
}

/// The pure rules: what each entry's row offers, and the text a selection copies.
enum StaticSelectionText {
  /// What an entry's row offers, by its shared rows: skipped when it draws nothing but
  /// dividers (or nothing); atomic when it is lines, each one's whole `label: detail` text
  /// (not the cut one drawn), a line apart, its dividers left out; else nil: ask the row
  /// (the human's words, a reply).
  static func unit(for rows: [TranscriptRow]) -> StaticSelectionUnit? {
    let lines = rows.compactMap { row -> TranscriptLine? in
      if case .line(let line) = row.kind { return line }
      return nil
    }
    if rows.allSatisfy(\.kind.isDividerRow) { return .skipped }
    guard rows.allSatisfy({ $0.kind.isLine || $0.kind.isDividerRow }) else { return nil }
    return .atomic(lines.map(\.text).joined(separator: "\n"))
  }

  /// A position within a run of rows, by the row's index there.
  struct Point: Equatable, Comparable {
    var row: Int
    var piece: Int
    var offset: Int

    static func < (a: Point, b: Point) -> Bool {
      (a.row, a.piece, a.offset) < (b.row, b.piece, b.offset)
    }
  }

  /// The text from `from` to `to` (either order) over `rows`: rows a blank line apart,
  /// pieces by their joiners, the first and last pieces cut at the offsets, an atomic row
  /// whole (unless the selection only touches its far edge), a skipped row left out; text
  /// drawn one way and copied another (a task's mark) as it copies (`StaticCopyText`).
  static func assemble(rows: [StaticSelectionUnit], from: Point, to: Point) -> String {
    let start = min(from, to)
    let end = max(from, to)
    guard start < end, !rows.isEmpty else { return "" }
    var parts: [String] = []
    for index in max(start.row, 0)...min(end.row, rows.count - 1) {
      let isFirst = index == start.row
      let isLast = index == end.row
      switch rows[index] {
      case .skipped:
        continue
      case .atomic(let text):
        if isFirst, start.offset > 0 { continue }
        if isLast, end.offset <= 0 { continue }
        parts.append(text)
      case .pieces(let pieces):
        guard !pieces.isEmpty else { continue }
        let first = isFirst ? clamp(start.piece, pieces.count) : 0
        let last = isLast ? clamp(end.piece, pieces.count) : pieces.count - 1
        guard first <= last else { continue }
        var text = ""
        for index in first...last {
          let piece = pieces[index]
          let lower = isFirst && index == first ? min(max(start.offset, 0), piece.length) : 0
          let upper = isLast && index == last ? min(max(end.offset, 0), piece.length) : piece.length
          if index > first { text += piece.joiner.text }
          text += StaticCopyText.text(of: piece.string, from: lower, to: upper)
        }
        if !text.isEmpty { parts.append(text) }
      }
    }
    return parts.joined(separator: "\n\n")
  }

  private static func clamp(_ index: Int, _ count: Int) -> Int { min(max(index, 0), count - 1) }
}

/// Whether the static transcript's text can be selected: on unless
/// `defaults write au.fjcp.fx-macroscope1 StaticNoSelection -bool YES`, read at each click,
/// so turning it off or on needs no relaunch. Off, a click is exactly what it was before.
enum StaticSelectionSetting {
  static let key = CPUVariants.Key.staticNoSelection.rawValue

  static var isOn: Bool {
    get { !UserDefaults.standard.bool(forKey: key) }
    set { UserDefaults.standard.set(!newValue, forKey: key) }
  }
}
