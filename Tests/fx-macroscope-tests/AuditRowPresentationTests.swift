import Foundation
import MacroHarness
import Testing

@testable import fx_macroscope

/// The Audit trail row's cells (the Audit trail design, step 1): each kind's Action, each
/// Result flag, the Agent cell and the time formats.
struct AuditRowPresentationTests {
  private static let singapore = TimeZone(identifier: "Asia/Singapore")!
  private static let sydney = TimeZone(identifier: "Australia/Sydney")!
  private static let microspace = "/Users/me/Development/fx-agents/fx-macroscope"

  /// Monday 30 Nov 2026, 15:00 in Singapore.
  private static let context = AuditRowPresentation.Context(
    now: AuditEntry(seq: 0, at: "2026-11-30 15:00:00+08:00", kind: "mail").date!, timeZone: singapore,
    home: "/Users/me")

  private static func entry(
    _ kind: String, seq: Int = 7, at: String = "2026-11-30 14:05:12+08:00",
    agent: String? = "macs/engineer", fields: [String: AuditValue] = [:]
  ) -> AuditEntry {
    AuditEntry(
      seq: seq, at: at, kind: kind, agent: agent, conversation: "2026-11-30-205032+0800",
      microspace: microspace, fields: fields)
  }

  private static func call(_ tool: String, _ args: [String: AuditValue], outcome: String = "ok")
    -> AuditEntry
  {
    entry(
      "tool-call",
      fields: ["tool": .string(tool), "args": .object(args), "outcome": .string(outcome)])
  }

  private static func cells(_ entry: AuditEntry, isNew: Bool = false) -> AuditRowPresentation {
    AuditRowPresentation(row: AuditTrailRow(entry: entry), isNew: isNew, context: context)
  }

  private static func cells(_ row: AuditTrailRow) -> AuditRowPresentation {
    AuditRowPresentation(row: row, isNew: false, context: context)
  }

  // MARK: Time

  @Test func todayShowsTheClockToTheSecond() {
    #expect(Self.cells(Self.entry("mail")).time == "14:05:12")
  }

  @Test func theTimeIsShownInTheMacsZoneAndTheTooltipKeepsTheWrittenOffset() {
    let written = "2026-11-30 17:05:12+11:00"
    let cells = Self.cells(Self.entry("mail", at: written))
    #expect(cells.time == "14:05:12")
    #expect(cells.timeTip == written)
  }

  @Test func thisWeekShowsTheDayAndTheMinute() {
    #expect(Self.cells(Self.entry("mail", at: "2026-11-28 09:30:00+08:00")).time == "Sat 09:30")
    #expect(Self.cells(Self.entry("mail", at: "2026-11-29 23:59:00+08:00")).time == "Sun 23:59")
  }

  @Test func beforeThisWeekShowsTheDateAndTheMinute() {
    #expect(Self.cells(Self.entry("mail", at: "2026-11-23 14:05:00+08:00")).time == "23 Nov 14:05")
    #expect(Self.cells(Self.entry("mail", at: "2025-12-01 08:00:00+08:00")).time == "1 Dec 08:00")
  }

  @Test func aDayBoundaryIsTheMacsNotTheWriters() {
    // 00:30 on 1 Dec in Sydney is 21:30 on 30 Nov in Singapore: today here.
    let cells = Self.cells(Self.entry("mail", at: "2026-12-01 00:30:00+11:00"))
    #expect(cells.time == "21:30:00")
    let there = AuditRowPresentation.Context(
      now: Self.context.now, timeZone: Self.sydney, home: "/Users/me")
    let late = Self.entry("mail", at: "2026-11-29 22:00:00+08:00")
    #expect(Self.cells(late).time == "Sun 22:00")
    let inSydney = AuditRowPresentation(
      row: AuditTrailRow(entry: late), isNew: false, context: there)
    #expect(inSydney.time == "01:00:00", "01:00 on 30 Nov in Sydney: today there")
  }

  @Test func anUnreadableTimeIsShownAsWritten() {
    #expect(Self.cells(Self.entry("mail", at: "")).time == "")
    #expect(Self.cells(Self.entry("mail", at: "soon")).time == "soon")
  }

