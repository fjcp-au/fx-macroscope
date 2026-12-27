import MacsSharedSwiftUI
import Testing

@testable import fx_macroscope

/// The views FXMacroscope draws markdown with (moved here from fx-scopekit at 2.0.0, each
/// app drawing its own): the bits of them that are logic. The parser's tests stay in
/// scopekit.
struct MarkdownViewsTests {
  private func kinds(_ markdown: String) -> [MarkdownBlock.Kind] {
    MarkdownBlocks.parse(markdown).map(\.kind)
  }

  @Test func onlyAFileBesideTheDocumentIsAskedFor() {
    #expect(MarkdownDocumentView.isLocal("images/a.png"))
    #expect(MarkdownDocumentView.isLocal("../a.png"))
    #expect(MarkdownDocumentView.isLocal("a/b:c.png"))
    #expect(!MarkdownDocumentView.isLocal("https://example.com/a.png"))
    #expect(!MarkdownDocumentView.isLocal("//example.com/a.png"))
    #expect(!MarkdownDocumentView.isLocal("data:image/png;base64,AAAA"))
    #expect(!MarkdownDocumentView.isLocal("file:///etc/passwd"))
  }

  @Test func taskListItemsDrawTheirBoxInPlaceOfTheBullet() {
    guard case .bulletList(let items) = kinds("- [x] done\n- [ ] to do\n- plain").first else {
      Issue.record("no list")
      return
    }
    #expect(items.map(TranscriptBlockView.bulletMarker) == ["☑", "☐", "•"])
  }

  @Test func aNumberedTaskItemKeepsItsNumberAndLeadsWithTheBox() {
    guard case .numberedList(let items) = kinds("1. [x] done\n2. plain").first else {
      Issue.record("no list")
      return
    }
    let rows = TranscriptBlockView.numbered(items)
    #expect(rows.map(\.marker) == ["1.", "2."])
    #expect(rows.map { $0.item.runs.map(\.text).joined() } == ["☑ done", "plain"])
  }

  @Test func repeatedHeadingsAreNumbered() {
    let blocks = MarkdownBlocks.parseDocument("# Notes\n\ntext\n\n## Notes\n\n## Other\n\n## Notes")
    let anchors = MarkdownDocumentView.anchors(of: blocks)
    #expect(anchors == [0: "notes", 2: "notes-1", 3: "other", 4: "notes-2"])
  }
}
