import AppKit
import MacsModel
import MacsShared
import MacsSharedCore
import MicroProtocol
import Testing

@testable import fx_macroscope

/// The static transcript's card of shown text (backlog 084235), with no window: the
/// header's chevron and label, open and closed, the block's text as markdown or as written,
/// its links made `$/` paths against the card's base, and the factory building it from a
/// call's result.
@MainActor
struct StaticShownRowTests {
  private typealias S = StaticTranscriptStyle

  // MARK: The card

  @Test func anOpenCardShowsItsLabelThenItsTextOnTheBlock() {
    let card = StaticShownRow(label: "Output of cargo test", shown: ShownText(format: .text, text: "ok 12 tests"))
    let height = card.layout(forWidth: 600)
    #expect(card.chevronName == "chevron.down")
    #expect(card.drawnStrings == ["Output of cargo test", "ok 12 tests"])
    #expect(!card.blockRect.isEmpty)
    #expect(card.blockRect.minX == S.indent, "indented as a tool row's output")
    #expect(card.blockRect.minY >= S.lineHeight(S.secondary), "below the header")
    #expect(height == card.blockRect.maxY)
    #expect(card.answer == nil, "text is drawn as written")
  }

  @Test func aClosedCardIsItsHeaderAlone() {
    let card = StaticShownRow(
      label: "docs/notes.md", shown: ShownText(text: "# Notes\n\nSome text."), expanded: false)
    let height = card.layout(forWidth: 600)
    #expect(card.chevronName == "chevron.right")
    #expect(card.drawnStrings == ["docs/notes.md"])
    #expect(card.blockRect.isEmpty)
    #expect(card.answer == nil)
    #expect(height == S.lineHeight(S.secondary))
  }

  @Test func theTextFormatUsesTheOneProportionalFont() throws {
    let card = StaticShownRow(label: "Output", shown: ShownText(format: .text, text: "a  b"))
    _ = card.layout(forWidth: 600)
    let text = try #require(card.selectionPieces.last?.string)
    let font = try #require(text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
    #expect(!font.isFixedPitch, "one typeface everywhere (113518)")
  }

  @Test func markdownIsDrawnAsAnAnswer() throws {
    let card = StaticShownRow(label: "Output", shown: ShownText(text: "# Title\n\nA **bold** word."))
    _ = card.layout(forWidth: 600)
    _ = try #require(card.answer, "markdown is an answer's blocks")
    #expect(card.drawnStrings.first == "Output")
    #expect(card.drawnStrings.contains { $0.contains("Title") })
    #expect(card.drawnStrings.contains { $0.contains("A bold word.") })
  }

  @Test func theHeaderIsWhereItsClickLands() {
    let card = StaticShownRow(label: "Output", shown: ShownText(format: .text, text: "one\ntwo\nthree"))
    _ = card.layout(forWidth: 600)
    #expect(card.isHeader(CGPoint(x: 4, y: 2)))
    #expect(!card.isHeader(CGPoint(x: S.indent + 4, y: card.blockRect.midY)), "not on the block")
  }

  @Test func withWrapOffALongTextLineRunsOnPastTheWidth() {
    let line = String(repeating: "0123456789 ", count: 40)
    let runsOn = StaticShownRow(label: "Output", shown: ShownText(format: .text, text: line), wraps: false)
    let height = runsOn.layout(forWidth: 300)
    #expect(runsOn.extent > 300, "scrolls sideways")
    #expect(runsOn.blockRect.width > 300 - S.indent, "the block's fill covers the line")
    #expect(runsOn.blockRect.maxX == runsOn.extent)

    let wrapped = StaticShownRow(label: "Output", shown: ShownText(format: .text, text: line))
    let wrappedHeight = wrapped.layout(forWidth: 300)
    #expect(wrapped.extent == 0)
    #expect(height < wrappedHeight, "one line, not many")
  }

  @Test func aLongLabelIsCutInItsMiddle() throws {
    let path = "Sources/fx-macroscope/Views/StaticTranscript/Deeply/Nested/Folder/StaticShownRow.swift"
    let card = StaticShownRow(label: path, shown: ShownText(text: "x"), expanded: false)
    _ = card.layout(forWidth: 260)
    let label = try #require(card.selectionPieces.first?.string)
    let style = try #require(label.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
    #expect(style.lineBreakMode == .byTruncatingMiddle)
  }

  // MARK: Links

  @Test func aLinkWithASchemeIsKept() {
    #expect(StaticShownLinks.target(of: "https://example.com/a", base: "$/docs/") == "https://example.com/a")
  }

  @Test func aRelativeLinkIsItsPathAgainstTheBase() {
    #expect(StaticShownLinks.target(of: "notes.md", base: "$/docs/") == "$/docs/notes.md")
    #expect(StaticShownLinks.target(of: "../README.md", base: "$/docs/") == "$/README.md")
    #expect(StaticShownLinks.target(of: "/README.md", base: "$/docs/") == "$/README.md")
    #expect(StaticShownLinks.target(of: "my%20notes.md", base: "$/docs/") == "$/docs/my%20notes.md", "encoded again")
  }

  @Test func aLinkNamingNoPathInTheMicrospaceIsDropped() {
    #expect(StaticShownLinks.target(of: "notes.md", base: nil) == nil, "no base")
    #expect(StaticShownLinks.target(of: "../../etc/passwd", base: "$/docs/") == nil, "past the root")
  }

