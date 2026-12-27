import MacsModel
import MacsSharedCore
import MicroProtocol
import SwiftUI

/// The Pacer pane in the detail column: everything the pacer knows, in scopekit's words and
/// sections (Windows, Slots, Reserve, Accounts), with the policies as a segmented control; redrawn each
/// minute, so the ages and the time left stay true. Before a `pacing` event, or under an
/// older harness, scopekit's `emptyText` instead. The subscription's usage bars sit in the
/// Windows table's Used column (the pacer pane design's macs-C); under the table, Extra usage
/// and the balance, the other accounts (unless the Accounts section lists them), the
/// emergency line with its menu, and "Claude has quota again". With no Windows table, the
/// whole usage gauge (fl-macs-4) under a Usage heading instead. The layout is
/// `PacerPaneContent`'s.
struct PacerPaneView: View {
  @Environment(AppModel.self) private var model
  @Environment(MacroWindow.self) private var window: MacroWindow?

  var body: some View {
    TimelineView(.everyMinute) { context in
      let pane = model.pacerPane(now: context.date)
      let limits = Self.subscriptionLimits(model.usage)
      let subscription = limits.map { UsageGauge($0, now: context.date) }
      PacerPaneContent(
        pane: pane,
        held: model.pacerHeldSessions.map { session in
          PacerHeldAgent(title: session.title) { [model, window] in
            model.within(window) { model.select(session.id) }
          }
        },
        change: model.changePacing,
        pacingEvents: model.usage.pacingEvents,
        gauge: subscription?.lines ?? [],
        switchAccount: Self.accountSwitch(model),
        switchLine: AccountSwitchLine.text(model.providerControls())
      ) { part in
        switch part {
        case .whole:
          UsageGaugeView(usage: model.usage)
        case .underTable:
          if let waiting = Self.underTablePlaceholder(model.usage) {
            UsageGaugeView(usage: model.usage).placeholderText(waiting)
          }
          if let overage = subscription?.overage {
            Text(overage)
              .font(.caption2)
              .foregroundStyle(UsageGaugeView.colour(.warning))
              .lineLimit(2)
              .truncationMode(.tail)
          }
          if let limits {
            ExtraUsageView(row: UsageGaugeView.extraRow(model.usage, source: limits.source, now: context.date))
          }
          ForEach(Self.otherLimits(model.usage), id: \.source) { other in
            UsageGaugeView(usage: model.usage)
              .gauge(UsageGauge(other, now: context.date), limits: other, now: context.date)
            ExtraUsageView(row: UsageGaugeView.extraRow(model.usage, source: other.source, now: context.date))
          }
        }
        EmergencyFooterView(
          accounts: model.usage.claudeAccounts, status: model.emergencyStatus,
          canSend: model.canSwitchEmergency, send: model.setEmergencyForAll,
          listsAccounts: !pane.sections.contains(.accounts))
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(ColumnsBackground.swiftUI)
    .accessibilityIdentifier("pacer-pane")
  }

  /// The figures of the windows the pacer reads (the subscription's), for the Windows
  /// table's bars; nil until a session reports them.
  static func subscriptionLimits(_ usage: UsageState) -> MicaUsageLimits? {
    usage.shownLimits.first { $0.source == MicaUsageLimits.claudeSubscription }
  }

  /// Under the Windows table, whose bars are then empty: the active Claude account's
  /// placeholder (`No figures yet for anthropic2`, 152921) while it has no figures yet.
  @MainActor static func underTablePlaceholder(_ usage: UsageState) -> String? {
    subscriptionLimits(usage) == nil ? UsageGaugeView.claudePlaceholder(usage) : nil
  }

  /// The figures of every other source, whose gauges still show under the Windows table
  /// (grey out, don't hide), as the whole gauge draws them.
  static func otherLimits(_ usage: UsageState) -> [MicaUsageLimits] {
    usage.shownLimits.filter { $0.source != MicaUsageLimits.claudeSubscription }
  }
}

/// Which of the usage lines the Pacer pane asks its caller for.
enum PacerUsagePart: Equatable, Sendable {
  /// No Windows table: the whole gauge, under a Usage heading.
  case whole
  /// Under the Windows table, which holds the subscription's bars: its overage line, Extra
  /// usage and the balance; any other source's gauge; and the emergency line.
  case underTable
}

/// An agent held for pace, in the Pacer pane's Slots section: its name, as a link to its row.
struct PacerHeldAgent {
  var title: String
  var select: @MainActor () -> Void
}

/// One row of the Pacer pane's Slots or Reserve grid: scopekit's label and value, or the
/// held row (`PacerPaneContent.heldTitle`), whose value is drawn as links.
struct PacerGridRow: Equatable {
  var label: String
  var value: String
  var isHeld = false
}

/// One line of the Pacer pane's Accounts grid (macs-45), with the Slots grid's spacing: an
/// account's own line (its mark, name and age), then a line per window (its label in the
/// label column, scopekit's words in the value column), then its note. An account's `name`
/// is the stored one, which a switch carries; `shown` is the wire's (`anthropic1` for
/// `default`), which the line draws.
enum PacerAccountLine: Equatable {
  case account(name: String, shown: String, isActive: Bool, age: String?)
  case window(label: String, words: String, isLimited: Bool)
  case note(String)
}

/// The Pacer pane's policies (the pacer pane design, macs-B): one segmented control over the
/// menu's policies, the Override menu right of it (a submenu per policy, its lengths as items,
/// a checkmark on the one standing), and Back to Policy while an override stands. Under an
/// override the policy's segment stays selected, as the menu marks it. In a narrow column the
/// picker keeps its full titles, and Override and Back move to a line under it.
///
/// The picker binds to a local `shown`, not to `change`: a `Binding`'s closures are `@Sendable`,
/// and `change` is main-actor. A new `shown` is sent only when it differs from the menu's
/// (`change(to:from:)`). Each `pacing` event (`events` counts them) sets `shown` back to the
/// policy in force, so a refused change snaps back once the next event comes, even when the
/// menu is unchanged.
struct PacerPolicyBar: View {
  let menu: PaceMenu
  var events = 0
  var change: @MainActor (PacingChange) -> Void
  @State private var shown: PaceChoice?

  init(menu: PaceMenu, events: Int = 0, change: @escaping @MainActor (PacingChange) -> Void) {
    self.menu = menu
    self.events = events
    self.change = change
    _shown = State(initialValue: Self.current(menu))
  }

  /// The picker's accessibility label.
  static var pickerTitle: String { "Policy" }

  /// The policy the menu marks current; nil when none is (no `pacing` event yet).
  static func current(_ menu: PaceMenu) -> PaceChoice? {
    menu.policies.first { $0.isCurrent }.flatMap { choice($0) }
  }

  /// The change a picked policy sends: nil when nothing is picked, or it is already the policy.
  static func change(to shown: PaceChoice?, from menu: PaceMenu) -> PacingChange? {
    guard let shown, shown != current(menu) else { return nil }
    return .policy(shown)
  }

  /// A policy item's choice, its segment's tag.
  static func choice(_ item: PaceMenu.Item) -> PaceChoice? {
    if case .policy(let choice) = item.change { return choice }
    return nil
  }

  /// The segments in one line with Override and Back; else Override and Back under them;
  /// in a column too narrow for the segments (the detail's least width), a pop-up menu.
  var body: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 12) {
        picker
        extras
      }
      VStack(alignment: .leading, spacing: 8) {
        picker
        HStack(spacing: 12) { extras }
      }
      VStack(alignment: .leading, spacing: 8) {
        menuPicker
        HStack(spacing: 12) { extras }
      }
    }
    .onChange(of: shown) { _, picked in
      if let sent = Self.change(to: picked, from: menu) { change(sent) }
    }
    .onChange(of: menu) { _, next in
      shown = Self.current(next)
    }
    .onChange(of: events) { _, _ in
      shown = Self.current(menu)
    }
  }

  private var picker: some View {
    Picker(Self.pickerTitle, selection: $shown) {
      ForEach(Array(menu.policies.enumerated()), id: \.offset) { _, item in
        Text(item.title).tag(Self.choice(item))
      }
    }
    .pickerStyle(.segmented)
    .labelsHidden()
    .fixedSize()
  }

  /// The same choices as a pop-up menu, for a narrow column.
  private var menuPicker: some View {
    Picker(Self.pickerTitle, selection: $shown) {
      ForEach(Array(menu.policies.enumerated()), id: \.offset) { _, item in
        Text(item.title).tag(Self.choice(item))
      }
    }
    .pickerStyle(.menu)
    .labelsHidden()
    .fixedSize()
  }

  /// Override, then Back to Policy while an override stands.
  @ViewBuilder private var extras: some View {
    Menu(PaceMenu.overrideTitle) {
      PaceMenuItems.overrides(menu, change: change)
    }
    .menuStyle(.borderlessButton)
    .fixedSize()
    if let back = menu.back {
      Button(back.title) { change(back.change) }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }
  }
}

