import Foundation
import MacroHarness
import MacsShared
import MacsModel

// The questions, notes and alerts a window's model puts to the human, as plain values.

/// The human's answer to the Quit or Close question (`EndQuestion`).
enum EndAnswer: Equatable {
  /// Quit, or close, now.
  case now
  /// Wait for the agents' turns to end first, bounded by `ResumeQuitQuestion.waitLimit`.
  case whenTurnsEnd
  case cancel
}

/// The question asked before a quit, or a macrospace's close, cuts something: one per action,
/// naming the macrospace (fx-agents-arch's `docs/2026-12-06-quit-and-close-when-turns-end-design.md`).
/// Quit's is an app alert; Close's is a sheet on the macrospace's last window.
struct EndQuestion: Equatable {
  struct Button: Equatable {
    let title: String
    let answer: EndAnswer
  }

  /// A macrospace, as Quit's question names it: its name and its agents mid-turn.
  struct Space: Equatable {
    var name: String
    var midTurn: [String]
  }

  let title: String
  let message: String
  /// In order: the first is the default (Return).
  let buttons: [Button]

  static let quitNowTitle = "Quit Now"
  static let quitWhenTurnsEndTitle = "Quit When Their Turns End"
  static let restartNowTitle = "Restart Now"
  static let restartWhenTurnsEndTitle = "Restart When Their Turns End"
  static let closeTitle = "Close"
  static let closeNowTitle = "Close Now"
  static let closeWhenTurnsEndTitle = "Close When Their Turns End"
  static let cancelTitle = "Cancel"

  /// "Quit FXMacroscope?", naming each macrospace with an agent mid-turn; nil when none
  /// is, as an idle agent loses nothing (mail starts it again). `fileAgents`, the
  /// editors' and viewers' agents among them, get a note: their turns don't resume.
  static func quit(_ spaces: [Space], fileAgents: [String] = []) -> EndQuestion? {
    cutting(
      spaces, fileAgents: fileAgents, title: "Quit FXMacroscope?", nowTitle: quitNowTitle,
      waitTitle: quitWhenTurnsEndTitle)
  }

  /// "Restart FXMacroscope?": Quit's question and message, worded as Restart (item 021610).
  static func restart(_ spaces: [Space], fileAgents: [String] = []) -> EndQuestion? {
    cutting(
      spaces, fileAgents: fileAgents, title: "Restart FXMacroscope?",
      nowTitle: restartNowTitle, waitTitle: restartWhenTurnsEndTitle)
  }

  private static func cutting(
    _ spaces: [Space], fileAgents: [String], title: String, nowTitle: String, waitTitle: String
  ) -> EndQuestion? {
    let cut = spaces.filter { !$0.midTurn.isEmpty }
    guard !cut.isEmpty else { return nil }
    var parts = [cut.map { "\($0.name): \(midTurnText($0.midTurn))" }.joined(separator: "\n")]
    if !Set(cut.flatMap(\.midTurn)).isSubset(of: fileAgents) {
      parts.append("Agents mid-turn carry on when FXMacroscope opens again.")
    }
    if let note = ResumeQuitNote.text(fileAgents: fileAgents) { parts.append(note) }
    return EndQuestion(
      title: title, message: parts.joined(separator: "\n\n"),
      buttons: [
        Button(title: nowTitle, answer: .now),
        Button(title: waitTitle, answer: .whenTurnsEnd),
        Button(title: cancelTitle, answer: .cancel),
      ])
  }

  /// "Close fx-agents?", for the last window of the macrospace `name`, which runs
  /// `activeAgents`, `midTurn` of them mid-turn; nil when it runs none. With an agent
  /// mid-turn, its default is Close When Their Turns End (item 040533).
  static func close(_ name: String, activeAgents: Int, midTurn: [String]) -> EndQuestion? {
    let count = max(activeAgents, midTurn.count)
    guard count > 0 else { return nil }
    var lines = [
      count == 1
        ? "Closing its last window stops its active agent."
        : "Closing its last window stops its \(count) active agents.",
      "When you reopen \(name), agents set to stay awake or standing start at once, and the others when mail comes.",
    ]
    if !midTurn.isEmpty { lines.append(midTurnText(midTurn)) }
    let buttons =
      midTurn.isEmpty
      ? [Button(title: closeTitle, answer: .now), Button(title: cancelTitle, answer: .cancel)]
      : [
        Button(title: closeWhenTurnsEndTitle, answer: .whenTurnsEnd),
        Button(title: closeNowTitle, answer: .now),
        Button(title: cancelTitle, answer: .cancel),
      ]
    return EndQuestion(
      title: "Close \(name)?", message: lines.joined(separator: " "), buttons: buttons)
  }

  /// "maha/engineer and arch/comms are mid-turn."
  static func midTurnText(_ names: [String]) -> String {
    "\(namesText(names)) \(names.count == 1 ? "is" : "are") mid-turn."
  }

  /// "a", "a and b", "a, b and c"; past `ResumeQuitQuestion.namesShown`, "and N more".
  static func namesText(_ names: [String]) -> String {
    let limit = ResumeQuitQuestion.namesShown
    if names.count > limit {
      return names.prefix(limit).joined(separator: ", ") + " and \(names.count - limit) more"
    }
    guard let last = names.last, names.count > 1 else { return names.first ?? "" }
    return names.dropLast().joined(separator: ", ") + " and " + last
  }
}

