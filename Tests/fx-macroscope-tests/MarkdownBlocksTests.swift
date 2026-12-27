import MacsShared
import Testing

@testable import fx_macroscope

struct MarkdownBlocksTests {
  private func parse(_ markdown: String) -> [MarkdownBlock] {
    MarkdownBlocks.parse(markdown)
  }

  private func joined(_ runs: [MarkdownBlock.Run]) -> String {
    runs.map(\.text).joined()
  }

  private func paragraphRuns(_ markdown: String) -> [MarkdownBlock.Run] {
    let blocks = parse(markdown)
    guard case .paragraph(let runs) = blocks.first?.kind else {
      Issue.record("expected one paragraph, got \(blocks)")
      return []
    }
    return runs
  }

  @Test func emptyMarkdownParsesToNothing() {
    #expect(parse("").isEmpty)
    #expect(parse("\n\n").isEmpty)
  }

  @Test func headingsCarryTheirLevel() {
    let blocks = parse("# Title\n\n### Sub\n\nBody text")
    guard case .heading(let level, let text, _) = blocks[0].kind else {
      Issue.record("expected heading first")
      return
    }
    #expect(level == 1)
    #expect(text == "Title")
    guard case .heading(let deep, let sub, _) = blocks[1].kind else {
      Issue.record("expected heading second")
      return
    }
    #expect(deep == 3)
    #expect(sub == "Sub")
    #expect(blocks.count == 3)
  }

  @Test func inlineStylesBecomeRuns() {
    let runs = paragraphRuns("Hello **world**, *stars*, `code` and ~~gone~~.")
    #expect(runs.contains(MarkdownBlock.Run(text: "world", bold: true)))
    #expect(runs.contains(MarkdownBlock.Run(text: "stars", italic: true)))
    #expect(runs.contains(MarkdownBlock.Run(text: "code", inlineCode: true)))
    #expect(runs.contains(MarkdownBlock.Run(text: "gone", strikethrough: true)))
    #expect(joined(runs) == "Hello world, stars, code and gone.")
  }

  @Test func boldAndItalicCombine() {
    let runs = paragraphRuns("***both***")
    #expect(runs.count == 1)
    #expect(runs[0].bold && runs[0].italic)
  }

  @Test func linksKeepTheirDestination() {
    let runs = paragraphRuns("see [the docs](https://example.com/x) now")
    let linked = runs.filter { $0.linkDestination != nil }
    #expect(!linked.isEmpty)
    #expect(linked.allSatisfy { $0.linkDestination == "https://example.com/x" })
    #expect(joined(runs) == "see the docs now")
  }

  @Test func softBreaksAreSpacesHardBreaksAreNewlines() {
    #expect(joined(paragraphRuns("one\ntwo")) == "one two")
    #expect(joined(paragraphRuns("one  \ntwo")) == "one\ntwo")
  }

  @Test func listsFlattenToTheirItems() {
    let blocks = parse("- first\n- second with `code`\n\n1. one\n2. two")
    guard case .bulletList(let bullets) = blocks[0].kind else {
      Issue.record("expected bullet list")
      return
    }
    #expect(bullets.count == 2)
    #expect(joined(bullets[0].runs) == "first")
    #expect(joined(bullets[1].runs) == "second with code")
    #expect(bullets[1].runs.contains { $0.inlineCode })
    #expect(bullets.allSatisfy { $0.nested.isEmpty })
    guard case .numberedList(let numbers) = blocks[1].kind else {
      Issue.record("expected numbered list")
      return
    }
    #expect(numbers.map { joined($0.runs) } == ["one", "two"])
  }