/// The Pacer pane's layout (fx-agents-arch's `docs/2026-11-30-macroscope-pacer-pane-design.md`,
/// macs-A, A2 and B): the app's column header (the gauge symbol, "Pacer", the state), fixed over a
/// body that scrolls. The body: the headline as one plain line (orange when stopped), the notes
/// under it, the policies as a segmented control with Override and Back (`PacerPolicyBar`),
/// then each part as a `QuietSection`: scopekit's sections in `order(_:)`. Slots (with "Held
/// for pace" last) and Reserve are label-value grids; Windows is a full-width table with a
/// header row, each window's usage bar in its Used cell, the limiting window marked, and the
/// caller's `.underTable` lines under it (macs-C); Accounts is a grid of its own with the
/// Slots grid's spacing (`accountGrid`): each account's mark, name and age, then its windows
/// as label and words. At most `maxWidth` wide, so it reads in a wide window. With no
/// Windows table (`usageStandsAlone`), the caller's `.whole` gauge under a Usage heading
/// first instead; with nothing to show, the empty text in a `ContentUnavailableView` too. It
/// takes a fixed pane, so `OutsidePacerPaneSnapshotTests` can draw it without an `AppModel`.
struct PacerPaneContent<Usage: View>: View {
  let pane: PacerPane
  var held: [PacerHeldAgent] = []
  var change: @MainActor (PacingChange) -> Void = { _ in }
  /// How many `pacing` events have come; each one resets the policy picker.
  var pacingEvents = 0
  /// The gauge's window lines, for the Windows table's bars.
  var gauge: [UsageGauge.Line] = []
  /// Makes the named account the active one, from its mark in the Accounts section (macs-6,
  /// finding 63); nil while the harness can't switch.
  var switchAccount: (@MainActor (String) -> Void)? = nil
  /// The last switch's line (`AccountSwitchLine`), drawn under the accounts, as on the
  /// Providers pane (macs-d of the providers-screen design); nil with none.
  var switchLine: String? = nil
  @ViewBuilder var usage: (PacerUsagePart) -> Usage

