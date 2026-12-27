import Foundation
// Only the figures' type: MicroProtocol has a ClaudeAccounts of its own, which would hide
// MacsModel's here.
import MacsSharedCore
import struct MicroProtocol.MicaUsageLimits
import Testing

@testable import MacsModel

/// The Claude Account menu's accounts (macs-1 of the claude-accounts design), from
/// `fx-microharness --claude-accounts --json`: names, emails, the active one, and the last
/// 5-hour and weekly figures, and when they reset; the flag probe, the name check and the
/// commands.
@Suite struct ClaudeAccountsTests {
  /// As miha 3.29.0 writes it, with a second account added.
  static let listing = """
    {
      "active": "work",
      "accounts": [
        {"name": "default", "dir": "/Users/me/.claude", "email": null, "active": false,
         "usage": [{"source": "claude-subscription", "observed_at": 1795831764,
                    "status": "allowed_warning", "resets_at": 1796349600,
                    "limiting_window": "seven_day",
                    "windows": [{"name": "seven_day", "utilization": 0.28,
                                 "resets_at": 1796349600, "status": "allowed"}],
                    "account": "default"}]},
        {"name": "work", "dir": "/Users/me/.claude-work", "email": "user@work.example",
         "active": true,
         "usage": [{"source": "claude-subscription", "observed_at": 1795831000,
                    "windows": [{"name": "five_hour", "utilization": 0.24, "resets_at": 1795840000},
                                {"name": "seven_day", "utilization": 0.91, "resets_at": 1796349600},
                                {"name": "seven_day_opus", "utilization": 0.5, "resets_at": 1796349600}]}]},
        {"dir": "/nameless"}
      ]
    }
    """

  /// Sat 28 Nov 13:13 in Sydney.
  static let now = Date(timeIntervalSince1970: 1_795_832_000)
  static let sydney = TimeZone(identifier: "Australia/Sydney")!

  @Test func theListingGivesEachNamedAccountAndTheActiveOne() throws {
    let accounts = try #require(ClaudeAccounts.parse(Self.listing))
    #expect(accounts.active == "work")
    #expect(accounts.accounts.map(\.name) == ["default", "work"], "the nameless one skipped")
    #expect(accounts.accounts.map(\.isActive) == [false, true])
    #expect(accounts.accounts[0].email == nil)
    #expect(accounts.accounts[1].email == "user@work.example")
  }

