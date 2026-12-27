import Foundation
import MacroHarness
import MicroProtocol

/// One agent's emergency provider (fx-agents-arch `docs/2026-11-28-accounts-and-limits-design.md`,
/// em-macs-1): whether it runs on it now, and the provider its microspace names. From its
/// summary while it runs (a file session's from its agent's), from the harness's listing
/// while it is inactive. Runtime-only, never saved.
package struct AgentEmergency: Hashable, Sendable {
  /// The agent runs on the emergency provider now.
  package var on = false
  /// The emergency provider its microspace names; nil when the feature is off there.
  package var provider: String?

  package init(on: Bool = false, provider: String? = nil) {
    self.on = on
    self.provider = provider?.isEmpty == true ? nil : provider
  }

  /// A running agent's, from its summary: a file session's is its agent's (`agentEmergency`).
  package init(summary: HarnessSessionSummary) {
    self.init(on: summary.agentEmergency, provider: summary.agentEmergencyProvider)
  }

  /// An inactive agent's, from its listing; a copy or a lost agent offers nothing and
  /// counts for nothing, as on the phone.
  package init(listing item: HarnessConversation) {
    if item.copy || item.lost {
      self.init()
    } else {
      self.init(on: item.emergency, provider: item.emergencyProvider)
    }
  }

  /// The per-agent item its menu offers: `true` for Use Emergency Provider (a provider is
  /// named and it is not on it), `false` for Leave Emergency Provider (it is on it), nil for
  /// neither (the feature is off in its microspace).
  package var offer: Bool? {
    if on { return false }
    return provider == nil ? nil : true
  }
}

/// The emergency provider in one window, as FXIsoscope's `EmergencyStatus` has it (em-isos-1):
/// the providers named and how many agents run on one now, for the gauge's red count and the
/// all-agents items (Emergency Provider for All, Emergency Off for All) in the gauge, the
/// Claude Account menu and the resume strip. A plain value, so it is tested without drawing it.
package struct EmergencyStatus: Equatable, Sendable {
  /// The emergency providers named: the `claude-accounts` line's, or failing that the ones
  /// the agents name. Empty: the feature is off, and no all-agents item shows.
  package var providers: [String] = []
  /// The agents on the emergency provider now, active or not.
  package var switched = 0

  package init(providers: [String] = [], switched: Int = 0) {
    self.providers = providers
    self.switched = switched
  }

  package static let onForAllTitle = "Emergency Provider for All"
  package static let offForAllTitle = "Emergency Off for All"
  package static let useTitle = "Use Emergency Provider"
  package static let leaveTitle = "Leave Emergency Provider"
  /// The badge on a switched agent's row.
  package static let badge = "emergency"
  /// The badge as VoiceOver reads it in the row's label, as on the phone.
  package static let spoken = "on the emergency provider"
  /// The badge's help: the provider it runs on.
  package static func badgeHelp(provider: String) -> String {
    "On the emergency provider \(provider) (Leave Emergency Provider in its menu switches it back)"
  }
  /// Why a switch wasn't sent.
  package static let notSent = "FXMacroscope isn’t connected to the macro harness"
  package static let noAddress =
    "FXMacroscope can’t name this agent: its microspace has no mail, or the agent has no stamp yet"
  /// The resume strip's note while agents are switched and the active account is free.
  package static let quotaAgain = "Claude has quota again"

  /// The provider the count names: the first named.
  package var provider: String? { providers.first }
  /// Emergency Provider for All is offered: a provider is named.
  package var offersOn: Bool { !providers.isEmpty }
  /// Emergency Off for All is offered: some agent is switched.
  package var offersOff: Bool { switched > 0 }
  /// Anything to show under the gauge.
  package var shows: Bool { offersOn || offersOff }

  /// The gauge's red count, `3 on fireworks`; nil when no agent is switched.
  package var count: String? {
    guard switched > 0 else { return nil }
    return "\(switched) on \(provider ?? Self.badge)"
  }

  /// The gauge's line: the red count, or `Emergency: fireworks` greyed while none is switched.
  package var line: String? {
    if let count { return count }
    return provider.map { "Emergency: \($0)" }
  }

  /// The window's status from `accounts` (the last `claude-accounts` line, nil before one)
  /// and its agents, each with a `key` naming it once (its microspace and stamp), whether it
  /// shows as a row, a viewer or both.
  package static func make(
    accounts: MicroProtocol.ClaudeAccounts?, agents: [(key: String, emergency: AgentEmergency)]
  ) -> EmergencyStatus {
    var named: [String] = accounts?.emergencyProviders ?? []
    var switched: Set<String> = []
    for agent in agents {
      if accounts == nil, let provider = agent.emergency.provider, !named.contains(provider) {
        named.append(provider)
      }
      if agent.emergency.on { switched.insert(agent.key) }
    }
    return EmergencyStatus(providers: named, switched: switched.count)
  }

  /// The address an `emergency-on` or `emergency-off` names one agent by: `CODE/STAMP` (the
  /// harness finds a conversation by its stamp); nil without the microspace's mail code, or
  /// with an empty stamp.
  package static func address(code: String?, stamp: String?) -> String? {
    guard let code, !code.isEmpty, let stamp, !stamp.isEmpty else { return nil }
    return "\(code)/\(stamp)"
  }

  /// Claude has quota again: the active account has figures and none of its windows is
  /// limited. The resume strip says so while agents are switched; nothing switches back by
  /// itself.
  package static func claudeHasQuota(_ accounts: MicroProtocol.ClaudeAccounts?, now: Date = Date()) -> Bool {
    guard let rows = accounts?.active?.rows(now: now), !rows.isEmpty else { return false }
    return !rows.contains(where: \.isLimited)
  }

  /// One line under the gauge per account but the active one (054843): its windows' words,
  /// orange while one is limited.
  package struct AccountLine: Equatable, Sendable {
    package var name: String
    package var text: String
    package var limited: Bool
  }

  package static func accountLines(
    _ accounts: MicroProtocol.ClaudeAccounts?, now: Date = Date(), timeZone: TimeZone = .current
  ) -> [AccountLine] {
    (accounts?.accounts ?? []).filter { !$0.active }.map { account in
      let rows = account.rows(now: now, timeZone: timeZone)
      let words = rows.isEmpty ? "no figures yet" : rows.map(\.full).joined(separator: " · ")
      return AccountLine(
        name: account.name, text: "\(MacsModel.ClaudeAccounts.shown(account.name)): \(words)",
        limited: rows.contains(where: \.isLimited))
    }
  }
}