  static var usageTitle: String { "Usage" }
  /// The gauge's lines keep column 0's old width, so the bars stay slim.
  static var usageWidth: CGFloat { 320 }
  static var maxWidth: CGFloat { 640 }
  /// The space around the sections, on every side.
  static var padding: CGFloat { 20 }
  /// The Windows table's column titles, in order.
  static var windowColumns: [String] { ["Window", "Used", "Target", "Projected", "Resets", "Slots", "Why"] }
  /// The Used cell's bar is never narrower than this.
  static var barMinWidth: CGFloat { 60 }

  /// A window's figures after Used, on a line of their own when the table doesn't fit:
  /// each column's title before its figure (`Target 90% · Projected 87% · …`).
  static func figuresLine(_ row: PacerPane.WindowRow) -> String {
    zip(windowColumns[2...5], [row.target, row.projected, row.resets, row.slots])
      .map { "\($0) \($1)" }
      .joined(separator: " \u{00B7} ")
  }

  /// The Windows table's column titles: Why only when some window has a reason.
  static func windowColumns(showsWhy: Bool) -> [String] {
    showsWhy ? windowColumns : windowColumns.filter { $0 != "Why" }
  }

  /// The Why column shows only when some window's reason isn't a dash.
  static func showsWhy(_ rows: [PacerPane.WindowRow]) -> Bool {
    rows.contains { $0.reason != PacerPane.none }
  }

