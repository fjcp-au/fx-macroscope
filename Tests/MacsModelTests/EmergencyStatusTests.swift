import Foundation
import MacroHarness
import MicroProtocol
import Testing

@testable import MacsModel

/// The emergency provider in a window (em-macs-1, fx-agents-arch
/// `docs/2026-11-28-accounts-and-limits-design.md`): each agent's item, the window's count
/// and line, the other accounts' lines, and the account resets the Mac tells once.
struct EmergencyStatusTests {
  static let now = Date(timeIntervalSince1970: 1_796_072_400)

  /// A `claude-accounts` line: `work` active and free, `spare` limited on its 5-hour window
  /// until `spareReset`, and the providers named.
  static func accounts(
    spareReset: Int = 1_796_076_000, workStatus: String = "allowed", providers: [String] = ["fireworks"]
  ) -> MicroProtocol.ClaudeAccounts {
    let named = providers.map { "\"\($0)\"" }.joined(separator: ",")
    let line = """
      {"type": "claude-accounts", "accounts": [\
      {"name": "work", "active": true, "usage": {"source": "claude-subscription", "observed_at": 1796072400, \
      "status": "\(workStatus)", "windows": [{"name": "five_hour", "utilization": 0.24, \
      "resets_at": 1796083200, "status": "\(workStatus)"}]}}, \
      {"name": "spare", "usage": {"source": "claude-subscription", "observed_at": 1796072000, \
      "status": "rejected", "limiting_window": "five_hour", "windows": [{"name": "five_hour", \
      "utilization": 1.0, "resets_at": \(spareReset), "status": "rejected"}]}}], \
      "emergency_providers": [\(named)]}
      """
    return MicroProtocol.ClaudeAccounts(line: line)!
  }

  // MARK: One agent

  @Test func agentOffersOnlyWhatItCanDo() {
    #expect(AgentEmergency().offer == nil)
    #expect(AgentEmergency(provider: "").offer == nil)
    #expect(AgentEmergency(provider: "fireworks").offer == true)
    #expect(AgentEmergency(on: true, provider: "fireworks").offer == false)
    #expect(AgentEmergency(on: true).offer == false)
  }

  // MARK: The window

  @Test func countsEachAgentOnce() {
    let on = AgentEmergency(on: true, provider: "fireworks")
    let status = EmergencyStatus.make(
      accounts: Self.accounts(),
      agents: [("a|1", on), ("a|1", on), ("a|2", on), ("b|1", AgentEmergency(provider: "fireworks"))])
    #expect(status.switched == 2)
    #expect(status.count == "2 on fireworks")
    #expect(status.line == "2 on fireworks")
    #expect(status.offersOn && status.offersOff && status.shows)
  }

  @Test func greyLineWhileNoneIsSwitched() {
    let status = EmergencyStatus.make(accounts: Self.accounts(), agents: [])
    #expect(status.count == nil)
    #expect(status.line == "Emergency: fireworks")
    #expect(status.offersOn && !status.offersOff)
  }

  @Test func nothingWithoutAProvider() {
    let status = EmergencyStatus.make(accounts: Self.accounts(providers: []), agents: [])
    #expect(!status.shows)
    #expect(status.line == nil)
  }

  /// Before a `claude-accounts` line, the agents' own providers stand in.
  @Test func agentsNameTheProviderBeforeTheAccountsLine() {
    let status = EmergencyStatus.make(
      accounts: nil, agents: [("a|1", AgentEmergency(provider: "fireworks"))])
    #expect(status.providers == ["fireworks"])
  }

  /// Once the line has come, it alone names them (an agent's stale provider doesn't add one).
  @Test func theAccountsLineNamesTheProviders() {
    let status = EmergencyStatus.make(
      accounts: Self.accounts(providers: []), agents: [("a|1", AgentEmergency(provider: "fireworks"))])
    #expect(status.providers.isEmpty)
  }

  @Test func addressIsCodeAndStamp() {
    #expect(EmergencyStatus.address(code: "macs", stamp: "2026-11-07-212940+1100") == "macs/2026-11-07-212940+1100")
    #expect(EmergencyStatus.address(code: nil, stamp: "s") == nil)
    #expect(EmergencyStatus.address(code: "", stamp: "s") == nil)
    #expect(EmergencyStatus.address(code: "macs", stamp: nil) == nil)
  }

  // MARK: Accounts

  @Test func claudeHasQuotaOnlyWhenTheActiveAccountIsFree() {
    #expect(EmergencyStatus.claudeHasQuota(Self.accounts(), now: Self.now))
    #expect(!EmergencyStatus.claudeHasQuota(Self.accounts(workStatus: "rejected"), now: Self.now))
    #expect(!EmergencyStatus.claudeHasQuota(nil, now: Self.now))
  }

  @Test func oneLinePerOtherAccount() {
    let lines = EmergencyStatus.accountLines(
      Self.accounts(), now: Self.now, timeZone: TimeZone(identifier: "Asia/Singapore")!)
    #expect(lines.map(\.name) == ["spare"])
    #expect(lines.first?.limited == true)
    #expect(lines.first?.text.hasPrefix("spare: ") == true)
  }

  @Test func theDefaultAccountsLineReadsAnthropic1() {
    let line = #"{"type": "claude-accounts", "accounts": [{"name": "work", "active": true}, {"name": "default"}]}"#
    let lines = EmergencyStatus.accountLines(MicroProtocol.ClaudeAccounts(line: line), now: Self.now)
    #expect(lines.map(\.name) == ["default"], "the stored name")
    #expect(lines.first?.text == "anthropic1: no figures yet")
  }

  // MARK: Resets

  @Test func aResetIsToldOnceAndNotAtTheFirstLook() {
    var watch = AccountResetWatch()
    // Limited, its reset still to come: primes the watch and tells nothing.
    #expect(watch.resets(in: Self.accounts(), now: Self.now).isEmpty)
    // The reset has passed: told once.
    let later = Self.now.addingTimeInterval(7200)
    let due = watch.resets(in: Self.accounts(), now: later)
    #expect(due.map(\.account) == ["spare"])
    #expect(due.first?.title == "spare has reset")
    #expect(watch.resets(in: Self.accounts(), now: later).isEmpty)
  }

  @Test func aResetOfTheDefaultAccountNamesItAnthropic1() {
    let reset = AccountReset(account: "default", window: "five_hour", resetsAt: Self.now)
    #expect(reset.title == "anthropic1 has reset")
    #expect(reset.key.hasPrefix("default|"), "the key keeps the stored name")
  }

  @Test func aResetPassedAtLaunchIsNotTold() {
    var watch = AccountResetWatch()
    let later = Self.now.addingTimeInterval(7200)
    #expect(watch.resets(in: Self.accounts(), now: later).isEmpty)
    #expect(watch.resets(in: Self.accounts(), now: later).isEmpty)
    // A new limit on the same window, reset later, is a new reset.
    let next = Self.accounts(spareReset: 1_796_090_000)
    #expect(watch.resets(in: next, now: Date(timeIntervalSince1970: 1_796_090_100)).count == 1)
  }
}
