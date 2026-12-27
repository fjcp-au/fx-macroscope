import AppKit
import Foundation
import MacsShared
import MacsSharedCore
import MicroProtocol
import Testing

@testable import fx_macroscope

/// A `[[wiki link]]` of a viewer's document names a file by a unique path ending, as the
/// viewer process answers (092459).
@MainActor
@Suite("Wiki links in viewers")
struct WikiLinkViewerTests {
  @Test func aFileAnswerIsThePathFromTheMicrospaceRoot() {
    let target = AppModel.wikiTarget(.file("x/y/z/AAA.md"), file: "z/AAA.md", documentPath: "docs/a.md")
    #expect(target == .path("x/y/z/AAA.md"))
  }

  @Test func aMissingOrAmbiguousAnswerIsAProblemSentence() {
    let missing = AppModel.wikiTarget(.missing, file: "AAA.md", documentPath: "a.md")
    #expect(missing == .problem("No file in this microspace ends with “AAA.md”."))
    let ambiguous = AppModel.wikiTarget(
      .ambiguous(["x/y/z/AAA.md", "x/y/w/AAA.md"]), file: "AAA.md", documentPath: "a.md")
    guard case .problem(let text) = ambiguous else {
      Issue.record("expected a problem")
      return
    }
    #expect(text.contains("x/y/z/AAA.md"))
    #expect(text.contains("x/y/w/AAA.md"))
  }

  @Test func noAnswerReadsBesideTheDocumentWithMdAdded() {
    #expect(
      AppModel.wikiTarget(.unanswered, file: "b", documentPath: "docs/a.md") == .path("docs/b.md"))
    #expect(
      AppModel.wikiTarget(.unanswered, file: "../c.pdf", documentPath: "docs/a.md") == .path("c.pdf"))
  }

  @Test func aWikiLinkAsksOnShowAndTurnsRedWhenAnswersLandTogether() async throws {
    let view = MarkdownDocumentView()
    var asked: [String] = []
    let missing = WikiLink.destination(file: "gone.md")
    let found = WikiLink.destination(file: "here.md")
    let several = WikiLink.destination(file: "AAA.md")
    var answered = false
    view.awaitLink = { link in
      asked.append(link)
      answered = true
    }
    view.isMissing = { link in answered && (link == missing || link == several) }
    view.show(markdown: "[[gone.md]] [[here.md]] [[AAA.md]]", revision: 1)
    #expect(view.renders == 1)
    // Wait for the redraw itself, not a fixed time (the asks run in tasks).
    for _ in 0..<250 where view.renders < 2 { try await Task.sleep(for: .milliseconds(20)) }
    #expect(Set(asked) == [missing, found, several])
    #expect(view.renders == 2, "answers landing together redraw once")
    var colors: [String: NSColor?] = [:]
    let text = view.text
    text.enumerateAttribute(.link, in: NSRange(location: 0, length: text.length)) { value, range, _ in
      guard let link = value as? String else { return }
      colors[link] = text.attribute(.foregroundColor, at: range.location, effectiveRange: nil) as? NSColor
    }
    #expect(colors[missing] == MissingLink.color)
    #expect(colors[several] == MissingLink.color)
    #expect(colors[found] == StandardBlue.nsColor)
  }

  @Test func aRefusedLinkRequestLeavesTheViewerShowing() {
    let document = ViewerDocument()
    document.refused(.linkRequest(id: "w1", target: "x.md", tag: nil), message: "no")
    #expect(document.failure == nil)
  }
}
