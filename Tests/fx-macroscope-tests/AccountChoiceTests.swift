import MicroProtocol
import Testing

@testable import fx_macroscope

/// The Providers pane's account rows (macs-c of fx-agents-arch's
/// `docs/2026-11-30-macroscope-providers-screen-design.md`): a row's state from the runner's
/// `switchingTo`, its tooltip, and its accessibility value.
@MainActor
@Suite struct AccountChoiceTests {
  @Test func aRowsStateFromTheListingAndTheSwitch() {
    #expect(AccountChoice(name: "work", isActive: true, canSwitch: true, switchingTo: nil) == .active)
    #expect(AccountChoice(name: "home", isActive: false, canSwitch: true, switchingTo: nil) == .inactive)
    #expect(AccountChoice(name: "home", isActive: false, canSwitch: true, switchingTo: "home") == .switching)
    #expect(
      AccountChoice(name: "work", isActive: true, canSwitch: true, switchingTo: "home") == .active,
      "another row's switch leaves the active one ticked until the listing says otherwise")
    #expect(AccountChoice(name: "home", isActive: false, canSwitch: false, switchingTo: nil) == .cantSwitch)
    #expect(AccountChoice(name: "work", isActive: true, canSwitch: false, switchingTo: nil) == .active)
  }

  @Test func onlyAnInactiveRowPicks() {
    #expect(AccountChoice.inactive.picks)
    #expect(!AccountChoice.active.picks)
    #expect(!AccountChoice.switching.picks)
    #expect(!AccountChoice.cantSwitch.picks)
  }

  @Test func theTooltips() {
    #expect(AccountChoice.active.help("work") == "Every agent on Claude Code uses this account")
    #expect(AccountChoice.inactive.help("home") == "Make home the Claude Code account every agent uses")
    #expect(AccountChoice.cantSwitch.help("home") == ProviderMenuOwner.needsNewerHarness)
    #expect(
      AccountChoice.inactive.help("default") == "Make anthropic1 the Claude Code account every agent uses",
      "the stored default reads anthropic1")
  }

  @Test func theAccessibilityValueHoldsTheWindowWordsAndTheNote() {
    let windows = [
      UsageGauge.AccountWindowRow(
        label: "5-hour", words: "limited until 15:10+11:00", isLimited: true, isFree: false, level: .normal),
      UsageGauge.AccountWindowRow(
        label: "Weekly", words: "24% · resets 23:40+11:00", isLimited: false, isFree: false, level: .normal),
    ]
    #expect(
      AccountChoice.accessibilityValue(windows: windows, note: nil)
        == "5-hour limited until 15:10+11:00, Weekly 24% · resets 23:40+11:00")
    #expect(
      AccountChoice.accessibilityValue(windows: [], note: ProviderAccountRow.noFigures) == ProviderAccountRow.noFigures)
  }
}
