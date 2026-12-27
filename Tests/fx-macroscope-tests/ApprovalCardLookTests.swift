import AppKit
import MicroProtocol
import Testing

@testable import fx_macroscope

/// The approval card's shape and heading, from the locked mockup's section 5 (020349 E,
/// `svg:778-803`): points from the bar's top, just under the rule (the mockup's y 403). The
/// drawn card is checked by `OutsideApprovalOrderTests` and package E's probes.
@MainActor
struct ApprovalCardLookTests {
  private typealias M = ApprovalCardMetrics

  @Test func twoCommandsSitWhereTheMockupPutsThem() {
    #expect(M.fieldTops(commands: 2) == [CGFloat(63), CGFloat(127)])
    #expect(M.ruleTop(commands: 2) == CGFloat(177))
    #expect(M.commentTop(commands: 2) == CGFloat(193))
    #expect(M.buttonsTop(commands: 2) == CGFloat(233))
    #expect(M.height(commands: 2) == CGFloat(279))
  }

  @Test func theFirstCaptionAndTheNextSitOnTheMockupsBaselines() {
    // The first caption's baseline is 55; the next one's is 22 under the field above.
    let tops = M.fieldTops(commands: 2)
    #expect(tops[0] - M.captionToField == CGFloat(55))
    #expect(tops[1] - M.captionToField == tops[0] + M.fieldHeight + M.fieldToCaption)
  }

  @Test func aSoleCommandHasNoCaptionRow() {
    #expect(M.fieldTops(commands: 1) == [CGFloat(45)])
    // Heading 45, field 34, rule gap 16, rule 1, comment gap 15, comment 30, gap 10,
    // buttons 30, bottom 16.
    let expected: CGFloat = 197
    #expect(M.height(commands: 1) == expected)
  }

  @Test func theMockupsButtonsKeepItsWidths() {
    #expect(M.buttonWidth("Deny") == CGFloat(64))
    #expect(M.buttonWidth("Approve for 5 Minutes") == CGFloat(168))
    #expect(M.buttonWidth("Approve") == CGFloat(84))
    #expect(M.buttonWidth("Approve reads on example.com") == nil)
  }

  /// The heading's runs: each one's words, and whether it is bold.
  private func runs(_ text: AttributedString) -> (words: [String], bold: [Bool]) {
    let all = text.runs.map {
      (String(text[$0.range].characters), $0.inlinePresentationIntent == .stronglyEmphasized)
    }
    return (all.map(\.0), all.map(\.1))
  }

  @Test func anUnsandboxedCallIsHeadedByItsNameInBoldThenWhereItRuns() {
    let heading = ApprovalCard.heading(
      waiting: ApprovalWaitingCall(tool: "run-shell", unsandboxed: true), fallback: "Approve?")
    let (words, bold) = runs(heading)
    #expect(words == ["run-shell", " needs your approval to run outside the sandbox"])
    #expect(bold == [true, false])
  }

  @Test func aSandboxedCallOnlyNeedsApproval() {
    let heading = ApprovalCard.heading(
      waiting: ApprovalWaitingCall(tool: "chrome-open", unsandboxed: false), fallback: "Approve?")
    let (words, bold) = runs(heading)
    #expect(words == ["chrome-open", " needs your approval"])
    #expect(bold == [true, false])
  }

  @Test func aCardWithNoWaitingCallKeepsScopekitsHeadingInBold() {
    let (words, bold) = runs(ApprovalCard.heading(waiting: nil, fallback: "Choose"))
    #expect(words == ["Choose"])
    #expect(bold == [true])
  }

  /// A transcript holding one tool banner, as MICA sends it.
  private func transcript(
    _ banner: MicaMessage
  ) -> MicaTranscript {
    let pane = ProtocolPane(activityInterval: 3600)
    pane.transcript.apply(.message(banner))
    return pane.transcript
  }

  @Test func theWaitingCallTakesMicasSandboxFlag() throws {
    let command = "macmon pipe -s 1 --soc-info\npmset -g therm"
    let found = ApprovalWaitingCall(
      transcript(
        .toolBanner(
          name: "RUN SHELL", args: command, attention: .plain, tool: "run-shell",
          arguments: ["command": .string(command)], call: "n4", sandboxed: false)))
    let call = try #require(found)
    #expect(call.tool == "run-shell")
    #expect(call.unsandboxed)
    #expect(call.glyph == .terminal)
  }

  @Test func withNoFlagTheCallsOwnArgumentSays() throws {
    let found = ApprovalWaitingCall(
      transcript(
        .toolBanner(
          name: "RUN SHELL", args: "git push", attention: .plain, tool: "run-shell",
          arguments: ["command": .string("git push"), "unsandboxed": .bool(true)], call: "c1")))
    #expect(found?.tool == "run-shell")
    #expect(found?.unsandboxed == true)
    let sandboxed = ApprovalWaitingCall(
      transcript(.toolBanner(name: "RUN SHELL", args: "git push", attention: .plain, call: "c2")))
    #expect(sandboxed?.tool == "run-shell")
    #expect(sandboxed?.unsandboxed == false)
  }

  /// S5.3 (020349): the card splits the waiting call's own command, never the line its
  /// `unsandboxed: true` adds to the display arguments.
  @Test func theCardSplitsTheCommandArgumentAlone() throws {
    let found = ApprovalWaitingCall(
      transcript(
        .toolBanner(
          name: "RUN SHELL", args: "system_profiler SPDisplaysDataType\nunsandboxed: true", attention: .plain,
          tool: "run-shell",
          arguments: ["command": .string("system_profiler SPDisplaysDataType"), "unsandboxed": .bool(true)],
          call: "c4")))
    let call = try #require(found)
    let commands = ToolCallsLook.commands(in: call.args, arguments: call.arguments)
    #expect(commands == ["system_profiler SPDisplaysDataType"])
  }

  @Test func theIconIsTheCallsOwn() throws {
    let found = ApprovalWaitingCall(
      transcript(
        .toolBanner(
          name: "WRITE FILE", args: "~/.config/fx-agents/config.toml", attention: .plain,
          call: "c3", sandboxed: false)))
    let call = try #require(found)
    #expect(call.tool == "write-file")
    #expect(call.glyph == .pencil)
  }

  @Test func noCallMeansNoWaitingCall() {
    let pane = ProtocolPane(activityInterval: 3600)
    #expect(ApprovalWaitingCall(pane.transcript) == nil)
  }
}
