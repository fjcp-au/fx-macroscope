import AppKit
import MacsShared
import Testing

@testable import fx_macroscope

/// The static transcript's task lists (scki 6.25.0's states, drawn and copied as
/// `TranscriptBlockView` draws and `TranscriptCopyText` writes them), its copy text
/// (`StaticCopyText`), and its bare-URL links (scki's, from `MarkdownBlocks`) and
/// strikethrough.
@MainActor
@Suite("Static markdown text")
struct StaticMarkdownTextTests {
  // MARK: Helpers

  /// The text ops of one markdown block, laid out 640 wide.
  private static func texts(_ markdown: String) throws -> [(NSAttributedString, StaticTextPiece.Joiner)] {
    let block = try #require(MarkdownBlocks.parse(markdown).first)
    var ops: [StaticMarkdownLayout.Op] = []
    _ = StaticMarkdownLayout.layout(block, at: .zero, width: 640, into: &ops)
    return ops.compactMap { op in
      guard case .text(let string, _, let joiner) = op else { return nil }
      return (string, joiner)
    }
  }

  /// What selecting the whole block copies.
  private static func copy(_ markdown: String) throws -> String {
    let pieces = try texts(markdown).map { StaticTextPiece($0.0, .zero, joiner: $0.1) }
    let last = try #require(pieces.last)
    return StaticSelectionText.assemble(
      rows: [.pieces(pieces)], from: .init(row: 0, piece: 0, offset: 0),
      to: .init(row: 0, piece: pieces.count - 1, offset: last.length))
  }

  private static func color(_ string: NSAttributedString, at index: Int = 0) -> NSColor? {
    string.attribute(.foregroundColor, at: index, effectiveRange: nil) as? NSColor
  }

  private static func isStruck(_ string: NSAttributedString, at index: Int = 0) -> Bool {
    string.attribute(.strikethroughStyle, at: index, effectiveRange: nil) != nil
  }

  private static func link(_ string: NSAttributedString, at index: Int) -> StaticLink.Target? {
    (string.attribute(StaticLink.key, at: index, effectiveRange: nil) as? StaticLink)?.target
  }

  static let tasks = "- [ ] open\n- [x] done\n- [-] cancelled\n- [~] dropped\n- [/] going\n- [>] started\n- plain"

  // MARK: Task lists

  @Test func aBulletTasksMarkIsItsStateAndThePlainItemKeepsItsBullet() throws {
    let markers = try Self.texts(Self.tasks).enumerated().filter { $0.offset.isMultiple(of: 2) }.map(\.element.0.string)
    #expect(markers == ["☐", "☑", "☒", "☒", "◐", "◐", "•"])
  }

  @Test func onlyTheMarkOfATaskInProgressWearsTheAccent() throws {
    let markers = try Self.texts(Self.tasks).enumerated().filter { $0.offset.isMultiple(of: 2) }.map(\.element.0)
    let colors = markers.map { Self.color($0) }
    #expect(colors == [.secondaryLabelColor, .secondaryLabelColor, .secondaryLabelColor, .secondaryLabelColor, .controlAccentColor, .controlAccentColor, .secondaryLabelColor])
  }

  @Test func aFinishedTasksTextIsStruckAndDimmedAndTheRestIsNot() throws {
    let texts = try Self.texts(Self.tasks).enumerated().filter { !$0.offset.isMultiple(of: 2) }.map(\.element.0)
    #expect(texts.map(\.string) == ["open", "done", "cancelled", "dropped", "going", "started", "plain"])
    #expect(texts.map { Self.isStruck($0) } == [false, true, true, true, false, false, false])
    #expect(texts.map { Self.color($0) } == [.labelColor, .secondaryLabelColor, .secondaryLabelColor, .secondaryLabelColor, .labelColor, .labelColor, .labelColor])
  }

  @Test func aFinishedTasksLinkKeepsTheStandardBlue() throws {
    let text = try #require(Self.texts("- [x] see [the page](https://example.com)").last?.0)
    let at = (text.string as NSString).range(of: "the page").location
    #expect(Self.color(text, at: at) == StandardBlue.nsColor)
    #expect(Self.isStruck(text, at: at))
  }

  @Test func aNumberedTaskKeepsItsGreyNumberAndLeadsItsTextWithTheMark() throws {
    let texts = try Self.texts("1. [x] done\n2. [/] going\n3. plain")
    #expect(texts.map(\.0.string) == ["1.", "☑ done", "2.", "◐ going", "3.", "plain"])
    #expect(Self.color(texts[2].0) == .secondaryLabelColor)
    // The mark is not struck, the text after it is.
    #expect(!Self.isStruck(texts[1].0, at: 0))
    #expect(Self.isStruck(texts[1].0, at: 2))
    #expect(Self.color(texts[1].0, at: 2) == .secondaryLabelColor)
  }

