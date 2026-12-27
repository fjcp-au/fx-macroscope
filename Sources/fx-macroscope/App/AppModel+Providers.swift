import Foundation
import MacsModel
import MacsSharedCore
import MicroProtocol

/// The Providers item (fx-agents-arch's `docs/2026-11-29-providers-item-design.md`, item
/// 092509): one place for the providers' details, outside the root, as the Audit trail is.
///
/// - **In this window's look** it is a suite place (`GoPlace.providers`): the Go menu's item
///   and column 0's row, under the Audit trail; the design's sidebar row predates the look.
/// - **The row's words** are scki's (`ProvidersRow`): the active account and the window that
///   limits it now, or this macrospace's agents on the emergency provider, in red.
/// - **Always there:** with no figures yet the row reads `Providers` alone, greyed.
extension AppModel {
  /// The Providers row's id in the selection, fixed as the Audit trail's is.
  static let providersRowID = UUID(uuidString: "00000000-0000-0000-0000-00000000A11F")!

  /// The row now: the accounts' figures (`claude-accounts`), the Claude subscription's figures
  /// (`UsageState.claudeLimits`: the active account's once that line has come, never the old
  /// account's after a switch; 152921), and this window's emergency count and provider.
  func providersRow(now: Date = Date()) -> ProvidersRow {
    let emergency = emergencyStatus
    return ProvidersRow(
      accounts: usage.claudeAccounts,
      usage: usage.claudeLimits,
      emergencyCount: emergency.switched, emergencyProvider: emergency.providers.first, now: now)
  }

  /// The Claude Code section's accounts, the active one first, each in scki's words. With
  /// the harness's listing (`--claude-accounts`, tour finding 46: what the Claude Account
  /// menu showed), each gets its email, and an account only the listing has (no figures
  /// yet) gets a row too.
  func providerAccounts(
    now: Date = Date(), timeZone: TimeZone = .current, listed: MacsModel.ClaudeAccounts? = nil
  ) -> [ProviderAccountRow] {
    let accounts = usage.claudeAccounts?.accounts ?? []
    let rows = accounts.map { ProviderAccountRow($0, now: now, timeZone: timeZone) }
    return ProviderAccountRow.merged(rows, listed: listed?.accounts ?? [])
  }

  /// An older harness's figures (the design's edge case): with no `claude-accounts` line,
  /// the newest `claude-subscription` figures, drawn as the gauge draws them; nil once the
  /// accounts line has come, or before any figures.
  var providerFallbackLimits: MicaUsageLimits? {
    guard usage.claudeAccounts == nil else { return nil }
    return usage.board.newest.first { $0.source == MicaUsageLimits.claudeSubscription }
  }

  /// The default provider's choices for this window, read afresh; none without controls.
  func providerChoices() -> ProviderChoices {
    providerControls()?.choices(providerRoot) ?? ProviderChoices()
  }

  /// This window's macrospace root, which the default provider's commands run in and name
  /// for the macrospace level; nil for the scratch window, whose agents have no macrospace.
  var providerRoot: URL? {
    isScratchWindow ? nil : macrospace?.root
  }
}

/// One account in the Providers view: scki's window words (`account.rows`), how old its
/// figures are, and the note the Pacer's Accounts section gives (scki's `PacerPane.accountRow`,
/// which isn't public: the same rule, kept here until it is).
struct ProviderAccountRow: Equatable {
  let name: String
  var isActive: Bool
  let windows: [UsageGauge.AccountWindowRow]
  /// `9 h old`; nil when no figures were seen.
  let age: String?
  /// `No figures`, `Weekly only` (no 5-hour window), else nil.
  let note: String?
  /// The account's email, from the harness's listing; nil before one, or when it has none.
  var email: String?

  static let noFigures = "No figures"
  static let weeklyOnly = "Weekly only"

  /// An account only the listing has: no figures yet.
  init(listed account: MacsModel.ClaudeAccounts.Account) {
    name = MacsModel.ClaudeAccounts.stored(account.name)
    isActive = account.isActive
    windows = []
    age = nil
    note = Self.noFigures
    email = account.email
  }

