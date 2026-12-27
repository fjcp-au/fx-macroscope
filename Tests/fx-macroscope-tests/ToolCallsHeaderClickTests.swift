import Testing

@testable import fx_macroscope

/// A click on the details panel's header asks the transcript to scroll the picked cell back
/// into view (113518).
@MainActor
struct ToolCallsHeaderClickTests {
  @Test func eachHeaderClickIsOneRequest() {
    let pick = ToolCallsPick()
    #expect(pick.scrollBackRequests == 0)
    pick.requestScrollBack()
    pick.requestScrollBack()
    #expect(pick.scrollBackRequests == 2)
  }

  @Test func aControllerThatStartsAfterClicksSeesNoNewRequest() {
    let pick = ToolCallsPick()
    pick.requestScrollBack()
    let startedWith = pick.scrollBackRequests
    #expect(!pick.hasRequests(after: startedWith), "clicks from before it existed are not new")
    pick.requestScrollBack()
    #expect(pick.hasRequests(after: startedWith))
  }

  @Test func theHeaderSaysWhatAClickDoes() {
    #expect(ToolCallsLook.scrollBackHelp.contains("transcript"))
  }
}
