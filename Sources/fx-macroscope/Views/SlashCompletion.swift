import Foundation
import MicroProtocol

/// Tab completion in the composer (item 125656, arch's slash tab completion design): on a line
/// that starts with `/`, Tab opens NSTextView's completion list for the first word (a command)
/// or the second (its first argument). Anywhere else there is nothing to complete, and Tab
/// moves the keyboard on, as before.
///
/// - **Commands:** the agent's (`hello.ui.completions`, with a `/` put before each), then
///   FXMacroscope's own scope commands (`ScopeCommand.family`)
/// - **An argument:** a scope command's modes, else the values MICA lists for the command
///   (`MicaHelloUI.values(for:)`)
/// - **Matching:** by prefix, ignoring case, in the order above
@MainActor
enum SlashCompletion {
  /// The word the caret ends on a command line: where it is, which word it is, and its
  /// command when it is the argument.
  struct Word: Equatable {
    /// The word's range in the text (UTF-16), from its start to its end: a pick replaces the
    /// whole word, even with the caret mid-word (`/re|name`).
    let range: NSRange
    /// What is typed of it before the caret: the candidates start with it.
    let typed: String
    /// The command it is an argument of, lower-cased; nil for the command itself.
    let command: String?
  }

  /// The word to complete with the caret at `caret`: nil unless the caret's line starts with
  /// `/` (after any spaces) and the caret is in the line's first or second word.
  static func word(in text: String, caret: Int) -> Word? {
    let ns = text as NSString
    guard caret >= 0, caret <= ns.length else { return nil }
    let lineStart = ns.lineRange(for: NSRange(location: caret, length: 0)).location
    let before = ns.substring(with: NSRange(location: lineStart, length: caret - lineStart))
    let line = before.drop { $0 == " " || $0 == "\t" }
    guard line.hasPrefix("/") else { return nil }
    let words = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
    let endsInSpace = line.last == " " || line.last == "\t"
    let index = endsInSpace ? words.count : words.count - 1
    guard index <= 1 else { return nil }
    let typed = endsInSpace ? "" : words.last ?? ""
    let length = (typed as NSString).length
    var end = caret
    let breaks: Set<unichar> = [0x20, 0x09, 0x0A, 0x0D]  // space, tab, newline, return
    while end < ns.length, !breaks.contains(ns.character(at: end)) { end += 1 }
    return Word(
      range: NSRange(location: caret - length, length: end - caret + length), typed: typed,
      command: index == 1 ? words[0].lowercased() : nil)
  }

  /// The candidates for `word`: each replaces the typed word whole.
  static func candidates(for word: Word, ui: MicaHelloUI?) -> [String] {
    let pool: [String]
    if let command = word.command {
      pool = ScopeCommand.modeCommands[command]?.sorted() ?? ui?.values(for: command) ?? []
    } else {
      pool = (ui?.completions ?? []).map { $0.hasPrefix("/") ? $0 : "/" + $0 }
        + ScopeCommand.family.sorted()
    }
    let typed = word.typed.lowercased()
    var seen = Set<String>()
    return pool.filter { $0.lowercased().hasPrefix(typed) && seen.insert($0).inserted }
  }

  /// The candidates at `caret` in `text`; empty off a command line.
  static func candidates(in text: String, caret: Int, ui: MicaHelloUI?) -> [String] {
    word(in: text, caret: caret).map { candidates(for: $0, ui: ui) } ?? []
  }
}