  /// With no Windows table to hold the bars, the whole gauge stands alone under Usage.
  static func usageStandsAlone(_ pane: PacerPane) -> Bool { pane.windowRows.isEmpty }

  /// The gauge's line for a window: the same readable label, as both come from
  /// `UsageGauge.label`.
  static func gaugeLine(_ row: PacerPane.WindowRow, in gauge: [UsageGauge.Line]) -> UsageGauge.Line? {
    gauge.first { $0.label == row.label }
  }

  /// The Used cell's figure: the window's share, or a dash (with an empty bar) when the gauge
  /// has no line for it.
  static func usedText(_ row: PacerPane.WindowRow, line: UsageGauge.Line?) -> String {
    line == nil ? PacerPane.none : row.used
  }
  static var limitingSymbol: String { "exclamationmark.circle" }
  /// The Slots row of the agents held for pace, last in its grid.
  static var heldTitle: String { "Held for pace" }

  /// The sections in the pane's order (decision 4): Windows first, as it holds the usage,
  /// then Slots, Reserve and Accounts; only those scopekit shows.
  static func order(_ sections: [PacerPane.Section]) -> [PacerPane.Section] {
    let ranked: [PacerPane.Section] = [.windows, .slots, .reserve, .accounts]
    return ranked.filter { sections.contains($0) }
  }

  /// The Slots grid's rows: scopekit's, then "Held for pace" when an agent is held, its value
  /// the agents' names (drawn as links to their rows).
  static func slotGrid(_ pane: PacerPane) -> [PacerGridRow] {
    var rows = grid(pane.slotRows)
    if !pane.heldAgents.isEmpty {
      rows.append(PacerGridRow(label: heldTitle, value: pane.heldAgents.joined(separator: ", "), isHeld: true))
    }
    return rows
  }

  /// scopekit's label-value rows, for a grid.
  static func grid(_ rows: [PacerPane.Row]) -> [PacerGridRow] {
    rows.map { PacerGridRow(label: $0.label, value: $0.value) }
  }

  /// The space between a grid's columns, and between its lines: Slots, Reserve and Accounts
  /// share them.
  static var gridColumnSpacing: CGFloat { 12 }
  static var gridLineSpacing: CGFloat { 4 }
  /// The extra space above each account after the first.
  static var accountSpacing: CGFloat { 8 }
  /// The Accounts grid's mark column, as wide as the Providers pane's marks.
  static var markWidth: CGFloat { ProvidersPaneView.markWidth }
  /// The switch line starts under the names, past the mark column and its gap, as on the
  /// Providers pane.
  static var switchLineIndent: CGFloat { markWidth + gridColumnSpacing }

  /// The Accounts grid's lines: for each account, its own line, a line per window, then its
  /// note.
  static func accountGrid(_ rows: [PacerPane.AccountRow]) -> [PacerAccountLine] {
    rows.flatMap { account -> [PacerAccountLine] in
      [.account(name: account.name, shown: account.shown, isActive: account.isActive, age: account.age)]
        + account.windows.map { .window(label: $0.label, words: $0.words, isLimited: $0.isLimited) }
        + (account.note.map { [.note($0)] } ?? [])
    }
  }