  @Test func withoutFileLinksOnlyLinksWithASchemeAreKept() {
    for link in ["notes.md", "/README.md", "$/README.md"] {
      #expect(StaticShownLinks.target(of: link, base: "$/docs/", filesLinked: false) == nil, "\(link)")
    }
    #expect(
      StaticShownLinks.target(of: "https://example.com", base: "$/docs/", filesLinked: false)
        == "https://example.com")
    let blocks = StaticShownLinks.resolved(
      MarkdownBlocks.parse("[a](a.md), [b](/b.md) and [web](https://example.com)"), base: "$/docs/",
      filesLinked: false)
    #expect(links(blocks) == ["https://example.com"])
  }

  /// Every link the blocks carry, in order, nested lists' and tables' too.
  private func links(_ blocks: [MarkdownBlock]) -> [String] {
    func runs(_ runs: [MarkdownBlock.Run]) -> [String] {
      runs.compactMap(\.linkDestination)
    }
    func items(_ items: [MarkdownBlock.Kind.Item]) -> [String] {
      items.flatMap { runs($0.runs) + links($0.nested) }
    }
    return blocks.flatMap { block -> [String] in
      switch block.kind {
      case .paragraph(let r), .quote(let r): runs(r)
      case .bulletList(let i), .numberedList(let i): items(i)
      case .table(let header, _, let rows): header.flatMap(runs) + rows.flatMap { $0.flatMap(runs) }
      default: []
      }
    }
  }

  @Test func theBlocksLinksAreResolvedEverywhere() {
    let markdown = """
      See [notes](notes.md) and [the web](https://example.com).

      - one
        - [readme](/README.md)

      | file |
      | --- |
      | [design](design.md) |

      [gone](../../outside.md)
      """
    let blocks = StaticShownLinks.resolved(MarkdownBlocks.parse(markdown), base: "$/docs/")
    #expect(
      links(blocks) == ["$/docs/notes.md", "https://example.com", "$/README.md", "$/docs/design.md"],
      "the one past the root is plain text")
  }

  // MARK: The factory

  @Test func aCallsShownTextIsACardInItsEntry() throws {
    let pane = ProtocolPane(activityInterval: 3600)
    let transcript = pane.transcript
    transcript.started()
    for message: MicaMessage in [
      .hello(protocolVersion: 2, version: "1.70.0", features: [MicaFeature.replayRequests, MicaFeature.liveEntries]),
      .historyBegin(conversation: "2026-12-02-100000+1100", reason: .start),
      .historyDone(omitted: 0),
      .toolBanner(
        name: "RUN SHELL", args: "cargo test", attention: .plain, tool: "run-shell",
        arguments: ["command": .string("cargo test")], call: "toolu_1"),
      .toolResult(
        tool: "run-shell", ok: true, summary: "ok", call: "toolu_1",
        show: ShownText(format: .text, text: "test result: ok")),
    ] {
      transcript.apply(.message(message))
    }
    let entry = try #require(
      transcript.entries.first { if case .shown = $0.content { true } else { false } }, "a card's entry")
    let rows = try #require(StaticSharedRows.grouped(TranscriptRows.rows(of: transcript))[entry.id])
    let inputs = StaticRowFactory.inputs(for: entry, in: pane)
    #expect(inputs.shownExpanded, "open from the start")
    let row = StaticRowFactory.row(for: entry, rows: rows, inputs: inputs, in: pane)
    let card = try #require(row.parts.compactMap { $0 as? StaticShownRow }.first)
    #expect(card.label == "Output of cargo test")
    #expect(card.expanded)

    var closed = inputs
    closed.shownExpanded = false
    let shut = StaticRowFactory.row(for: entry, rows: rows, inputs: closed, in: pane)
    let closedCard = try #require(shut.parts.compactMap { $0 as? StaticShownRow }.first)
    #expect(!closedCard.expanded)
  }

  /// A remote pane has no folder to open a file in, so a card's file links are not offered.
  @Test func aPaneWithNoFolderOffersNoFileLinks() throws {
    let pane = ProtocolPane(activityInterval: 3600)
    pane.viewerLinks = ViewerLinks(
      offered: { true }, editorsOffered: { true }, open: { _, _, _ in }, reveal: { _ in }, revealEditor: { _ in })
    let transcript = pane.transcript
    transcript.started()
    for message: MicaMessage in [
      .hello(protocolVersion: 2, version: "1.70.0", features: [MicaFeature.replayRequests, MicaFeature.liveEntries]),
      .historyBegin(conversation: "2026-12-02-100000+1100", reason: .start),
      .historyDone(omitted: 0),
      .toolBanner(
        name: "READ FILE", args: "docs/index.md", attention: .plain, tool: "read-file",
        arguments: ["path": .string("docs/index.md")], call: "toolu_2"),
      .toolResult(
        tool: "read-file", ok: true, summary: "ok", call: "toolu_2",
        show: ShownText(text: "[notes](notes.md)", base: "$/docs/")),
    ] {
      transcript.apply(.message(message))
    }
    let entry = try #require(
      transcript.entries.first { if case .shown = $0.content { true } else { false } }, "a card's entry")
    #expect(pane.baseURL == nil)
    #expect(!StaticRowFactory.inputs(for: entry, in: pane).linksOffered)

    pane.launchCommand = LaunchCommand(
      executable: "/usr/bin/true", arguments: [], environment: [:],
      currentDirectory: URL(fileURLWithPath: "/tmp/shown-ms", isDirectory: true))
    #expect(StaticRowFactory.inputs(for: entry, in: pane).linksOffered)
  }
}
