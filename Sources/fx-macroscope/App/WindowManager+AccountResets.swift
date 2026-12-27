import Foundation
import MacsModel

/// The reset notification (fx-agents-arch `docs/2026-11-28-accounts-and-limits-design.md`,
/// 054843; em-macs-1): when a limited window of a Claude account other than the active one
/// resets, a notification says so, once per account, window and reset. The figures are the
/// `claude-accounts` line's (`UsageState.claudeAccounts`); no harness line tells the Mac of a
/// reset, so it watches the reset times itself.
extension WindowManager {
  /// Starts the minute's check; the app calls it once, at launch.
  func watchAccountResets() {
    guard accountResetTimer == nil else { return }
    checkAccountResets()
    accountResetTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.checkAccountResets() }
    }
  }

  /// Tells each reset due now (`AccountResetWatch.resets`); the first look with figures
  /// only primes the watch, so a reset that passed before the launch is not told.
  func checkAccountResets(now: Date = Date()) {
    for reset in accountResets.resets(in: usage.claudeAccounts, now: now) {
      notifier?.notifyAccountReset(key: reset.key, title: reset.title, body: reset.body())
    }
  }
}
