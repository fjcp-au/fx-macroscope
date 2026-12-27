import Darwin
import MacsTestSupport
import Testing

@Suite(.enabled(if: outsideTestsEnabled, "needs a real PTY; run via swift-test-outside"))
struct OutsidePTYTests {

  @Test func canOpenPTY() {
    var primary: Int32 = -1
    var replica: Int32 = -1
    let result = openpty(&primary, &replica, nil, nil, nil)
    defer {
      if primary >= 0 { close(primary) }
      if replica >= 0 { close(replica) }
    }
    #expect(result == 0, "openpty failed: errno \(errno)")
  }
}
