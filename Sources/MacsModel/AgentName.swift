import Foundation

/// An agent's name as MICA makes it into its directory's slug (the rename-agent design,
/// fx-agents-arch's `docs/plans/2026-11-22-rename-agent-design.md`).
package enum AgentName {
  /// MICA's slug of a typed name (`microharness-convos::names::slug`): lowercased, ASCII
  /// letters and digits kept, every run of anything else one hyphen, hyphens trimmed from
  /// the ends. Read per Unicode scalar, as Rust reads `char`s. Empty when nothing is left:
  /// MICA refuses such a name, so Rename… does too.
  package static func slug(_ name: String) -> String {
    var out = ""
    var dash = false
    for scalar in name.lowercased().unicodeScalars {
      if ("a"..."z").contains(scalar) || ("0"..."9").contains(scalar) {
        out.unicodeScalars.append(scalar)
        dash = false
      } else if !dash {
        out.append("-")
        dash = true
      }
    }
    return out.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
  }
}

/// What a conversation's `meta.json` says of its name and who addresses it: the typed
/// name (`name`) and, for an agent another agent started, its `starter` and `role`
/// (fx-microprotocol 5.3.0's "Agent starting").
package struct ConversationNaming: Equatable, Sendable {
  /// The name as typed when it was named; nil when it was never named, or the record has none.
  package var name: String?
  /// Who started it: `CODE/STAMP` of an agent, or `"felix"` (the human); nil when absent.
  package var starter: String?
  /// What its starter said it is for; nil when absent.
  package var role: String?

  package init(name: String? = nil, starter: String? = nil, role: String? = nil) {
    self.name = name
    self.starter = starter
    self.role = role
  }

  /// Whether other agents likely mail it at its `CODE/NAME` address: it has a role or a
  /// starter (standing agents, helpers), so a rename warns that the old address stops
  /// working.
  package var isAddressed: Bool {
    !(starter ?? "").isEmpty || !(role ?? "").isEmpty
  }
}
