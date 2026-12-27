import Foundation
import MacsModel
import Testing

@testable import fx_macroscope

/// The attention log names what a banner was about (083017, macs-1): which agent, in which
/// microspace, under which harness session, and the banner's title.
@MainActor
struct AttentionLogLineTests {
  let model = AppModel(
    factory: FakeSessionPaneFactory(), validate: { .success($0) },
    notifier: FakeAttentionNotifier())
  let folder = URL(fileURLWithPath: "/tmp/ws-attention-log")

  /// A session with a name and a microspace: the ask line names both, and the title.
  @Test func theAskLineNamesTheAgentItsMicrospaceAndTheTitle() throws {
    let microspace = model.store.openMicroSpace(at: folder)
    let id = try #require(model.newSession(in: microspace.id))
    model.store.renameSession(id, to: "engineer")
    let line = AttentionLogLine.ask(
      id, agent: model.attentionLogAgent(id), title: "ws-attention-log", onScreen: false,
      elsewhere: false, duplicate: false)
    #expect(
      line
        == "ask \(id.uuidString) agent \"engineer\" microspace \"\(microspace.title)\""
        + " title \"ws-attention-log\" onScreen false elsewhere false duplicate false")
  }

  /// maha's session id joins the line where the pane runs in the harness.
  @Test func theAskLineGivesTheHarnessSession() {
    let id = UUID()
    let agent = AttentionLogLine.Agent(name: "s58 agent", microspace: "mics", harnessSession: "s58")
    #expect(
      AttentionLogLine.ask(
        id, agent: agent, title: "mics", onScreen: true, elsewhere: false, duplicate: true)
        == "ask \(id.uuidString) agent \"s58 agent\" microspace \"mics\" session s58"
        + " title \"mics\" onScreen true elsewhere false duplicate true")
  }

  /// A session that has gone still logs its id and the title.
  @Test func aGoneSessionLogsItsIdAndTitle() {
    let id = UUID()
    #expect(model.attentionLogAgent(id) == nil)
    #expect(
      AttentionLogLine.ask(
        id, agent: nil, title: "t", onScreen: false, elsewhere: true, duplicate: false)
        == "ask \(id.uuidString) title \"t\" onScreen false elsewhere true duplicate false")
  }

  /// 110830: a banner not posted logs why.
  @Test func aSkippedBannerLogsItsReason() {
    let id = UUID()
    #expect(
      AttentionLogLine.skipped(id, why: "the agent shows in the frontmost active window")
        == "ask \(id.uuidString) no banner: the agent shows in the frontmost active window")
  }

  /// The system's acceptance says the title shown, quotes and line breaks escaped.
  @Test func theAcceptedLineGivesTheTitle() {
    #expect(
      AttentionLogLine.accepted("A1", title: "say \"hi\"\nnow")
        == "notify A1: accepted by the system, title \"say \\\"hi\\\"\\nnow\"")
  }

  /// A carriage return, any other control character and a line separator are escaped
  /// too, so nothing a pane paints breaks or overwrites the line.
  @Test func everyControlCharacterIsEscaped() {
    #expect(
      AttentionLogLine.quoted("a\rb\tc\u{1B}d\u{2028}e\\f")
        == "\"a\\rb\\tc\\u{1b}d\\u{2028}e\\\\f\"")
  }
}
