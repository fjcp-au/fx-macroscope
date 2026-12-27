import Foundation
import Testing

@testable import fx_macroscope
import MacsModel
import MacsTerminal

@MainActor
struct FakePaneContractTests {
  @Test func fakePaneRecordsCallsAndForwardsEvents() {
    let factory = FakeSessionPaneFactory()
    let pane = factory.makePane()
    var events: [SessionEvent] = []
    pane.onEvent = { events.append($0) }
    pane.start(.microAgent(in: URL(fileURLWithPath: "/tmp"), inheriting: [:]))
    #expect(pane.isRunning)
    pane.send("hi")
    pane.resize(columns: 80, rows: 24)
    let fake = factory.made[0]
    fake.emit(.output)
    fake.emit(.exited(code: 0))
    #expect(!pane.isRunning)
    #expect(events == [.output, .exited(code: 0)])
    #expect(fake.sent == ["hi"])
    #expect(fake.sizes.first?.columns == 80)
    pane.terminate()
    #expect(fake.terminateCount == 1)
  }
}