  // MARK: Agent and Seq

  @Test func theAgentCellIsTheCodeAndName() {
    let cells = Self.cells(Self.entry("tool-call"))
    #expect(cells.agent == "macs/engineer")
    #expect(cells.agentTip == "macs/engineer\nConversation 2026-11-30-205032+0800")
    #expect(cells.seq == "7")
  }

  @Test func aMailsAgentIsItsSenderAndAnEntryWithNoneShowsADash() {
    let mail = Self.entry("mail", agent: nil, fields: ["from": .string("arch"), "to": .string("macs")])
    #expect(Self.cells(mail).agent == "arch")
    let harness = Self.entry("harness", agent: nil, fields: ["event": .string("started")])
    #expect(Self.cells(harness).agent == AuditRowPresentation.noAgent)
    #expect(Self.cells(harness).agentTip == nil)
  }

  // MARK: Action

  @Test func runShellShowsTheCommandsFirstLineAndTheTooltipTheToolAndAll() {
    let cells = Self.cells(
      Self.call("run-shell", ["command": .string("git status --short\ncargo build")]))
    #expect(cells.action == "git status --short")
    #expect(cells.actionTip == "run-shell\ngit status --short\ncargo build")
  }

  @Test func theToolsPrefixAndUnsandboxedSuffixAreMatchedThrough() {
    let mcp = Self.call("mcp__mica__run-shell", ["command": .string("git push")])
    #expect(Self.cells(mcp).action == "git push")
    let old = Self.call("run-shell-unsandboxed", ["command": .string("rm -rf /tmp/x")])
    #expect(Self.cells(old).action == "rm -rf /tmp/x")
  }

  @Test func aFileToolShowsItsPathShortened() {
    let inside = Self.call("edit-file", ["path": .string(Self.microspace + "/Sources/a.swift")])
    #expect(Self.cells(inside).action == "$/Sources/a.swift")
    let home = Self.call("read-file", ["path": .string("/Users/me/.config/fx-agents/AGENTS.md")])
    #expect(Self.cells(home).action == "~/.config/fx-agents/AGENTS.md")
    let elsewhere = Self.call("write-file", ["path": .string("/etc/hosts")])
    #expect(Self.cells(elsewhere).action == "/etc/hosts")
    let sibling = Self.call("read-file", ["path": .string(Self.microspace + "-old/x")])
    #expect(Self.cells(sibling).action == "~/Development/fx-agents/fx-macroscope-old/x")
  }

  @Test func fetchURLShowsTheHost() {
    let cells = Self.cells(
      Self.call("fetch-url", ["url": .string("https://developer.apple.com/documentation/appkit")]))
    #expect(cells.action == "developer.apple.com")
  }

  @Test func mailToolsShowTheAddressOrTheMessageAnswered() {
    let send = Self.call("mail-send", ["address": .string("arch/comms")])
    #expect(Self.cells(send).action == "Mail to arch/comms")
    let reply = Self.call("mail-reply", ["message": .string("20261130150511-arch-macs.md")])
    #expect(Self.cells(reply).action == "Reply to 20261130150511-arch-macs")
  }

  @Test func anyOtherToolOrMissingArgsShowTheToolsName() {
    #expect(Self.cells(Self.call("git-commit", ["message": .string("x")])).action == "git-commit")
    #expect(Self.cells(Self.call("run-shell", [:])).action == "run-shell")
    let noArgs = Self.entry("tool-call", fields: ["tool": .string("mail-check")])
    #expect(Self.cells(noArgs).action == "mail-check")
    #expect(Self.cells(noArgs).actionTip == "mail-check")
  }

  @Test func aLoneApprovalAndALoneScriptRun() {
    let approval = Self.entry(
      "approval", fields: ["subject": .string("run-shell"), "answer": .string("approved")])
    #expect(Self.cells(approval).action == "Asked: run-shell")
    let script = Self.entry("script-run", fields: ["script": .string("publish-release")])
    #expect(Self.cells(script).action == "Script publish-release")
  }

