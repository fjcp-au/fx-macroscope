import Foundation
import MacroHarness

/// "Started by", where a session is shown: the agent that started it, and what it is for.
package enum StartedBy {
  /// `arch/arch, review`: the starter's address and the role, `other` left out. Nil when
  /// The human started it, or the summary says nothing (a harness that sends no starter): then
  /// nothing is shown, and the app looks as it did.
  package static func text(for summary: HarnessSessionSummary?) -> String? {
    guard let summary, summary.wasStartedByAgent, let starter = summary.starter else { return nil }
    return text(starter: starter, role: summary.role)
  }

  /// Whether an exit 0 is the agent's own `end-agent` (item 004700, the ended agent row
  /// design): another agent started it, and it isn't a standing one (an engineer, role
  /// `coding`, or one that stays awake), which never calls `end-agent`, so its exit 0
  /// must still be noticed. Such a helper's row then goes inactive, as a Stop makes it.
  package static func endsItselfOnCleanExit(_ summary: HarnessSessionSummary?) -> Bool {
    guard text(for: summary) != nil, let summary else { return false }
    return summary.role != .coding && !summary.agentStaysAwake
  }

  /// The words for `starter` and `role`: the role follows after a comma, unless it is absent
  /// or `other`.
  package static func text(starter: String, role: HarnessAgentRole?) -> String {
    guard let role, role != .other else { return starter }
    return "\(starter), \(role.wire)"
  }

  /// The sentence a row's help, a header and VoiceOver use.
  package static func sentence(_ text: String) -> String { "started by \(text)" }
}
