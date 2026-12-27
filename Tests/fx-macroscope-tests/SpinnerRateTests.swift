import MicroProtocol
import SwiftUI
import Testing

@testable import fx_macroscope

/// The capped updates (`RateCap`) and the busy rings' liveness.
@MainActor
struct SpinnerRateTests {
  @Test func aRateCapSpacesItsEvents() {
    var cap = RateCap(gap: 0.25)
    // `allow` mutates, and `#expect` takes its argument as immutable: call it outside.
    let first = cap.allow(at: 5.0)
    let tooSoon = cap.allow(at: 5.2)
    let later = cap.allow(at: 5.3)
    let forced = cap.allow(at: 5.31, force: true)
    #expect(first)
    #expect(!tooSoon)
    #expect(later)
    #expect(forced)
  }

  /// A busy label in a hidden pane (`.opacity(0)`, which scopekit's indicator can't see)
  /// is built not live, so its ring does not turn.
  @Test func aBusyLabelCarriesWhetherItsRingTurns() {
    #expect(BusyLabel("Opening…").live)
    #expect(!BusyLabel("Opening…", live: false).live)
  }

  /// A file session's transcript sits in a row hidden with `.opacity(0)`: `ContentView`
  /// sets `paneShown` false there, and the transcript's rings read it. Shown is the default.
  @Test func aPaneIsShownUnlessItsRowSaysOtherwise() {
    #expect(EnvironmentValues().paneShown)
    var values = EnvironmentValues()
    values.paneShown = false
    #expect(!values.paneShown)
  }
}

/// `PaneRowCap`: with no flag set both caps are unbounded (macs-5); under a cap, a hidden
/// pane's transcript stays within the smaller one. The capped cases set the shipped caps
/// by hand, never loop to the launch caps: unbounded, those are a million rows.
@MainActor
struct PaneRowCapTests {
  private static let shipped = PaneRowCap.caps(override: nil)

  @Test func withNoFlagBothPanesAreUnbounded() {
    #expect(CPUVariants.launch.rowCap == nil, "the test run sets no row cap")
    #expect(PaneRowCap.maxEntries(visible: true) == PaneRowCap.unbounded)
    #expect(PaneRowCap.maxEntries(visible: false) == PaneRowCap.unbounded)
    #expect(Self.shipped.hidden < Self.shipped.shown, "under a cap a hidden pane keeps fewer")
  }

  @Test func aHiddenTranscriptStaysWithinItsCap() {
    let transcript = MicaTranscript()
    transcript.maxEntries = Self.shipped.hidden
    for index in 0..<(Self.shipped.hidden * 3) { transcript.note("row \(index)") }
    #expect(transcript.entries.count == Self.shipped.hidden)
    // Shown again, it grows back to the shown cap and no further.
    transcript.maxEntries = Self.shipped.shown
    for index in 0..<(Self.shipped.shown * 2) { transcript.note("more \(index)") }
    #expect(transcript.entries.count == Self.shipped.shown)
  }

  @Test func anUnboundedHiddenIdlePaneKeepsEveryRow() {
    let transcript = MicaTranscript()
    transcript.maxEntries = PaneRowCap.unbounded
    for index in 0..<450 { transcript.note("row \(index)") }
    #expect(PaneRowCap.apply(to: transcript, visible: false, idle: true) == 0)
    #expect(PaneRowCap.apply(to: transcript, visible: true, idle: true) == 0)
    #expect(transcript.entries.count == 450)
  }

  /// The trim `apply` does under a cap: newest rows kept, a second call drops nothing.
  @Test func aTrimKeepsTheNewestRows() {
    let transcript = MicaTranscript()
    transcript.maxEntries = Self.shipped.shown
    for index in 0..<Self.shipped.shown { transcript.note("row \(index)") }
    #expect(transcript.trimEarlier(to: Self.shipped.hidden) == Self.shipped.shown - Self.shipped.hidden)
    #expect(transcript.entries.count == Self.shipped.hidden)
    #expect(transcript.entries.last?.content == .status("row \(Self.shipped.shown - 1)"))
    #expect(transcript.trimEarlier(to: Self.shipped.hidden) == 0)
  }

  /// The wiring: the deck's `show` sets each pane's cap by whether it is the shown one.
  @Test func theDeckCapsTheHiddenPaneAndLiftsTheShownOne() {
    let first = ProtocolPane(activityInterval: 3600)
    let second = ProtocolPane(activityInterval: 3600)
    let deck = PaneDeck()
    deck.show(first, among: [first, second])
    #expect(first.transcript.maxEntries == PaneRowCap.shown)
    #expect(second.transcript.maxEntries == PaneRowCap.hidden)
    deck.show(second, among: [first, second])
    #expect(first.transcript.maxEntries == PaneRowCap.hidden)
    #expect(second.transcript.maxEntries == PaneRowCap.shown)
  }
}

/// `RunningIndicatorPolicy`: when a row's spinner turns.
struct RunningIndicatorPolicyTests {
  @Test func aCommandOfAnEndedSessionIsNotRunning() {
    for origin: ShellOrigin? in [.agent, .human, .humanShared, nil] {
      #expect(!RunningIndicatorPolicy.isLive(origin: origin, sessionRunning: false, turnOpen: true))
    }
  }

  @Test func anAgentsCallNeedsItsTurnToBeOpen() {
    #expect(RunningIndicatorPolicy.isLive(origin: .agent, sessionRunning: true, turnOpen: true))
    #expect(!RunningIndicatorPolicy.isLive(origin: .agent, sessionRunning: true, turnOpen: false))
  }

  @Test func aDollarLineRunsOutsideAnyTurn() {
    for origin: ShellOrigin? in [.human, .humanShared, nil] {
      #expect(RunningIndicatorPolicy.isLive(origin: origin, sessionRunning: true, turnOpen: false))
    }
  }

  @Test func theTurnStaysOpenAtAnApprovalOrAReplyGate() {
    // A call can still be running while another waits at one of these.
    let gates: [MicaTranscript.Gate?] = [
      nil, .approve(command: "ls", detail: ""), .reply(request: "which?"),
      .shell(command: "ls", shared: false, cwd: "."),
    ]
    for gate in gates {
      #expect(RunningIndicatorPolicy.turnOpen(running: true, asleep: false, gate: gate))
    }
  }

  @Test func theTurnIsClosedAtThePromptAsleepOrEnded() {
    #expect(!RunningIndicatorPolicy.turnOpen(running: true, asleep: false, gate: .prompt))
    #expect(!RunningIndicatorPolicy.turnOpen(running: true, asleep: true, gate: nil))
    #expect(!RunningIndicatorPolicy.turnOpen(running: false, asleep: false, gate: nil))
  }
}
