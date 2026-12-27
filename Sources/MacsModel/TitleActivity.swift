import Foundation
import MicroProtocol

/// MICA's activity, read from the icon it puts at the start of its terminal title
/// (`{ACTIVITY}` in its title template): ⏳ working, ❓ asking, 🛑 waiting for approval,
/// 🌙 asleep (the wire's paused: three Enters at a blank prompt; ⏸️ from a mics older than
/// the asleep design's mics-1, still read), 💤 idle at its prompt — the
/// protocol pane composes that icon for `.idle`, which terminal-mode MICA's template
/// can't yet name (it still paints ❓ when merely idle; MICA-side backlog).
package enum TitleActivity: Equatable, Sendable {
  case working
  case idle
  case waiting
  case approval
  case paused

  /// Keyed on the first Unicode scalar so the pause icon matches with or without its
  /// trailing variation selector (U+23F8 alone vs the composed ⏸️ emoji).
  private static let scalars: [Unicode.Scalar: TitleActivity] = [
    "⏳": .working, "❓": .waiting, "🛑": .approval, "🌙": .paused, "⏸": .paused,
    "💤": .idle,
  ]

  /// What a pane that speaks the protocol directly reports, as this title-vocabulary
  /// type: the two `title` states name themselves, and the gates map onto the ask
  /// icons a TUI paints (`.approve` → 🛑, `.reply` → ❓). Nil (no statement yet) passes
  /// through as nil.
  package init?(_ wire: MicaActivity?) {
    switch wire {
    case .working: self = .working
    case .idle: self = .idle
    case .question: self = .waiting
    case .approval: self = .approval
    case .away: self = .paused
    case nil: return nil
    }
  }

  /// Back to the wire vocabulary, for storing the activity a TERMINAL pane stated —
  /// its only channel is the composed title, so its parsed icon is re-expressed as
  /// the enum the store carries.
  package var wire: MicaActivity? {
    switch self {
    case .working: .working
    case .idle: .idle
    case .waiting: .question
    case .approval: .approval
    case .paused: .away
    }
  }

  /// Nil when the title doesn't start with one of MICA's activity icons.
  package static func parse(_ title: String?) -> TitleActivity? {
    guard let scalar = title?.trimmingCharacters(in: .whitespaces).unicodeScalars.first
    else { return nil }
    return scalars[scalar]
  }

  /// The title without its leading activity icon; once MICA has exited the icon is stale.
  package static func stripped(_ title: String) -> String {
    let trimmed = title.trimmingCharacters(in: .whitespaces)
    guard let first = trimmed.first, let scalar = first.unicodeScalars.first,
      scalars[scalar] != nil
    else { return title }
    return trimmed.dropFirst().trimmingCharacters(in: .whitespaces)
  }

  /// The session has something open for the human: a wait or an approval ask. Working,
  /// idle (resting at its prompt) and paused (the human's own act) all have nothing
  /// outstanding — none of them is a question to him.
  package var isAnOpenAsk: Bool { self == .waiting || self == .approval }

  /// True when MICA has just started waiting for the user — an OPEN ASK (approval or
  /// question), never mere idleness: MICA finishing its turn (working → 💤) is not news,
  /// and treating it as one is what bannered the human's own idle sessions (19 Oct). The
  /// first title a session sets doesn't count either: a fresh MICA starts idle, and
  /// that's not news. Neither is a pause: the user typed it at the keyboard, so they know.
  package static func becameWaiting(from old: TitleActivity?, to new: TitleActivity?) -> Bool {
    guard let old, let new, new.isAnOpenAsk else { return false }
    return old != new
  }
}
