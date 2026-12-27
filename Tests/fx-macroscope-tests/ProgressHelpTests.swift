import Foundation
import MacroHarness
import Testing

@testable import fx_macroscope

/// A stale progress bar says why it is faint (134426): the tooltip and VoiceOver carry
/// scopekit's stale words once the agent hasn't set it for half an hour.
@MainActor
@Suite struct ProgressHelpTests {
  static let now = Date(timeIntervalSince1970: 1_800_000_000)

  static func progress(setMinutesAgo minutes: Double) -> HarnessAgentProgress {
    HarnessAgentProgress(done: 3, total: 8, label: "repos updated", at: now.addingTimeInterval(-minutes * 60))
  }

  @Test func aFreshBarsHelpIsItsWords() {
    let fresh = Self.progress(setMinutesAgo: 5)
    #expect(fresh.help(now: Self.now) == fresh.text)
    #expect(fresh.spokenWithStaleness(now: Self.now) == fresh.spoken)
  }

  @Test func aStaleBarsHelpSaysItIsStale() {
    let stale = Self.progress(setMinutesAgo: 31)
    #expect(stale.help(now: Self.now) == stale.text + "\n" + HarnessAgentProgress.staleWords)
    #expect(stale.spokenWithStaleness(now: Self.now).hasSuffix(HarnessAgentProgress.staleWords))
  }

  @Test func thePanesBarCarriesTheStaleWords() {
    let bar = PaneProgressBar(width: 60)
    bar.show(Self.progress(setMinutesAgo: 45), now: Self.now)
    #expect(bar.toolTip?.contains(HarnessAgentProgress.staleWords) == true)
    #expect((bar.accessibilityValue() as? String)?.contains(HarnessAgentProgress.staleWords) == true)
    bar.show(Self.progress(setMinutesAgo: 1), now: Self.now)
    #expect(bar.toolTip?.contains(HarnessAgentProgress.staleWords) == false)
  }
}
