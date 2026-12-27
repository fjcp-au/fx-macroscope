import AppKit
import MacsModel

/// The row's warning that an agent's context per call is over miha's recommended maximum
/// (004435): a pure function of the two figures on the wire (`tokens`, `max_tokens`). A
/// warning only: no cap, and not a session status. The same rule as scopekit's
/// `MicaTranscript.contextOverMax`: keep the two in step.
struct ContextWarning: Equatable {
  /// The warning's own muted amber, dark enough on light and light enough on dark. It is
  /// never the orange of what needs the human (the mail mark, Limited, the foot's warning):
  /// this warns, and asks nothing of him.
  static var color: NSColor {
    NSColor(name: nil) { appearance in
      appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        ? NSColor(srgbRed: 0.78, green: 0.67, blue: 0.35, alpha: 1)
        : NSColor(srgbRed: 0.52, green: 0.40, blue: 0.05, alpha: 1)
    }
  }

  /// The mark before the detail.
  static let mark = "\u{26A0} "

  /// The row's detail, e.g. `Context 134k (max 100k)`.
  let detail: String

  /// The warning, or nil when there is none: either figure never seen, a maximum of 0 (the
  /// warning is off), `tokens` at or under the maximum (over means above), or the figures
  /// an estimate (175632: the warning waits for a real call).
  init?(tokens: Int?, maxTokens: Int?, estimate: Bool = false) {
    guard Session.contextOverMax(tokens: tokens, maxTokens: maxTokens, estimate: estimate),
      let tokens, let maxTokens
    else { return nil }
    detail = "Context \(Self.short(tokens)) (max \(Self.short(maxTokens)))"
  }

  /// `134000` as `134k`, rounded to the nearest thousand; under 1000 as it is.
  static func short(_ tokens: Int) -> String {
    tokens < 1000 ? "\(tokens)" : "\((tokens + 500) / 1000)k"
  }
}
