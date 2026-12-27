import AppKit
import MicroProtocol
import Testing

@testable import fx_macroscope

/// Clicking the working row picks Model Output for the detail panel (094509): the pick and its
/// clearing, the row's mark, and the panel's words.
@MainActor
struct ModelOutputPickTests {
  @Test func theClickPicksModelOutputAndMarksTheWorkingRowNotACall() throws {
    let pick = ToolCallsPick()
    pick.onScreen = true
    pick.showModelOutput()
    #expect(pick.modelOutput)
    #expect(pick.markedWorking)
    #expect(pick.markedEntry(in: nil) == nil)
    #expect(pick.entry == nil)
  }

  @Test func withTheTabHiddenTheWorkingRowIsNotMarked() {
    let pick = ToolCallsPick()
    pick.showModelOutput()
    #expect(!pick.markedWorking)
  }

  @Test func pickingAnEntryOrFollowClearsIt() {
    let pick = ToolCallsPick()
    pick.showModelOutput()
    pick.entry = 7
    #expect(!pick.modelOutput)
    #expect(pick.entry == 7)
    pick.showModelOutput()
    #expect(pick.entry == nil)
    pick.follow()
    #expect(!pick.modelOutput)
  }

  @Test func aNewTurnClearsTheModelOutputPickEvenWithNoViewShowing() {
    let pick = ToolCallsPick()
    pick.showModelOutput()
    pick.turnChanged(working: false)
    #expect(pick.modelOutput, "no turn started")
    pick.turnChanged(working: true)
    #expect(!pick.modelOutput)
  }

  @Test func aTurnAlreadyRunningWhenPickedDoesNotClearIt() {
    let transcript = MicaTranscript()
    transcript.started()
    #expect(transcript.isWorking)
    let pick = ToolCallsPick()
    pick.showModelOutput(watching: transcript)
    pick.turnChanged(working: transcript.isWorking)
    #expect(pick.modelOutput)
  }

  @Test func theWatchClearsThePickWhenAWatchedTranscriptStartsATurn() async {
    let transcript = MicaTranscript()
    let pick = ToolCallsPick()
    pick.showModelOutput(watching: transcript)
    // Clicking again keeps the one watch.
    pick.showModelOutput(watching: transcript)
    transcript.started()
    for _ in 0..<50 where pick.modelOutput { try? await Task.sleep(for: .milliseconds(20)) }
    #expect(!pick.modelOutput)
  }

  @Test func theMarkedWorkingRowDrawsAnOutlineAndAnUnmarkedOneDoesNot() {
    func drawn(marked: Bool) -> Bool {
      let row = StaticWorkingRow(working: true, dotTimes: [], banked: 0, rate: nil, shown: true)
      row.isMarked = marked
      _ = row.layout(forWidth: 300)
      let rep = row.bitmapImageRepForCachingDisplay(in: row.bounds)!
      row.cacheDisplay(in: row.bounds, to: rep)
      // The outline's pixel, on the row top edge, clear of the cog, is opaque only when marked.
      return (rep.colorAt(x: rep.pixelsWide * 3 / 4, y: 1)?.alphaComponent ?? 0) > 0.5
    }
    #expect(drawn(marked: true))
    #expect(!drawn(marked: false))
  }

  /// The marked working row takes any picked cell's look (020349 on 094509): `clickedFill`
  /// inside the accent outline.
  @Test func theMarkedWorkingRowIsFilledAsAPickedCell() throws {
    let row = StaticWorkingRow(working: true, dotTimes: [], banked: 0, rate: nil, shown: true)
    row.isMarked = true
    _ = row.layout(forWidth: 300)
    let rep = try #require(row.bitmapImageRepForCachingDisplay(in: row.bounds))
    row.cacheDisplay(in: row.bounds, to: rep)
    let inside = try #require(rep.colorAt(x: rep.pixelsWide - 20, y: rep.pixelsHigh / 2)?.usingColorSpace(.sRGB))
    let fill = try #require(StaticTranscriptStyle.clickedFill.usingColorSpace(.sRGB))
    #expect(abs(inside.redComponent - fill.redComponent) < 0.03)
    #expect(abs(inside.greenComponent - fill.greenComponent) < 0.03)
    #expect(abs(inside.blueComponent - fill.blueComponent) < 0.03)
  }

  /// Model Output's panel has a band of its own, with the sparkle, and a label like the
  /// other parts' (020349 on 094509).
  @Test func modelOutputHasItsOwnBandAndLabel() {
    #expect(ToolCallsBand.modelOutput != .empty)
    #expect(NSImage(systemSymbolName: ModelOutputLook.sparkleSymbol, accessibilityDescription: nil) != nil)
    #expect(ModelOutputLook.label == "Thinking and reply")
  }

  @Test func withNoOutputThePanelSaysSo() {
    #expect(ModelOutputLook.text(of: nil) == ModelOutputLook.emptyWords)
    #expect(ModelOutputLook.title(agent: "engineer") == "engineer · Model Output")
    #expect(ModelOutputLook.title(agent: "") == "Model Output")
  }
}
