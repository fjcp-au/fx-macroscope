import Foundation
import MacsSharedCore
import MicroProtocol
import Testing

@testable import fx_macroscope
import MacsModel

/// The gauge after an account switch (152921, fx-agents-arch's
/// `docs/2026-12-02-pacer-switches-accounts-design.md`): once a `claude-accounts` line has
/// come, the Claude gauge is the active account's figures, or none, with a placeholder naming
/// the account. Never the usage board's newest, which after a switch are the old account's.
@MainActor
struct ActiveAccountGaugeTests {
  let now = Date(timeIntervalSince1970: 1_800_000_000)

  /// `default`'s figures at the cap, on the board from before the switch.
  private var rejected: MicaUsageLimits {
    MicaUsageLimits(
      source: MicaUsageLimits.claudeSubscription, observedAt: now.addingTimeInterval(-120),
      status: "rejected", limitingWindow: "seven_day",
      windows: [
        .init(name: "seven_day", utilization: 1.0, resetsAt: now.addingTimeInterval(86_400), status: "rejected")
      ])
  }

  /// After the switch: `anthropic2` active, with no figures yet.
  private let switched =
    #"{"type":"claude-accounts","accounts":[{"name":"default"},{"name":"anthropic2","active":true}]}"#

  /// The pacer's event while `default` was at its cap.
  private var stopped: Pacing {
    let resets = Int(now.timeIntervalSince1970) + 86_400
    let json = """
      {"policy":"finish","speed":"stopped","slots":0,"in_use":0,"reason":"window",\
      "limiting_window":"seven_day","windows":[{"name":"seven_day","target":0.9,"projected":1.0,\
      "resets_at":\(resets),"slots":0}],"observed_at":\(Int(now.timeIntervalSince1970))}
      """
    let object = try? JSONSerialization.jsonObject(with: Data(json.utf8))
    return Pacing(object: object as? [String: Any] ?? [:])
  }

  /// A window whose board holds `default`'s rejected figures, then the line after a switch
  /// (none from an older harness).
  private func model(accountsLine: Bool = true) -> AppModel {
    let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    model.usage.board.keep(rejected)
    if accountsLine { model.usage.keep(claudeAccountsLine: switched) }
    return model
  }

  @Test func theGaugeDropsTheOldAccountsFigures() {
    let usage = model().usage
    #expect(!usage.shownLimits.contains { $0.source == MicaUsageLimits.claudeSubscription })
  }

  @Test func theStripSaysTheNewAccountHasNoFiguresYet() {
    let strip = model().statusStrip(now: now)
    #expect(strip.bars.isEmpty)
    #expect(strip.placeholder == "No figures yet for anthropic2")
  }

  @Test func thePacerPaneHasNoFiguresForTheNewAccount() {
    let usage = model().usage
    usage.keep(pacing: stopped) { _ in }
    let pane = usage.pacerPane(held: [], now: now)
    #expect(pane == PacerPane(stopped, limits: nil, accounts: usage.claudeAccounts, now: now))
    #expect(PacerPaneView.underTablePlaceholder(usage) == "No figures yet for anthropic2", "under the Windows table")
  }

  @Test func theProvidersRowHasNoFiguresForTheNewAccount() {
    let model = model()
    let row = model.providersRow(now: now)
    #expect(row == ProvidersRow(accounts: model.usage.claudeAccounts, usage: nil, now: now))
  }

  @Test func theGaugesPlaceholderNamesTheNewAccount() {
    let usage = model().usage
    #expect(usage.claudePlaceholder == "No figures yet for anthropic2")
    #expect(UsageGaugeView.placeholder(usage) == "No figures yet for anthropic2")
    usage.providerReportsUsage = false
    #expect(UsageGaugeView.placeholder(usage) == UsageGaugeView.placeholder(providerReports: false), "an API key")
    #expect(UsageGaugeView.claudePlaceholder(usage) == nil, "nor above another source's gauge")
    #expect(PacerPaneView.underTablePlaceholder(usage) == nil, "nor under the Windows table")
    #expect(UsageState.noFiguresYet(for: "default") == "No figures yet for anthropic1", "the base account's shown name")
  }

  @Test func theNewAccountsFiguresShowOnceTheyCome() {
    let usage = model().usage
    let t = Int(now.timeIntervalSince1970)
    usage.keep(
      claudeAccountsLine: #"{"type":"claude-accounts","accounts":[{"name":"default"},"#
        + #"{"name":"anthropic2","active":true,"usage":{"source":"claude-subscription","observed_at":\#(t),"#
        + #""windows":[{"name":"five_hour","utilization":0.1,"resets_at":\#(t + 3600)}]}}]}"#)
    #expect(usage.claudePlaceholder == nil)
    #expect(PacerPaneView.underTablePlaceholder(usage) == nil)
    #expect(usage.shownLimits.map { $0.windows.map(\.name) } == [["five_hour"]], "the new account's, not the board's")
  }

  @Test func anOlderHarnessStillShowsTheBoard() {
    let model = model(accountsLine: false)
    #expect(model.usage.shownLimits == [rejected])
    #expect(model.statusStrip(now: now).bars.map(\.percent) == [100])
    #expect(model.providersRow(now: now) == ProvidersRow(accounts: nil, usage: rejected, now: now))
  }
}
