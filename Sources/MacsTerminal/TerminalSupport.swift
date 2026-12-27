import Foundation

/// Lets through at most one event per `interval`; used to turn a firehose of output
/// callbacks into an occasional "activity" signal. Thread-safe, because output arrives
/// on the terminal's I/O thread.
package final class ActivityThrottle: @unchecked Sendable {
  private let interval: TimeInterval
  private let lock = NSLock()
  private var lastEmitted: Date?

  package init(interval: TimeInterval) {
    self.interval = interval
  }

  package func shouldEmit(at now: Date = Date()) -> Bool {
    lock.lock()
    defer { lock.unlock() }
    if let last = lastEmitted, now.timeIntervalSince(last) < interval { return false }
    lastEmitted = now
    return true
  }
}
