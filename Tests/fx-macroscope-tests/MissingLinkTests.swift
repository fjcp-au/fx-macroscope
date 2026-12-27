import AppKit
import Foundation
import MacsShared
import MacsSharedCore
import MacsTestSupport
import MicroProtocol
import Testing

@testable import fx_macroscope

/// A link to a local file that isn't there is drawn red (item 085313). The check is the
/// click's own resolver, then `MissingLink.isMissing`; no window, no drawing.
@MainActor
@Suite("Missing links")
struct MissingLinkTests {
  private static let red = MissingLink.color
  private static let blue = StandardBlue.nsColor

  /// The colour the first run containing `text` is drawn in.
  private static func color(of text: String, in row: StaticAnswerRow) -> NSColor? {
    _ = row.layout(forWidth: 640)
    for piece in row.selectionPieces {
      let range = (piece.string.string as NSString).range(of: text)
      if range.location != NSNotFound {
        return piece.string.attribute(.foregroundColor, at: range.location, effectiveRange: nil) as? NSColor
      }
    }
    return nil
  }

  private func check(
    _ scratch: ScratchDir, exists: @escaping (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
  ) -> MissingLinkCheck {
    MissingLinkCheck(base: scratch.url, macrospace: nil, roots: { [scratch.url] }, exists: exists)
  }

  private func answer(_ markdown: String, _ check: MissingLinkCheck) -> StaticAnswerRow {
    StaticMarkdownRows.answer(markdown, missing: { check.isMissing($0) })
  }

  @Test func aLinkToAMissingFileIsRedAndOneToAFileStaysBlue() throws {
    let scratch = try ScratchDir()
    try "x".write(to: scratch.url.appendingPathComponent("present.md"), atomically: true, encoding: .utf8)
    let row = answer("[a](missing.md) and [b](present.md)", check(scratch))
    #expect(Self.color(of: "a", in: row) == Self.red)
    #expect(Self.color(of: "b", in: row) == Self.blue)
  }

  @Test func theRedLinkKeepsItsTarget() throws {
    let scratch = try ScratchDir()
    let row = answer("[a](missing.md)", check(scratch))
    _ = row.layout(forWidth: 640)
    let link = row.selectionPieces.first?.string.attribute(StaticLink.key, at: 0, effectiveRange: nil)
    #expect((link as? StaticLink)?.target == .url("missing.md"))
  }

  @Test func aFileMadeAfterTheCheckIsRedUntilTheRowIsBuiltAgain() throws {
    let scratch = try ScratchDir()
    let first = check(scratch)
    let row = answer("[l](later.md)", first)
    #expect(Self.color(of: "l", in: row) == Self.red)
    #expect(first.foundMissing)
    try "x".write(to: scratch.url.appendingPathComponent("later.md"), atomically: true, encoding: .utf8)
    #expect(Self.color(of: "l", in: answer("[l](later.md)", check(scratch))) == Self.blue)
  }

  @Test(arguments: [
    "missing.md", "$/missing.md", "sub/missing.md", "fx-macroscope-file:missing.md:42", "missing.md#heading",
    "my%20file.md", "~/no-such-folder-085313/missing.md",
  ])
  func everyFormTheClickResolvesIsChecked(_ link: String) throws {
    let scratch = try ScratchDir()
    let home = FileManager.default.homeDirectoryForCurrentUser
    let check = MissingLinkCheck(base: scratch.url, macrospace: nil, roots: { [scratch.url, home] })
    #expect(check.isMissing(.url(link)))
  }

  @Test func aLinkToAMissingFileOfAnotherMicrospaceIsRed() throws {
    let scratch = try ScratchDir()
    let mine = try scratch.dir("mine")
    let other = try scratch.dir("other")
    let inside = MissingLinkCheck(base: mine, macrospace: scratch.url, roots: { [mine, other] })
    #expect(inside.isMissing(.url("../other/missing.md")))
    #expect(inside.isMissing(.url("$(macrospace)/other/missing.md")))
    let none = MissingLinkCheck(base: mine, macrospace: nil, roots: { [mine, other] })
    #expect(!none.isMissing(.url("../other/missing.md")), "no root: the link isn't one")
  }

  @Test func theseAreNeverRed() throws {
    let scratch = try ScratchDir()
    let check = check(scratch)
    #expect(!check.isMissing(.url("https://no.such.host/x.md")))
    #expect(!check.isMissing(.url("mailto:a@b.c")))
    #expect(!check.isMissing(.url("/private/etc/no-such-085313/missing.md")))  // outside the roots
    #expect(!check.isMissing(.showEarlier))
    #expect(!check.foundMissing)
  }

  @Test func aRowWithNoCheckDrawsEveryLinkBlue() {
    let row = StaticMarkdownRows.answer("[a](missing.md)")
    #expect(Self.color(of: "a", in: row) == Self.blue)
  }

  @Test func aShownCardsLinksAreRedToo() throws {
    let scratch = try ScratchDir()
    let check = check(scratch)
    let card = StaticShownRow(
      label: "notes.md", shown: ShownText(text: "[r](gone.md) [d]($/gone.md)", base: "$/"),
      missing: { check.isMissing($0) })
    _ = card.layout(forWidth: 640)
    let strings = card.selectionPieces.map(\.string)
    let reds = strings.reduce(0) { total, string in
      var count = 0
      string.enumerateAttribute(StaticLink.key, in: NSRange(location: 0, length: string.length)) { value, range, _ in
        if value != nil,
          string.attribute(.foregroundColor, at: range.location, effectiveRange: nil) as? NSColor == Self.red
        {
          count += 1
        }
      }
      return total + count
    }
    #expect(reds == 2)
  }

  // MARK: The viewer

  @Test func aViewerDocumentsLinkToAMissingFileIsRedAndAnAnchorStaysPlain() {
    let document = MarkdownDocumentView()
    document.isMissing = { $0 == "gone.md" }
    document.show(markdown: "# Top\n\n[a](gone.md) [b](here.md) [c](#nope) [d](#top)", revision: 1)
    var colors: [String: NSColor?] = [:]
    let text = document.text
    text.enumerateAttribute(.link, in: NSRange(location: 0, length: text.length)) { value, range, _ in
      guard let link = value as? String else { return }
      colors[link] = text.attribute(.foregroundColor, at: range.location, effectiveRange: nil) as? NSColor
    }
    #expect(colors["gone.md"] == Self.red)
    #expect(colors["here.md"] == Self.blue)
    #expect(colors["#top"] == Self.blue)
    #expect(colors["#nope"] == nil)  // a dead anchor is plain text, with no link at all
  }

  @Test func theViewersTextViewLeavesTheLinkColourToTheText() {
    #expect(MarkdownDocumentView().pageTextView.linkTextAttributes?[.foregroundColor] == nil)
  }

  @Test func aViewerLinkResolvesAgainstTheDocumentsFolder() {
    let file = URL(fileURLWithPath: "/m/docs/a.md")
    #expect(AppModel.viewerLinkFile("b.md#h", documentFile: file)?.path == "/m/docs/b.md")
    #expect(AppModel.viewerLinkFile("../c%20d.md", documentFile: file)?.path == "/m/c d.md")
    #expect(AppModel.viewerLinkFile("https://example.com/x.md", documentFile: file) == nil)
    #expect(AppModel.viewerLinkFile("#top", documentFile: file) == nil)
    #expect(AppModel.viewerLinkFile("b.md", documentFile: nil) == nil)
  }

  @Test func eachDistinctPathIsLookedUpOnce() throws {
    let scratch = try ScratchDir()
    var looked = 0
    let counting = check(scratch, exists: { _ in looked += 1; return false })
    let local = (0..<200).map { "[l\($0)](dir/f\($0 % 50).md)" }.joined(separator: " ")
    let web = (0..<20).map { "[w\($0)](https://example.com/\($0))" }.joined(separator: " ")
    _ = answer(local + " " + web, counting).layout(forWidth: 640)
    #expect(looked == 50)
  }
}