/// A limited window of an account other than the active one that has reset: the Mac's
/// notification says so, once per account, window and reset (the design's 054843 part; the
/// phone has it as a push, `account-reset`).
package struct AccountReset: Hashable, Sendable {
  package var account: String
  package var window: String
  package var resetsAt: Date

  /// The notification's identifier part: the same reset is told once.
  package var key: String { "\(account)|\(window)|\(Int(resetsAt.timeIntervalSince1970))" }

  /// Names the account as it is shown: the stored `default` reads `anthropic`.
  package var title: String { "\(MacsModel.ClaudeAccounts.shown(account)) has reset" }

  package func body(timeZone: TimeZone = .current) -> String {
    let format = Date.FormatStyle(date: .omitted, time: .shortened, timeZone: timeZone)
    return "Its \(window) window is free since \(resetsAt.formatted(format))."
  }
}

/// Watches the accounts for limited windows that reset (`AccountReset`). The first look
/// only primes it: resets already passed when the app starts are not told.
package struct AccountResetWatch: Sendable {
  private var seen: Set<String> = []
  private var primed = false

  package init() {}

  /// The resets to tell now: each non-active account's window that was limited (its status,
  /// or the account's when it names that window as limiting) and whose reset has passed.
  package mutating func resets(in accounts: MicroProtocol.ClaudeAccounts?, now: Date = Date()) -> [AccountReset] {
    guard let accounts else { return [] }
    var due: [AccountReset] = []
    for account in accounts.accounts where !account.active {
      guard let usage = account.usage else { continue }
      for window in usage.windows {
        guard Self.wasLimited(window, in: usage), let resetsAt = window.resetsAt, resetsAt <= now
        else { continue }
        let reset = AccountReset(account: account.name, window: window.name, resetsAt: resetsAt)
        if seen.insert(reset.key).inserted, primed { due.append(reset) }
      }
    }
    primed = true
    return due
  }

  static func wasLimited(_ window: MicaUsageLimits.Window, in usage: MicaUsageLimits) -> Bool {
    if let status = window.status { return status == "rejected" }
    return usage.status == "rejected" && usage.limitingWindow == window.name
  }
}