  /// The figures' rows with the listing's emails, then the listing's other accounts; the
  /// active one first (the listing's word on which is active wins: it is read after a
  /// switch, the figures only every few minutes). Names match as stored, so a listing that
  /// names the default account `anthropic` or `anthropic1` joins the figures' `default` row.
  static func merged(
    _ rows: [ProviderAccountRow], listed: [MacsModel.ClaudeAccounts.Account]
  ) -> [ProviderAccountRow] {
    var all = rows.map { row -> ProviderAccountRow in
      var row = row
      let stored = MacsModel.ClaudeAccounts.stored(row.name)
      if let account = listed.first(where: { MacsModel.ClaudeAccounts.stored($0.name) == stored }) {
        row.email = account.email
        row.isActive = account.isActive
      }
      return row
    }
    let named = Set(rows.map { MacsModel.ClaudeAccounts.stored($0.name) })
    all += listed.filter { !named.contains(MacsModel.ClaudeAccounts.stored($0.name)) }
      .map { ProviderAccountRow(listed: $0) }
    return all.filter(\.isActive) + all.filter { !$0.isActive }
  }

  init(_ account: MicroProtocol.ClaudeAccounts.Account, now: Date, timeZone: TimeZone = .current) {
    name = account.name
    isActive = account.active
    windows = account.rows(now: now, timeZone: timeZone)
    age = account.usage.map { PacerPane.age(of: $0.observedAt, now: now) }
    let names = account.usage?.windows.map(\.name) ?? []
    note =
      if account.usage == nil {
        Self.noFigures
      } else if !names.contains("five_hour"), names.contains("seven_day") {
        Self.weeklyOnly
      } else {
        nil
      }
  }
}

/// What the Providers view's buttons reach: the app's Claude Account and Provider menus'
/// owners, so an account's row and the default provider run as the menus run them (one
/// runner, not a copy). Set by the app delegate through `WindowManager`; nil in tests and
/// before launch, when the buttons are greyed.
@MainActor
struct ProviderControls {
  /// The installed harness has `--claude-account`.
  var canSwitchAccount: @MainActor () -> Bool
  /// A switch or a sign-in runs now.
  var isSwitching: @MainActor () -> Bool
  var switchAccount: @MainActor (String) async -> Void
  /// The Provider menu's choices, read afresh from the config files, with this macrospace's
  /// level (nil for the scratch window, as the menu does).
  var choices: @MainActor (_ macrospace: URL?) -> ProviderChoices
  /// The installed harness has `--set-default-provider`.
  var canSetDefault: @MainActor () -> Bool
  /// A set runs now (the Provider menu's own, or the pane's).
  var isSettingDefault: @MainActor () -> Bool
  /// Sets (a name) or clears (nil) the default at a level, for the window that asked: it
  /// supplies the macrospace root and takes the alert.
  var setDefault: @MainActor (String?, ProviderChoices.Level, AppModel) async -> Void
  /// The harness's listing of the Claude Code accounts, as last read (tour finding 46);
  /// nil before one, or when it failed.
  var listedAccounts: @MainActor () -> MacsModel.ClaudeAccounts? = { nil }
  /// Reads the listing afresh.
  var refreshAccounts: @MainActor () async -> Void = {}
  /// What stands in for the accounts while there are none: being read, or couldn't be
  /// listed (`ClaudeAccountRunner.listingNote`); nil otherwise.
  var listingNote: @MainActor () -> String? = { nil }
  /// Add Account…: asks a name, then runs the sign-in under its sheet.
  var addAccount: @MainActor () -> Void = {}
  /// The account a switch is making active, while it runs (`ClaudeAccountRunner.switchingTo`);
  /// its row's mark is a spinner, whichever pane started it.
  var switchingTo: @MainActor () -> String? = { nil }
  /// The last successful switch (`ClaudeAccountRunner.lastSwitch`), for `AccountSwitchLine`
  /// under the accounts on this pane and the Pacer pane.
  var lastSwitch: @MainActor () -> AccountSwitch? = { nil }
}