  @Test func theFiguresAreTheFiveHourAndWeeklyInScopekitsWords() throws {
    let accounts = try #require(ClaudeAccounts.parse(Self.listing))
    #expect(accounts.accounts[0].figures(now: Self.now) == "Weekly 28%")
    #expect(accounts.accounts[1].figures(now: Self.now) == "5-hour 24% · Weekly 91%", "no Weekly Opus")
    #expect(
      accounts.accounts[1].subtitle(now: Self.now, timeZone: Self.sydney)
        == "user@work.example · 5-hour 24% · Weekly 91%\nWeekly resets Fri 13:00 SYD · next 5-hour 15:26 SYD")
  }

  @Test func theResetsAreTheFullestWindowsThenTheNext() throws {
    let accounts = try #require(ClaudeAccounts.parse(Self.listing))
    #expect(
      accounts.accounts[1].resets(now: Self.now, timeZone: Self.sydney)
        == "Weekly resets Fri 13:00 SYD · next 5-hour 15:26 SYD", "no limiting window: the fullest, Weekly 91%")
    #expect(
      accounts.accounts[0].resets(now: Self.now, timeZone: Self.sydney) == "Weekly resets Fri 13:00 SYD",
      "one window: it alone")
  }

  @Test func theLimitingWindowIsTheMostConstrainingEvenWhenNotTheFullest() {
    let limits = MicaUsageLimits(
      source: MicaUsageLimits.claudeSubscription, observedAt: Self.now, limitingWindow: "five_hour",
      windows: [
        .init(name: "five_hour", utilization: 0.6, resetsAt: Date(timeIntervalSince1970: 1_795_840_000)),
        .init(name: "seven_day", utilization: 0.9, resetsAt: Date(timeIntervalSince1970: 1_796_349_600)),
      ])
    let account = ClaudeAccounts.Account(name: "a", usage: [limits])
    #expect(
      account.resets(now: Self.now, timeZone: Self.sydney) == "5-hour resets 15:26 SYD",
      "worst and soonest are the same window: said once")
  }

  /// Fri 27 Nov 23:13 in São Paulo (UTC−3) at `now`: the 5-hour reset falls after midnight,
  /// on Saturday; the weekly one 5.99 days ahead, on a Thursday where Sydney has Friday.
  @Test func theResetsFollowTheZoneAcrossMidnight() throws {
    let accounts = try #require(ClaudeAccounts.parse(Self.listing))
    let saoPaulo = try #require(TimeZone(identifier: "America/Sao_Paulo"))
    #expect(
      accounts.accounts[1].resets(now: Self.now, timeZone: saoPaulo)
        == "Weekly resets Thu 23:00 SAO · next 5-hour Sat 01:26 SAO")
  }

  @Test func resetsThatHavePassedAreLeftOut() throws {
    let accounts = try #require(ClaudeAccounts.parse(Self.listing))
    let later = Date(timeIntervalSince1970: 1_795_850_000)
    #expect(
      accounts.accounts[1].resets(now: later, timeZone: Self.sydney) == "Weekly resets Fri 13:00 SYD",
      "the 5-hour has reset")
    let afterAll = Date(timeIntervalSince1970: 1_796_400_000)
    #expect(accounts.accounts[1].resets(now: afterAll) == nil)
    #expect(ClaudeAccounts.Account(name: "spare").resets() == nil)
  }

  @Test func aWindowPastItsResetIsLeftOut() throws {
    let accounts = try #require(ClaudeAccounts.parse(Self.listing))
    let later = Date(timeIntervalSince1970: 1_795_850_000)
    #expect(accounts.accounts[1].figures(now: later) == "Weekly 91%")
  }

  @Test func noFiguresAndNoEmailIsNoSubtitle() {
    let account = ClaudeAccounts.Account(name: "spare")
    #expect(account.figures() == nil)
    #expect(account.subtitle() == nil)
  }

  @Test func activeFallsBackToTheTopLevelName() throws {
    let accounts = try #require(
      ClaudeAccounts.parse(#"{"active": "b", "accounts": [{"name": "a"}, {"name": "b"}]}"#))
    #expect(accounts.accounts.map(\.isActive) == [false, true])
  }

  @Test func theShellsNoiseAroundTheObjectIsLeftOut() throws {
    let output = "Welcome to zsh {sort of}\n{\n  \"active\": \"a\",\n  \"accounts\": [{\"name\": \"a\"}]\n}\nwarning: {x} something"
    let accounts = try #require(ClaudeAccounts.parse(output))
    #expect(accounts.accounts.map(\.name) == ["a"])
    #expect(accounts.active == "a")
  }

  @Test func notTheListingIsNil() {
    #expect(ClaudeAccounts.parse("") == nil)
    #expect(ClaudeAccounts.parse("error: no such flag") == nil)
    #expect(ClaudeAccounts.parse(#"{"active": "default"}"#) == nil)
  }

  @Test func theProbeWantsTheSwitchFlagItself() {
    #expect(ClaudeAccounts.offersSwitch(help: "  --claude-account NAME\n  make NAME the active"))
    #expect(ClaudeAccounts.offersSwitch(help: "--add-claude-account NAME | --claude-account NAME"))
    #expect(!ClaudeAccounts.offersSwitch(help: "  --claude-accounts [--json]"))
    #expect(!ClaudeAccounts.offersSwitch(help: "  --add-claude-account NAME"))
    #expect(!ClaudeAccounts.offersSwitch(help: "usage: fx-microharness"))
  }

  @Test func namesAreLowercaseLettersDigitsAndHyphensNotDefault() {
    #expect(ClaudeAccounts.isValidName("work"))
    #expect(ClaudeAccounts.isValidName("work-2"))
    #expect(!ClaudeAccounts.isValidName(""))
    #expect(!ClaudeAccounts.isValidName("default"))
    #expect(!ClaudeAccounts.isValidName("anthropic"), "the name default was shown by")
    #expect(!ClaudeAccounts.isValidName("anthropic1"), "the name default is shown by")
    #expect(ClaudeAccounts.isValidName("anthropic2"))
    #expect(!ClaudeAccounts.isValidName("Work"))
    #expect(!ClaudeAccounts.isValidName("my work"))
    #expect(!ClaudeAccounts.isValidName("work;rm"))
    #expect(!ClaudeAccounts.isValidName("-work"))
    #expect(ClaudeAccounts.isValidName(String(repeating: "a", count: 32)))
    #expect(!ClaudeAccounts.isValidName(String(repeating: "a", count: 33)))
  }

  /// mitp's `shown(name)`: `default` is shown as `anthropic1`, any other name as itself.
  @Test func theDefaultAccountIsShownAsAnthropic1() {
    #expect(ClaudeAccounts.shown("default") == "anthropic1")
    #expect(ClaudeAccounts.shown("work") == "work")
    #expect(ClaudeAccounts.shown("anthropic2") == "anthropic2")
  }

  /// mitp's `stored(name)`: the old and new shown names read as `default`.
  @Test func theAliasesReadAsTheStoredName() {
    #expect(ClaudeAccounts.stored("anthropic") == "default")
    #expect(ClaudeAccounts.stored("anthropic1") == "default")
    #expect(ClaudeAccounts.stored("default") == "default")
    #expect(ClaudeAccounts.stored("anthropic2") == "anthropic2")
  }

  @Test func aLimitOnTheDefaultAccountReadsAnthropic1() {
    #expect(LimitStatus(kind: .other, account: "default").shown.account == "anthropic1")
    #expect(LimitStatus(kind: .other, account: "work").shown.account == "work")
    #expect(LimitStatus(kind: .other).shown.account == nil)
  }

  @Test func theCommands() {
    #expect(ClaudeAccounts.listCommand == "fx-microharness --claude-accounts --json")
    #expect(ClaudeAccounts.switchCommand("work") == "fx-microharness --claude-account 'work'")
    #expect(ClaudeAccounts.addCommand("work") == "exec fx-microharness --add-claude-account 'work'")
  }
}
