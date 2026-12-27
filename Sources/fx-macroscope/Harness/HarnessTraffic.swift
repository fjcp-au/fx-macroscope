import Foundation

/// How many of the harness's events reached the main thread, and in how many main-queue
/// hops (115728): each hop is a block queued on the main queue, so the hops are what a
/// burst of output costs. The tests read a harness's own; the memory log reads `all`.
final class HarnessTraffic: @unchecked Sendable {
  /// Every harness's, added up.
  static let all = HarnessTraffic(parent: nil)

  private let lock = NSLock()
  private var counts = (events: 0, hops: 0)
  private let parent: HarnessTraffic?

  init(parent: HarnessTraffic? = HarnessTraffic.all) {
    self.parent = parent
  }

  var events: Int { lock.withLock { counts.events } }
  var hops: Int { lock.withLock { counts.hops } }

  func count(events: Int = 0, hops: Int = 0) {
    lock.withLock {
      counts.events += events
      counts.hops += hops
    }
    parent?.count(events: events, hops: hops)
  }
}
