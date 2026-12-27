import AppKit
import Foundation
import Testing

@testable import fx_macroscope

/// The CPU item's launch flags (round 7, 21 Nov; the row and list variants went with the
/// SwiftUI transcript, macs-5, 23 Nov): the flags as read from the defaults, and the
/// arithmetic behind the ones that have some.
@MainActor
struct CPUVariantsTests {
  /// Defaults of the test's own, empty, and removed afterwards.
  private func withDefaults(_ body: (UserDefaults) throws -> Void) throws {
    let name = "fx-macroscope-tests.cpu-variants.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    try body(defaults)
  }

  @Test func withNothingSetTheAppIsAsShipped() throws {
    try withDefaults { defaults in
      let variants = CPUVariants(defaults: defaults)
      #expect(variants == CPUVariants())
      #expect(variants.summary.isEmpty)
    }
  }

  @Test func everyFlagIsReadAndNamedInTheSummary() throws {
    try withDefaults { defaults in
      for key in CPUVariants.Key.allCases {
        switch key {
        case .rowCap: defaults.set(100, forKey: key.rawValue)
        case .mouseRate: defaults.set(30, forKey: key.rawValue)
        default: defaults.set(true, forKey: key.rawValue)
        }
      }
      let variants = CPUVariants(defaults: defaults)
      #expect(variants.rowCap == 100)
      #expect(variants.mouseRate == 30)
      #expect(variants.mouseNoForward && variants.mouseDeckHitTest)
      #expect(variants.mouseSkipWhileScrolling)
      #expect(variants.mouseLog && variants.trackingAreaLog)
      #expect(variants.staticMouseAsSet && variants.staticNoSelection)
      // Every key is in the summary, the two numbers with their values.
      let summary = variants.summary
      #expect(summary.count == CPUVariants.Key.allCases.count)
      #expect(summary.contains("CPURowCap=100"))
      #expect(summary.contains("CPUMouseMoveRate=30"))
      for key in CPUVariants.Key.allCases {
        #expect(summary.contains { $0.hasPrefix(key.rawValue) }, "\(key.rawValue)")
      }
    }
  }

  @Test func aNumberOutOfRangeIsNotSet() throws {
    try withDefaults { defaults in
      defaults.set(5, forKey: CPUVariants.Key.rowCap.rawValue)
      defaults.set(1000, forKey: CPUVariants.Key.mouseRate.rawValue)
      let variants = CPUVariants(defaults: defaults)
      #expect(variants.rowCap == nil)
      #expect(variants.mouseRate == nil)
      defaults.set(301, forKey: CPUVariants.Key.rowCap.rawValue)
      #expect(CPUVariants(defaults: defaults).rowCap == nil)
      defaults.set(20, forKey: CPUVariants.Key.rowCap.rawValue)
      #expect(CPUVariants(defaults: defaults).rowCap == 20)
    }
  }

  @Test func theRowCapOverrideBoundsTheHiddenCapToo() {
    #expect(PaneRowCap.caps(override: nil) == (300, 150))
    #expect(PaneRowCap.caps(override: 300) == (300, 150))
    #expect(PaneRowCap.caps(override: 150) == (150, 150))
    #expect(PaneRowCap.caps(override: 100) == (100, 100))
    #expect(PaneRowCap.caps(override: 50) == (50, 50))
  }

  @Test func theMouseMoveGateDeliversNoFasterThanItsRate() {
    var gate = MouseMoveGate(hertz: 30)
    #expect(gate.wait(at: 10) == 0, "the first move goes at once")
    gate.delivered(at: 10)
    #expect(abs(gate.wait(at: 10.01) - (1.0 / 30 - 0.01)) < 1e-9, "the rest of the interval")
    #expect(gate.wait(at: 10 + 1.0 / 30) == 0)
    #expect(gate.wait(at: 11) == 0)
    #expect(MouseMoveGate(hertz: 0).interval == 1, "a rate below one is one")
  }

  @Test func theLastScrollComingToRestIsTheMomentForThePointerUpdate() {
    final class Pane {}
    let (one, two) = (Pane(), Pane())
    var panes = ScrollingPanes()
    // Whether each phase change, in order, was the last scroll coming to rest.
    func rested(_ isIdle: Bool, _ pane: Pane) -> Bool {
      panes.phase(isIdle: isIdle, for: ObjectIdentifier(pane))
    }
    #expect(!panes.isAny)
    var rests = [rested(true, one)]
    #expect(rests == [false], "nothing was scrolling")
    rests = [rested(false, one), rested(false, one), rested(false, two)]
    #expect(rests == [false, false, false], "scrolls starting, and a phase within one")
    #expect(panes.isAny)
    rests = [rested(true, one)]
    #expect(rests == [false], "the other still scrolls")
    rests = [rested(true, two)]
    #expect(rests == [true], "the last one rests")
    #expect(!panes.isAny)
    rests = [rested(true, two)]
    #expect(rests == [false], "once")
  }

  @Test func aTrackingAreasOptionsAreNamed() {
    #expect(
      TrackingAreaLog.words([.mouseMoved, .activeAlways, .inVisibleRect])
        == "moved+activeAlways+inVisibleRect")
    #expect(TrackingAreaLog.words([.mouseEnteredAndExited, .activeInKeyWindow])
      == "enteredAndExited+activeInKeyWindow")
    let view = NSView(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
    let child = NSView(frame: view.bounds)
    view.addSubview(child)
    child.addTrackingArea(
      NSTrackingArea(
        rect: child.bounds, options: [.cursorUpdate, .activeInActiveApp], owner: child))
    #expect(
      TrackingAreaLog.lines(under: view)
        == ["NSView owner NSView options cursorUpdate+activeInActiveApp"])
  }
}
