import MacsModel
import MacsSharedCore
import MicroProtocol
import SwiftUI

/// A Claude Code account's row on the Providers pane (macs-c of fx-agents-arch's
/// `docs/2026-11-30-macroscope-providers-screen-design.md`): what its mark shows and what a
/// click does. A switch to it shows first, whichever pane started it.
enum AccountChoice: Equatable, Sendable {
  /// The account every agent uses: ticked; a click does nothing.
  case active
  /// Another account: a click makes it the active one.
  case inactive
  /// A switch is making it active: a spinner.
  case switching
  /// The installed harness lacks `--claude-account`.
  case cantSwitch

  init(name: String, isActive: Bool, canSwitch: Bool, switchingTo: String?) {
    self =
      if name == switchingTo {
        .switching
      } else if isActive {
        .active
      } else if canSwitch {
        .inactive
      } else {
        .cantSwitch
      }
  }

  /// Whether a click switches to the account.
  var picks: Bool { self == .inactive }

  /// The row's tooltip, naming the account as it is shown (`default` reads `anthropic1`).
  @MainActor func help(_ stored: String) -> String {
    let name = MacsModel.ClaudeAccounts.shown(stored)
    return switch self {
    case .active: "Every agent on Claude Code uses this account"
    case .inactive, .switching: "Make \(name) the Claude Code account every agent uses"
    case .cantSwitch: ProviderMenuOwner.needsNewerHarness
    }
  }

  /// The row's accessibility value: each window's words, then the note.
  static func accessibilityValue(windows: [UsageGauge.AccountWindowRow], note: String?) -> String {
    (windows.map { "\($0.label) \($0.words)" } + [note].compactMap { $0 }).joined(separator: ", ")
  }
}

/// The line under the accounts after a switch (macs-d of fx-agents-arch's
/// `docs/2026-11-30-macroscope-providers-screen-design.md`): "Switched to NAME at HH:MM: ",
/// then the harness's last line, which says what happens to held agents. It is drawn on this
/// pane and the Pacer pane, so a switch from either reports on both.
struct AccountSwitchLine: View {
  let text: String

  var body: some View {
    Text(text)
      .font(.callout)
      .foregroundStyle(.secondary)
      .fixedSize(horizontal: false, vertical: true)
      .accessibilityIdentifier("account-switch-line")
  }

  /// The line for the last switch, its time in the Mac's zone; nil with none, or when the
  /// listing's active account is another (a switch made elsewhere). With no listing, it shows.
  /// The listing names an account as shown, the switch by its stored name: both are read as
  /// stored (`ClaudeAccounts.stored`).
  nonisolated static func text(
    _ last: AccountSwitch?, listedActive: String?, timeZone: TimeZone = .current
  ) -> String? {
    let stored = MacsModel.ClaudeAccounts.stored
    guard let last, listedActive.map({ stored($0) == stored(last.name) }) ?? true else { return nil }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = timeZone
    formatter.dateFormat = "HH:mm"
    let lead = "Switched to \(MacsModel.ClaudeAccounts.shown(last.name)) at \(formatter.string(from: last.at))"
    return last.line.isEmpty ? lead : "\(lead): \(last.line)"
  }

  /// The line from the app's runner, through the Providers controls; nil before launch.
  @MainActor static func text(_ controls: ProviderControls?) -> String? {
    guard let controls else { return nil }
    return text(controls.lastSwitch(), listedActive: controls.listedAccounts()?.active)
  }
}

/// The widest account's names column on the Providers pane, so the window words line up.
struct AccountNamesWidth: PreferenceKey {
  static let defaultValue: CGFloat? = nil
  static func reduce(value: inout CGFloat?, nextValue: () -> CGFloat?) {
    guard let next = nextValue() else { return }
    value = max(value ?? 0, next)
  }
}

/// The Providers pane's sections, in order (fx-agents-arch's
/// `docs/2026-11-30-macroscope-providers-screen-design.md`, "The layout"): the choices first
/// (the accounts, then the default provider), then the two that show only sometimes.
enum ProvidersPaneSection: CaseIterable, Hashable, Sendable {
  case claudeCode
  case defaultProvider
  case extra
  case emergency

