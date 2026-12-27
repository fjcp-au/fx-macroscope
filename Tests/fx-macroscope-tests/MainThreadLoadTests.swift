import AppKit
import Foundation
import MacsModel
import Observation
import Testing

@testable import MacsTerminal
@testable import fx_macroscope

/// The main thread's load from agents' output (item 115118; fx-agents-arch's
/// `docs/analyses/20261206113532-macs-maha-cpu.md`): an output line changes nothing the
/// whole window watches, saves no window record and syncs no attached file; the composer
/// doesn't lay its text out again for a height it has measured. Each test prints its figure
/// (`MEASURE:`), the before and after kept in the item's report.
@MainActor
struct MainThreadLoadTests {
  let factory = FakeSessionPaneFactory()
  let model: AppModel
  let ws = URL(fileURLWithPath: "/tmp/ws-load")

  init() {
    model = AppModel(factory: factory, validate: { .success($0) })
  }

  /// Set when a watched value changes.
  private final class Flag: @unchecked Sendable { var value = false }

  /// Of `times` runs of `step`, how many change `store.sessions`, watched afresh before
  /// each, as the app's observers watch again after each change.
  private func sessionsChanges(times: Int = 1, _ step: () -> Void) -> Int {
    var changes = 0
    for _ in 0..<times {
      let fired = Flag()
      withObservationTracking { _ = model.store.sessions } onChange: { fired.value = true }
      step()
      if fired.value { changes += 1 }
    }
    return changes
  }

  /// The app's whole-window observers watch `store.sessions`: output alone must not change it.
  @Test func outputLinesLeaveTheSessionsAlone() throws {
    model.openMicroSpace(at: ws)
    let pane = try #require(factory.made.first)
    pane.emit(.output)  // the first line ends `.starting`: a real change
    let lines = 1000
    let changes = sessionsChanges(times: lines) { pane.emit(.output) }
    print("MEASURE: \(changes) changes to store.sessions for \(lines) output lines")
    #expect(changes == 0)
  }

  /// A statement that restates the activity the session has changes nothing.
  @Test func aRepeatedStatementLeavesTheSessionsAlone() throws {
    model.openMicroSpace(at: ws)
    let id = try #require(model.store.selectedSessionID)
    model.store.recordActivity(id, stated: .working)
    let changes = sessionsChanges(times: 100) { model.store.recordActivity(id, stated: .working) }
    print("MEASURE: \(changes) changes to store.sessions for 100 repeated statements")
    #expect(changes == 0)
    #expect(sessionsChanges { model.store.recordActivity(id, stated: .idle) } == 1)
  }

  /// Output saves no window record (`onSelectionChanged`) and syncs no attached file; a
  /// real change, a new selection, still saves.
  @Test func outputLinesSaveNoWindowRecord() async throws {
    model.openMicroSpace(at: ws)
    let pane = try #require(factory.made.first)
    pane.emit(.output)
    try await Task.sleep(for: .milliseconds(50))
    var saves = 0
    model.onSelectionChanged = { saves += 1 }
    let lines = 200
    for _ in 0..<lines {
      pane.emit(.output)
      try await Task.sleep(for: .milliseconds(1))
    }
    try await Task.sleep(for: .milliseconds(50))
    print("MEASURE: \(saves) window-record saves for \(lines) output lines")
    #expect(saves == 0)

    model.openMicroSpace(at: URL(fileURLWithPath: "/tmp/ws-load-2"))
    try await Task.sleep(for: .milliseconds(50))
    #expect(saves >= 1, "a new selection is saved")
  }

  /// A change the records don't keep (the agent's activity) saves none either: only a
  /// change to the store's shape does.
  @Test func anActivityChangeSavesNoWindowRecord() async throws {
    model.openMicroSpace(at: ws)
    let id = try #require(model.store.selectedSessionID)
    // The first sign of life ends `.starting`: a real change, saved before the count.
    model.store.recordActivity(id, stated: .idle)
    try await Task.sleep(for: .milliseconds(50))
    #expect(model.store.session(id)?.state == .running)
    var saves = 0
    model.onSelectionChanged = { saves += 1 }
    for step in 0..<20 {
      model.store.recordActivity(id, stated: step.isMultiple(of: 2) ? .working : .idle)
      try await Task.sleep(for: .milliseconds(1))
    }
    try await Task.sleep(for: .milliseconds(50))
    print("MEASURE: \(saves) window-record saves for 20 activity changes")
    #expect(saves == 0)
  }

  /// The composer is measured at every SwiftUI layout pass; the same text at the same
  /// width is laid out once.
  @Test func theComposerMeasuresTheSameTextOnce() {
    let font = ComposerTextView.font
    let text = String(repeating: "a line of the composer's text ", count: 8)
    let calls = 2000
    let clock = ContinuousClock()
    var height: CGFloat = 0
    let layoutsBefore = ComposerTextMetrics.layouts
    let elapsed = clock.measure {
      for _ in 0..<calls {
        height = ComposerTextMetrics.fieldHeight(of: text, width: 320, font: font, maxLines: 8)
      }
    }
    print("MEASURE: \(elapsed) for \(calls) composer measurements of the same text")
    #expect(height > ComposerTextMetrics.lineHeight(font))
    #expect(elapsed < .milliseconds(50), "took \(elapsed)")
    #expect(ComposerTextMetrics.layouts - layoutsBefore <= 1)
  }
}
