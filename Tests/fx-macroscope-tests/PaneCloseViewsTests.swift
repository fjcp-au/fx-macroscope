import Testing

@testable import fx_macroscope

/// A dropped pane tears its views down once, so the transcript saves its place
/// (macs/reviewer-2's finding 5).
@MainActor
struct PaneCloseViewsTests {
  @Test func closingRunsEachViewsHandlerOnce() {
    let pane = ProtocolPane()
    var closed = 0
    pane.onCloseViews { closed += 1 }
    pane.onCloseViews { closed += 10 }
    pane.closeViews()
    #expect(closed == 11)
    pane.closeViews()
    #expect(closed == 11)
  }
}