  var title: String {
    switch self {
    case .claudeCode: "Claude Code accounts"
    case .defaultProvider: "Global default provider"
    case .extra: "Extra usage and balance"
    case .emergency: "Emergency"
    }
  }
}

/// Which of the Providers pane's sections show: the accounts and the default provider always;
/// Extra usage when the gauge's Extra row shows, Emergency when a provider is named.
enum ProvidersPaneSections {
  static func shown(extra: Bool, emergency: Bool) -> [ProvidersPaneSection] {
    ProvidersPaneSection.allCases.filter { section in
      switch section {
      case .claudeCode, .defaultProvider: true
      case .extra: extra
      case .emergency: emergency
      }
    }
  }
}

/// The Providers pane in the detail column (item 092509, fx-agents-arch
/// `docs/2026-11-29-providers-item-design.md`; its layout from
/// `docs/2026-11-30-macroscope-providers-screen-design.md`, macs-a): the app's
/// `ColumnHeader`, then a scrolling body at most `maxWidth` wide, its sections
/// (`ProvidersPaneSections`) each a `QuietSection`: the Claude Code accounts as radio rows,
/// the default provider of new agents as a radio list (`DefaultProviderList`), the active
/// account's extra usage and balance, and this macrospace's emergency provider. Redrawn each minute, so the ages and
/// the resets stay true; the default provider's choices are read afresh when the pane opens,
/// each minute, and after a set.
///
/// The Claude Code section is also what the Claude Account menu showed (tour finding 46):
/// each account's email from the harness's listing, accounts with no figures yet, and Add
/// Account…; the listing is read afresh when the pane appears. The account runner is
/// observable, so a switch's spinner and greyed rows follow it, whichever pane started the
/// switch (macs-c of the providers-screen design); the Provider menu's owner isn't, so
/// `DefaultProviderList` keeps its own busy flag around a set's `await`.
///
/// No window of its own (macs-19): everything it reads and does (the usage, the accounts,
/// the providers, emergency mode) is the model's, the same in every window.
struct ProvidersPaneView: View {
  @Environment(AppModel.self) private var model
  @State private var choices = ProviderChoices()
  /// The widest account's name and email, so every account's window words start in one column.
  @State private var namesWidth: CGFloat?

  static let addHelp = "Sign in to another Claude Code account, under a name you choose"
  static let noAccounts = "No accounts' figures yet"
  /// The radio mark's column, and the gaps between the row's columns.
  static let markWidth: CGFloat = 16
  static let columnSpacing: CGFloat = 10
  /// The gauge's lines at the Pacer pane's width, so the bars stay slim.
  static var usageWidth: CGFloat { PacerPaneContent<EmptyView>.usageWidth }
  /// The body's width at most, the Pacer pane's, so it reads in a wide window.
  static var maxWidth: CGFloat { PacerPaneContent<EmptyView>.maxWidth }

