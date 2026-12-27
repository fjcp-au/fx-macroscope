import Foundation
import MacroHarness

/// The harness's resume queue, as this window watches it (kind `resume`, at the macrospace
/// root; fx-agents-arch's `docs/resume-after-relaunch-design.md`): one session per harness,
/// which says what the harness is resuming after a relaunch (`resume-queue` events) and
/// takes the requests `resume-pause`, `resume-go` (one, or `all` when the harness offers
/// `resume-go-all`) and `resume-skip`. A client that joins
/// late is sent the latest snapshot at once.
///
/// scopekit's `ResumeQueue` holds the snapshot and makes the strip's words and requests;
/// this handle only carries them: events in, requests out. When the session ends or the
/// harness goes, the queue is emptied and its buttons are off.
@MainActor
final class HarnessResume: HarnessSessionHandle {
  private let queue: ResumeQueue
  private weak var windowHarness: WindowHarness?
  /// Told when the session is over, once, so the harness can start another later.
  private let onEnd: @MainActor (HarnessResume) -> Void

  init(
    harness: WindowHarness, queue: ResumeQueue, onEnd: @escaping @MainActor (HarnessResume) -> Void
  ) {
    self.queue = queue
    self.windowHarness = harness
    self.onEnd = onEnd
    super.init(
      harness: harness, kind: HarnessKind.resume, location: HarnessKind.resumeLocation,
      payload: nil)
  }

  func start() throws { try open() }

  /// Detaching leaves the session to the harness, which keeps it for the next client.
  func end() { close() }

  override var instanceName: String { "resume queue" }

  override func began(attached: Bool) {
    queue.connect(goAll: windowHarness?.offersResumeGoAll ?? false) { [weak self] payload in
      self?.send(payload) { message in
        AppModel.log.error(
          "harness refused a resume request: \(message)")
      }
    }
  }

  override func received(_ message: HarnessMessage) {
    guard !isFinished, case .event(_, let payload) = message else { return }
    if queue.receive(payload: payload) { windowHarness?.onResumeQueueChanged?() }
  }

  override func failed(_ text: String) {
    AppModel.log.error("harness resume session failed: \(text)")
  }

  override func ended(code: Int32?) {
    queue.disconnect()
    queue.reset()
    onEnd(self)
  }
}
