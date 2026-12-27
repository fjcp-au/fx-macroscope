import AppKit
import Foundation
import MacroHarness
import MacsSharedCore

/// How a shell's command shows on its sidebar row and its header (macs-10; fx-agents-arch's
/// `docs/background-tasks-design.md`, S3 and S7): the command's text, its state's mark and
/// words, and whether its age shows. Pure, for the views and the tests.
///
/// | State        | Mark        | Words                  | Age |
/// | ------------ | ----------- | ---------------------- | --- |
/// | `queued`     | a clock     | "Queued"               | no  |
/// | `running`    | a spinner   |                        | yes |
/// | `background` | a gear      | "Background"           | yes |
/// | `finished`   | a tick      | "Done, not collected"  | no  |
/// | `failed`     | a cross     | "Exit 2"               | no  |
/// | `stopped`    | a stop mark | "Stopped"              | no  |
/// | sleeping     | `zzz`, blue | "Sleeping until 00:35" | yes |
/// | idle         |             | "Idle", dimmed         | no  |
///
/// Sleeping (macs-21; fx-agents-arch's `docs/2026-12-05-shell-sleeping-design.md`) is the
/// shell's `status`, not the command's state: a running command that said it sleeps
/// (`fx-sleep`). Its mark is the cog's badge, a bare `zzz` in the idle tone, still; its
/// words name the wake time (`wakes`), or read "Sleeping" when the command gave no length.
///
/// The words are a status, so sentence style (fx-agents-arch's
/// `docs/ui-label-capitalization.md`). A shell from a harness older than fx-microprotocol
/// 6.1.0 has no `command`: busy, it shows the spinner alone, as before; idle, it reads "Idle".
struct ShellCommandLook: Equatable {
  enum Mark: Equatable {
    case none
    case spinner
    /// An SF Symbol's name.
    case symbol(String)
  }

  /// The command's first line; nil while the shell is idle (or from an older harness).
  var text: String?
  var mark: Mark
  /// The state in words; nil for a running command (its spinner and age say it).
  var words: String?
  /// The age shows: the command runs (in the foreground or the background).
  var showsAge: Bool
  /// Idle: the row is dimmed.
  var dimmed: Bool
  /// Ended in failure: its mark and words are red.
  var problem: Bool
  /// The mark's own tone, when it has one (Sleeping's `zzz` is the idle blue); nil for the
  /// secondary colour, or red for a problem.
  var tone: StatusTone?

  init(_ shell: HarnessShell?) {
    text = nil
    mark = .none
    words = nil
    showsAge = false
    dimmed = false
    problem = false
    guard let shell else {
      words = Self.idleWords
      dimmed = true
      return
    }
    guard let command = shell.command else {
      if shell.busy {
        mark = .spinner
      } else {
        words = Self.idleWords
        dimmed = true
      }
      return
    }
    text = command.text.isEmpty ? nil : command.text
    if shell.status == .sleeping, !command.state.hasEnded {
      mark = .symbol(Self.sleepingSymbol)
      tone = .idle
      words = Self.sleepingWords(wakes: command.wakes)
      showsAge = true
      return
    }
    switch command.state {
    case .queued:
      mark = .symbol("clock")
      words = "Queued"
    case .running:
      mark = .spinner
      showsAge = true
    case .background:
      mark = .symbol("gearshape")
      words = "Background"
      showsAge = true
    case .finished:
      mark = .symbol("checkmark")
      words = "Done, not collected"
    case .failed:
      mark = .symbol("xmark")
      words = command.status.map { "Exit \($0)" } ?? "Failed"
      problem = true
    case .stopped:
      mark = .symbol("stop.circle")
      words = "Stopped"
    }
  }

  static let idleWords = "Idle"
  /// The cog's Sleeping badge, as scopekit's `WorkerStatus` table draws it.
  static let sleepingSymbol = "zzz"

  /// "Sleeping until 00:35" (the wake time, 24-hour, in `timeZone`), or "Sleeping" when
  /// the command gave no length.
  static func sleepingWords(wakes: Date?, timeZone: TimeZone = .current) -> String {
    guard let wakes else { return WorkerStatus.sleeping.displayName(spinning: false) }
    let time = DateTextCache.string(wakes, pattern: "HH:mm", in: timeZone)
    return "\(WorkerStatus.sleeping.displayName(spinning: false)) until \(time)"
  }

  /// The command's age as the row shows it, as of `now`: nil unless it runs.
  func age(of shell: HarnessShell?, now: Date) -> String? {
    guard showsAge, let elapsed = shell?.command?.elapsed(now: now) else { return nil }
    return Self.age(elapsed)
  }

  /// An age in whole minutes, for a one-minute tick: `<1m`, `4m`, `1h 12m`, `2h`, `1d 3h`.
  static func age(_ seconds: TimeInterval) -> String {
    let minutes = Int(max(seconds, 0) / 60)
    if minutes < 1 { return "<1m" }
    if minutes < 60 { return "\(minutes)m" }
    let hours = minutes / 60
    if hours < 24 {
      let rest = minutes % 60
      return rest == 0 ? "\(hours)h" : "\(hours)h \(rest)m"
    }
    let rest = hours % 24
    return rest == 0 ? "\(hours / 24)d" : "\(hours / 24)d \(rest)h"
  }

  /// The row's help: the command's whole first line, its state, and what else waits in the
  /// shell (`2 more queued`, `1 more waiting to be collected`).
  static func help(_ shell: HarnessShell?) -> String {
    guard let shell else { return "" }
    var parts: [String] = []
    let look = ShellCommandLook(shell)
    if let text = look.text { parts.append(text) }
    if let words = look.words {
      parts.append(words)
    } else if look.mark == .spinner {
      parts.append("Running")
    }
    if shell.queued > 0 { parts.append("\(shell.queued) more queued") }
    if shell.uncollected > 0 {
      parts.append("\(shell.uncollected) more waiting to be collected")
    }
    return parts.joined(separator: " · ")
  }

  /// Copy Command's text: the command's first line, as the summary carries it; nil when the
  /// shell has none.
  static func copyText(_ shell: HarnessShell?) -> String? {
    guard let text = shell?.command?.text, !text.isEmpty else { return nil }
    return text
  }

  /// Puts `text` on the pasteboard.
  static func copy(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
  }

  /// The agent row's badge's help: `3 background commands`.
  static func badgeHelp(_ count: Int) -> String {
    count == 1 ? "1 background command" : "\(count) background commands"
  }

  /// The words of the shell rows' and headers' items (Stop Now, as the Agent menu's stop
  /// says, and the stop button's spoken label; D3).
  static let stopTitle = "Stop Now"
  static let copyTitle = "Copy Command"
  static let openTitle = "Open Terminal"
  @MainActor static func closeQuestion(_ name: String) -> String {
    "Close \(ShellLabelView.words(name))?"
  }
  static let closeMessage =
    "Closing the shell stops its command and anything it started, and drops any output not yet collected."
}
