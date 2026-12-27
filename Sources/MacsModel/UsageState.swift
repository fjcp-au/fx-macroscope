import Foundation
import MacsSharedCore
import MicroProtocol
import Observation

/// What the usage gauge shows: the account's usage limits as every session reports them
/// (`usage-limits`, fx-microprotocol 1.79.0) on scopekit's `UsageLimitsBoard`, which keeps
/// the newest of each source by `observedAt`, across sessions, windows and harnesses, plus
/// what only this app tracks. One per app (`WindowManager.usage`, handed to each window's
/// model), so every window's gauge shows the same figures. The board is empty until a
/// session reports some; an API-key provider never does, and then nothing is shown.
@MainActor
@Observable
package final class UsageState {
  package init() {}

  /// The account's figures: a report (a session's, or the harness's on connect) is
  /// `board.keep`, so a slower session never brings an older set back.
  package let board = UsageLimitsBoard()

  /// The account's extra usage (`usage-spend`, fx-microprotocol 6.9.0; macs-10): a session's
  /// event or the harness's on connect, the newest of each source by `fetchedAt`. Empty until
  /// one reports (a harness or core older than the feature never does).
  package let spend = UsageSpendBoard()

  /// Whether the provider last heard from reports usage figures (a session's
  /// `provider-changed`, fx-microprotocol 1.109.0): false for an API key, and the gauge's
  /// placeholder then says so; nil until one says (today's "no figures yet").
  package var providerReportsUsage: Bool?

  /// The pacer's state (`pacing`, scopekit 7.17.0; arch's pace-to-quota design, macs-1): the
  /// last the local harness sent. Nil until one arrives: then the Pacer row reads `Pacer · —`,
  /// greyed, and its menu is disabled (arch's `docs/2026-11-29-pacer-entity-design.md`).
  package var pacing: Pacing?

  /// How many `pacing` events have arrived, even ones equal to the last: each sets the Pacer
  /// pane's policy picker back to the policy in force, so a refused change (the harness
  /// answers a refusal with nothing) snaps back by the next event (macs-43).
  package private(set) var pacingEvents = 0

  /// Every Claude account's last figures (the harness's `claude-accounts` line, scopekit
  /// 7.21.0), for the Pacer pane's Accounts section; nil until one arrives (an older harness
  /// never sends it). Not the Claude Account menu's listing (`ClaudeAccounts`, this module's).
  package var claudeAccounts: MicroProtocol.ClaudeAccounts?

  /// Sends a Pace menu choice (`pacing-set`) to the harness that sent `pacing`; set with it.
  @ObservationIgnored package var changePacing: (@MainActor (PacingChange) -> Void)?

  /// Keeps a `pacing` event, and where a change to it goes.
  package func keep(pacing: Pacing, change: @escaping @MainActor (PacingChange) -> Void) {
    self.pacing = pacing
    pacingEvents += 1
    changePacing = change
  }

  /// Keeps a `claude-accounts` line (its payload); one that doesn't decode leaves the last.
  package func keep(claudeAccountsLine line: String) {
    if let accounts = MicroProtocol.ClaudeAccounts(line: line) { claudeAccounts = accounts }
  }

  /// The Claude subscription's figures (fx-microprotocol's gauge rule, made strict; 152921):
  /// once a `claude-accounts` line has come, the active account's `usage`, or none.
  /// - **Never the board's** then: it keeps one set per source, whichever account sent it,
  ///   so after a switch its newest are the old account's.
  /// - **With no line** (an older harness): the board's newest, as before.
  package var claudeLimits: MicaUsageLimits? {
    guard let accounts = claudeAccounts else {
      return board.newest.first { $0.source == MicaUsageLimits.claudeSubscription }
    }
    return accounts.active?.usage
  }

  /// What stands in for the Claude gauge while the active account has no figures yet:
  /// `No figures yet for anthropic2`. Nil with figures, with no `claude-accounts` line, or
  /// with no account marked active.
  package var claudePlaceholder: String? {
    guard let active = claudeAccounts?.active, active.usage == nil else { return nil }
    return Self.noFiguresYet(for: active.name)
  }

  /// The placeholder's words for an account, by its shown name (`default` is `anthropic`).
  package static func noFiguresYet(for account: String) -> String {
    "No figures yet for \(MacsModel.ClaudeAccounts.shown(account))"
  }

  /// The figures every gauge shows (item 000308): the board's newest of each other source,
  /// and the Claude subscription's `claudeLimits` (152921). In order, by source.
  package var shownLimits: [MicaUsageLimits] {
    let claude = claudeLimits
    let others = board.newest.filter {
      $0.source != MicaUsageLimits.claudeSubscription && $0.source != claude?.source
    }
    return (others + [claude].compactMap { $0 }).sorted { $0.source < $1.source }
  }

  /// The extra usage under `source`'s gauge (item 001153): the active account's own (the
  /// `claude-accounts` line's `spend`, fx-microprotocol 7.12.0) once that line carries spend
  /// for `source`, and none when the active account has none, never another account's. The
  /// spend board's newest of `source` (whichever account sent it) only for a line with no
  /// spend (an older harness), or none yet.
  package func shownSpend(source: String) -> UsageSpend? {
    if let accounts = claudeAccounts, accounts.accounts.contains(where: { $0.spend?.source == source }) {
      return accounts.active?.spend.flatMap { $0.source == source ? $0 : nil }
    }
    return spend.spends[source]
  }

  /// The Pacer row and pane (scopekit's `PacerPane`): from the last `pacing` event, the
  /// subscription's figures (`claudeLimits`, the windows the pacer reads), the accounts' figures, and the
  /// currency of the subscription's extra usage, which the credit figures are in. `held`
  /// names the agents held for pace. Every harness paces, so none is told apart as too old.
  package func pacerPane(held: [String], now: Date) -> PacerPane {
    let source = MicaUsageLimits.claudeSubscription
    let extra = shownSpend(source: source)
    let money = extra?.used ?? extra?.limit ?? extra?.balance
    return PacerPane(
      pacing, limits: claudeLimits,
      accounts: claudeAccounts, currency: money?.currency, exponent: money?.exponent ?? 2,
      held: held, now: now)
  }
}