/// What Quit's question adds when file agents are mid-turn (backlog 20261125012915): a
/// folder agent's turn carries on when the app opens again, but fx-macroharness reopens an
/// editor's or viewer's file, not its agent's turn.
enum ResumeQuitNote {
  /// Nil when no file agent is mid-turn.
  static func text(fileAgents: [String]) -> String? {
    guard !fileAgents.isEmpty else { return nil }
    let who = EndQuestion.namesText(fileAgents)
    return fileAgents.count == 1
      ? "\(who) is a file's agent: its file reopens, but its turn doesn't resume; send it a message to carry on."
      : "\(who) are file agents: their files reopen, but their turns don't resume; send each a message to carry on."
  }
}

/// What a quit goes on to do (`WindowManager.quitPlan`).
enum QuitPlan: Equatable {
  /// Quit: nothing would be cut, another app asked, or the human answered Quit Now.
  case goOn
  /// Wait for the turns to end, then quit (`TurnsWait`).
  case wait
  case cancel
}

/// The question asked before Stop Session, the question asked before Stop
/// Session, or closing a microspace, ends sessions that are still running.
struct StopSessionQuestion: Equatable {
  var title: String
  var message: String
  var confirmButton: String

  /// Stopping one active agent (a row's context menu, or File › Stop Session).
  static func session(_ title: String) -> Self {
    Self(
      title: "\u{201C}\(title)\u{201D} is still active.",
      message: "Stopping it makes the agent inactive. It stays in the navigation column, to resume later.",
      confirmButton: "Stop")
  }

  /// Closing a microspace that still has active agents in it.
  static func microspace(_ name: String, liveCount: Int) -> Self {
    Self(
      title:
        "\u{201C}\(name)\u{201D} has \(liveCount) active agent\(liveCount == 1 ? "" : "s").",
      message:
        "Closing ends \(liveCount == 1 ? "it" : "them"). Stopped agents can be resumed later.",
      confirmButton: "Close")
  }

  /// Remove from Window on a microspace of the "(no macrospace)" window that still has
  /// active agents in it.
  static func removing(_ name: String, liveCount: Int) -> Self {
    Self(
      title:
        "\u{201C}\(name)\u{201D} has \(liveCount) active agent\(liveCount == 1 ? "" : "s").",
      message:
        "Removing it from the window ends \(liveCount == 1 ? "it" : "them"). Its agents' conversations "
        + "stay on disk, and come back when it's opened again.",
      confirmButton: "Remove")
  }
}

/// File › New Macrospace… on a folder inside a macrospace, or holding one below it: asked
/// rather than nesting one silently (the human, 6 Nov). A nested macrospace's microspaces
/// show in both windows.
struct NestMacroSpaceQuestion: Equatable {
  var title: String
  var message: String
  var confirmButton: String { "Create Anyway" }

  static func inside(_ name: String, macrospace outer: String) -> Self {
    Self(
      title: "\u{201C}\(name)\u{201D} is inside the macrospace \u{201C}\(outer)\u{201D}.",
      message: "A macrospace inside another is walked by both, so its microspaces show in "
        + "both windows. Make it a macrospace anyway?")
  }

  static func holding(_ name: String, macrospace inner: String) -> Self {
    Self(
      title: "\u{201C}\(name)\u{201D} holds the macrospace \u{201C}\(inner)\u{201D}.",
      message: "A macrospace around another walks it too, so its microspaces show in both "
        + "windows. Make it a macrospace anyway?")
  }
}

/// Asks before ending a live session for a restart in place: the process ends, a fresh
/// one starts in the same row and resumes the conversation by ID. Idle sessions get a
/// gentler ask than mid-turn ones, which also name what MICA is doing.
struct RestartSessionQuestion: Equatable {
  var title: String
  var message: String
  var confirmButton: String { "Restart" }

  /// The wording lives in MacsShared (`RestartQuestion`), so the phone asks the same
  /// question before its `/restart`. Nil for a session that has ended (exited or never
  /// started): it restarts without asking.
  static func session(_ title: String, status: Session.Status) -> Self? {
    RestartQuestion.session(title, situation: .init(status))
      .map { Self(title: $0.title, message: $0.message) }
  }
}

extension RestartQuestion.Situation {
  /// What the restart question cares about in a session's status: an open ask or not,
  /// and whether it has ended.
  init(_ status: Session.Status) {
    self =
      switch status {
      case .approval: .approval
      case .waiting: .waiting
      case .inactive, .elsewhere, .exited, .failed: .ended
      // A limited, held or stopped agent is at its prompt: idle, as far as a restart goes.
      case .starting, .working, .paused, .running, .limited, .held, .stopped: .running
      }
  }
}

struct AppAlert: Identifiable, Equatable {
  let id = UUID()
  let title: String
  let message: String
  /// A file whose session the alert offers to open, as an Open Its Session button beside
  /// OK (a relink refused because the file has a conversation already). Nil: just OK.
  var opensSession: FilePlace?
  /// An attach the alert offers to try again once the file's agent is detached, as a Detach
  /// It and Attach button beside Cancel (an attach refused with `file-has-agent`, macs-15).
  var detachesFirst: AttachRetry?

  init(
    title: String, message: String, opensSession: FilePlace? = nil,
    detachesFirst: AttachRetry? = nil
  ) {
    self.title = title
    self.message = message
    self.opensSession = opensSession
    self.detachesFirst = detachesFirst
  }

  init(_ error: MicroSpaceValidationError) {
    title = error.errorDescription ?? "Not a microspace"
    message = error.recoverySuggestion ?? ""
  }

  static func == (lhs: AppAlert, rhs: AppAlert) -> Bool {
    lhs.title == rhs.title && lhs.message == rhs.message
  }
}
