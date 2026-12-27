import Foundation
import MacsSharedCore
import MacsTestSupport
import MicroProtocol
import Testing

@testable import fx_macroscope
import MacsModel
@testable import MacsTerminal

/// The account-wide usage gauge (v1.37.0): a `usage-limits` frame from any session reaches
/// the one board the windows share, and the newest figures (by `observed_at`) win.
@MainActor
struct UsageLimitsBoardTests {
  let base = Date(timeIntervalSince1970: 1_794_402_300)

  private func limits(at seconds: TimeInterval, five: Double) -> MicaUsageLimits {
    MicaUsageLimits(
      source: MicaUsageLimits.claudeSubscription, observedAt: base + seconds,
      windows: [.init(name: "five_hour", utilization: five, resetsAt: base + 3600)])
  }

  @Test func theProtocolPaneHandsTheFiguresOn() {
    let pane = ProtocolPane(activityInterval: 3600)
    var events: [SessionEvent] = []
    pane.onEvent = { events.append($0) }
    pane.transcript.started()
    let report = limits(at: 0, five: 0.24)
    pane.receive(.message(.usageLimits(report)))
    #expect(events.contains { if case .usageLimits(report) = $0 { true } else { false } })
  }

  @Test func theNewestFiguresWinWhicheverSessionSendsThem() {
    let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    let id = UUID()
    model.handle(.usageLimits(limits(at: 60, five: 0.30)), from: id)
    model.handle(.usageLimits(limits(at: 0, five: 0.10)), from: UUID())
    #expect(model.usage.board.newest.map(\.windows.first?.utilization) == [0.30])
    model.handle(.usageLimits(limits(at: 120, five: 0.40)), from: id)
    #expect(model.usage.board.newest.map(\.windows.first?.utilization) == [0.40])
  }

  @Test func everyWindowSharesTheOneBoard() {
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    let first = manager.makeModel()
    let second = manager.makeModel()
    #expect(first.usage === second.usage)
    first.handle(.usageLimits(limits(at: 0, five: 0.5)), from: UUID())
    #expect(second.usage.board.newest.count == 1)
  }

  @Test func theTooltipSpellsOutEachWindow() {
    let report = limits(at: 0, five: 0.24)
    let help = UsageGaugeView.help(UsageGauge(report, now: base), limits: report, now: base)
    #expect(help.contains("5-hour 24% · Resets"))
    #expect(help.hasPrefix("Claude usage"))
  }

  @Test func aProviderThatReportsNoUsageSaysSo() {
    #expect(UsageGaugeView.placeholder(providerReports: false) == "No usage figures from this provider")
    #expect(UsageGaugeView.placeholder(providerReports: true) == UsageGaugeView.placeholder)
    #expect(UsageGaugeView.placeholder(providerReports: nil) == UsageGaugeView.placeholder)
  }

  @Test func theTooltipSaysHowMuchOfTheTimeHasGone() {
    let line = UsageGauge.Line(label: "5-hour", percent: 24, resets: "Resets 16:30", level: .normal, timeGone: 0.4)
    #expect(UsageGaugeView.fullWithTime(line) == "5-hour 24% · Resets 16:30 · 40% of the time gone")
    var bare = line
    bare.timeGone = nil
    #expect(UsageGaugeView.fullWithTime(bare) == bare.full)
  }

  @Test func theRowTimeReadsTheResetFieldsNotTheText() {
    let coming = UsageGauge.Line(
      label: "5-hour", percent: 24, resets: "Resets 16:30", resetTime: "16:30", level: .normal)
    #expect(UsageGaugeView.rowTime(coming) == "16:30")
    let passed = UsageGauge.Line(
      label: "5-hour", percent: nil, resets: "Reset since 16:30", level: .normal,
      resetPassedTime: "16:30")
    #expect(UsageGaugeView.rowTime(passed) == "Free since 16:30")
    let unknown = UsageGauge.Line(label: "5-hour", percent: nil, resets: nil, level: .normal)
    #expect(UsageGaugeView.rowTime(unknown) == "")
  }

  // MARK: Extra usage (macs-10)

  typealias FakeConnection = WindowHarnessTests.FakeConnection
  private final class Made { var value: [FakeConnection] = [] }

  private func spend(at seconds: TimeInterval, usedCents: Int) -> UsageSpend {
    UsageSpend(
      source: MicaUsageLimits.claudeSubscription, fetchedAt: base + seconds, enabled: true,
      used: Money(amountMinor: usedCents, currency: "USD", exponent: 2), capped: true,
      limit: Money(amountMinor: 5000, currency: "USD", exponent: 2), severity: "normal")
  }

