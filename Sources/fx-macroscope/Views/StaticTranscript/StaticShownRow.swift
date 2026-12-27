import AppKit
import MacsShared
import MacsSharedCore
import MicroProtocol

/// A card of shown text (backlog 084235): text a program or a file produced, drawn as
/// scopekit's `TranscriptShownCard` draws it in SwiftUI, in AppKit for the static transcript.
///
/// - **The header:** a chevron and the label (`Output of cargo test`, a path), one line in the
///   secondary tone, cut in the middle; a click on it opens or closes the card
///   (`StaticClickTarget.toggleShown`), which the container keeps by entry and builds again.
/// - **The block, while open:** the text on the one block fill, indented as a tool row's
///   output: markdown as an answer draws it (`StaticAnswerRow`), else as written, in
///   monospace. It starts open. With `wraps` false (View › Wrap Lines off) the text's long
///   lines run on, as a code block's do, and the fill runs on under them (`extent`).
/// - **Its links:** one with a scheme as it is; a relative or `/` link as the `$/` path it
///   names against the card's `base` (`ShownLink`), so a click opens it as an answer's file
///   link does, but only while `filesLinked` (the pane can open its files, as an answer's
///   `linksOffered`); else, or when it names no path in the microspace, plain text.
@MainActor
final class StaticShownRow: NSView, StaticSelectableRow {
  private typealias S = StaticTranscriptStyle

  let label: String
  let shown: ShownText
  let expanded: Bool
  private let header: StaticPaintedRow
  private let body: (any StaticSelectableRow)?
  /// The width an unwrapped text block's longest line needs; 0 while it wraps.
  private let runsOn: CGFloat
  /// The block's fill, in the row's coordinates; empty while closed.
  private(set) var blockRect: CGRect = .zero

  init(
    label: String, shown: ShownText, expanded: Bool = true, wraps: Bool = true, filesLinked: Bool = true,
    missing: StaticMissingLink? = nil
  ) {
    self.label = label
    self.shown = shown
    self.expanded = expanded
    header = Self.header(label, expanded: expanded)
    body = expanded ? Self.body(shown, wraps: wraps, filesLinked: filesLinked, missing: missing) : nil
    runsOn =
      expanded && !wraps && shown.format == .text
      ? StaticMarkdownLayout.unwrappedWidth(Self.plain(shown.text)) : 0
    super.init(frame: .zero)
    wantsLayer = true
    layerContentsRedrawPolicy = .onSetNeedsDisplay
    addSubview(header)
    if let body { addSubview(body) }
  }

  required init?(coder: NSCoder) { nil }

  nonisolated override var isFlipped: Bool { true }
  nonisolated override func hitTest(_ point: NSPoint) -> NSView? { nil }

  func layout(forWidth width: CGFloat) -> CGFloat {
    var height = header.layout(forWidth: width)
    header.setFrameOrigin(.zero)
    if let body {
      let padding = S.blockPadding
      let top = height + S.innerGap
      let inner = max(width - S.indent - 2 * padding, runsOn, 1)
      let bodyHeight = body.layout(forWidth: inner)
      body.setFrameOrigin(CGPoint(x: S.indent + padding, y: top + padding))
      // The fill runs on under whatever runs on past the width (Wrap Lines off).
      let blockWidth = max(width - S.indent, max(inner, body.extent) + 2 * padding)
      blockRect = CGRect(x: S.indent, y: top, width: blockWidth, height: bodyHeight + 2 * padding)
      height = blockRect.maxY
    } else {
      blockRect = .zero
    }
    setFrameSize(NSSize(width: max(width, extent), height: height))
    needsDisplay = true
    return height
  }

  /// How far its block runs on (Wrap Lines off); 0 while it keeps to its width.
  var extent: CGFloat {
    guard body != nil, runsOn > 0 || (body?.extent ?? 0) > 0 else { return 0 }
    return blockRect.maxX
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
  }

  override func draw(_ dirtyRect: NSRect) {
    guard !blockRect.isEmpty, blockRect.intersects(dirtyRect) else { return }
    S.blockFill.setFill()
    NSBezierPath(roundedRect: blockRect, xRadius: S.cornerRadius, yRadius: S.cornerRadius).fill()
  }

  /// Whether `point` (the row's own coordinates) is on its header: a click there opens or
  /// closes the card.
  func isHeader(_ point: CGPoint) -> Bool {
    header.frame.contains(point)
  }

  /// The header's text, then the block's, in the row's coordinates.
  var selectionPieces: [StaticTextPiece] {
    var pieces = header.selectionPieces
    if let body {
      let origin = body.frame.origin
      for (index, piece) in body.selectionPieces.enumerated() {
        pieces.append(
          StaticTextPiece(
            piece.string, piece.rect.offsetBy(dx: origin.x, dy: origin.y),
            joiner: index == 0 ? .newline : piece.joiner))
      }
    }
    return pieces
  }

