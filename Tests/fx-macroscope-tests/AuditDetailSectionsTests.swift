import Foundation
import MacroHarness
import Testing

@testable import fx_macroscope

/// The Audit trail's detail as sections (the Audit trail design, step 2): their order, the
/// plain labels, unknown keys, and the folded entries.
struct AuditDetailSectionsTests {
  private static func call() -> AuditEntry {
    AuditEntry(
      seq: 7, at: "2026-11-30 14:04:51+08:00", kind: "tool-call", agent: "macs/engineer",
      conversation: "2026-11-30-205032+0800", microspace: "/x/fx-macroscope", host: "fx-mba",
      prev: "aaa", hash: "bbb",
      fields: [
        "tool": .string("run-shell"), "call_id": .string("toolu_01"),
        "args": .object(["command": .string("swift test"), "timeout": .int(60)]),
        "outcome": .string("error"), "exit_code": .int(1), "duration_ms": .int(41_200),
        "sandboxed": .bool(true), "category": .string("shell"), "zz_new": .string("later"),
      ])
  }

  private static func labels(_ section: AuditDetail.Section?) -> [String] {
    section?.groups.flatMap { $0.fields.map(\.label) } ?? []
  }

  @Test func theSectionsComeInOrderWithTheChainCollapsed() {
    var row = AuditTrailRow(entry: Self.call())
    row.approvals = [
      AuditEntry(
        seq: 6, at: "2026-11-30 14:04:40+08:00", kind: "approval",
        fields: ["answer": .string("approved"), "via": .string("decide")])
    ]
    let sections = AuditDetail.sections(of: row)
    #expect(sections.map(\.title) == ["What", "Who and where", "Folded entries", "Chain"])
    #expect(sections.map(\.isCollapsed) == [false, false, false, true])
  }

