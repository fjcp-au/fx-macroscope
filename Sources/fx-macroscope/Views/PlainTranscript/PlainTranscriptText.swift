import AppKit
import MacsShared
import MacsSharedCore
import MicroProtocol

// The plain-text transcript's pure parts (S9 part A, the human, 22 Nov): how each entry looks as
// text (`PlainTranscriptStyle`), what changed between two passes (`PlainTranscriptDiff`), and
// the text body those changes are applied to (`PlainTranscriptStorage`). No views here: the
// tests drive an `NSTextStorage` alone. The view is `PlainTranscriptController`'s.

/// One entry as the text body holds it: its id and its content, so a row that changes in
/// place anywhere (a tool row getting its result after later rows landed, a shell's output
/// growing) is seen.
struct PlainTranscriptPiece: Equatable {
  let id: MicaTranscript.Entry.ID
  let content: MicaTranscript.Content

  /// The transcript's entries as pieces: every one but the history divider, which is not
  /// text (`MicaTranscript.plainText` skips it too).
  static func pieces(of entries: [MicaTranscript.Entry]) -> [PlainTranscriptPiece] {
    entries.compactMap { entry in
      entry.content == .historyEnd ? nil : PlainTranscriptPiece(id: entry.id, content: entry.content)
    }
  }
}

// MARK: - Style

/// How each entry looks as text: plain text all the way (backlog 20261123002745, the human,
/// 23 Nov), like a read-only text editor showing the transcript. One font (the editor's:
/// monospaced, the system size), one colour, no tints, bold or accent; the words are
/// scopekit's (`MicaTranscript.text(_:)`), so a copy pastes as the saved substance. The one
/// exception is the conversation divider, drawn as `── text ──`.
///
/// Each line is its own paragraph, wrapping by word: whether a line wraps at all is the
/// view's (`PlainTranscriptController`, its container's width), not the text's. The only layout
/// is the gap above each entry's first line, so one entry reads apart from the next.
@MainActor
enum PlainTranscriptStyle {
  /// The one font: the editor's (`EditorTextBuilder.font`).
  static let font = NSFont.monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
  /// The one colour.
  static let color = NSColor.textColor
  /// The space above an entry's first line.
  /// Scopekit's, as before 020349: the static transcript's own 8 is the mockup's cells.
  static let entryGap = CGFloat(TranscriptStyle.entryGap)

  /// One entry. `text` is `transcript.text(content)`.
  static func attributed(_ content: MicaTranscript.Content, text: String) -> NSAttributedString {
    content == .historyEnd ? NSAttributedString() : plain(shown(content, text: text))
  }

  /// The text an entry shows: scopekit's words, but for the divider's rules.
  static func shown(_ content: MicaTranscript.Content, text: String) -> String {
    if case .conversationDivider = content { return divider(text) }
    return content == .historyEnd ? "" : text
  }

  /// The conversation divider's words between rules.
  static func divider(_ text: String) -> String { "── \(text) ──" }

  /// The reply streaming in, as any other text.
  static func streaming(_ text: String) -> NSAttributedString { plain(text) }

  /// The gate's line (approve, or a question), as any other text.
  static func gate(_ text: String) -> NSAttributedString { plain(text) }

  /// The gate's words in `MicaTranscript.plainText`'s shape (nil for none, the prompt, or a
  /// shell gate), with the choices the approval card offers (`offer`, the transcript's
  /// `approvalOffer`): `r` for a read pass, else `5` where the card has "Approve for 5
  /// Minutes" (not for a `chrome-*` command, which `plainText` does not yet leave out), else
  /// neither.
  static func gateLine(_ gate: MicaTranscript.Gate?, offer: ApprovalOffer?) -> String? {
    switch gate {
    case .approve(let command, _):
      let offer = offer ?? ApprovalOffer()
      let choices =
        offer.offersReadPass
        ? "[y/N/r]" : offer.offersFiveMinutes(command: command) ? "[y/N/5]" : "[y/N]"
      return "Approve? \(command) \(choices)"
    case .reply(let request):
      return "Micah asks: \(request)"  // scopekit's plainText words; changes with scopekit
    case .prompt, .shell, nil:
      return nil
    }
  }

