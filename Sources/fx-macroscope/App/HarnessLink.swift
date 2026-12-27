import Foundation
import MacsSharedCore

/// The window's link to its harness, for the rows that wait on its first list of agents (a
/// microspace and the macrospace; item 103339, the navigation states design's "Microspace and
/// Macrospace"). It keeps the timing only; the rule is scopekit's (`NavRollUp.unlisted`,
/// 074105, read by `AppModel.harnessUnlistedState`):
///
/// - **Starting** (blue, filled, pulsing) while the harness hasn't listed its agents yet.
/// - **Unknown** (red outline) once it still hasn't, `NavRollUp.listWait` after the window
///   began connecting, or once the link failed: red is only for what needs the human.
struct HarnessLink: Equatable {
  /// When the window last began connecting to its harness; nil before it first has.
  var connectingSince: Date?
  /// Whether the link failed: the harness ended, or never started.
  var failed = false
  /// Set when `NavRollUp.listWait` has run out for this connection, so the rows redraw then
  /// (scopekit has no timer of its own).
  var waitOver = false
}