  var body: some View {
    VStack(spacing: 0) {
      ColumnHeader(symbol: PacerSidebarRow.symbol) {
        HStack(spacing: 6) {
          ColumnHeaderTitle(title: PacerPane.title)
          Text("\u{00B7}").foregroundStyle(.secondary)
          Text(pane.rowDetail)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.tail)
        }
      } actions: {
        EmptyView()
      }
      Divider()
      ScrollView {
        VStack(alignment: .leading, spacing: QuietSectionLook.sectionSpacing) {
          if let empty = pane.emptyText {
            ContentUnavailableView(
              PacerPane.title, systemImage: PacerSidebarRow.symbol, description: Text(empty))
          } else {
            headline
          }
          PacerPolicyBar(menu: pane.menu, events: pacingEvents, change: change)
            .disabled(!pane.menuEnabled)
          let standsAlone = Self.usageStandsAlone(pane)
          if standsAlone { usageSection }
          ForEach(Array(Self.order(pane.sections).enumerated()), id: \.element) { index, section in
            QuietSection(title: section.title, isFirst: index == 0 && !standsAlone) { sectionView(section) }
          }
        }
        .frame(maxWidth: Self.maxWidth, alignment: .leading)
        .padding(Self.padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
      }
    }
  }

  /// The notes under the headline, in order: the latest account switch (item 213420,
  /// fx-agents-arch's `docs/2026-12-02-pacer-switches-accounts-design.md`), the policy that
  /// gave way, the override. Each is scopekit's words.
  static func notes(_ pane: PacerPane) -> [String] {
    [pane.switchNote, pane.giveWayNote, pane.overrideNote].compactMap { $0 }
  }