  @Test func agentEventsInWords() {
    func action(_ fields: [String: AuditValue]) -> String {
      Self.cells(Self.entry("agent", fields: fields)).action
    }
    #expect(
      action([
        "event": .string("started"), "by": .string("arch/leadarch"), "role": .string("designer"),
      ]) == "Started by arch/leadarch as designer")
    #expect(action(["event": .string("started")]) == "Started")
    #expect(action(["event": .string("first-message")]) == "First message")
    #expect(action(["event": .string("resumed")]) == "Resumed")
    #expect(action(["event": .string("ended"), "reason": .string("crashed")]) == "Ended (crashed)")
    #expect(
      action([
        "event": .string("renamed"), "from": .string("2026-11-30-221534+0800"),
        "to": .string("2026-11-30-221534+0800-engineer-3"),
      ]) == "Renamed to engineer-3")
    #expect(
      action(["event": .string("archived"), "by": .string("someone")]) == "Archived by someone")
    #expect(action(["event": .string("hatched")]) == "hatched", "unknown: today's summary")
  }

  @Test func aMailEntryShowsWhereItWentAndTheTooltipItsID() {
    let mail = Self.entry(
      "mail", agent: nil,
      fields: ["from": .string("arch"), "to": .string("macs"), "id": .string("20261130150511")])
    let cells = Self.cells(mail)
    #expect(cells.action == "To macs")
    #expect(cells.actionTip == "To macs\nMessage 20261130150511")
    var subjected = mail
    subjected.fields["subject"] = .string("Carry on")
    #expect(Self.cells(subjected).action == "To macs: Carry on")
  }

  @Test func anyOtherKindKeepsTodaysSummary() {
    let harness = Self.entry("harness", agent: nil, fields: ["event": .string("started")])
    #expect(Self.cells(harness).action == "started")
  }

  @Test func aNotificationRowIsNotifiedWithItsSubject() throws {
    let asked = Self.entry(
      "notification",
      fields: [
        "event": .string("asked"), "ask": .int(4), "ask_kind": .string("approval"),
        "subject": .string("run-shell"),
      ])
    let row = try #require(AuditTrailRows.rows([asked]).first)
    try #require(row.notification != nil)
    let cells = Self.cells(row)
    #expect(cells.action == "Notified: run-shell")
    #expect(cells.symbol == "bell")
    #expect(cells.actionTip.hasPrefix("Approval: run-shell"))
  }

  // MARK: Result

  @Test func theOutcomeTakesItsTone() {
    #expect(Self.cells(Self.call("run-shell", [:])).result == [.init("ok")])
    #expect(Self.cells(Self.call("run-shell", [:], outcome: "error")).result == [.init("error", .red)])
    #expect(
      Self.cells(Self.call("run-shell", [:], outcome: "declined")).result == [.init("declined", .red)])
    #expect(
      Self.cells(Self.call("run-shell", [:], outcome: "interrupted")).result
        == [.init("interrupted", .orange)])
    #expect(Self.cells(Self.entry("agent", fields: ["event": .string("resumed")])).result.isEmpty)
  }

  @Test func theFlagsFollowTheOutcomeJoinedByADot() {
    var call = Self.call("run-shell", ["command": .string("git push")])
    call.fields["sandboxed"] = .bool(false)
    var row = AuditTrailRow(entry: call)
    row.approvals = [
      Self.entry(
        "approval",
        fields: [
          "answer": .string("approved"), "via": .string("decide"), "grants": .string("five-minutes"),
        ])
    ]
    row.scriptRuns = [Self.entry("script-run", fields: ["script": .string("git-push")])]
    row.mismatch = "another conversation"
    let cells = Self.cells(row)
    #expect(
      cells.result == [
        .init("ok"), .init("unsandboxed", mark: SidebarSymbols.unsandboxedShell),
        .init("approved from a notification"),
        .init("five-minute pass opened"), .init("script"), .init("mismatch", .red),
      ])
    #expect(
      cells.resultText
        == "ok · unsandboxed · approved from a notification · five-minute pass opened · script · mismatch"
    )
    #expect(cells.resultTip?.split(separator: "\n").count == 6, "the tooltip lists every flag")
    // The unsandboxed flag (item 091434): the shell's yellow triangle before the word.
    #expect(cells.result[1].mark == SidebarSymbols.unsandboxedShell)
    #expect(cells.result[1].tone == .secondary)
    #expect(cells.result.filter { $0.mark != nil }.count == 1, "no other flag has a mark")
  }

  @Test func aCallThatRangTheBellIsFlaggedNotifiedLast() {
    var mail = Self.entry("tool-call", fields: ["tool": .string("mail-send"), "outcome": .string("ok")])
    mail.fields["urgent"] = .bool(true)
    var row = AuditTrailRow(entry: mail)
    row.notifiedBy = 12
    let result = Self.cells(row).result
    #expect(result.last == .init("notified"), "the bell's flag comes after the urgency")
    #expect(Self.cells(AuditTrailRow(entry: mail)).result.contains(.init("notified")) == false)
  }

  @Test func eachViaInWords() {
    func words(_ via: String, answer: String = "approved") -> [AuditRowPresentation.Part] {
      AuditRowPresentation.approvalParts(
        Self.entry("approval", fields: ["answer": .string(answer), "via": .string(via)]))
    }
    #expect(words("pass") == [.init("approved by a five-minute pass")])
    #expect(words("decide") == [.init("approved from a notification")])
    #expect(words("notification") == [.init("approved from a notification")])
    #expect(words("mac-transcript") == [.init("approved on the Mac")])
    #expect(words("phone", answer: "declined") == [.init("declined on the phone", .red)])
    #expect(words("terminal") == [.init("approved in the terminal")])
    #expect(words("telepathy") == [.init("approved via telepathy")])
  }

  /// A gate with choices names the choice, so a No never reads as approved (175823).
  @Test func aChoiceShowsItsLabelAndKeepsTheAnswersTone() {
    func words(_ choice: String?, answer: String) -> [AuditRowPresentation.Part] {
      var fields: [String: AuditValue] = [
        "answer": .string(answer), "via": .string("mac-transcript"),
      ]
      if let choice { fields["choice"] = .string(choice) }
      return AuditRowPresentation.approvalParts(Self.entry("approval", fields: fields))
    }
    #expect(words("yes", answer: "approved") == [.init("Yes on the Mac")])
    #expect(words("no", answer: "approved") == [.init("No on the Mac")])
    #expect(words("cancel", answer: "declined") == [.init("Cancel on the Mac", .red)])
    #expect(words("compact", answer: "approved") == [.init("Compact first on the Mac")])
    #expect(words(nil, answer: "approved") == [.init("approved on the Mac")], "no choice: as before")
  }

  @Test func aReadPassAndALoneApprovalsResult() {
    let approval = Self.entry(
      "approval",
      fields: [
        "subject": .string("chrome-read"), "answer": .string("approved"),
        "via": .string("mac-transcript"), "grants": .string("read-pass"),
      ])
    #expect(
      Self.cells(approval).result == [.init("approved on the Mac"), .init("read pass opened")])
  }

  @Test func anUrgentMailIsFlagged() {
    let mail = Self.entry(
      "mail", agent: nil,
      fields: ["from": .string("arch"), "to": .string("macs"), "urgent": .bool(true)])
    #expect(Self.cells(mail).result == [.init("urgent", .orange)])
  }

  // MARK: The icon and VoiceOver

  @Test func theIconTakesTheRowsTone() {
    #expect(Self.cells(Self.call("run-shell", [:])).iconTone == .secondary)
    #expect(Self.cells(Self.call("run-shell", [:], outcome: "error")).iconTone == .red)
    #expect(Self.cells(Self.call("run-shell", [:], outcome: "interrupted")).iconTone == .orange)
    #expect(Self.cells(Self.call("run-shell", [:])).symbol == "wrench.and.screwdriver")
    #expect(Self.cells(Self.entry("mail")).symbol == "envelope")
  }

  @Test func voiceOverReadsTheCellsInOrderWithNewFirst() {
    let cells = Self.cells(Self.call("run-shell", ["command": .string("git push")]), isNew: true)
    #expect(cells.accessibilityLabel == "New, 14:05:12, macs/engineer, git push, ok, seq 7")
    let harness = Self.entry("harness", agent: nil, fields: ["event": .string("started")])
    #expect(Self.cells(harness).accessibilityLabel == "14:05:12, started, seq 7")
  }
}
