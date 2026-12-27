import MacsSharedSwiftUI
import MicroProtocol
import SwiftUI

/// Whether a command row with no exit status is still running, as its mark should show.
///
/// No `.done` may ever come (the session ended, or the turn did with the agent's call
/// unanswered), so the model's "no status" is not proof: the mark turns only while
/// something could still end the command. A `$` line (human origin, or no run record) runs
/// outside any turn, so only the session's life matters; an agent's call also needs its
/// turn to be open.
///
/// "Open" is not `isWorking`: MICA runs calls side by side, so one call can still be
/// running while another waits at an `.approve` or `.reply` gate, where `isWorking` is false.
/// The turn is open while the session runs, is awake and is not at the idle prompt.
enum RunningIndicatorPolicy {
  static func isLive(origin: ShellOrigin?, sessionRunning: Bool, turnOpen: Bool) -> Bool {
    guard sessionRunning else { return false }
    return origin == .agent ? turnOpen : true
  }

  /// Whether the transcript's turn is open: running, awake and not at the prompt.
  static func turnOpen(running: Bool, asleep: Bool, gate: MicaTranscript.Gate?) -> Bool {
    running && !asleep && gate != .prompt
  }
}

extension View {
  /// What `ProgressView` said to VoiceOver, for scopekit's `RunningIndicatorView`, which
  /// sets no accessibility label of its own.
  func inProgressLabel() -> some View { accessibilityLabel("In progress") }
}

/// A busy mark with its words, where a `ProgressView("…")` would have been: scopekit's
/// stepped mark above the text, centred like the system one.
///
/// `live` is false for a pane that is not the one showing. Scopekit's mark sees a view
/// hidden with `isHidden` (the pane deck hides its panes so) but not SwiftUI's
/// `.opacity(0)`, which hides the file viewers and editors in `ContentView` and
/// `FileSessionPaneView`, so a label in one of those turns only while its pane is selected.
struct BusyLabel: View {
  let text: String
  let live: Bool

  init(_ text: String, live: Bool = true) {
    self.text = text
    self.live = live
  }

  var body: some View {
    VStack(spacing: 6) {
      RunningIndicatorView(live: live, size: 16).inProgressLabel()
      Text(text).font(.callout).foregroundStyle(.secondary)
    }
  }
}
