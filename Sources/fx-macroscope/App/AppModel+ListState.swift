import Foundation
import MacsSharedCore

/// The State column's words for a row (the agent and worker states design, macs-3): the
/// Level 3 name from scopekit's tables, the agents' for an agent's row (`AgentStatus`), the
/// workers' for a shell's (`WorkerStatus`; a paused shell window's
/// shell is Asleep, `ShellState`). While the row's icon spins
/// on output, the states that wait on it read as their output words ("AI output", "Tool
/// running", "Running"). A navigation row (the suite's rows, a microspace, the macrospace)
/// says its state's words (`NavState.words`, the navigation states design, macs-4). A
/// folder's or a file's row has none: its cell is blank; a file's agent has its own row
/// (084222).
struct ListRowState: Equatable {
  let level3: SessionRowPresentation.Level3
  /// The icon's last kick (`SessionRowPresentation.cogKick`), seconds since the reference
  /// date; nil while it has none, so the words never read as output.
  let kick: Double?
  /// The warning that the agent's last call was over the recommended maximum (004435); nil
  /// when it was not, or a figure is missing. A warning only: the state's words are as ever.
  var warning: ContextWarning? = nil
  /// The oldest open tool call the agent's summary names (item 114833): Tool running then says
  /// which, "Tool running: release-gate", and a click on the cell reveals its row.
  var openCall: OpenCall? = nil

  /// When the spin from the last kick is spent (`SpinnerPhysics.decaySpan` after it): the
  /// words turn back from the output words then.
  var spinEnds: Date? {
    kick.map { Date(timeIntervalSinceReferenceDate: $0 + SpinnerPhysics.decaySpan) }
  }

  /// The words at `now`: the output words while the icon spins.
  func words(at now: Date = Date()) -> String {
    let spinning = spinEnds.map { now < $0 } ?? false
    if case .agent(let status) = level3 {
      return status.displayName(spinning: spinning, openCall: openCall)
    }
    return level3.words(spinning: spinning)
  }

  /// What follows the words when the row is warned: the gap, the mark and the detail; empty
  /// with no warning. After no words, no gap.
  func warningSuffix(at now: Date = Date()) -> String {
    guard let warning else { return "" }
    return (words(at: now).isEmpty ? "" : "  ") + ContextWarning.mark + warning.detail
  }

  /// The whole text the cell shows: the words, then the warning. What the column's fit measures.
  func text(at now: Date = Date()) -> String { words(at: now) + warningSuffix(at: now) }

  /// Every word the column can show, spinning or not: what its opening width must fit.
  /// The navigation rows' longest fixed words are in too; their words with a count or a
  /// time ("Intact, 3 unseen") may still truncate.
  static var allWords: [String] {
    [false, true].flatMap { spinning in
      AgentStatus.allCases.map { $0.displayName(spinning: spinning) }
        + WorkerStatus.allCases.map { $0.displayName(spinning: spinning) }
    } + [AppModel.asleepWithReminderWords] + navWords + StateLevel2.allCases.map(\.name)
  }

  /// The navigation rows' longest fixed words (scopekit's tables), for the column's width.
  static let navWords = [
    "Waiting for your go", "Stopped for credit", "Needs a newer app", "Nothing to resume",
    "Emergency in use", "Has a question", "Waiting on you", "At the cap till 18:00",
  ]
}

extension AppModel {
  /// The State column's state for a row of `kind`; nil for a row with none.
  func listState(of kind: SidebarItem.Kind) -> ListRowState? {
    switch kind {
    case .session(let id):
      guard let session = store.session(id) else { return nil }
      return ListRowState(
        level3: level3(SessionRowPresentation(session).level3, of: session),
        kick: session.state.isLive ? SessionRowPresentation.cogKick(store.lastActivity(id)) : nil,
        warning: ContextWarning(
          tokens: session.contextTokens, maxTokens: session.contextMaxTokens,
          estimate: session.contextIsEstimate),
        openCall: session.toolCall.openCall)
    case .shell(let place):
      let folderShells = shells(of: place.owner)
      let shell = folderShells?.shell(place.name)
      return ListRowState(
        level3: .shell(.worker(shell?.workerStatus ?? .unknown)),
        kick: Self.shellKick(shell, outputAt: folderShells?.outputAt[place.name]))
    case .fileAgent(let place):
      // A file's agent (084222): its live attached agent's state, else Inactive (103935).
      // Its file's row has none.
      guard let session = liveAgent(of: place) else {
        return ListRowState(level3: .agent(.inactive), kick: nil)
      }
      return ListRowState(
        level3: level3(SessionRowPresentation(session).level3, of: session),
        kick: SessionRowPresentation.cogKick(store.lastActivity(session.id)),
        openCall: session.toolCall.openCall)
    default:
      // A navigation row says its state's words; any other row, none.
      return navState(of: kind).map { ListRowState(level3: .words($0.words), kick: nil) }
    }
  }
}
