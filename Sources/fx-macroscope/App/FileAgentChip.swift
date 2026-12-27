import Foundation
import MicroProtocol

/// A file agent's editor chip (084231, macs-7; fx-agents-arch's
/// `2026-12-02-editor-cursor-to-agent-design.md`): what its own file's context says, and
/// its ×, which leaves the context out until the selection or the text's `rev` changes.
struct FileAgentChip: Equatable {
  /// The context the human dismissed with the ×; nil when none is.
  private(set) var dismissed: EditorContext?

  /// The chip's words: `line 12` for the cursor, `lines 12–15 selected` for a selection,
  /// `12 lines selected (too long to send)` past the cap.
  static func words(_ context: EditorContext) -> String {
    if context.selection != nil {
      if let lines = context.truncatedLines {
        return lines == 1
          ? "1 line selected (too long to send)" : "\(lines) lines selected (too long to send)"
      }
      return "\(context.linesLabel ?? "") selected"
    }
    return context.linesLabel ?? (context.path as NSString).lastPathComponent
  }

  /// The ×: leave `context` out.
  mutating func dismiss(_ context: EditorContext) { dismissed = context }

  /// The context the editor gives now: a different one (the cursor moved, the selection
  /// changed, the text was edited) ends the dismissal, so moving back doesn't hide it.
  /// None (the View tab in front) keeps it: Edit back in front, the same context stays out.
  mutating func note(_ context: EditorContext?) {
    if let context, let dismissed, dismissed != context { self.dismissed = nil }
  }

  /// What the message sends and the chip shows: `context`, unless dismissed.
  func shown(_ context: EditorContext?) -> EditorContext? {
    guard let context, context != dismissed else { return nil }
    return context
  }
}