  /// The headline as one plain line, orange when stopped, with the notes under it.
  private var headline: some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(pane.headline ?? pane.rowText)
        .font(.body)
        .foregroundStyle(pane.isStopped ? AnyShapeStyle(Color.orange) : AnyShapeStyle(.primary))
        .fixedSize(horizontal: false, vertical: true)
      ForEach(Self.notes(pane), id: \.self) { note in
        Text(note).font(.callout).foregroundStyle(.secondary)
      }
    }
  }

  /// With no Windows table, the gauge's lines, as column 0's foot had them before the status
  /// strip; the first section, so no divider over it.
  private var usageSection: some View {
    QuietSection(title: Self.usageTitle, isFirst: true) {
      VStack(alignment: .leading, spacing: 4) { usage(.whole) }
        .frame(maxWidth: Self.usageWidth, alignment: .leading)
    }
    .accessibilityIdentifier("pacer-usage")
  }

  @ViewBuilder
  private func sectionView(_ section: PacerPane.Section) -> some View {
    switch section {
    case .slots:
      rows(Self.slotGrid(pane))
    case .windows:
      VStack(alignment: .leading, spacing: 8) {
        ViewThatFits(in: .horizontal) {
          windowsTable
          windowsList
        }
        VStack(alignment: .leading, spacing: 4) { usage(.underTable) }
          .frame(maxWidth: Self.usageWidth, alignment: .leading)
      }
    case .reserve:
      rows(Self.grid(pane.reserveRows))
    case .accounts:
      VStack(alignment: .leading, spacing: 8) {
        accountsGrid
        if let switchLine {
          AccountSwitchLine(text: switchLine).padding(.leading, Self.switchLineIndent)
        }
      }
    }
  }

  /// Labels right-aligned in their column, in secondary; values left-aligned and monospaced
  /// in theirs. The held row's value is the agents' names as links to their rows.
  private func rows(_ rows: [PacerGridRow]) -> some View {
    Grid(
      alignment: .leadingFirstTextBaseline, horizontalSpacing: Self.gridColumnSpacing,
      verticalSpacing: Self.gridLineSpacing
    ) {
      ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
        GridRow {
          Text(row.label)
            .foregroundStyle(.secondary)
            .gridColumnAlignment(.trailing)
          if row.isHeld && !held.isEmpty {
            heldLinks
          } else {
            Text(row.value).monospaced()
          }
        }
      }
    }
  }

  /// The agents held for pace, each a link to its row.
  private var heldLinks: some View {
    VStack(alignment: .leading, spacing: 2) {
      ForEach(Array(held.enumerated()), id: \.offset) { _, agent in
        Button(agent.title) { agent.select() }
          .buttonStyle(.link)
      }
    }
  }

  /// One row per window under a header row, filling the body's width: the Used cell's bar
  /// takes the slack, the other figures right-aligned in tabular digits; the limiting window
  /// semibold with a mark before it; the reason in secondary, its column only when some
  /// window has one.
  private var windowsTable: some View {
    let showsWhy = Self.showsWhy(pane.windowRows)
    return Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 6) {
      GridRow {
        ForEach(Array(Self.windowColumns(showsWhy: showsWhy).enumerated()), id: \.offset) { index, title in
          Text(title)
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
            .gridColumnAlignment(Self.isFigure(index) ? .trailing : .leading)
        }
      }
      Divider().gridCellUnsizedAxes(.horizontal)
      ForEach(Array(pane.windowRows.enumerated()), id: \.offset) { _, row in
        GridRow {
          windowName(row)
          usedCell(row)
          ForEach(Array([row.target, row.projected, row.resets, row.slots].enumerated()), id: \.offset) {
            _, figure in
            Text(figure)
              .monospacedDigit()
              .fontWeight(row.isLimiting ? .semibold : .regular)
          }
          if showsWhy {
            Text(row.reason).foregroundStyle(.secondary)
          }
        }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  /// The Windows table in a column too narrow for it (the detail's least width): per window,
  /// its name and Used cell on a line, then its figures (`figuresLine`) and its reason under
  /// them, in secondary.
  private var windowsList: some View {
    VStack(alignment: .leading, spacing: 8) {
      ForEach(Array(pane.windowRows.enumerated()), id: \.offset) { _, row in
        VStack(alignment: .leading, spacing: 2) {
          HStack(alignment: .firstTextBaseline, spacing: 8) {
            windowName(row)
            usedCell(row)
          }
          Text(Self.figuresLine(row))
            .font(.callout)
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
          if row.reason != PacerPane.none {
            Text(row.reason).font(.callout).foregroundStyle(.secondary)
          }
        }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  /// A window's name, with the limiting mark before it; semibold when it limits.
  private func windowName(_ row: PacerPane.WindowRow) -> some View {
    HStack(spacing: 4) {
      if row.isLimiting {
        Image(systemName: Self.limitingSymbol)
          .foregroundStyle(.orange)
          .help("This window sets the slots now")
          .accessibilityLabel("Limiting: this window sets the slots now")
      }
      Text(row.label)
    }
    .fontWeight(row.isLimiting ? .semibold : .regular)
  }

  /// The window's bar, with its time-gone mark, as the gauge draws it, then its share; an
  /// empty bar and a dash when the gauge has no line for it.
  private func usedCell(_ row: PacerPane.WindowRow) -> some View {
    let line = Self.gaugeLine(row, in: gauge)
    return HStack(alignment: .firstTextBaseline, spacing: 8) {
      UsageBar(
        share: Double(line?.percent ?? 0) / 100, fill: UsageGaugeView.fill(line?.level ?? .normal),
        timeGone: line?.timeGone)
        .frame(minWidth: Self.barMinWidth, maxWidth: .infinity)
        // The bar's middle a little above the share's baseline, near its letters' middle.
        .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
      Text(Self.usedText(row, line: line))
        .monospacedDigit()
        .fontWeight(row.isLimiting ? .semibold : .regular)
    }
    .help(line.map(UsageGaugeView.fullWithTime) ?? row.used)
  }

  /// The figure columns after Used (Target to Slots), right-aligned; Used's bar takes the
  /// slack, so it is leading.
  private static func isFigure(_ column: Int) -> Bool { (2...5).contains(column) }

  /// A label and a value column, with the Slots grid's spacing, after a narrow one for the
  /// mark: each account's line (the mark, then the name and the figures' age across the
  /// label and value columns), each window's label right-aligned in secondary and its words
  /// monospaced (orange when limited), then the note in the value column. The labels keep
  /// their width and the words take the rest of the row, so at the column's least width a
  /// time still fits on a line (104322).
  var accountsGrid: some View {
    Grid(
      alignment: .leadingFirstTextBaseline, horizontalSpacing: Self.gridColumnSpacing,
      verticalSpacing: Self.gridLineSpacing
    ) {
      ForEach(Array(Self.accountGrid(pane.accountRows).enumerated()), id: \.offset) { index, line in
        accountLine(line, isFirst: index == 0)
      }
    }
  }

  @ViewBuilder private func accountLine(_ line: PacerAccountLine, isFirst: Bool) -> some View {
    switch line {
    case .account(let name, let shown, let isActive, let age):
      // The space above goes on the cells: a modifier on the GridRow would make it one cell.
      GridRow {
        accountMark(name, shown: shown, isActive: isActive)
          .frame(width: Self.markWidth)
          .padding(.top, isFirst ? 0 : Self.accountSpacing)
        HStack(alignment: .firstTextBaseline, spacing: 6) {
          Text(shown).fontWeight(.medium)
          if let age { Text(age).font(.caption).foregroundStyle(.tertiary) }
        }
        .padding(.top, isFirst ? 0 : Self.accountSpacing)
        .gridCellColumns(2)
      }
    case .window(let label, let words, let isLimited):
      GridRow {
        Self.emptyCell(width: Self.markWidth)
        Text(label)
          .foregroundStyle(.secondary)
          .fixedSize()
          .gridColumnAlignment(.trailing)
        AccountWordsCell(words: words, isLimited: isLimited)
      }
    case .note(let note):
      GridRow {
        Self.emptyCell(width: Self.markWidth)
        Self.emptyCell(width: 0)
        Text(note).font(.caption).foregroundStyle(.secondary)
      }
    }
  }

  /// An empty cell of a fixed width. An unsized one (`gridCellUnsizedAxes`) made the Grid
  /// leave most of its room unused, so the words cell got 47 of 260 pt (104322).
  private static func emptyCell(width: CGFloat) -> some View {
    Color.clear.frame(width: width, height: 0)
  }
}

extension PacerPaneContent {
  /// An account's radio mark: ticked for the active one; for another, a button that makes
  /// it the active one, when the harness can switch. `name` is the stored name, `shown` the
  /// one its words use.
  @ViewBuilder fileprivate func accountMark(_ name: String, shown: String, isActive: Bool) -> some View {
    let image = Image(systemName: isActive ? "checkmark.circle.fill" : "circle")
      .foregroundStyle(isActive ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
    if isActive {
      image.help(Self.markHelp(shown, isActive: true, canSwitch: true))
    } else {
      Button {
        switchAccount?(name)
      } label: {
        image.contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .disabled(!Self.canPick(isActive: false, canSwitch: switchAccount != nil))
      .help(Self.markHelp(shown, isActive: false, canSwitch: switchAccount != nil))
      .accessibilityLabel("Use \(shown)")
      .accessibilityIdentifier("pacer-use-account:" + name)
    }
  }

  /// Whether an account's mark switches to it: not the active one, and only while the
  /// harness can switch.
  static func canPick(isActive: Bool, canSwitch: Bool) -> Bool {
    !isActive && canSwitch
  }

  /// The mark's tooltip, naming the account by its shown name (the wire's `shown`).
  static func markHelp(_ name: String, isActive: Bool, canSwitch: Bool) -> String {
    if isActive { return "\(name) is the active Claude Code account" }
    return canSwitch
      ? "Make \(name) the Claude Code account every agent uses"
      : ProviderMenuOwner.needsNewerHarness
  }
}

extension PacerPaneView {
  /// The Accounts section's switch: the harness's, run as a task; nil while the harness can't
  /// switch. A click while a switch is running does nothing.
  @MainActor static func accountSwitch(_ model: AppModel) -> (@MainActor (String) -> Void)? {
    guard let controls = model.providerControls(), controls.canSwitchAccount() else { return nil }
    return { name in
      guard !controls.isSwitching() else { return }
      Task { await controls.switchAccount(name) }
    }
  }
}

extension PacerPaneContent {
  /// One set of usage lines for every part, for the tests that draw the pane; in an
  /// extension, so the memberwise init stays.
  init(
    pane: PacerPane, held: [PacerHeldAgent] = [],
    change: @escaping @MainActor (PacingChange) -> Void = { _ in }, gauge: [UsageGauge.Line] = [],
    @ViewBuilder usage: @escaping () -> Usage
  ) {
    self.init(
      pane: pane, held: held, change: change, pacingEvents: 0, gauge: gauge, usage: { _ in usage() })
  }
}