  @Test func aPlainListIsAsItWas() throws {
    let texts = try Self.texts("- one\n- two")
    #expect(texts.map(\.0.string) == ["•", "one", "•", "two"])
    #expect(texts.map { Self.color($0.0) } == [.secondaryLabelColor, .labelColor, .secondaryLabelColor, .labelColor])
    #expect(try Self.copy("- one\n- two") == "• one\n• two")
  }

  // MARK: Copy text

  @Test func aTaskListCopiesAsTheMarkdownHasIt() throws {
    #expect(
      try Self.copy(Self.tasks)
        == "- [ ] open\n- [x] done\n- [-] cancelled\n- [-] dropped\n- [/] going\n- [/] started\n• plain")
    #expect(try Self.copy("1. [x] done\n2. [ ] to do") == "1. [x] done\n2. [ ] to do")
  }

  @Test func aBulletTaskCopiesAsATaskItemAsCopyListDoes() throws {
    let markdown = "- [x] done\n- [ ] to do"
    #expect(try Self.copy(markdown) == "- [x] done\n- [ ] to do")
    let string = NSMutableAttributedString(string: "☑")
    StaticCopyText.mark(string, as: .done, bullet: true)
    #expect(StaticCopyText.text(of: string, from: 0, to: 1) == "- [x]")
  }

  @Test func aCutThroughTheMarkCopiesTheWholeMark() {
    let string = NSMutableAttributedString(string: "☑ done")
    StaticCopyText.mark(string, as: .done)
    #expect(StaticCopyText.text(of: string, from: 0, to: 1) == "[x]")
    #expect(StaticCopyText.text(of: string, from: 0, to: 6) == "[x] done")
    #expect(StaticCopyText.text(of: string, from: 2, to: 6) == "done")
    #expect(StaticCopyText.text(of: string, from: 4, to: 2) == "")
    #expect(StaticCopyText.text(of: NSAttributedString(string: "plain"), from: 1, to: 3) == "la")
  }

  @Test func aStringTooShortForTheMarkIsLeftAlone() {
    let string = NSMutableAttributedString(string: "")
    StaticCopyText.mark(string, as: .open)
    #expect(string.length == 0)
  }

  // MARK: Autolinks and strikethrough

  @Test func aBareURLInAStaticRowIsALinkInTheStandardBlue() throws {
    let text = try #require(Self.texts("Read https://example.com/page today.").first?.0)
    let at = (text.string as NSString).range(of: "https").location
    #expect(Self.link(text, at: at) == .url("https://example.com/page"))
    #expect(Self.color(text, at: at) == StandardBlue.nsColor)
    #expect(Self.link(text, at: 0) == nil)
    #expect(Self.link(text, at: text.length - 1) == nil)
  }

  @Test func bareURLsInAListItemAndAfterWwwAreLinksAndCodeIsNot() throws {
    let item = try #require(Self.texts("- see https://a.example/x, then").last?.0)
    let at = (item.string as NSString).range(of: "https").location
    #expect(Self.link(item, at: at) == .url("https://a.example/x"))
    #expect(Self.link(item, at: item.length - 1) == nil, "the comma and after are not")

    let www = try #require(Self.texts("Go to www.example.com now.").first?.0)
    let wwwAt = (www.string as NSString).range(of: "www").location
    #expect(Self.link(www, at: wwwAt) == .url("http://www.example.com"))

    let code = try #require(Self.texts("Run `https://a.example` as is.").first?.0)
    let codeAt = (code.string as NSString).range(of: "https").location
    #expect(Self.link(code, at: codeAt) == nil)
  }

  @Test func strikethroughIsDrawnInAStaticRow() throws {
    let text = try #require(Self.texts("kept ~~gone~~ kept").first?.0)
    let at = (text.string as NSString).range(of: "gone").location
    #expect(Self.isStruck(text, at: at))
    #expect(!Self.isStruck(text, at: 0))
  }

  @Test func strikethroughIsDrawnInAStaticHeadingAndItsItalicKeepsTheHeadingWeight() throws {
    let text = try #require(Self.texts("## Ship ~~it~~ *now*").first?.0)
    let struck = (text.string as NSString).range(of: "it").location
    #expect(Self.isStruck(text, at: struck))
    #expect(!Self.isStruck(text, at: 0))
    let italic = (text.string as NSString).range(of: "now").location
    let font = try #require(text.attribute(.font, at: italic, effectiveRange: nil) as? NSFont)
    #expect(font.fontDescriptor.symbolicTraits.contains(.italic))
    #expect(try Self.copy("## Ship ~~it~~ *now*") == "Ship it now")
  }
}
