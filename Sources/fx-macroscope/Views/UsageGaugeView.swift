import MacsSharedCore
import MacsSharedSwiftUI
import MicroProtocol
import SwiftUI
import MacsModel

/// The account's usage limits, quietly, in the Pacer's pane (since fl-macs-4; the foot of
/// the sidebar before it, where the status strip now has the bars; v1.37.0, fx-agents-arch
/// backlog 20261111052139-claude-usage-display): one line per window, its share used as a
/// thin bar, a percentage and the reset time (local time), tinted orange nearing the cap
/// and red at it; each window in full, and when the figures were seen, in the tooltip.
/// Until a session reports figures (an API-key provider never does), a greyed-out
/// placeholder in their place, not nothing (the human's "grey out, don't hide", arch's
/// `docs/ui-principles.md`, 12 Nov). Redrawn each minute, so a window whose reset has
/// passed says so. Under the windows, the Extra usage row and the balance line (macs-10,
/// fx-agents-arch `docs/2026-11-27-credit-balance-design.md`), drawn from scopekit's
/// `ExtraUsageRow`. The pacing is not here: since macs-5 it has a row and pane of its own
/// (`PacerViews.swift` for the row, `PacerPaneView.swift` for the pane), so the bars carry no
/// pace target and there is no Pace line.
struct UsageGaugeView: View {
  let usage: UsageState

  var body: some View {
    if usage.shownLimits.isEmpty {
      placeholderText(Self.placeholder(usage))
    } else {
      TimelineView(.everyMinute) { context in
        VStack(alignment: .leading, spacing: 2) {
          // The active Claude account has none yet (152921): its line above the others.
          if let waiting = Self.claudePlaceholder(usage) { placeholderText(waiting) }
          ForEach(usage.shownLimits, id: \.source) { limits in
            gauge(UsageGauge(limits, now: context.date), limits: limits, now: context.date)
            ExtraUsageView(row: Self.extraRow(usage, source: limits.source, now: context.date))
          }
        }
      }
    }
  }

  /// The greyed words that stand in for figures; the Pacer pane draws the Claude account's
  /// under its Windows table with it.
  func placeholderText(_ text: String) -> some View {
    Text(text)
      .font(.caption2)
      .foregroundStyle(.tertiary)
      .lineLimit(2)
      .help(Self.placeholderHelp(providerReports: usage.providerReportsUsage))
  }

  /// One source's window lines; the Providers pane draws an older harness's figures with it.
  func gauge(_ gauge: UsageGauge, limits: MicaUsageLimits, now: Date) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      ForEach(Array(gauge.lines.enumerated()), id: \.offset) { _, line in
        HStack(spacing: 6) {
          Text(line.label)
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(width: 52, alignment: .leading)
          UsageBar(
            share: Double(line.percent ?? 0) / 100, fill: Self.fill(line.level),
            timeGone: line.timeGone)
          Text(line.percent.map { "\($0)%" } ?? "–")
            .monospacedDigit()
            .frame(width: 30, alignment: .trailing)
          Text(Self.rowTime(line))
            .monospacedDigit()
            .lineLimit(1)
            .frame(minWidth: 62, alignment: .trailing)
        }
        .foregroundStyle(line.level == .normal ? AnyShapeStyle(.secondary) : AnyShapeStyle(Self.colour(line.level)))
      }
      if let overage = gauge.overage {
        Text(overage).foregroundStyle(Self.colour(.warning))
          .lineLimit(2)
          .truncationMode(.tail)
      }
    }
    .font(.caption2)
    .help(Self.help(gauge, limits: limits, now: now))
  }

  /// The Extra usage row for the windows of `source`: the spend of the account that gauge
  /// shows (`UsageState.shownSpend`, item 001153), hidden when the provider in use reports no
  /// figures, and hidden too until a harness or session sends spend for it (arch, 27 Nov: an
  /// older harness shows nothing new, rather than `ExtraUsageRow`'s grey `Extra usage —`).
  static func extraRow(_ usage: UsageState, source: String, now: Date) -> ExtraUsageRow {
    let spend = usage.shownSpend(source: source)
    return ExtraUsageRow.make(
      spend: spend, providerReportsFigures: spend == nil ? false : usage.providerReportsUsage,
      now: now)
  }

  /// The row's last column: the reset time, or once it has passed (the figures predate it,
  /// the window is free) "Free since 16:30" instead of a stale reset time (v1.116.0), from
  /// scopekit's `resetPassedTime`, never the text of `resets`.
  static func rowTime(_ line: UsageGauge.Line) -> String {
    if let time = line.resetTime { return time }
    if let passed = line.resetPassedTime { return "Free since " + passed }
    return ""
  }

  /// What stands in for the gauge until a session reports figures.
  static let placeholder = "No usage figures yet"
  static let placeholderHelp =
    "Claude's usage limits show here once an agent on the claude core reports them; an API-key provider never does"

  /// The placeholder with no figures to show: the provider's own word when it reports none,
  /// else the active Claude account's (`No figures yet for anthropic2`, 152921), else today's.
  @MainActor static func placeholder(_ usage: UsageState) -> String {
    claudePlaceholder(usage) ?? placeholder(providerReports: usage.providerReportsUsage)
  }

  /// The active Claude account's placeholder (`No figures yet for anthropic2`, 152921), unless
  /// the provider in use reports no figures (an API key), whose own word stands instead: one
  /// rule for the gauge, the status strip and the Pacer pane.
  @MainActor static func claudePlaceholder(_ usage: UsageState) -> String? {
    usage.providerReportsUsage == false ? nil : usage.claudePlaceholder
  }

  /// The placeholder for what the provider in use says (`provider-changed`'s
  /// `usage_limits`, fx-microprotocol 1.109.0): none from it, or, when it doesn't say, today's.
  static func placeholder(providerReports: Bool?) -> String {
    providerReports == false ? "No usage figures from this provider" : placeholder
  }

  static func placeholderHelp(providerReports: Bool?) -> String {
    providerReports == false
      ? "The provider in use reports no usage limits (an API key has none to show)" : placeholderHelp
  }

  /// The tooltip: each window in full, and when the figures were seen.
  static func help(_ gauge: UsageGauge, limits: MicaUsageLimits, now: Date) -> String {
    let lines = gauge.lines.map(Self.fullWithTime) + [gauge.overage].compactMap { $0 }
    let seen = "As of \(UsageGauge.time(limits.observedAt, now: now))"
    let title = limits.source == MicaUsageLimits.claudeSubscription ? "Claude usage" : limits.source
    return ([title] + lines + [seen]).joined(separator: "\n")
  }

  /// A window in full, and how much of its time has gone (v1.122.0): `5-hour 24% · Resets
  /// 16:30 · 40% of the time gone`.
  static func fullWithTime(_ line: UsageGauge.Line) -> String {
    guard let gone = line.timeGone else { return line.full }
    return "\(line.full) · \(Int((gone * 100).rounded()))% of the time gone"
  }

  /// The used part of a line's bar: the standard blue (item 040516), or the level's colour.
  /// `colour(level)` stays grey at normal: it also colours the line's text.
  static func fill(_ level: UsageGauge.Level) -> Color {
    level == .normal ? .standardBlue : colour(level)
  }

  static func colour(_ level: UsageGauge.Level) -> Color {
    switch level {
    case .normal: .secondary
    case .warning: .orange
    case .error: .red
    }
  }
}

