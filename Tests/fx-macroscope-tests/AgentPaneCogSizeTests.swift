import AppKit
import SwiftUI
import Testing

@testable import fx_macroscope

/// The sidebar's icon size reaches the transcript's working cog (item 131522): the body's
/// state, its observation, the container and the controller; a pane shown in its place
/// takes the same size. No window: the bar's island is never drawn, so nothing writes the
/// size back over the test's.
@MainActor
struct AgentPaneCogSizeTests {
  private func wait(for what: String, until done: () -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(5)
    while !done() {
      try #require(ContinuousClock.now < deadline, "\(what): not within 5 s")
      try await Task.sleep(for: .milliseconds(20))
    }
  }

  @Test func theIconSizeReachesTheTranscriptsCogAndAPaneShownInItsPlace() async throws {
    let body = AgentPaneBodyView(pane: ProtocolPane(activityInterval: 3600))
    defer { body.tearDown() }
    #expect(body.transcriptView.rows.cogSide == StaticWorkingRow.mediumCogSide)

    body.bodyState.rowSize = .large
    try await wait(for: "the large cog") { body.transcriptView.rows.cogSide == 18 }

    body.show(ProtocolPane(activityInterval: 3600), shown: true)
    #expect(body.transcriptView.rows.cogSide == 18)

    body.bodyState.rowSize = .small
    try await wait(for: "the small cog") { body.transcriptView.rows.cogSide == 14 }
  }
}
