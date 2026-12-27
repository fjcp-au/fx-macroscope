import MacroHarness
import MacsModel
import Testing

@testable import fx_macroscope

/// Quit and Restart FXMacroscope compact the agents first (133819, macs-1): the sheet, Quit Now,
/// and nothing slowed when there is nothing to compact.
@MainActor
struct CompactBeforeLeavingTests {
  typealias FakeHarness = PrepareColdRunTests.FakeHarness

  final class FakeSheet: PrepareColdSheeting {
    var shown: [String] = []
    var closed = 0
    var quitNow: (@MainActor () -> Void)?
    func show(_ words: String, quitNow: @escaping @MainActor () -> Void) {
      shown.append(words)
      self.quitNow = quitNow
    }
    func close() { closed += 1 }
  }

  private func manager() -> WindowManager {
    WindowManager(notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
  }

  /// Lets the main actor run until `condition` holds.
  private func until(_ condition: () -> Bool) async {
    for _ in 0..<200 where !condition() { await Task.yield() }
  }

  @Test func withNothingOfferedItReturnsAtOnceAndMakesNoSheet() async {
    var made = 0
    await manager().compactBeforeLeaving(
      restarting: false, harnesses: [FakeHarness(offers: false)],
      sheet: {
        made += 1
        return FakeSheet()
      })
    #expect(made == 0)
  }

  @Test func theSheetNamesTheAgentsAndGoesWhenTheyHaveAnswered() async {
    let manager = manager()
    let harness = FakeHarness()
    let sheet = FakeSheet()
    let leaving = Task { @MainActor in
      await manager.compactBeforeLeaving(restarting: false, harnesses: [harness], sheet: { sheet })
    }
    await until { harness.asked == 1 }
    harness.progress?(0, 2)
    #expect(sheet.shown == ["Compacting 0 of 2 agents before quitting"])
    harness.answer?(PrepareColdAnswer(compacted: 2))
    await leaving.value
    #expect(sheet.closed >= 1)
    #expect(manager.prepareColdRun == nil)
  }

  @Test func aRestartSaysRestarting() async {
    let manager = manager()
    let harness = FakeHarness()
    let sheet = FakeSheet()
    let leaving = Task { @MainActor in
      await manager.compactBeforeLeaving(restarting: true, harnesses: [harness], sheet: { sheet })
    }
    await until { harness.asked == 1 }
    harness.progress?(1, 1)
    #expect(sheet.shown == ["Compacting 1 of 1 agent before restarting"])
    harness.answer?(PrepareColdAnswer(compacted: 1))
    await leaving.value
  }

  @Test func aQuickAnswerWithNothingToCompactShowsNoSheet() async {
    let manager = manager()
    let harness = FakeHarness()
    let sheet = FakeSheet()
    let leaving = Task { @MainActor in
      await manager.compactBeforeLeaving(restarting: false, harnesses: [harness], sheet: { sheet })
    }
    await until { harness.asked == 1 }
    harness.answer?(PrepareColdAnswer(skipped: ["same-prefix": 4]))
    await leaving.value
    #expect(sheet.shown.isEmpty)
  }

  @Test func quitNowLeavesAtOnce() async {
    let manager = manager()
    let harness = FakeHarness()
    let sheet = FakeSheet()
    let leaving = Task { @MainActor in
      await manager.compactBeforeLeaving(restarting: false, harnesses: [harness], sheet: { sheet })
    }
    await until { harness.asked == 1 }
    harness.progress?(0, 3)
    sheet.quitNow?()
    await leaving.value
    #expect(manager.prepareColdRun == nil)
  }

  @Test func aQuitCompactsFirstThenQuitsAgainWithTheQuestionAnswered() async {
    let manager = manager()
    let harness = FakeHarness()
    var quits = 0
    let first = manager.compactBeforeQuit(
      source: .human, harnesses: [harness], sheet: { FakeSheet() }, quit: { quits += 1 })
    #expect(first, "the quit waits for the compaction")
    await until { harness.asked == 1 }
    harness.answer?(PrepareColdAnswer(compacted: 1))
    await until { quits == 1 }
    #expect(quits == 1)
    #expect(manager.takeQuitAnswer() == .human, "the question is not asked again")
    let again = manager.compactBeforeQuit(
      source: .human, harnesses: [harness], sheet: { FakeSheet() }, quit: { quits += 1 })
    #expect(!again, "the second quit goes on")
    #expect(harness.asked == 1, "asked once")
  }

  @Test func aLogoutOrShutDownNeverWaitsForTheCompaction() {
    let harness = FakeHarness()
    let go = manager().compactBeforeQuit(
      source: .human, systemQuit: true, harnesses: [harness], quit: {})
    #expect(!go)
    #expect(harness.asked == 0, "nothing asked")
  }

  @Test func aLogoutDuringTheCompactionEndsItAndTheQuitIsNotAskedAgain() async {
    let manager = manager()
    let harness = FakeHarness()
    var quits = 0
    let held = manager.compactBeforeQuit(
      source: .human, harnesses: [harness], sheet: { FakeSheet() }, quit: { quits += 1 })
    #expect(held)
    await until { harness.asked == 1 }
    harness.progress?(0, 2)
    manager.endCompactionForSystemQuit()
    #expect(manager.prepareColdRun == nil, "the run is over")
    for _ in 0..<20 { await Task.yield() }
    #expect(quits == 0, "the held quit is dropped for the system's")
    #expect(!manager.prepareColdDone)
    #expect(!manager.prepareColdAbandoned)
  }

  @Test func aSystemQuitDuringARestartsCompactionLeavesTheNextQuitItsCompaction() async {
    let manager = manager()
    let restartHarness = FakeHarness()
    let restart = Task { @MainActor in
      await manager.compactBeforeLeaving(
        restarting: true, harnesses: [restartHarness], sheet: { FakeSheet() })
    }
    await until { restartHarness.asked == 1 }
    manager.endCompactionForSystemQuit()
    await restart.value
    let harness = FakeHarness()
    var quits = 0
    let held = manager.compactBeforeQuit(
      source: .human, harnesses: [harness], sheet: { FakeSheet() }, quit: { quits += 1 })
    #expect(held)
    await until { harness.asked == 1 }
    harness.answer?(PrepareColdAnswer(compacted: 1))
    await until { quits == 1 }
    #expect(quits == 1, "the ordinary quit still comes")
  }

  @Test func theQuitReasonOfLoginwindowMakesASystemQuit() {
    let quit = QuitSource.Event(
      isQuit: true, senderPID: 1, senderBundleID: "com.apple.loginwindow", hasQuitReason: true)
    #expect(QuitSource.isSystemQuit(quit))
    var plain = quit
    plain.hasQuitReason = false
    #expect(!QuitSource.isSystemQuit(plain))
    #expect(!QuitSource.isSystemQuit(nil), "⌘Q has no event")
  }

  @Test func aRestartDuringAQuitsCompactionWaitsForIt() async {
    let manager = manager()
    let harness = FakeHarness()
    let sheet = FakeSheet()
    let first = Task { @MainActor in
      await manager.compactBeforeLeaving(restarting: false, harnesses: [harness], sheet: { sheet })
    }
    await until { harness.asked == 1 }
    var restartReturned = false
    let second = Task { @MainActor in
      await manager.compactBeforeLeaving(restarting: true, harnesses: [harness], sheet: { sheet })
      restartReturned = true
    }
    await until { manager.prepareColdWaiters.count == 1 }
    #expect(!restartReturned, "still compacting")
    harness.progress?(0, 1)
    harness.answer?(PrepareColdAnswer(compacted: 1))
    await first.value
    await second.value
    #expect(restartReturned)
    #expect(harness.asked == 1, "asked once")
  }

  @Test func aQuitWithNothingOfferedGoesOnAtOnce() {
    let go = manager().compactBeforeQuit(
      source: .human, harnesses: [FakeHarness(offers: false)], quit: {})
    #expect(!go)
  }
}