  var body: some View {
    TimelineView(.everyMinute) { context in
      let sections = ProvidersPaneSections.shown(
        extra: extraRow(now: context.date).state != .hidden, emergency: model.emergencyStatus.shows)
      VStack(spacing: 0) {
        header(model.providersRow(now: context.date))
        Divider()
        ScrollView {
          VStack(alignment: .leading, spacing: QuietSectionLook.sectionSpacing) {
            ForEach(Array(sections.enumerated()), id: \.element) { index, section in
              QuietSection(title: section.title, isFirst: index == 0) {
                content(section, now: context.date)
              }
            }
          }
          .frame(maxWidth: Self.maxWidth, alignment: .leading)
          .padding(20)
          .frame(maxWidth: .infinity, alignment: .leading)
          .textSelection(.enabled)
        }
      }
      .onChange(of: context.date) { _, _ in choices = model.providerChoices() }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(ColumnsBackground.swiftUI)
    .accessibilityIdentifier("providers-pane")
    .onAppear { choices = model.providerChoices() }
    .task { await model.providerControls()?.refreshAccounts() }
  }

  /// The app's column header, as the Pacer pane's: the row's symbol and title, then its
  /// words in the sidebar row's style (secondary, orange for a warning, red for an error);
  /// no actions, close or pop-out.
  private func header(_ row: ProvidersRow) -> some View {
    ColumnHeader(symbol: SidebarSymbols.providers) {
      HStack(spacing: 6) {
        ColumnHeaderTitle(title: ProvidersRow.title)
        if !row.detail.isEmpty {
          Text("\u{00B7}").foregroundStyle(.secondary)
          Text(row.detail)
            .foregroundStyle(FavouritesColumnView.style(row))
            .lineLimit(1)
            .truncationMode(.tail)
        }
      }
    } actions: {
      EmptyView()
    }
  }

  @ViewBuilder
  private func content(_ section: ProvidersPaneSection, now: Date) -> some View {
    switch section {
    case .claudeCode: claudeCode(now: now)
    case .defaultProvider: defaultProvider
    case .extra: ExtraUsageView(row: extraRow(now: now)).frame(maxWidth: Self.usageWidth, alignment: .leading)
    case .emergency: emergency
    }
  }

  // MARK: Claude Code

  @ViewBuilder
  private func claudeCode(now: Date) -> some View {
    let controls = model.providerControls()
    let accounts = model.providerAccounts(now: now, listed: controls?.listedAccounts())
    let canSwitch = controls?.canSwitchAccount() == true
    let busy = controls?.isSwitching() == true
    let switchingTo = controls?.switchingTo()
    VStack(alignment: .leading, spacing: 10) {
      if accounts.isEmpty {
        if let limits = model.providerFallbackLimits {
          UsageGaugeView(usage: model.usage)
            .gauge(UsageGauge(limits, now: now), limits: limits, now: now)
            .frame(maxWidth: Self.usageWidth, alignment: .leading)
        } else {
          // Being read, or couldn't be listed, says so; else there are no figures yet.
          Text(controls?.listingNote() ?? Self.noAccounts).foregroundStyle(.secondary)
        }
      }
      ForEach(accounts, id: \.name) { account in
        accountRow(
          account,
          choice: AccountChoice(
            name: account.name, isActive: account.isActive, canSwitch: canSwitch, switchingTo: switchingTo),
          enabled: canSwitch && !busy, controls: controls)
      }
      if !accounts.isEmpty, !canSwitch {
        Text(ProviderMenuOwner.needsNewerHarness).font(.caption).foregroundStyle(.secondary)
      }
      if let line = AccountSwitchLine.text(controls) {
        AccountSwitchLine(text: line).padding(.leading, Self.markWidth + Self.columnSpacing)
      }
      addAccount(controls, canSwitch: canSwitch, busy: busy)
    }
    .onPreferenceChange(AccountNamesWidth.self) { width in
      MainActor.assumeIsolated { namesWidth = width }
    }
  }

  /// Add Account…, as the Claude Account menu had it, at the foot of the section under the
  /// names: off while a switch or sign-in runs.
  private func addAccount(_ controls: ProviderControls?, canSwitch: Bool, busy: Bool) -> some View {
    Button(ClaudeAccountRunner.addTitle) { controls?.addAccount() }
      .buttonStyle(.bordered)
      .controlSize(.small)
      .disabled(!canSwitch || busy)
      .help(canSwitch ? Self.addHelp : ProviderMenuOwner.needsNewerHarness)
      .accessibilityIdentifier("add-claude-account")
      .padding(.leading, Self.markWidth + Self.columnSpacing)
  }

  /// One account as a radio row, as the Pacer pane's Accounts rows: the mark (a spinner while
  /// a switch makes it active), the name with the email and the figures' age under it, then
  /// each window's words and the note. A click on an inactive row makes it the account every
  /// agent uses; the mark moves when the runner has read the listing again.
  private func accountRow(
    _ account: ProviderAccountRow, choice: AccountChoice, enabled: Bool, controls: ProviderControls?
  ) -> some View {
    Button {
      guard choice.picks, enabled else { return }
      Task { await controls?.switchAccount(account.name) }
    } label: {
      HStack(alignment: .top, spacing: Self.columnSpacing) {
        accountMark(choice)
        VStack(alignment: .leading, spacing: 2) {
          Text(MacsModel.ClaudeAccounts.shown(account.name)).fontWeight(.medium)
          if let email = account.email { Text(email).foregroundStyle(.secondary) }
          if let age = account.age { Text(age).font(.caption).foregroundStyle(.tertiary) }
        }
        .fixedSize()
        .background(
          GeometryReader { proxy in Color.clear.preference(key: AccountNamesWidth.self, value: proxy.size.width) })
        .frame(width: namesWidth, alignment: .leading)
        VStack(alignment: .leading, spacing: 2) {
          ForEach(Array(account.windows.enumerated()), id: \.offset) { _, window in
            // Broken only at spaces, never inside a time (104322).
            Text("\(window.label) \(AccountWords.shown(window.words))")
              .monospacedDigit()
              .foregroundStyle(window.isLimited ? AnyShapeStyle(Color.orange) : AnyShapeStyle(.secondary))
          }
          if let note = account.note {
            Text(note).font(.caption).foregroundStyle(.secondary)
          }
        }
        Spacer(minLength: 0)
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .textSelection(.disabled)
    .disabled(!enabled)
    .help(choice.help(account.name))
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(MacsModel.ClaudeAccounts.shown(account.name))
    .accessibilityValue(AccountChoice.accessibilityValue(windows: account.windows, note: account.note))
    .accessibilityAddTraits(choice == .active ? [.isButton, .isSelected] : .isButton)
    .accessibilityIdentifier("provider-account:" + account.name)
  }

  /// The radio mark: ticked in the tint when active, an empty circle otherwise, a small
  /// spinner while a switch makes the account active.
  @ViewBuilder
  private func accountMark(_ choice: AccountChoice) -> some View {
    Group {
      if choice == .switching {
        ProgressView().controlSize(.mini)
      } else {
        Image(systemName: choice == .active ? "checkmark.circle.fill" : "circle")
          .foregroundStyle(choice == .active ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
      }
    }
    .frame(width: Self.markWidth)
  }

  // MARK: Extra usage, emergency, default provider

  /// Under the active account only: the spends carry no account name.
  private func extraRow(now: Date) -> ExtraUsageRow {
    UsageGaugeView.extraRow(model.usage, source: MicaUsageLimits.claudeSubscription, now: now)
  }

  /// This macrospace's: the providers named, the agents switched, the two for-all switches,
  /// and "Claude has quota again".
  private var emergency: some View {
    EmergencyFooterView(
      accounts: model.usage.claudeAccounts, status: model.emergencyStatus,
      canSend: model.canSwitchEmergency, send: model.setEmergencyForAll, listsAccounts: false)
  }

  /// The Provider menu's choices as a radio list (`DefaultProviderList`), read again after a set.
  private var defaultProvider: some View {
    let controls = model.providerControls()
    return VStack(alignment: .leading, spacing: 6) {
      DefaultProviderList(
        choices: choices, canSet: controls?.canSetDefault() == true,
        isSettingElsewhere: controls?.isSettingDefault() == true
      ) { action in
        switch action {
        case .set(let name): await controls?.setDefault(name, .global, model)
        case .unset: await controls?.setDefault(nil, .global, model)
        }
        choices = model.providerChoices()
      }
      if let caption = Self.macrospaceCaption(choices) {
        Text(caption).font(.caption).foregroundStyle(.secondary)
          .accessibilityIdentifier("macrospace-default-caption")
      }
    }
  }

  /// Under the global list, while this window's macrospace sets a default of its own: which
  /// one, and where to change it (item 150511). Nil while it follows the global one.
  static func macrospaceCaption(_ choices: ProviderChoices) -> String? {
    guard let name = choices.macrospaceName else { return nil }
    return "This macrospace uses \(ProviderDisplayName.titled(name)) (\(DefaultProviderRow.path))"
  }
}
