import Foundation
import MacroHarness
import Testing

@testable import fx_macroscope

/// The nanoagents in the trail (macs-8): scopekit folds an answer's `nano` entries into one
/// row; the trail draws its headline, and beneath it the lines `AuditRowNotes.nanoNotes` gives.
/// On the main actor, as the trail's views are (off it, the runtime's isolation check traps).
@MainActor
struct AuditNanoRowTests {
  private static func nano(
    _ seq: Int, event: String, answer: Int = 1, extra: [String: AuditValue] = [:]
  ) -> AuditEntry {
    var fields: [String: AuditValue] = [
      "event": .string(event), "nano": .string("n1"), "answer": .int(answer),
      "client_seq": .int(seq),
    ]
    fields.merge(extra) { _, new in new }
    return AuditEntry(seq: seq, at: "2026-11-24 08:00:0\(seq)+08:00", kind: AuditKind.nano, fields: fields)
  }

  @Test func theNanoagentsPresetIsOffered() {
    #expect(AuditPreset.allCases.contains(.nanoagents))
    #expect(AuditPreset.nanoagents.title == "Nanoagents")
  }

  @Test func anAnswersEntriesAreOneRowWithItsNotes() throws {
    let rows = AuditTrailRows.rows([
      Self.nano(1, event: "prompt", extra: ["title": .string("Trip planning"), "model": .string("m")]),
      Self.nano(2, event: "tool-call", extra: ["tool": .string("write_file"), "path": .string("a.md")]),
      Self.nano(3, event: "asked", extra: ["ask": .string("k1"), "repo": .string("fx-notes")]),
      Self.nano(4, event: "ended", extra: ["ask": .string("k1"), "outcome": .string("allowed")]),
      Self.nano(5, event: "answer", extra: ["outcome": .string("failed"), "why": .string("timed out")]),
    ])
    #expect(rows.map(\.id) == [1])
    let answer = try #require(rows.first?.nanoAnswer)
    #expect(answer.headline == "Nanoagent · Trip planning answered")
    let notes = AuditRowNotes.nanoNotes(answer)
    #expect(notes.first == "Failed: timed out · 1 file changed")
    #expect(notes.contains { $0.hasPrefix("Push") && $0.hasSuffix("Allowed on phone") })
    #expect(
      AuditRowPresentation.symbol(of: AuditTrailRow(entry: Self.nano(9, event: "prompt"))) == "iphone")
  }

  @Test func aDoneAnswerWithNothingChangedHasNoNotes() throws {
    let rows = AuditTrailRows.rows([
      Self.nano(1, event: "prompt"), Self.nano(2, event: "answer", extra: ["outcome": .string("done")]),
    ])
    let answer = try #require(rows.first?.nanoAnswer)
    #expect(AuditRowNotes.nanoNotes(answer).isEmpty)
  }

  @Test func aDroppedEntryIsARowOfItsOwn() {
    let dropped = AuditEntry(
      seq: 7, at: "", kind: AuditKind.nano,
      fields: ["event": .string("dropped"), "count": .int(3)])
    let rows = AuditTrailRows.rows([dropped])
    #expect(rows.first?.nanoDropped?.headline == "3 nanoagent entries lost before this Mac got them")
  }
}
