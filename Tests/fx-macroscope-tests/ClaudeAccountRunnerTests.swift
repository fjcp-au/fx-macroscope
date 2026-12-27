import AppKit
import Testing
import os

@testable import fx_macroscope
import MacsModel

/// The Claude Code accounts' runner (macs-1 of the claude-accounts design; tour finding 46
/// moved what its menu showed into the Providers pane): nothing runs until the harness has
/// `--claude-account`; the listing gives each account with its email and the active one; a
/// switch runs `--claude-account NAME`; Add Account… runs the sign-in under its sheet.
@MainActor
@Suite struct ClaudeAccountRunnerTests {
  nonisolated static let listing = """
    {"active": "work", "accounts": [
      {"name": "default", "email": "user@home.example", "active": false, "usage": []},
      {"name": "work", "email": "user@work.example", "active": true, "usage": []}]}
    """

  /// What a stand-in sheet saw, on the main actor.
  @MainActor final class Sheets {
    var names: [String] = []
    var ended = 0
    var cancel: (@MainActor () -> Void)?
  }

  /// A runner whose harness has the flag and lists `listing`; `seen` gets every command.
  func makeRunner(help: String = "  --claude-account NAME", seen: OSAllocatedUnfairLock<[String]>) -> ClaudeAccountRunner {
    let runner = ClaudeAccountRunner(manager: nil)
    runner.help = { help }
    runner.run = { command in
      seen.withLock { $0.append(command) }
      return command == ClaudeAccounts.listCommand
        ? ProviderMenuOwner.Report(output: Self.listing, succeeded: true)
        : ProviderMenuOwner.Report(output: "switched", succeeded: true)
    }
    return runner
  }

  @Test func nothingRunsUntilTheHarnessCanSwitch() async {
    let seen = OSAllocatedUnfairLock<[String]>(initialState: [])
    let runner = makeRunner(help: "usage: fx-microharness [--claude-accounts]", seen: seen)
    await runner.probe()
    #expect(!runner.canSwitch, "an older harness")
    #expect(runner.listingNote == nil)
    await runner.refresh()
    #expect(seen.withLock { $0 }.isEmpty, "no listing without the flag")
    #expect(runner.accounts == nil)
  }

  @Test func theListingGivesEachAccountWithItsEmailAndTheActiveOne() async {
    let seen = OSAllocatedUnfairLock<[String]>(initialState: [])
    let runner = makeRunner(seen: seen)
    #expect(runner.listingNote == nil, "before the probe")
    await runner.probe()
    #expect(runner.canSwitch)
    let accounts = runner.accounts?.accounts ?? []
    #expect(accounts.map(\.name) == ["default", "work"])
    #expect(accounts.map(\.email) == ["user@home.example", "user@work.example"])
    #expect(accounts.map(\.isActive) == [false, true])
    #expect(runner.listingNote == nil)
    #expect(seen.withLock { $0 } == [ClaudeAccounts.listCommand])
  }

  @Test func aFailedListingSaysSo() async {
    let runner = ClaudeAccountRunner(manager: nil)
    runner.help = { "--claude-account NAME" }
    runner.run = { _ in ProviderMenuOwner.Report(output: "error", succeeded: false) }
    await runner.probe()
    #expect(runner.accounts == nil)
    #expect(runner.listingNote == ClaudeAccountRunner.unlistedTitle)
  }

