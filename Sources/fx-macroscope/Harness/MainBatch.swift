import Foundation

/// Events from a reader thread, handed to the main thread in batches (115728).
///
/// - **One hop per burst:** `post` queues the event under a lock, and asks the main queue for a
///   turn only when the queue was empty; that turn takes every event queued by then.
/// - **Order is kept:** the events reach `handle` in the order they were posted.
/// - **Why:** a busy agent's output was one main-queue block per line, each with its own
///   closure and context; at thousands of lines a second they piled up faster than the main
///   thread ran them (the analysis `20261206115351-macs-memory.md`, rank 3).
final class MainBatch<Event: Sendable>: @unchecked Sendable {
  private let lock = NSLock()
  private var pending: [Event] = []
  private let traffic: HarnessTraffic
  private let handle: @MainActor @Sendable ([Event]) -> Void

  /// `handle` gets each batch on the main thread; `traffic` counts the events and the hops.
  init(traffic: HarnessTraffic, handle: @escaping @MainActor @Sendable ([Event]) -> Void) {
    self.traffic = traffic
    self.handle = handle
  }

  /// Queues `event`, from any thread.
  func post(_ event: Event) {
    let first = lock.withLock {
      pending.append(event)
      return pending.count == 1
    }
    traffic.count(events: 1, hops: first ? 1 : 0)
    guard first else { return }
    DispatchQueue.main.async {
      MainActor.assumeIsolated { self.drain() }
    }
  }

  /// Takes every queued event and hands them on, in order.
  @MainActor private func drain() {
    let events = lock.withLock {
      let events = pending
      pending = []
      return events
    }
    Responsiveness.interval("harness batch") { handle(events) }
  }
}