  @Test func nestedListsSurviveUnderTheirItem() {
    let blocks = parse("- top\n  - inner one\n  - inner two\n- next")
    guard case .bulletList(let bullets) = blocks[0].kind else {
      Issue.record("expected bullet list, got \(blocks)")
      return
    }
    #expect(bullets.count == 2)
    #expect(joined(bullets[0].runs) == "top")
    #expect(joined(bullets[1].runs) == "next")
    // The second-level list rides under its item, as a list block of its own.
    #expect(bullets[0].nested.count == 1)
    guard case .bulletList(let inner) = bullets[0].nested.first?.kind else {
      Issue.record("expected nested bullet list, got \(bullets[0].nested)")
      return
    }
    #expect(inner.count == 2)
    #expect(inner.map { joined($0.runs) } == ["inner one", "inner two"])
    #expect(inner.allSatisfy { $0.nested.isEmpty })
  }

  @Test func deeplyNestedListsKeepTheirLevels() {
    let blocks = parse("- a\n  - b\n    - c")
    guard case .bulletList(let outer) = blocks[0].kind,
      case .bulletList(let middle) = outer[0].nested.first?.kind,
      case .bulletList(let inner) = middle[0].nested.first?.kind
    else {
      Issue.record("expected three levels, got \(blocks)")
      return
    }
    #expect(joined(outer[0].runs) == "a")
    #expect(joined(middle[0].runs) == "b")
    #expect(joined(inner[0].runs) == "c")
  }

  @Test func codeFencesKeepLanguageAndContent() {
    let blocks = parse("```swift\nlet x = 1\n```")
    guard case .code(let language, let code) = blocks.first?.kind else {
      Issue.record("expected code block")
      return
    }
    #expect(language == "swift")
    #expect(code == "let x = 1\n")
  }

  @Test func quotesFlattenToTheirRuns() {
    let blocks = parse("> quoted words")
    guard case .quote(let runs) = blocks.first?.kind else {
      Issue.record("expected quote")
      return
    }
    #expect(joined(runs) == "quoted words")
  }

  @Test func thematicBreaksAreDropped() {
    #expect(parse("---").isEmpty)
  }

  @Test func htmlBlocksShowAsCode() {
    let blocks = parse("<div>raw</div>")
    guard case .code(let language, let code) = blocks.first?.kind else {
      Issue.record("expected code block for raw HTML")
      return
    }
    #expect(language == nil)
    #expect(code == "<div>raw</div>")
  }

  @Test func pipeTextWithoutHeaderStaysAPlainParagraph() {
    // A single pipe line (no delimiter row) is not a GFM table: plain text.
    let blocks = parse("| a | b |")
    guard case .paragraph(let runs) = blocks.first?.kind else {
      Issue.record("expected degraded paragraph, got \(blocks)")
      return
    }
    #expect(joined(runs).contains("a"))
    #expect(joined(runs).contains("b"))
  }

  @Test func tablesBecomeBlocks() {
    let blocks = parse(
      """
      | Name | Qty |
      | ---- | --: |
      | Apple | 3 |
      | Pear | 12 |
      | missing | |
      """
    )
    guard blocks.count == 1, case .table(let header, let alignments, let rows) = blocks[0].kind
    else {
      Issue.record("expected one table, got \(blocks)")
      return
    }
    #expect(header.map(joined) == ["Name", "Qty"])
    #expect(alignments == [.leading, .trailing])
    #expect(rows.map { $0.map(joined) } == [["Apple", "3"], ["Pear", "12"], ["missing", ""]])
  }

  @Test func tableCellsKeepTheirInlineStyles() {
    let blocks = parse("| **b** | `c` |\n| - | - |\n| x | y |")
    guard case .table(let header, _, _) = blocks.first?.kind else {
      Issue.record("expected a table")
      return
    }
    #expect(header[0].first?.bold == true)
    #expect(header[1].first?.inlineCode == true)
  }

  @Test func imageAltTextStandsIn() {
    let runs = paragraphRuns("![logo](https://example.com/logo.png)")
    #expect(joined(runs) == "logo")
    #expect(runs.first?.linkDestination == "https://example.com/logo.png")
  }
}