  @Test func aCallsWhatLeadsWithTheToolAndItsCommandUnderPlainLabels() {
    let what = AuditDetail.sections(of: AuditTrailRow(entry: Self.call())).first
    #expect(
      Self.labels(what) == [
        "Tool", "Command", "args.timeout", "Outcome", "Exit code", "Took", "Sandboxed",
        "Category", "Call", "zz_new",
      ])
    let fields = what?.groups.first?.fields ?? []
    #expect(fields.first { $0.label == "Took" }?.value == "41.2 s")
    #expect(fields.first { $0.label == "Command" }?.isMonospaced == true)
    #expect(fields.first { $0.label == "Outcome" }?.isMonospaced == false)
  }

  @Test func anUnknownKeyShowsAsItIs() {
    #expect(AuditDetail.label(of: "first_from_other") == "first_from_other")
    #expect(AuditDetail.label(of: "exit_code") == "Exit code")
    #expect(AuditDetail.label(of: "call_id") == "Call")
  }

  @Test func whoAndWhereAndTheChain() {
    let sections = AuditDetail.sections(of: AuditTrailRow(entry: Self.call()))
    let who = sections.first { $0.title == "Who and where" }
    #expect(Self.labels(who) == ["Agent", "Conversation", "Microspace", "Host", "Time"])
    #expect(who?.groups.first?.fields.last?.value == "2026-11-30 14:04:51+08:00")
    let chain = sections.last
    #expect(Self.labels(chain) == ["Seq", "Hash", "Previous hash"])
    #expect(chain?.groups.first?.fields.map(\.value) == ["7", "bbb", "aaa"])
  }

  @Test func eachFoldedEntryHasItsOwnHeadedGrid() {
    var row = AuditTrailRow(entry: Self.call())
    row.approvals = [
      AuditEntry(
        seq: 5, at: "2026-11-30 14:04:40+08:00", kind: "approval",
        fields: [
          "subject": .string("run-shell"), "answer": .string("approved"), "via": .string("decide"),
          "grants": .string("five-minutes"),
        ])
    ]
    row.scriptRuns = [
      AuditEntry(seq: 8, at: "", kind: "script-run", fields: ["script": .string("git-push")])
    ]
    let folded = AuditDetail.sections(of: row).first { $0.title == "Folded entries" }
    #expect(folded?.groups.map(\.heading) == ["Approval", "Script run"])
    #expect(
      folded?.groups.first?.fields.map(\.label) == [
        "How", "Opened", "Subject", "Answer", "Time", "Seq",
      ])
    #expect(folded?.groups.last?.fields.map(\.label) == ["Script", "Seq"])
  }

  @Test func aRowWithNothingFoldedHasNoFoldedSection() {
    let titles = AuditDetail.sections(of: AuditTrailRow(entry: Self.call())).map(\.title)
    #expect(!titles.contains("Folded entries"))
  }

  @Test func anotherKindLeadsWithItsEvent() {
    let entry = AuditEntry(
      seq: 3, at: "", kind: "harness",
      fields: ["mode": .string("all"), "event": .string("resume-queue"), "count": .int(2)])
    let what = AuditDetail.sections(of: AuditTrailRow(entry: entry)).first
    #expect(what?.title == "What")
    #expect(Self.labels(what) == ["Event", "count", "mode"])
    let titles = AuditDetail.sections(of: AuditTrailRow(entry: entry)).map(\.title)
    #expect(titles == ["What", "Chain"], "no agent, no time: no Who and where")
  }

  @Test func aRedactedValueKeepsItsSize() {
    let entry = AuditEntry(
      seq: 3, at: "", kind: "tool-call",
      fields: [
        "tool": .string("write-file"),
        "args": .object([
          "path": .string("/x/a.md"),
          "content": .object(["redacted": .bool(true), "len": .int(120)]),
        ]),
      ])
    let fields = AuditDetail.whatFields(of: AuditTrailRow(entry: entry))
    #expect(fields.map(\.label) == ["Tool", "args.content", "Path"])
    #expect(fields[1].value == "redacted, 120 bytes")
  }

  @Test func durations() {
    #expect(AuditDetail.duration(450) == "450 ms")
    #expect(AuditDetail.duration(1_200) == "1.2 s")
    #expect(AuditDetail.duration(59_950) == "1 min 0 s", "rounded before the unit is chosen")
    #expect(AuditDetail.duration(125_000) == "2 min 5 s")
  }

  @Test func aNotificationsAndANanoagentsOtherEntriesAreFoldedOnceEach() throws {
    // An agent's ask folds by its conversation and its ask.
    let asked = AuditEntry(
      seq: 1, at: "", kind: AuditKind.notification, conversation: "c1",
      fields: ["event": .string("asked"), "ask": .int(4), "subject": .string("run-shell")])
    let shown = AuditEntry(
      seq: 2, at: "", kind: AuditKind.notification, conversation: "c1",
      fields: ["event": .string("shown"), "ask": .int(4), "client": .string("phone")])
    let bell = try #require(AuditTrailRows.rows([asked, shown]).first)
    let bellGroups = AuditDetail.sections(of: bell).first { $0.title == "Folded entries" }?.groups
    #expect(bellGroups?.map(\.heading) == ["Notification"], "the asked entry is the row's own")
    #expect(bellGroups?.first?.fields.last == AuditDetail.Field(label: "Seq", value: "2"))

    func nano(_ seq: Int, _ event: String) -> AuditEntry {
      AuditEntry(
        seq: seq, at: "", kind: AuditKind.nano,
        fields: ["event": .string(event), "nano": .string("n1"), "answer": .int(1)])
    }
    let answer = try #require(AuditTrailRows.rows([nano(5, "prompt"), nano(6, "answer")]).first)
    let nanoGroups = AuditDetail.sections(of: answer).first { $0.title == "Folded entries" }?.groups
    #expect(nanoGroups?.map(\.heading) == ["Nanoagent"])
    var row = answer
    row.approvals = [nano(6, "answer")]
    let groups = AuditDetail.sections(of: row).first { $0.title == "Folded entries" }?.groups
    #expect(groups?.count == 1, "an entry folded twice shows once")
    #expect(groups?.first?.fields.last == AuditDetail.Field(label: "Seq", value: "6"))
  }
}