/// The Extra usage row: its label and bar (when there is a cap), its words ("left" under the
/// cap, never a balance), then the balance line, or `Balance —` greyed and linked to
/// claude.ai's Settings › Usage, where the balance is. Nothing for a provider without figures.
struct ExtraUsageView: View {
  let row: ExtraUsageRow

  var body: some View {
    if row.state != .hidden {
      VStack(alignment: .leading, spacing: 2) {
        HStack(spacing: 6) {
          Text("Extra")
            .frame(width: 52, alignment: .leading)
          if let bar = row.bar {
            UsageBar(share: bar, fill: Self.fill(row.cue))
          } else {
            Spacer(minLength: 0)
          }
        }
        Text(row.text)
          .lineLimit(2)
          .truncationMode(.tail)
          .help(row.failureHelp ?? row.text)
        if let balance = row.balance {
          if let link = balance.link {
            Link(destination: link) { Text(balance.text) }
              .foregroundStyle(Self.style(balance.cue))
              .help(balance.help ?? "")
          } else {
            Text(balance.text).foregroundStyle(Self.style(balance.cue))
          }
        }
      }
      .font(.caption2)
      .foregroundStyle(Self.style(row.cue))
    }
  }

  /// The text's tint for a cue: unknown, off and stale are greyed, never orange.
  static func style(_ cue: ExtraUsageRow.Cue) -> AnyShapeStyle {
    switch cue {
    case .normal: AnyShapeStyle(.secondary)
    case .orange: AnyShapeStyle(Color.orange)
    case .red: AnyShapeStyle(Color.red)
    case .grey: AnyShapeStyle(.tertiary)
    }
  }

  /// The bar's used part, as the windows' bars draw theirs.
  static func fill(_ cue: ExtraUsageRow.Cue) -> Color {
    switch cue {
    case .normal: .standardBlue
    case .orange: .orange
    case .red: .red
    case .grey: Color.primary.opacity(UsageBar.trackOpacity * 2)
    }
  }
}

/// One window's share as a thin bar, drawn here rather than as a linear `ProgressView`
/// (v1.92.1, the human): AppKit draws that bar's track lighter than a `.secondary` tint, so on
/// the app's dark background the used part came out darker than the rest, the reverse of
/// the iPhone's. A faint track of the text colour, and the used part in `fill` (the standard
/// blue at normal, since item 040516), instead.
struct UsageBar: View {
  let share: Double
  let fill: Color
  /// How far through the window's time we are, 0 to 1: a thin line at that fraction, to
  /// compare with `share`. Nil: no line.
  var timeGone: Double?

  static let height: CGFloat = 4
  static let trackOpacity = 0.15
  static let markWidth: CGFloat = 1.5
  static let markOpacity = 0.75

  var body: some View {
    Capsule()
      .fill(Color.primary.opacity(Self.trackOpacity))
      .overlay(alignment: .leading) {
        GeometryReader { proxy in
          Capsule()
            .fill(fill)
            .frame(width: proxy.size.width * min(max(share, 0), 1))
        }
      }
      .overlay {
        if let gone = timeGone {
          GeometryReader { proxy in
            Rectangle()
              .fill(Color.white.opacity(Self.markOpacity))
              .frame(width: Self.markWidth, height: proxy.size.height)
              .offset(x: min(max(proxy.size.width * gone - Self.markWidth / 2, 0), proxy.size.width - Self.markWidth))
          }
        }
      }
      .frame(height: Self.height)
      .accessibilityElement()
      .accessibilityValue(Self.accessibilityValue(share: share))
  }

  static func accessibilityValue(share: Double) -> String {
    "\(Int((share * 100).rounded())) percent"
  }
}
