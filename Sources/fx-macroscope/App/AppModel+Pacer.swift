import Foundation
import MacsModel
import MacsSharedCore
import MicroProtocol

/// The Pacer row and pane (macs-5; arch's `docs/2026-11-29-pacer-entity-design.md`, "The Pacer
/// pane"): the pacer as a row of its own (in column 1 the first shared row, above the root),
/// and a pane showing everything it knows; the policies are in the row's context menu and the pane. The
/// words are scopekit's `PacerPane`; selection is `selectPacer` (`AppModel.swift`).
extension AppModel {
  /// The Pacer row's id in the selection: no session has it.
  static let pacerRowID = UUID(uuidString: "00000000-0000-0000-0000-00000000A11E")!

  /// The row is always there for a harness macrospace (local or anonymous: "Don't hide
  /// what is usually there"); a window with no harness yet has no pacer to show.
  var showsPacer: Bool { windowHarness != nil }

  /// The agents held for pace (their summaries' `held: "pace"`), in the store's order, for the
  /// pane's Slots section, each a link to its row.
  var pacerHeldSessions: [Session] {
    store.sessions.filter { $0.paceHold == .pace }
  }

  /// The row and the pane at `now`.
  func pacerPane(now: Date = Date()) -> PacerPane {
    usage.pacerPane(held: pacerHeldSessions.map(\.title), now: now)
  }

  /// A Stopped pacer, for the collapsed root's mark: with the row hidden a stop is still seen.
  var pacerIsStopped: Bool { showsPacer && pacerPane().isStopped }

  /// Sends a policy choice from the row's menu or the pane (`pacing-set`, the human's own), to
  /// the harness that sent `pacing`; nothing before one has.
  func changePacing(_ change: PacingChange) {
    usage.changePacing?(change)
  }
}