  /// The texts its header and a plain block draw (for the tests); a markdown block's are
  /// its selection pieces'.
  var drawnStrings: [String] {
    selectionPieces.map(\.string.string)
  }

  /// The header's chevron (for the tests).
  var chevronName: String? { header.drawnSymbols.first?.name }

  /// The markdown block, while open (for the tests).
  var answer: StaticAnswerRow? { body as? StaticAnswerRow }

  // MARK: Parts

  /// The chevron, centred in the chevron's column, and the label after the rail's gap.
  private static func header(_ label: String, expanded: Bool) -> StaticPaintedRow {
    let chevron = StaticSymbol(
      name: expanded ? "chevron.down" : "chevron.right", pointSize: S.secondarySize,
      weight: .semibold, color: S.color(.secondary))
    let text = S.text(label, font: S.secondary, color: S.color(.secondary), lineBreak: .byTruncatingMiddle)
    return StaticPaintedRow { width in
      let height = S.lineHeight(S.secondary)
      var frame = S.symbolFrame(chevron, x: 0, lineTop: 0, lineHeight: height)
      frame.origin.x = max((S.chevronWidth - frame.width) / 2, 0)
      let x = S.chevronWidth + S.railGap
      return (
        height,
        [.symbol(chevron, frame), .text(text, CGRect(x: x, y: 0, width: max(width - x, 0), height: height))]
      )
    }
  }

  /// The block's text: markdown with its links resolved, or the text as written.
  private static func body(
    _ shown: ShownText, wraps: Bool, filesLinked: Bool, missing: StaticMissingLink?
  ) -> any StaticSelectableRow {
    switch shown.format {
    case .markdown:
      let blocks = StaticShownLinks.resolved(
        MarkdownBlocks.parse(shown.text), base: shown.base, filesLinked: filesLinked)
      return StaticAnswerRow(blocks: blocks, wraps: wraps, missing: missing)
    case .text:
      let text = shown.text
      return StaticPaintedRow { width in
        let laid = S.textItems(text, font: S.body, color: S.color(.primary), origin: .zero, width: width)
        return (laid.height, laid.items)
      }
    }
  }

  /// The text block's text as it is set, for measuring its longest line.
  private static func plain(_ text: String) -> NSAttributedString {
    S.text(text.isEmpty ? " " : text, font: S.body, color: S.color(.primary))
  }
}

/// A card's links, as `TranscriptShownCard` follows them: one with a scheme kept; a relative
/// or `/` link made the `$/` path it names against the card's `base` (`ShownLink`), which a
/// click opens as an answer's file link (`TranscriptFileLinks`); any other dropped, its text
/// kept plain. With `filesLinked` false (a remote microspace: no file to open) only the
/// links with a scheme are kept.
enum StaticShownLinks {
  static func resolved(_ blocks: [MarkdownBlock], base: String?, filesLinked: Bool = true) -> [MarkdownBlock] {
    let rule = Rule(base: base, filesLinked: filesLinked)
    return blocks.map { resolved($0, rule) }
  }

  /// What a link is resolved against.
  private struct Rule {
    let base: String?
    let filesLinked: Bool
  }

  private static func resolved(_ block: MarkdownBlock, _ rule: Rule) -> MarkdownBlock {
    let kind: MarkdownBlock.Kind
    switch block.kind {
    case .paragraph(let runs):
      kind = .paragraph(runs: resolved(runs, rule))
    case .quote(let runs):
      kind = .quote(runs: resolved(runs, rule))
    case .bulletList(let items):
      kind = .bulletList(items: items.map { resolved($0, rule) })
    case .numberedList(let items):
      kind = .numberedList(items: items.map { resolved($0, rule) })
    case .table(let header, let alignments, let rows):
      kind = .table(
        header: header.map { resolved($0, rule) }, alignments: alignments,
        rows: rows.map { $0.map { resolved($0, rule) } })
    case .heading, .code, .image, .rule:
      kind = block.kind
    }
    return MarkdownBlock(kind: kind)
  }

  private static func resolved(_ item: MarkdownBlock.Kind.Item, _ rule: Rule) -> MarkdownBlock.Kind.Item {
    var item = item
    item.runs = resolved(item.runs, rule)
    item.nested = item.nested.map { resolved($0, rule) }
    return item
  }

  private static func resolved(_ runs: [MarkdownBlock.Run], _ rule: Rule) -> [MarkdownBlock.Run] {
    runs.map { run in
      var run = run
      run.linkDestination = run.linkDestination.flatMap {
        target(of: $0, base: rule.base, filesLinked: rule.filesLinked)
      }
      return run
    }
  }

  /// Where a link goes: as it is with a scheme, else its `$/` path (percent-encoded, as a
  /// URL's path) while `filesLinked`; nil when it names no path in the microspace, or the
  /// pane can't open one.
  static func target(of link: String, base: String?, filesLinked: Bool = true) -> String? {
    if URL(string: link)?.scheme != nil { return link }
    guard filesLinked else { return nil }
    return ShownLink.resolve(link, base: base)?.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)
  }
}
