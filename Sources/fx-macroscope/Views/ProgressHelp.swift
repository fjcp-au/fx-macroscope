import Foundation
import MacroHarness

/// The words an agent's progress bar gives in its tooltip and to VoiceOver (134426, fx-agents-arch
/// `docs/2026-12-03-sidebar-items-investigation.md`): a stale bar is drawn at half strength, so its
/// words say why, in scopekit's shared words ("not updated for 30 minutes").
extension HarnessAgentProgress {
  /// The tooltip: the progress's words, then the stale words on a line of their own once stale.
  func help(now: Date = Date()) -> String {
    guard let stale = staleWordsWhenStale(now: now) else { return text }
    return text + "\n" + stale
  }

  /// What VoiceOver says: the spoken words, then the stale words once stale.
  func spokenWithStaleness(now: Date = Date()) -> String {
    guard let stale = staleWordsWhenStale(now: now) else { return spoken }
    return spoken + ", " + stale
  }
}