  @Test func theProtocolPaneHandsTheSpendOn() {
    let pane = ProtocolPane(activityInterval: 3600)
    var events: [SessionEvent] = []
    pane.onEvent = { events.append($0) }
    pane.transcript.started()
    let report = spend(at: 0, usedCents: 541)
    pane.receive(.message(.usageSpend(report)))
    #expect(events.contains { if case .usageSpend(report) = $0 { true } else { false } })
  }

  @Test func theNewestSpendWinsWhicheverSessionSendsIt() {
    let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    model.handle(.usageSpend(spend(at: 60, usedCents: 700)), from: UUID())
    model.handle(.usageSpend(spend(at: 0, usedCents: 100)), from: UUID())
    #expect(model.usage.spend.newest.map(\.used?.amountMinor) == [700])
  }

  @Test func theHarnesssOwnSpendReachesTheBoard() async throws {
    let scratch = try ScratchDir()
    let root = scratch.url.appendingPathComponent("ms").standardizedFileURL
    try scratch.dir("ms/a")
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.validate = { .success($0) }
    let model = manager.makeModel()
    let made = Made()
    model.makeHarness = { root in
      WindowHarness(root: root) { _, deliver in
        let connection = FakeConnection(deliver: deliver)
        made.value.append(connection)
        return connection
      }
    }
    model.openTestMacrospace(root.path, microspaces: [root.appendingPathComponent("a").path])
    try #require(model.windowHarness).start()
    let c = try #require(made.value.last)
    c.feed(
      #"{"type":"hello","protocol":1,"version":"3.9.0","kinds":["agent"],"root":"\#(root.path)","client":1}"#
    )
    c.feed(
      #"{"type":"usage-spend","source":"claude-subscription","fetched_at":1794402300,"enabled":true,"used":{"amount_minor":541,"currency":"USD","exponent":2}}"#
    )
    for _ in 0..<3 {
      await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
    }
    #expect(model.usage.spend.newest.map(\.used?.amountMinor) == [541])
  }

  @Test func theExtraRowFollowsTheProviderAndTheFigures() {
    let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    let source = MicaUsageLimits.claudeSubscription
    #expect(
      UsageGaugeView.extraRow(model.usage, source: source, now: base).state == .hidden,
      "no usage-spend yet (an older harness): nothing new")
    model.handle(.usageSpend(spend(at: 0, usedCents: 541)), from: UUID())
    let row = UsageGaugeView.extraRow(model.usage, source: source, now: base)
    #expect(row.state == .capped)
    #expect(row.text.contains("US$5.41"))
    #expect(row.bar != nil)
    model.usage.providerReportsUsage = false
    #expect(UsageGaugeView.extraRow(model.usage, source: source, now: base).state == .hidden,
      "a provider without account figures")
  }

  /// Each account's Extra usage sits under its own gauge (item 001153): from the
  /// `claude-accounts` line's spend, never another account's `usage-spend` on the board.
  @Test func eachAccountsSpendShowsUnderItsOwnGauge() {
    let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    let source = MicaUsageLimits.claudeSubscription
    // A session on `default` sent the board its spend; `anthropic2` is the active account.
    model.handle(.usageSpend(spend(at: 0, usedCents: 541)), from: UUID())
    func accounts(active: String, anthropic2Spend: Bool = true) -> MicroProtocol.ClaudeAccounts {
      MicroProtocol.ClaudeAccounts(accounts: [
        .init(
          name: "default", active: active == "default", usage: limits(at: 0, five: 0.1),
          spend: spend(at: 0, usedCents: 541)),
        .init(
          name: "anthropic2", active: active == "anthropic2", usage: limits(at: 0, five: 0.2),
          spend: anthropic2Spend ? spend(at: 0, usedCents: 1234) : nil),
      ])
    }
    func shown() -> String { UsageGaugeView.extraRow(model.usage, source: source, now: base).text }

    model.usage.claudeAccounts = accounts(active: "anthropic2")
    #expect(shown().contains("US$12.34"), "the active account's own spend")
    #expect(!shown().contains("US$5.41"))
    model.usage.claudeAccounts = accounts(active: "default")
    #expect(shown().contains("US$5.41"))
    #expect(model.usage.shownSpend(source: source)?.used?.amountMinor == 541)

    model.usage.claudeAccounts = accounts(active: "anthropic2", anthropic2Spend: false)
    #expect(
      UsageGaugeView.extraRow(model.usage, source: source, now: base).state == .hidden,
      "the line has spend, but none for the active account: never another's")

    model.usage.claudeAccounts = MicroProtocol.ClaudeAccounts(accounts: [
      .init(name: "default", active: true, usage: limits(at: 0, five: 0.1))
    ])
    #expect(shown().contains("US$5.41"), "an older harness's line has no spend: the board's")
  }
}