  /// A text in the one font and colour, its first line with the entry gap above it.
  static func plain(_ text: String) -> NSAttributedString {
    let result = NSMutableAttributedString(
      string: text, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: rest])
    let firstEnd = (text as NSString).range(of: "\n").location
    let length = firstEnd == NSNotFound ? result.length : firstEnd + 1
    if length > 0 {
      result.addAttribute(.paragraphStyle, value: first, range: NSRange(location: 0, length: length))
    }
    return result
  }

  /// Every line's paragraph: one fixed line height, wrapping by word where the view wraps.
  private static func paragraph(gap: CGFloat) -> NSParagraphStyle {
    let paragraph = NSMutableParagraphStyle()
    let height = StaticTranscriptStyle.lineHeight(font)
    paragraph.minimumLineHeight = height
    paragraph.maximumLineHeight = height
    paragraph.lineBreakMode = .byWordWrapping
    paragraph.paragraphSpacingBefore = gap
    return paragraph
  }

  /// An entry's first line's paragraph, and every other line's.
  static let first = paragraph(gap: entryGap)
  static let rest = paragraph(gap: 0)
}

// MARK: - Diff

/// What changed between the pieces the text body holds and the transcript's now: a full
/// pass every time (at most `MicaTranscript.maxEntries` comparisons), since a row far up
/// can change in place.
enum PlainTranscriptDiff {
  indirect enum Plan: Equatable {
    /// Nothing changed.
    case none
    /// The old pieces are a prefix of the new: add the new from this index.
    case append(from: Int)
    /// The first piece that differs: it and everything after it go, and the new ones from
    /// here come in.
    case replaceTail(fromIndex: Int)
    /// The cap or a trim dropped pieces from the front; then the rest's plan.
    case dropFront(count: Int, then: Plan)
    /// Anything else (a prepend: Show Earlier): build it all again.
    case rebuild
  }

  static func plan(old: [PlainTranscriptPiece], new: [PlainTranscriptPiece]) -> Plan {
    if old == new { return .none }
    if old.isEmpty { return .append(from: 0) }
    guard let first = new.first else { return .rebuild }
    // Where the new first piece sits in the old: past the front, the front was dropped.
    guard let k = old.firstIndex(where: { $0.id == first.id }) else { return .rebuild }
    if k > 0 { return .dropFront(count: k, then: plan(old: Array(old[k...]), new: new)) }
    let common = zip(old, new).prefix(while: { $0 == $1 }).count
    if common == old.count { return .append(from: common) }
    return .replaceTail(fromIndex: common)
  }
}

// MARK: - Storage

/// The text body: the pieces joined by "\n", then the reply streaming in, then the gate's
/// line, each tail after a "\n" only when something comes before it.
///
/// It keeps each piece's length, not its range: piece `i` starts at the lengths before it
/// plus `i` separators. A drop from the front (the cap's main path, one piece per new row)
/// then shifts nothing: it removes the first lengths, and every later start follows.
@MainActor
final class PlainTranscriptStorage {
  /// What an update did, for keeping a reader's place: the characters taken from the front
  /// and put in before the old first piece left standing.
  struct Edit: Equatable {
    var plan: PlainTranscriptDiff.Plan = .none
    var deletedFront = 0
    var insertedFront = 0
    /// Whether the storage changed at all.
    var changed = false
  }

  let storage: NSTextStorage
  private(set) var pieces: [PlainTranscriptPiece] = []
  private(set) var lengths: [Int] = []
  /// The pieces' text with the separators between them.
  private(set) var entriesLength = 0
  /// The tails' text with their separators.
  private(set) var tailLength = 0
  private(set) var streaming: String?
  private(set) var gate: String?
  private let render: (PlainTranscriptPiece) -> NSAttributedString

  init(
    storage: NSTextStorage = NSTextStorage(),
    render: @escaping (PlainTranscriptPiece) -> NSAttributedString
  ) {
    self.storage = storage
    self.render = render
  }

  /// Brings the body to these pieces and tails (an empty tail is none), changing only what
  /// differs.
  @discardableResult
  func update(pieces new: [PlainTranscriptPiece], streaming: String?, gate: String?) -> Edit {
    let streaming = streaming.flatMap { $0.isEmpty ? nil : $0 }
    let gate = gate.flatMap { $0.isEmpty ? nil : $0 }
    var edit = Edit(plan: PlainTranscriptDiff.plan(old: pieces, new: new))
    let tailsChanged = streaming != self.streaming || gate != self.gate
    if edit.plan == .none, !tailsChanged { return edit }
    edit.changed = true
    storage.beginEditing()
    defer { storage.endEditing() }
    if edit.plan == .none {
      replaceTails(streaming: streaming, gate: gate)
      return edit
    }
    // The tails go first and come back after, so the pieces' edits work at the body's end.
    removeTails()
    apply(edit.plan, new, edit: &edit)
    replaceTails(streaming: streaming, gate: gate)
    return edit
  }

