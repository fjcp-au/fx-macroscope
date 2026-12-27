import Foundation
import MacroHarness

/// What a `prepare-cold` run needs of a window's harness: `WindowHarness` in production, a
/// fake in tests.
@MainActor
protocol PrepareColdHarness: AnyObject {
  /// Whether the harness's `hello` offers `prepare-cold`; one that doesn't is never asked.
  var offersPrepareCold: Bool { get }
  func prepareCold(
    progress: @escaping @MainActor (Int, Int) -> Void,
    answer: @escaping @MainActor (PrepareColdAnswer) -> Void)
}

extension WindowHarness: PrepareColdHarness {}

/// Compacting every agent before FXMacroscope quits or restarts (item 133819; fx-agents-arch's
/// `docs/designs/2026-12-11-133819-compact-before-cold-events-design.md`, macs-1): asks each
/// window's harness once, adds up their progress, and ends when every one has answered, at the
/// limit, or on Quit Now. With nothing to compact the answers come at once and nothing shows
/// (`isCompacting` stays false).
@MainActor
final class PrepareColdRun {
  enum Outcome: Equatable {
    /// Every asked harness answered.
    case answered
    /// Quit Now.
    case quitNow
    /// The limit passed with a harness still silent.
    case timedOut
  }

  /// The harness waits 5 minutes for its agents; this is a little more, for a harness that
  /// never answers.
  static let limit: Duration = .seconds(330)

  /// A harness that has sent no progress and no answer by now is taken as stuck, and the run
  /// ends (092008: a quit held for minutes with nothing to show).
  static let silentLimit: Duration = .seconds(30)

  /// A run still on after this shows the sheet, even before any progress frame, so a quit
  /// never looks dead (092008). Quick answers end the run first and show nothing.
  static let showAfter: Duration = .seconds(1)

  private let harnesses: [any PrepareColdHarness]
  private let limit: Duration
  private let silentLimit: Duration
  private let showAfter: Duration
  private let changed: @MainActor (PrepareColdRun) -> Void
  private let ended: @MainActor (Outcome) -> Void
  private var progress: [Int: (done: Int, total: Int)] = [:]
  private var answers: [Int: PrepareColdAnswer] = [:]
  private var asked = 0
  private var timers: [Task<Void, Never>] = []
  /// The harnesses that have sent a progress frame or an answer.
  private var heard: Set<Int> = []
  private var slow = false
  private(set) var outcome: Outcome?

  /// `changed` is called when the progress moves, `ended` once.
  init(
    harnesses: [any PrepareColdHarness], limit: Duration = PrepareColdRun.limit,
    silentLimit: Duration = PrepareColdRun.silentLimit,
    showAfter: Duration = PrepareColdRun.showAfter,
    changed: @escaping @MainActor (PrepareColdRun) -> Void = { _ in },
    ended: @escaping @MainActor (Outcome) -> Void
  ) {
    self.harnesses = harnesses
    self.limit = limit
    self.silentLimit = silentLimit
    self.showAfter = showAfter
    self.changed = changed
    self.ended = ended
  }

  /// Whether any of `harnesses` would be asked.
  static func offered(by harnesses: [any PrepareColdHarness]) -> Bool {
    harnesses.contains { $0.offersPrepareCold }
  }

  /// Agents done and in all, over every harness that has said it is compacting.
  var done: Int { progress.values.reduce(0) { $0 + $1.done } }
  var total: Int { progress.values.reduce(0) { $0 + $1.total } }

  /// Whether the sheet shows: some agent is compacting and the run is on.
  var isCompacting: Bool { outcome == nil && total > 0 }

  /// "Compacting 3 of 8 agents".
  var words: String { HarnessMessage.prepareColdWords(done: done, total: total) }

  /// Whether the sheet shows: agents are compacting, or the run has taken over a moment.
  var showsSheet: Bool { outcome == nil && (total > 0 || slow) }

  /// The sheet's words: the count once known, else "Asking agents to compact".
  var sheetWords: String { total > 0 ? words : "Asking agents to compact" }

  /// The counts of every answer so far, added.
  var counts: PrepareColdAnswer {
    var sum = PrepareColdAnswer()
    for answer in answers.values {
      sum.compacted += answer.compacted
      sum.failed += answer.failed
      sum.going += answer.going
      sum.notAsked += answer.notAsked
      for (reason, count) in answer.skipped { sum.skipped[reason, default: 0] += count }
    }
    return sum
  }

  func start() {
    guard outcome == nil, asked == 0 else { return }
    for (index, harness) in harnesses.enumerated() where harness.offersPrepareCold {
      asked += 1
      harness.prepareCold(
        progress: { [weak self] done, total in self?.noteProgress(index, done: done, total: total) },
        answer: { [weak self] answer in self?.noteAnswer(index, answer) })
    }
    quitLog.info("prepare-cold: asked \(asked) of \(harnesses.count) harnesses")
    if asked == 0 {
      end(.answered)
      return
    }
    timers = [
      after(showAfter) { run in
        guard run.outcome == nil else { return }
        run.slow = true
        quitLog.info("prepare-cold: still on after \(run.showAfter); the sheet shows")
        run.changed(run)
      },
      after(silentLimit) { run in
        guard run.heard.count < run.asked else { return }
        quitLog.info(
          "prepare-cold: \(run.asked - run.heard.count) of \(run.asked) harnesses silent "
            + "after \(run.silentLimit); giving up")
        run.end(.timedOut)
      },
      after(limit) { $0.end(.timedOut) },
    ]
  }

  private func after(_ delay: Duration, _ body: @escaping @MainActor (PrepareColdRun) -> Void)
    -> Task<Void, Never>
  {
    Task { @MainActor [weak self] in
      try? await Task.sleep(for: delay)
      guard !Task.isCancelled, let self else { return }
      body(self)
    }
  }

  /// The sheet's Quit Now button.
  func quitNow() { end(.quitNow) }

  private func noteProgress(_ index: Int, done: Int, total: Int) {
    guard outcome == nil, answers[index] == nil else { return }
    heard.insert(index)
    quitLog.info("prepare-cold: harness \(index) compacting \(done) of \(total)")
    progress[index] = (done, total)
    changed(self)
  }

  private func noteAnswer(_ index: Int, _ answer: PrepareColdAnswer) {
    guard outcome == nil, answers[index] == nil else { return }
    answers[index] = answer
    heard.insert(index)
    quitLog.info("prepare-cold: harness \(index) answered (\(answers.count) of \(asked))")
    progress[index] = nil
    if answers.count == asked { end(.answered) } else { changed(self) }
  }

  private func end(_ outcome: Outcome) {
    guard self.outcome == nil else { return }
    self.outcome = outcome
    for timer in timers { timer.cancel() }
    timers = []
    let sum = counts
    quitLog.info(
      "prepare-cold: \(outcome); compacted \(sum.compacted), skipped \(sum.skippedTotal), "
        + "failed \(sum.failed), still going \(sum.going)")
    changed(self)
    ended(outcome)
  }
}
