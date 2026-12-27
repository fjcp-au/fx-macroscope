import Foundation
import MacsModel
import SwiftUI
import Testing

@testable import fx_macroscope

/// The line under the accounts after a switch (macs-d of fx-agents-arch's
/// `docs/2026-11-30-macroscope-providers-screen-design.md`).
struct AccountSwitchLineTests {
  static let utc = TimeZone(identifier: "UTC")!
  /// 22:41 UTC.
  static let at = Date(timeIntervalSince1970: 22 * 3600 + 41 * 60)
  static let last = AccountSwitch(name: "work", at: at, line: "agents held at a usage limit carry on")

  @Test func theLineNamesTheAccountItsTimeAndTheHarnesssLastLine() {
    #expect(
      AccountSwitchLine.text(Self.last, listedActive: "work", timeZone: Self.utc)
        == "Switched to work at 22:41: agents held at a usage limit carry on")
  }

  @Test func noSwitchNoLine() {
    #expect(AccountSwitchLine.text(nil, listedActive: "work", timeZone: Self.utc) == nil)
  }

  @Test func aListingWithAnotherActiveAccountHidesIt() {
    #expect(AccountSwitchLine.text(Self.last, listedActive: "home", timeZone: Self.utc) == nil)
  }

  @Test func withNoListingItShows() {
    #expect(AccountSwitchLine.text(Self.last, listedActive: nil, timeZone: Self.utc) != nil)
  }

  @Test func anEmptyLastLineLeavesNoColon() {
    let quiet = AccountSwitch(name: "work", at: Self.at, line: "")
    #expect(AccountSwitchLine.text(quiet, listedActive: "work", timeZone: Self.utc) == "Switched to work at 22:41")
  }

  @Test func theDefaultAccountReadsAnthropic1() {
    let back = AccountSwitch(name: "default", at: Self.at, line: "")
    #expect(AccountSwitchLine.text(back, listedActive: "default", timeZone: Self.utc) == "Switched to anthropic1 at 22:41")
    // The listing names it as shown, old or new: the same account (the distinct-names design).
    #expect(AccountSwitchLine.text(back, listedActive: "anthropic1", timeZone: Self.utc) != nil)
    #expect(AccountSwitchLine.text(back, listedActive: "anthropic", timeZone: Self.utc) != nil)
    #expect(AccountSwitchLine.text(back, listedActive: "anthropic2", timeZone: Self.utc) == nil)
  }

  @Test @MainActor func theControlsGiveTheRunnersLastSwitch() {
    var controls = ProviderControls(
      canSwitchAccount: { true }, isSwitching: { false }, switchAccount: { _ in },
      choices: { _ in ProviderChoices() }, canSetDefault: { true }, isSettingDefault: { false },
      setDefault: { _, _, _ in })
    #expect(AccountSwitchLine.text(controls) == nil)
    controls.lastSwitch = { Self.last }
    #expect(AccountSwitchLine.text(controls)?.hasPrefix("Switched to work at ") == true)
    #expect(AccountSwitchLine.text(nil) == nil)
  }

  /// The reviewer's follow-up to macs-49: the Pacer pane's line starts under the names, as
  /// the Providers pane's does, not flush under the marks.
  @Test @MainActor func onThePacerPaneTheLineStartsUnderTheNames() {
    typealias Pacer = PacerPaneContent<EmptyView>
    #expect(Pacer.markWidth == ProvidersPaneView.markWidth)
    #expect(Pacer.switchLineIndent == Pacer.markWidth + Pacer.gridColumnSpacing)
    #expect(Pacer.switchLineIndent > 0)
  }
}
