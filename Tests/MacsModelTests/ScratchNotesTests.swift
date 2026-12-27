import Foundation
import MacsTestSupport
import Testing

@testable import MacsModel

/// macs-6: a scratch note's title (its first line, else its time) and the Notes row's order.
struct ScratchNotesTests {
  @Test func theTitleIsTheFirstLineThatIsNotBlank() {
    #expect(ScratchNotes.title(firstLineOf: "\n  \n  Shopping list  \nmilk") == "Shopping list")
  }

  @Test func aHeadingsHashesAreStripped() {
    #expect(ScratchNotes.title(firstLineOf: "## Plan for Friday\n") == "Plan for Friday")
    #expect(ScratchNotes.title(firstLineOf: "#\n# Real title") == "Real title")
    #expect(ScratchNotes.title(firstLineOf: "#tag and more") == "#tag and more", "not a heading")
    #expect(ScratchNotes.title(firstLineOf: "###\tTabbed") == "Tabbed")
  }

  @Test func aBlankNoteHasNoTitle() {
    #expect(ScratchNotes.title(firstLineOf: "") == nil)
    #expect(ScratchNotes.title(firstLineOf: " \n\t\n#  \n") == nil)
  }

  @Test func aLongLineIsCutWithAnEllipsis() {
    let line = String(repeating: "a", count: 70)
    let title = ScratchNotes.title(firstLineOf: line)
    #expect(title == String(repeating: "a", count: ScratchNotes.titleLimit) + "…")
    let exact = String(repeating: "b", count: ScratchNotes.titleLimit)
    #expect(ScratchNotes.title(firstLineOf: exact) == exact)
  }

  @Test func aNotesNameGivesItsTime() throws {
    let when = try #require(ScratchNotes.date(ofName: "2026-11-27-104512+0800.md"))
    #expect(when == Date(timeIntervalSince1970: 1_795_747_512))
    #expect(ScratchNotes.date(ofName: "2026-11-27-104512+0800-2.md") == when)
    #expect(ScratchNotes.date(ofName: "groceries.md") == nil)
    #expect(ScratchNotes.date(ofName: "2026-11-27-104512+0800-x.md") == nil)
    #expect(ScratchNotes.date(ofName: "2026-11-27-104512+0800-.md") == nil)
  }

  @Test func theTimeTitleIsDayMonthAndTime() throws {
    let when = Date(timeIntervalSince1970: 1_795_747_512)
    let singapore = try #require(TimeZone(identifier: "Asia/Singapore"))
    #expect(ScratchNotes.timeTitle(when, timeZone: singapore) == "27 Nov 10:45")
  }

  @Test func notesAreNewestFirstARenamedOneByItsCreationDate() {
    let renamed = ScratchNotes.Listed(name: "groceries.md", created: Date(timeIntervalSince1970: 1_795_747_600))
    let first = ScratchNotes.Listed(name: "2026-11-27-104512+0800.md", created: nil)
    let second = ScratchNotes.Listed(name: "2026-11-27-104512+0800-2.md", created: nil)
    let undated = ScratchNotes.Listed(name: "odd.md", created: nil)
    let older = ScratchNotes.Listed(name: "2026-11-26-090000+0800.md", created: nil)
    let ordered = ScratchNotes.ordered([older, undated, first, renamed, second]).map(\.name)
    #expect(ordered == ["groceries.md", "2026-11-27-104512+0800-2.md", "2026-11-27-104512+0800.md",
                        "2026-11-26-090000+0800.md", "odd.md"])
  }

  @Test func onlyTheNotesFolderItselfIsTheNotesFolder() {
    #expect(ScratchNotes.isNotesFolder("notes"))
    #expect(!ScratchNotes.isNotesFolder("notes/sub"))
    #expect(!ScratchNotes.isNotesFolder("notesy"))
    #expect(!ScratchNotes.isNotesFolder("other/notes"))
    #expect(!ScratchNotes.isNotesFolder(nil))
  }

  @Test func theHeadIsTheFilesFirstBytes() throws {
    let scratch = try ScratchDir()
    let url = scratch.url.appending(path: "n.md")
    try ("# Hi\n" + String(repeating: "x", count: 10_000)).write(to: url, atomically: true, encoding: .utf8)
    let head = try #require(ScratchNotes.head(of: url))
    #expect(head.utf8.count == ScratchNotes.titleReadLimit)
    #expect(ScratchNotes.title(firstLineOf: head) == "Hi")
    #expect(ScratchNotes.head(of: scratch.url.appending(path: "missing.md")) == nil)
  }
}
