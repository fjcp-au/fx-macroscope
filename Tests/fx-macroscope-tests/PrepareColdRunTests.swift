import MacroHarness
import Testing

@testable import fx_macroscope

/// `PrepareColdRun` (133819, macs-1): one ask per harness that offers it, progress added up,
/// the run ends on the last answer, Quit Now or the limit.
@MainActor
struct PrepareColdRunTests {
  @MainActor
  final class FakeHarness: PrepareColdHarness {
    var offersPrepareCold: Bool
    var asked = 0
    var progress: (@MainActor (Int, Int) -> Void)?
    var answer: (@MainActor (PrepareColdAnswer) -> Void)?

    init(offers: Bool = true) { offersPrepareCold = offers }

    func prepareCold(
      progress: @escaping @MainActor (Int, Int) -> Void,
      answer: @escaping @MainActor (PrepareColdAnswer) -> Void
    ) {
      asked += 1
      self.progress = progress
      self.answer = answer
    }
  }

  @Test func withNoHarnessThatOffersItTheRunEndsAtOnceAndShowsNothing() {
    let old = FakeHarness(offers: false)
    var outcomes: [PrepareColdRun.Outcome] = []
    let run = PrepareColdRun(harnesses: [old], ended: { outcomes.append($0) })
    run.start()
    #expect(outcomes == [.answered])
    #expect(old.asked == 0, "an older harness is never asked")
    #expect(!run.isCompacting)
  }

  @Test func anAnswerWithNothingCompactingEndsAtOnceWithoutTheSheet() {
    let one = FakeHarness()
    var outcomes: [PrepareColdRun.Outcome] = []
    var showed = false
    let run = PrepareColdRun(harnesses: [one], changed: { _ in }, ended: { outcomes.append($0) })
    run.start()
    showed = showed || run.isCompacting
    one.answer?(PrepareColdAnswer(skipped: ["same-prefix": 3]))
    #expect(outcomes == [.answered])
    #expect(!showed)
    #expect(run.counts.skippedTotal == 3)
  }

  @Test func progressAddsUpAcrossHarnessesAndTheLastAnswerEndsTheRun() {
    let a = FakeHarness()
    let b = FakeHarness()
    var outcomes: [PrepareColdRun.Outcome] = []
    let run = PrepareColdRun(harnesses: [a, b], ended: { outcomes.append($0) })
    run.start()
    a.progress?(1, 3)
    b.progress?(0, 2)
    #expect(run.isCompacting)
    #expect(run.words == "Compacting 1 of 5 agents")
    a.answer?(PrepareColdAnswer(compacted: 3))
    #expect(outcomes.isEmpty, "b is still going")
    #expect(run.words == "Compacting 0 of 2 agents")
    b.answer?(PrepareColdAnswer(compacted: 1, skipped: ["small": 1]))
    #expect(outcomes == [.answered])
    #expect(!run.isCompacting)
    #expect(run.counts.compacted == 4)
  }

  @Test func quitNowEndsAtOnceAndLaterEventsChangeNothing() {
    let a = FakeHarness()
    var outcomes: [PrepareColdRun.Outcome] = []
    let run = PrepareColdRun(harnesses: [a], ended: { outcomes.append($0) })
    run.start()
    a.progress?(0, 2)
    run.quitNow()
    a.answer?(PrepareColdAnswer(compacted: 2))
    #expect(outcomes == [.quitNow], "ended once")
    #expect(run.counts.compacted == 0)
  }

  /// Waits for the run's own end, not a fixed time, so a loaded machine can't miss it (211253).
  @Test(.timeLimit(.minutes(10)))
  func aHarnessThatNeverAnswersEndsAtTheLimit() async {
    let a = FakeHarness()
    var run: PrepareColdRun?
    let outcome = await withCheckedContinuation { (done: CheckedContinuation<PrepareColdRun.Outcome, Never>) in
      run = PrepareColdRun(harnesses: [a], limit: .milliseconds(30), ended: { done.resume(returning: $0) })
      run?.start()
      a.progress?(0, 1)
    }
    #expect(outcome == .timedOut)
    #expect(run?.isCompacting == false)
  }

  /// 092008: a harness that sends nothing at all held the quit for minutes.
  @Test(.timeLimit(.minutes(10)))
  func aHarnessThatSendsNothingEndsAtTheSilentLimitLongBeforeTheLimit() async {
    let a = FakeHarness()
    var run: PrepareColdRun?
    let outcome = await withCheckedContinuation { (done: CheckedContinuation<PrepareColdRun.Outcome, Never>) in
      run = PrepareColdRun(
        harnesses: [a], limit: .seconds(600), silentLimit: .milliseconds(30),
        ended: { done.resume(returning: $0) })
      run?.start()
    }
    #expect(outcome == .timedOut)
  }

  /// 092008: with no progress yet the sheet still shows, so the quit never looks dead.
  @Test(.timeLimit(.minutes(10)))
  func aRunThatTakesAMomentShowsTheSheetBeforeAnyProgress() async {
    let a = FakeHarness()
    var sheetWords: [String] = []
    var run: PrepareColdRun?
    await withCheckedContinuation { (shown: CheckedContinuation<Void, Never>) in
      var resumed = false
      run = PrepareColdRun(
        harnesses: [a], limit: .seconds(600), silentLimit: .seconds(600),
        showAfter: .milliseconds(20),
        changed: { run in
          guard run.showsSheet, !resumed else { return }
          resumed = true
          sheetWords.append(run.sheetWords)
          shown.resume()
        },
        ended: { _ in })
      run?.start()
    }
    #expect(sheetWords == ["Asking agents to compact"])
    run?.quitNow()
  }

  @Test func aQuickAnswerShowsNoSheet() {
    let a = FakeHarness()
    var run: PrepareColdRun?
    var showed = false
    run = PrepareColdRun(
      harnesses: [a], changed: { showed = showed || $0.showsSheet }, ended: { _ in })
    run?.start()
    a.answer?(PrepareColdAnswer())
    #expect(!showed)
  }

  /// A harness that has sent progress is working, not stuck: the silent limit leaves it be.
  @Test(.timeLimit(.minutes(10)))
  func aHarnessThatHasSentProgressIsNotEndedBySilentLimit() async throws {
    let a = FakeHarness()
    var outcomes: [PrepareColdRun.Outcome] = []
    let run = PrepareColdRun(
      harnesses: [a], limit: .seconds(600), silentLimit: .milliseconds(20),
      ended: { outcomes.append($0) })
    run.start()
    a.progress?(0, 1)
    try await Task.sleep(for: .milliseconds(150))
    #expect(outcomes.isEmpty)
    run.quitNow()
  }
}
