import Foundation

/// The alerts bannered so far, across every window (fx-agents-arch backlog
/// 20261128030708): each window watches the log of its machine, so windows on one machine
/// hear the same alerts, and without this each posted its own banner (three windows, three
/// banners). The first window to hear an alert claims it and banners it; the others don't.
/// `WindowManager` owns one and gives it to every model it makes.
@MainActor
final class AlertBanners {
  /// The seqs claimed, per log.
  private var claimed: [String: Set<Int>] = [:]
  /// How many seqs a log keeps before the oldest are let go: alerts are rare, and a window
  /// hears an alert within seconds of the others, so only the newest matter.
  static let keep = 500

  /// Claims `seq` of `log` (`localLog`): true the first time, false after.
  func claim(log: String, seq: Int) -> Bool {
    var seqs = claimed[log, default: []]
    guard seqs.insert(seq).inserted else { return false }
    // A late seq older than all the kept ones is inserted and evicted at once, so it may
    // banner twice: harmless, as alerts are rare and windows hear them within seconds.
    if seqs.count > Self.keep, let oldest = seqs.min() { seqs.remove(oldest) }
    claimed[log] = seqs
    return true
  }

  /// Notes the head seq of `log`'s chain: a head below the highest seq claimed means the log
  /// was started afresh (its seqs restart), so its old claims are cleared, lest they hide
  /// the new log's alerts.
  func noteHead(log: String, seq: Int) {
    guard let highest = claimed[log]?.max(), seq < highest else { return }
    claimed[log] = nil
  }

  /// The log a window's watch reads: this Mac's. Claims are kept per log, so the same seq
  /// in two logs is two alerts.
  static let localLog = "local"
}