  @Test func switchingRunsTheSwitchThenReadsTheListAgain() async {
    let seen = OSAllocatedUnfairLock<[String]>(initialState: [])
    let runner = makeRunner(seen: seen)
    await runner.probe()
    await runner.switchTo("default")
    #expect(
      seen.withLock { $0 } == [
        ClaudeAccounts.listCommand, "fx-microharness --claude-account 'default'", ClaudeAccounts.listCommand,
      ])
    #expect(runner.running == false)
  }

  // MARK: A switch reports in place (macs-b of the providers-screen design)

  /// What the harness says on a switch, after a login shell's noise.
  nonisolated static let switched = """
    profile noise
    active Claude account: default (was work); every agent moves to it as its next turn begins
    agents held at a usage limit carry on

    """

  /// A runner whose switch answers `report`; `alerts` gets every alert it raises, and
  /// `during` what `switchingTo` was while the switch ran.
  func makeSwitchRunner(
    _ report: ProviderMenuOwner.Report, alerts: Sheets, during: OSAllocatedUnfairLock<[String?]>
  ) -> ClaudeAccountRunner {
    let runner = ClaudeAccountRunner(manager: nil)
    runner.help = { "--claude-account NAME" }
    runner.raise = { alerts.names.append($0.title) }
    runner.now = { Date(timeIntervalSince1970: 1_000) }
    runner.run = { command in
      guard command != ClaudeAccounts.listCommand else {
        return ProviderMenuOwner.Report(output: Self.listing, succeeded: true)
      }
      let now = await MainActor.run { runner.switchingTo }
      during.withLock { $0.append(now) }
      return report
    }
    return runner
  }

  @Test func aSuccessfulSwitchKeepsTheHarnesssLastLineAndRaisesNoAlert() async {
    let alerts = Sheets()
    let during = OSAllocatedUnfairLock<[String?]>(initialState: [])
    let runner = makeSwitchRunner(
      ProviderMenuOwner.Report(output: Self.switched, succeeded: true), alerts: alerts, during: during)
    await runner.probe()
    await runner.switchTo("work")
    #expect(alerts.names.isEmpty, "no alert on a success: the panes' line says it")
    #expect(
      runner.lastSwitch
        == AccountSwitch(
          name: "work", at: Date(timeIntervalSince1970: 1_000), line: "agents held at a usage limit carry on"))
  }

  @Test func aFailedSwitchRaisesTheAlertAndKeepsNoLastSwitch() async {
    let alerts = Sheets()
    let during = OSAllocatedUnfairLock<[String?]>(initialState: [])
    let runner = makeSwitchRunner(
      ProviderMenuOwner.Report(output: "no such account", succeeded: false), alerts: alerts, during: during)
    await runner.probe()
    await runner.switchTo("work")
    #expect(alerts.names == ["Couldn't switch the Claude account"])
    #expect(runner.lastSwitch == nil)
  }

  @Test func switchingToNamesTheAccountWhileTheSwitchRuns() async {
    let alerts = Sheets()
    let during = OSAllocatedUnfairLock<[String?]>(initialState: [])
    let runner = makeSwitchRunner(
      ProviderMenuOwner.Report(output: Self.switched, succeeded: true), alerts: alerts, during: during)
    await runner.probe()
    #expect(runner.switchingTo == nil)
    await runner.switchTo("work")
    #expect(during.withLock { $0 } == ["work"])
    #expect(runner.switchingTo == nil, "cleared after")
  }

  @Test func aListingWithAnotherActiveAccountClearsTheLastSwitch() async {
    let alerts = Sheets()
    let during = OSAllocatedUnfairLock<[String?]>(initialState: [])
    let runner = makeSwitchRunner(
      ProviderMenuOwner.Report(output: Self.switched, succeeded: true), alerts: alerts, during: during)
    await runner.probe()
    await runner.switchTo("work")
    #expect(runner.lastSwitch?.name == "work", "the listing's active account is work")
    await runner.switchTo("default")
    #expect(runner.lastSwitch == nil, "the listing still says work: switched back elsewhere")
  }

  @Test func theLastLineSkipsBlankLinesAndSpaces() {
    #expect(ClaudeAccountRunner.lastLine("a\n  b  \n\n") == "b")
    #expect(ClaudeAccountRunner.lastLine("") == "")
  }

  @Test func addAccountAsksNothingBeforeTheHarnessCanSwitch() {
    let runner = ClaudeAccountRunner(manager: nil)
    let asked = Sheets()
    runner.askName = {
      asked.names.append("asked")
      return nil
    }
    runner.addAccount()
    #expect(asked.names.isEmpty)
  }

  @Test func addingRunsTheSignInUnderTheSheetAndTakesItDown() async {
    let seen = OSAllocatedUnfairLock<[String]>(initialState: [])
    let runner = makeRunner(seen: seen)
    await runner.probe()
    let sheets = Sheets()
    runner.showSheet = { name, _ in
      sheets.names.append(name)
      return { sheets.ended += 1 }
    }
    let signIns = OSAllocatedUnfairLock<[String]>(initialState: [])
    runner.runSignIn = { command, _ in
      signIns.withLock { $0.append(command) }
      return ProviderMenuOwner.Report(output: "added work-2", succeeded: true)
    }
    await runner.add("work-2")
    #expect(sheets.names == ["work-2"])
    #expect(sheets.ended == 1)
    #expect(signIns.withLock { $0 } == ["exec fx-microharness --add-claude-account 'work-2'"])
    #expect(seen.withLock { $0 }.last == ClaudeAccounts.listCommand, "the list read again")
    #expect(runner.running == false)
  }

  @Test func aNameTheHarnessWouldRefuseRunsNothing() async {
    let seen = OSAllocatedUnfairLock<[String]>(initialState: [])
    let runner = makeRunner(seen: seen)
    let sheets = Sheets()
    runner.showSheet = { name, _ in
      sheets.names.append(name)
      return {}
    }
    runner.runSignIn = { _, _ in
      Issue.record("no sign-in for a bad name")
      return ProviderMenuOwner.Report(output: "", succeeded: false)
    }
    await runner.add("Work Account")
    #expect(sheets.names.isEmpty)
  }

  @Test func cancelStopsTheSignIn() async {
    let signIn = ClaudeAccountRunner.SignIn()
    #expect(!signIn.wasCancelled)
    signIn.cancel()
    #expect(signIn.wasCancelled)
  }

  @Test func theSheetsCancelGoesToTheRunningSignIn() async {
    let seen = OSAllocatedUnfairLock<[String]>(initialState: [])
    let runner = makeRunner(seen: seen)
    await runner.probe()
    let sheets = Sheets()
    runner.showSheet = { _, cancel in
      sheets.cancel = cancel
      return { sheets.ended += 1 }
    }
    let cancelled = OSAllocatedUnfairLock(initialState: false)
    runner.runSignIn = { _, signIn in
      await MainActor.run { sheets.cancel?() }
      cancelled.withLock { $0 = signIn.wasCancelled }
      return ProviderMenuOwner.Report(output: "", succeeded: false)
    }
    await runner.add("work")
    #expect(cancelled.withLock { $0 }, "Cancel reached the sign-in")
    #expect(sheets.ended == 1)
    #expect(runner.running == false)
  }

  // MARK: The Providers pane's accounts (tour finding 46)

  @Test func theProvidersRowsTakeTheListingsEmailsAndItsOtherAccounts() {
    let listed = ClaudeAccounts.parse(Self.listing)?.accounts ?? []
    let rows = ProviderAccountRow.merged([], listed: listed)
    #expect(rows.map(\.name) == ["work", "default"], "the active one first")
    #expect(rows.map(\.email) == ["user@work.example", "user@home.example"])
    #expect(rows.allSatisfy { $0.note == ProviderAccountRow.noFigures && $0.windows.isEmpty && $0.age == nil })
  }

  @Test func aListedAccountIsNotRepeated() {
    let listed = ClaudeAccounts.parse(Self.listing)?.accounts ?? []
    let figures = ProviderAccountRow(listed: ClaudeAccounts.Account(name: "default", email: nil, isActive: false, usage: []))
    let rows = ProviderAccountRow.merged([figures], listed: listed)
    #expect(rows.map(\.name) == ["work", "default"])
    #expect(rows.last?.email == "user@home.example", "the email added to the figures' row")
  }

  @Test func aListingThatNamesTheDefaultByAnAliasJoinsItsRow() {
    for alias in ["anthropic", "anthropic1"] {
      let figures = ProviderAccountRow(
        listed: ClaudeAccounts.Account(name: "default", email: nil, isActive: false, usage: []))
      let listed = [ClaudeAccounts.Account(name: alias, email: "user@home.example", isActive: true, usage: [])]
      let rows = ProviderAccountRow.merged([figures], listed: listed)
      #expect(rows.map(\.name) == ["default"], "one row for \(alias)")
      #expect(rows.first?.email == "user@home.example")
      #expect(rows.first?.isActive == true)
    }
  }

  @Test func withNoListingTheRowsStandAsTheyAre() {
    let row = ProviderAccountRow(listed: ClaudeAccounts.Account(name: "work", email: nil, isActive: true, usage: []))
    let rows = ProviderAccountRow.merged([row], listed: [])
    #expect(rows.map(\.name) == ["work"])
    #expect(rows.first?.email == nil)
  }
}