  /// Where piece `index` sits in the body.
  func range(ofPiece index: Int) -> NSRange {
    NSRange(location: location(ofPiece: index), length: lengths[index])
  }

  /// A reader's first visible character after an edit, given where it was: back by what
  /// went from the front, on by what came in before it, never below zero.
  static func shifted(anchor: Int, deleted: Int, inserted: Int) -> Int {
    max(0, anchor - deleted + inserted)
  }

  // MARK: Applying a plan

  private func apply(_ plan: PlainTranscriptDiff.Plan, _ new: [PlainTranscriptPiece], edit: inout Edit) {
    switch plan {
    case .none:
      break
    case .append(let from):
      append(new[from...])
    case .replaceTail(let index):
      truncate(to: index)
      append(new[index...])
    case .dropFront(let count, let then):
      edit.deletedFront += dropFront(count)
      apply(then, new, edit: &edit)
    case .rebuild:
      // A prepend (Show Earlier): what came in before the old first piece.
      let oldFirst = pieces.first?.id
      truncate(to: 0)
      append(new[...])
      if let oldFirst, let k = new.firstIndex(where: { $0.id == oldFirst }), k > 0 {
        edit.insertedFront = location(ofPiece: k)
      }
    }
  }

  /// Piece `index`'s start: the lengths before it and a separator after each.
  private func location(ofPiece index: Int) -> Int {
    lengths[..<index].reduce(0, +) + index
  }

  /// Removes the first `count` pieces and the separator after the last of them; returns the
  /// characters removed.
  private func dropFront(_ count: Int) -> Int {
    guard count > 0 else { return 0 }
    guard count < pieces.count else {
      let removed = entriesLength
      truncate(to: 0)
      return removed
    }
    let end = location(ofPiece: count)
    storage.deleteCharacters(in: NSRange(location: 0, length: end))
    pieces.removeFirst(count)
    lengths.removeFirst(count)
    entriesLength -= end
    return end
  }

  /// Keeps the first `count` pieces: the rest go, with the separator before them.
  private func truncate(to count: Int) {
    guard count < pieces.count else { return }
    let start = count == 0 ? 0 : location(ofPiece: count) - 1
    storage.deleteCharacters(in: NSRange(location: start, length: entriesLength - start))
    pieces.removeLast(pieces.count - count)
    lengths.removeLast(lengths.count - count)
    entriesLength = start
  }

  private func append(_ new: ArraySlice<PlainTranscriptPiece>) {
    for piece in new {
      let text = render(piece)
      var added = 0
      if !pieces.isEmpty {
        storage.insert(separator(), at: entriesLength)
        added += 1
      }
      storage.insert(text, at: entriesLength + added)
      added += text.length
      pieces.append(piece)
      lengths.append(text.length)
      entriesLength += added
    }
  }

  // MARK: The tails

  private func removeTails() {
    guard tailLength > 0 else { return }
    storage.deleteCharacters(in: NSRange(location: entriesLength, length: tailLength))
    tailLength = 0
    streaming = nil
    gate = nil
  }

  private func replaceTails(streaming: String?, gate: String?) {
    removeTails()
    for (text, styled) in [
      (streaming, streaming.map(PlainTranscriptStyle.streaming)),
      (gate, gate.map(PlainTranscriptStyle.gate)),
    ] {
      guard text != nil, let styled else { continue }
      let at = entriesLength + tailLength
      if at > 0 {
        storage.insert(separator(), at: at)
        tailLength += 1
      }
      storage.insert(styled, at: entriesLength + tailLength)
      tailLength += styled.length
    }
    self.streaming = streaming
    self.gate = gate
  }

  /// The "\n" ending the paragraph before it, in that paragraph's attributes.
  private func separator() -> NSAttributedString {
    let end = entriesLength + tailLength
    let attributes = end > 0 ? storage.attributes(at: end - 1, effectiveRange: nil) : [:]
    return NSAttributedString(string: "\n", attributes: attributes)
  }
}
