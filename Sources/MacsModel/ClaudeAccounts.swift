import Foundation
import MacsSharedCore
import MicroProtocol

/// The Claude Code accounts the Claude Account menu offers (macs-1 of fx-agents-arch's
/// `docs/2026-11-27-claude-accounts-design.md`), from `fx-microharness --claude-accounts
/// --json` (miha-1): each account's name, email and last usage figures, and which one is
/// active. The app never reads `claude-accounts.json` itself, and never a token.
package struct ClaudeAccounts: Equatable, Sendable {
  package struct Account: Equatable, Sendable {
    package var name: String
    package var email: String?
    package var isActive: Bool
    /// The account's last figures, as the harness kept them (one per source).
    package var usage: [MicaUsageLimits]

    package init(name: String, email: String? = nil, isActive: Bool = false, usage: [MicaUsageLimits] = []) {
      self.name = name
      self.email = email
      self.isActive = isActive
      self.usage = usage
    }

    /// The newest subscription figures; nil when the account has none yet.
    package var subscription: MicaUsageLimits? {
      MicaUsageLimits.newest(usage).first { $0.source == MicaUsageLimits.claudeSubscription }
    }

    /// The last 5-hour and weekly figures, in scopekit's words (`5-hour 24% · Weekly 28%`);
    /// a window whose reset has passed since is left out, as its share is no longer known.
    /// Nil when there are none.
    package func figures(now: Date = Date(), timeZone: TimeZone = .current) -> String? {
      guard let subscription else { return nil }
      let wanted = Set(ClaudeAccounts.shownWindows.map(UsageGauge.label))
      let lines = UsageGauge(subscription, now: now, timeZone: timeZone).lines
        .filter { wanted.contains($0.label) && $0.percent != nil }
      return lines.isEmpty ? nil : lines.map(\.short).joined(separator: " · ")
    }

    /// When the limits reset (backlog `20261129065721`): the most constraining window's
    /// reset, then the next reset of any shown window (`Weekly resets Fri 13:00 SYD · next
    /// 5-hour 15:26 SYD`); the first alone when they are the same window. The most
    /// constraining is the one the figures name as limiting, else the fullest; only windows
    /// still to reset count. Nil when none is.
    package func resets(now: Date = Date(), timeZone: TimeZone = .current) -> String? {
      guard let subscription else { return nil }
      let ahead = subscription.windows.filter { window in
        ClaudeAccounts.shownWindows.contains(window.name) && (window.resetsAt.map { $0 > now } ?? false)
      }
      guard
        let worst = ahead.first(where: { $0.name == subscription.limitingWindow })
          ?? ahead.max(by: { ($0.utilization ?? 0) < ($1.utilization ?? 0) }),
        let worstReset = worst.resetsAt,
        let next = ahead.min(by: { ($0.resetsAt ?? .distantFuture) < ($1.resetsAt ?? .distantFuture) }),
        let nextReset = next.resetsAt
      else { return nil }
      let first = "\(UsageGauge.label(worst.name)) resets \(UsageGauge.time(worstReset, now: now, timeZone: timeZone))"
      guard next.name != worst.name else { return first }
      return "\(first) · next \(UsageGauge.label(next.name)) \(UsageGauge.time(nextReset, now: now, timeZone: timeZone))"
    }

    /// The text under the name: the email, then the figures; the resets on a second line.
    package func subtitle(now: Date = Date(), timeZone: TimeZone = .current) -> String? {
      let parts = [email, figures(now: now, timeZone: timeZone)].compactMap { $0 }
      let lines = [parts.isEmpty ? nil : parts.joined(separator: " · "), resets(now: now, timeZone: timeZone)]
        .compactMap { $0 }
      return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }
  }

  package var active: String?
  package var accounts: [Account]

  package init(active: String? = nil, accounts: [Account] = []) {
    self.active = active
    self.accounts = accounts
  }

  /// The windows the menu shows, by their wire names.
  package static let shownWindows = ["five_hour", "seven_day"]

  /// The listing's JSON; nil when it isn't the object the harness writes. An account without
  /// a name is skipped; one is active when it says so or `active` names it. The text is a
  /// login shell's whole output, stderr included, so only the object is decoded: from the
  /// first line starting `{` to the last `}`.
  package static func parse(_ text: String) -> ClaudeAccounts? {
    guard let json = objectText(in: text), let data = json.data(using: .utf8),
      let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
      let list = object["accounts"] as? [Any]
    else { return nil }
    let active = object["active"] as? String
    let accounts: [Account] = list.compactMap { item in
      guard let account = item as? [String: Any], let name = account["name"] as? String else {
        return nil
      }
      let usage = ((account["usage"] as? [Any]) ?? []).compactMap { figures in
        (figures as? [String: Any]).flatMap(MicaUsageLimits.init(object:))
      }
      return Account(
        name: name, email: account["email"] as? String,
        isActive: (account["active"] as? Bool) ?? (name == active), usage: usage)
    }
    return ClaudeAccounts(active: active, accounts: accounts)
  }

  /// Whether a harness's `--help` lists `--claude-account NAME` (miha 3.29.0), not just
  /// `--claude-accounts` or `--add-claude-account`.
  package static func offersSwitch(help: String) -> Bool {
    var rest = help[...]
    while let range = rest.range(of: "--claude-account") {
      let after = rest[range.upperBound...].first
      if after != "s" { return true }
      rest = rest[range.upperBound...]
    }
    return false
  }

  /// The JSON object in `text`, which may have a shell's noise before and after it: from
  /// the first line starting `{` to the last line starting `}` (else the last `}`).
  static func objectText(in text: String) -> Substring? {
    var start: String.Index?
    var lineStart = text.startIndex
    while lineStart < text.endIndex {
      if text[lineStart] == "{" { start = lineStart; break }
      guard let newline = text[lineStart...].firstIndex(of: "\n") else { break }
      lineStart = text.index(after: newline)
    }
    // The pretty-printed object ends with `}` alone at a line's start, which a `}` in
    // trailing noise can't fake; a one-line object ends at the last `}`.
    let closingLine = text.range(of: "\n}", options: .backwards).map { text.index(after: $0.lowerBound) }
    guard let start, let end = closingLine.flatMap({ $0 > start ? $0 : nil }) ?? text.lastIndex(of: "}"),
      start < end
    else { return nil }
    return text[start...end]
  }

  /// The account Claude Code starts with (`~/.claude`), as the record stores it.
  package static let defaultName = "default"
  /// The name the suite shows for `defaultName` (mitp's `DEFAULT_SHOWN`; `anthropic1` since
  /// fx-agents-arch's `docs/2026-12-03-distinct-account-provider-names-design.md`, so the
  /// account is named apart from the `anthropic` API provider).
  package static let defaultShown = ClaudeAccountName.shown(defaultName)
  /// The names that once showed `defaultName` and still mean it where an account name is
  /// read (mitp's `stored`), never shown.
  package static let defaultAliases: Set<String> = [defaultName, "anthropic", defaultShown]

  /// The name to show for a stored account name (mitp's `shown(name)`): `anthropic1` for
  /// `default`, any other name as itself. scopekit's `ClaudeAccountName` (20.3.0) holds the
  /// rule, so the Pacer's lines and the app's own agree.
  package static func shown(_ name: String) -> String { ClaudeAccountName.shown(name) }

  /// The stored name for a name as read (mitp's `stored(name)`): `default` for `default`,
  /// `anthropic` or `anthropic1`, any other name as itself. A harness lists the shown name,
  /// the figures carry the stored one.
  package static func stored(_ name: String) -> String {
    defaultAliases.contains(name) ? defaultName : name
  }

  /// A name `--add-claude-account` takes (mitp's rule): 1 to 32 lowercase letters, digits
  /// and hyphens, starting with a letter or digit. None of the names that mean `default`
  /// (`defaultAliases`): the harness refuses them (miha's `add`), and checks again.
  package static func isValidName(_ name: String) -> Bool {
    let letters: ClosedRange<Unicode.Scalar> = "a"..."z"
    let digits: ClosedRange<Unicode.Scalar> = "0"..."9"
    guard let first = name.unicodeScalars.first, first != "-",
      name.unicodeScalars.count <= 32, !defaultAliases.contains(name)
    else { return false }
    return name.unicodeScalars.allSatisfy { letters.contains($0) || digits.contains($0) || $0 == "-" }
  }

  /// The command that lists the accounts.
  package static var listCommand: String { "\(LaunchCommand.microAgentCommand) --claude-accounts --json" }

  /// The command that makes `name` the active account.
  package static func switchCommand(_ name: String) -> String {
    "\(LaunchCommand.microAgentCommand) --claude-account \(ShellQuote.quote(name))"
  }

  /// The command that adds `name` (a browser sign-in). `exec`, so cancelling the sheet
  /// stops the harness itself, not only the login shell around it.
  package static func addCommand(_ name: String) -> String {
    "exec \(LaunchCommand.microAgentCommand) --add-claude-account \(ShellQuote.quote(name))"
  }
}

extension LimitStatus {
  /// The limit as a row shows it: its account named as the suite shows it, so a limit on
  /// the stored `default` reads `Limited (anthropic)`.
  package var shown: LimitStatus {
    var shown = self
    shown.account = account.map(MacsModel.ClaudeAccounts.shown)
    return shown
  }
}
