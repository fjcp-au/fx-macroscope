import AppKit
import Foundation
import Testing

@testable import MacsEditor

/// The heading path (macs-7): the headings read from a Markdown file's text, the path
/// through one of them, and the editor's bar following its scroll.
@MainActor
struct HeadingPathTests {
  private func titles(_ text: String) -> [String] {
    MarkdownHeadings.headings(in: text as NSString).map { "\($0.level) \($0.title)" }
  }

  // MARK: - Reading the headings

  @Test func atxHeadingsWithTheirLevelsAndLineOffsets() {
    let text = "# Plan\nintro\n\n## Steps ##\n   ### macs\n#not a heading\n####### seven\n"
    #expect(titles(text) == ["1 Plan", "2 Steps", "3 macs"])
    let offsets = MarkdownHeadings.headings(in: text as NSString).map(\.key)
    #expect(offsets == [0, 14, 26])
  }

  @Test func setextHeadingsUnderAParagraphLine() {
    let text = "Title\n=====\n\nPart\n---\n\n- item\n---\n\n---\n"
    #expect(titles(text) == ["1 Title", "2 Part"])
  }

  @Test func codeFencesAndFrontMatterAreNotHeadings() {
    let text = """
      ---
      title: # not this
      ---
      # Real
      ```bash
      # a comment
      ```
      ~~~
      ## nor this
      ~~~
          # indented code
      ## After
      """
    #expect(titles(text) == ["1 Real", "2 After"])
  }

  @Test func aFrontMatterThatNeverClosesIsText() {
    #expect(titles("---\n# Heading\n") == ["1 Heading"])
  }

  @Test func titlesLoseTheirMarks() {
    #expect(titles("## The `code` and **bold** [link](x.md) part\n") == ["2 The code and bold link part"])
    // A heading with no title has nothing to show: it isn't one.
    #expect(titles("#\n## ##\n") == [])
    #expect(titles("## [a](x) then ](odd) and [b](y)\n") == ["2 a then ](odd) and b"])
    #expect(titles("## C# ##\n") == ["2 C#"])
  }

  @Test func theOddCasesAreNotHeadings() {
    #expect(titles("") == [])
    #expect(titles("#hashtag\n") == [])
    #expect(titles("    # indented code\n") == [])
    #expect(titles("> # quoted\n") == [])
    #expect(titles("- # listed\n") == [])
    #expect(titles("1. # numbered\n") == [])
  }

  @Test func aHeadingFollowedByARuleIsOneHeading() {
    #expect(titles("# Title\n---\ntext\n") == ["1 Title"])
  }

  @Test func tablesMakeNoSetextHeadings() {
    #expect(titles("a | b\n--- | ---\n1 | 2\n") == [])
    #expect(titles("| a | b |\n|---|---|\n") == [])
  }

  @Test func aListsLazyLineIsNoSetextTitle() {
    #expect(titles("- item\nmore text\n---\n") == [])
    #expect(titles("> quote\nmore\n===\n") == [])
    // After a blank line, a paragraph's underline makes a heading again.
    #expect(titles("- item\n\nTitle\n---\n") == ["2 Title"])
  }

  @Test func fencesCloseOnlyOnTheirOwnMarkAndLength() {
    #expect(titles("~~~\n```\n# inside\n~~~\n# after\n") == ["1 after"])
    #expect(titles("````\n# inside\n```\n# still inside\n````\n# after\n") == ["1 after"])
  }

  // MARK: - The path

  @Test func thePathKeepsTheLastHeadingAtEachShallowerLevel() {
    let levels = [1, 2, 3, 2, 3, 3, 1, 3]
    #expect(HeadingPath.path(levels: levels, through: 2) == [0, 1, 2])
    #expect(HeadingPath.path(levels: levels, through: 3) == [0, 3])
    #expect(HeadingPath.path(levels: levels, through: 5) == [0, 3, 5])
    #expect(HeadingPath.path(levels: levels, through: 6) == [6])
    // A skipped level: the `###` sits straight under the `#`.
    #expect(HeadingPath.path(levels: levels, through: 7) == [6, 7])
    #expect(HeadingPath.path(levels: levels, through: 8) == [])
  }

  @Test func theCurrentHeadingIsTheLastAtOrAboveThePlace() {
    let headings = [10, 50, 90].map { HeadingPathHeading(key: $0, level: 1, title: "\($0)") }
    #expect(HeadingPath.current(in: headings, at: 5) == nil)
    #expect(HeadingPath.current(in: headings, at: 10) == 0)
    #expect(HeadingPath.current(in: headings, at: 89) == 1)
    #expect(HeadingPath.current(in: headings, at: 1000) == 2)
  }

  @Test func theModelShowsNothingUntilScrolled() {
    let model = HeadingPathModel()
    model.set(headings: MarkdownHeadings.headings(in: "# A\n## B\n### C\n## D\n" as NSString))
    model.show(through: 2, scrolled: false)
    #expect(model.path.isEmpty)
    model.show(through: 2, scrolled: true)
    #expect(model.path.map(\.title) == ["A", "B", "C"])
    model.show(through: nil, scrolled: true)
    #expect(model.path.isEmpty)
  }

  @Test func theViewersTopsPickTheHeadingUnderTheBar() {
    let model = HeadingPathModel()
    model.set(headings: [
      HeadingPathHeading(key: 0, level: 1, title: "A"), HeadingPathHeading(key: 4, level: 2, title: "B"),
      HeadingPathHeading(key: 9, level: 2, title: "C"),
    ])
    model.setTop(-400, of: 0)
    model.setTop(HeadingPath.barHeight, of: 4)
    model.setTop(300, of: 9)
    model.setScrolled(true)
    model.refreshFromTops()
    #expect(model.path.map(\.title) == ["A", "B"])
  }

  // MARK: - In the editor

  @Test func theEditorsBarFollowsTheScrollAndGoesToAHeading() throws {
    var lines: [String] = []
    for part in 1...3 {
      lines.append("# Part \(part)")
      for section in 1...2 {
        lines.append("## Section \(part).\(section)")
        lines += (1...40).map { "text \(part).\(section).\($0)" }
      }
    }
    let text = lines.joined(separator: "\n")
    let (scroll, textView) = EditorTextBuilder.make()
    scroll.frame = NSRect(x: 0, y: 0, width: 400, height: 200)
    textView.text = text
    textView.layoutSubtreeIfNeeded()
    let controller = EditorTextController()
    controller.attachForTests(textView)
    controller.showsHeadingPath = true
    controller.headingsChanged()
    #expect(controller.headingPath.headings.count == 9)
    #expect(controller.headingPath.path.isEmpty, "at the top: no bar")

    let ordinal = try #require(controller.headingPath.headings.firstIndex { $0.title == "Section 2.2" })
    controller.goToHeading(ordinal)
    textView.layoutSubtreeIfNeeded()
    controller.updateHeadingPath()
    #expect(controller.headingPath.path.map(\.title) == ["Part 2", "Section 2.2"])
    let start = (text as NSString).range(of: "## Section 2.2").location
    #expect(textView.textSelection == NSRange(location: start, length: 0))
    #expect(textView.isFlashing)

    // Back to the top: no bar.
    scroll.contentView.scroll(to: .zero)
    textView.layoutSubtreeIfNeeded()
    controller.updateHeadingPath()
    #expect(controller.headingPath.path.isEmpty)

    // Not Markdown: no headings, no bar.
    controller.showsHeadingPath = false
    #expect(controller.headingPath.headings.isEmpty)
  }
}
