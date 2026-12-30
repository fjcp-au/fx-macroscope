import AppKit
import MacsShared
import MacsSharedSwiftUI
import MacsSharedCore

// The static AppKit transcript's markdown rows (arch's static-rows contract, 21 Nov): the
// answer, the reply as it streams, and the working line. AppKit only, view-only: each
// top-level markdown block is one layer-backed view that draws its text, fills and rules in
// `draw(_:)` from a list of drawing ops worked out in `layout(forWidth:)`. The look is
// scopekit's `TranscriptBlockView` family (`TranscriptMarkdownView.swift`) in the Mac's
// transcript style (`MacTranscriptStyle`): the same fonts, tones, gaps, indent, block fill,
// corner radius and table widths (`TranscriptTable.columnWidths`). Links wear the accent,
// and carry their destination (`StaticLink.key`) for the container's click.

// MARK: Factory

/// The markdown rows the static transcript builds: `.answer`, the streaming reply, and the
/// working line.
@MainActor
enum StaticMarkdownRows {
  /// `.answer(text)`. Pass the text as `EntryView.answer` drew it: linkified with
  /// `TranscriptFileLinks.linkify(text, base:macrospace:isFile:)` when the pane's viewer links are
  /// offered (its file links then wear the link colour), else as it is. `wraps` false (View ›
  /// Wrap Lines off): its code blocks, tables and long paths run on past the width
  /// (`StaticMarkdownLayout`), and the row's `extent` says how far.
  /// `cell` true: the agent's text cell (020349), `selected` its clicked look, `hovered` its
  /// hovered look.
  static func answer(
    _ markdown: String, wraps: Bool = true, missing: StaticMissingLink? = nil, cell: Bool = false,
    selected: Bool = false, hovered: Bool = false
  ) -> StaticAnswerRow {
    StaticAnswerRow(
      markdown: markdown, wraps: wraps, missing: missing, cell: cell, selected: selected, hovered: hovered)
  }

  /// The reply as it streams (`transcript.streamingText`); feed it `update(text:)`.
  /// `rendered` false is today's look (as the SwiftUI `StreamingAnswer` was: the text
  /// plain, in the body font); true renders it as markdown, as the answer will be.
  static func streaming(_ text: String, rendered: Bool = false) -> StaticStreamingRow {
    StaticStreamingRow(text: text, rendered: rendered)
  }

  /// The working line (`WorkingRow`): `working` is `transcript.activity == .working`
  /// ("Working…", else "Connecting…"), then `transcript.dotTimes`, `.banked` and
  /// `.streamingRate`; `shown` is the pane's `paneShown`; `cogSide` is the rows' cog size,
  /// `RowSlot.cog(_:)` at the sidebar's icon size; `toolStartedAt` is the transcript's, on
  /// `clock` (its `streamClock`); `bookLook` books its look-again (`StaticWorkingRow.LookBooking`).
  /// Feed it `update(...)`.
  static func working(
    working: Bool, dotTimes: [Double], banked: Double, rate: Double?, shown: Bool = true,
    cogSide: CGFloat = StaticWorkingRow.mediumCogSide, toolStartedAt: Double? = nil,
    openCall: OpenCall? = nil,
    clock: @escaping () -> Double = StaticWorkingRow.wallClock,
    bookLook: @escaping StaticWorkingRow.LookBooking = StaticWorkingRow.bookOnMain
  ) -> StaticWorkingRow {
    StaticWorkingRow(
      working: working, dotTimes: dotTimes, banked: banked, rate: rate, shown: shown, cogSide: cogSide,
      toolStartedAt: toolStartedAt, openCall: openCall, clock: clock, bookLook: bookLook)
  }
}

// MARK: Rows

/// An answer: its markdown blocks stacked `innerGap` apart, full width (wider, as wide as
/// its widest block, when it doesn't wrap).
final class StaticAnswerRow: NSView, StaticSelectableRow {
  private var stack: StaticBlockStack
  /// The cell's padding: none for blocks inside another card.
  private var pad = StaticAnswerRow.Padding()
  /// The cell's colours; nil for blocks inside another card (for the tests too).
  private(set) var look: StaticSharedRows.CellLook?

  /// Space between the cell's edges and its blocks.
  struct Padding: Equatable {
    var top: CGFloat = 0
    var side: CGFloat = 0
    var bottom: CGFloat = 0
  }

  /// The agent's text cell's padding (020349, `svg:160-162`): 12 at the sides; the first
  /// baseline 23 from the top and the last 15 from the bottom, on `lineSpacing` lines (AppKit
  /// puts a line's extra height above its glyphs, so a line's baseline sits its font's
  /// descent above its foot).
  static var cellPadding: Padding {
    let S = StaticTranscriptStyle.self
    let descent = -StaticMarkdownLayout.bodyFont.descender
    return Padding(
      top: S.spacedTop(baseline: S.cellBaseline), side: S.cellPadding,
      bottom: S.textCellHeight(lines: 1) - S.cellBaseline - descent)
  }

  init(
    markdown: String, wraps: Bool = true, missing: StaticMissingLink? = nil, cell: Bool = false,
    selected: Bool = false, hovered: Bool = false
  ) {
    stack = StaticBlockStack(wraps: wraps, missing: missing, spaced: cell)
    super.init(frame: .zero)
    StaticRowSetup.apply(to: self)
    if cell {
      makeCell(StaticSharedRows.cellLook(.init(selected: selected, hovered: hovered)))
      pad = Self.cellPadding
    }
    stack.set(MarkdownBlocks.parse(markdown), in: self)
  }

  /// The agent's text is a rounded cell in the tool-call grey with white text (113518), in a
  /// call cell's look for its state, outline included (020349, B's `cellLook`); the cell's
  /// own dark appearance makes every colour inside it resolve as on a dark ground. The
  /// layer's border lies inside its bounds, as a painted cell's outline does.
  private func makeCell(_ look: StaticSharedRows.CellLook) {
    self.look = look
    appearance = NSAppearance(named: .darkAqua)
    var fill = look.fill.cgColor
    var outline = look.outline.cgColor
    (appearance ?? NSAppearance.currentDrawing()).performAsCurrentDrawingAppearance {
      fill = look.fill.cgColor
      outline = look.outline.cgColor
    }
    layer?.backgroundColor = fill
    layer?.borderColor = outline
    layer?.borderWidth = look.outlineWidth
    layer?.cornerRadius = StaticTranscriptStyle.cellRadius
  }

  /// Its blocks' text frames, in its own coordinates, at the last layout (for the tests).
  var textFrames: [CGRect] {
    subviews.compactMap { $0 as? StaticMarkdownBlockView }.flatMap { view in
      view.selectionPieces.map { $0.rect.offsetBy(dx: view.frame.minX, dy: view.frame.minY) }
    }
  }

  /// Blocks already parsed: a card of shown text's, its links resolved (`StaticShownLinks`).
  init(blocks: [MarkdownBlock], wraps: Bool = true, missing: StaticMissingLink? = nil) {
    stack = StaticBlockStack(wraps: wraps, missing: missing)
    super.init(frame: .zero)
    StaticRowSetup.apply(to: self)
    stack.set(blocks, in: self)
  }

  required init?(coder: NSCoder) { nil }

  nonisolated override var isFlipped: Bool { true }
  nonisolated override func hitTest(_ point: NSPoint) -> NSView? { nil }

  func layout(forWidth width: CGFloat) -> CGFloat {
    let height = stack.layout(width: max(width - 2 * pad.side, 1), padding: pad)
    setFrameSize(NSSize(width: max(width, stack.extent + pad.side), height: height))
    return height
  }

  var extent: CGFloat { stack.extent }

  var selectionPieces: [StaticTextPiece] { stack.selectionPieces }

  /// The top-level block under a point of the row (its menu's Copy Paragraph, Copy Code,
  /// …); nil between blocks.
  func block(at point: CGPoint) -> MarkdownBlock? { stack.block(at: point) }
}

/// The reply as it streams. Plain (today's look): one view of the text's lines, each
/// measured once, so an update measures and redraws only the last line and the new ones
/// (`StaticPlainTextView`). Rendered: the answer's blocks, re-parsed, with the unchanged
/// leading blocks kept as they were and the changed ones laid out again in their views.
final class StaticStreamingRow: NSView, StaticSelectableRow {
  private(set) var text: String
  let rendered: Bool
  private var stack = StaticBlockStack()
  private let plain: StaticPlainTextView?
  private var width: CGFloat?

  init(text: String, rendered: Bool) {
    self.text = text
    self.rendered = rendered
    plain = rendered ? nil : StaticPlainTextView()
    super.init(frame: .zero)
    StaticRowSetup.apply(to: self)
    if let plain {
      addSubview(plain)
      plain.set(text)
    } else {
      stack.set(MarkdownBlocks.parse(text), in: self)
    }
  }

  required init?(coder: NSCoder) { nil }

  nonisolated override var isFlipped: Bool { true }
  nonisolated override func hitTest(_ point: NSPoint) -> NSView? { nil }

  func layout(forWidth width: CGFloat) -> CGFloat {
    self.width = width
    let height = plain?.layout(forWidth: width) ?? stack.layout(width: width)
    setFrameSize(NSSize(width: width, height: height))
    return height
  }

  /// The text so far; returns the row's new height (the container restacks if it moved).
  /// Before the first `layout(forWidth:)` it returns 0 and lays nothing out.
  @discardableResult
  func update(text: String) -> CGFloat {
    guard text != self.text else { return frame.height }
    self.text = text
    if let plain {
      plain.set(text)
      guard width != nil else { return 0 }
      let height = plain.height
      setFrameSize(NSSize(width: frame.width, height: height))
      return height
    }
    stack.set(MarkdownBlocks.parse(text), in: self)
    guard let width else { return 0 }
    return layout(forWidth: width)
  }

  var selectionPieces: [StaticTextPiece] { plain?.selectionPieces ?? stack.selectionPieces }
}

/// Plain text in the body font, as `Text(text)` draws it, kept as its lines: each line is
/// measured once at a width (SwiftUI's fixed line height makes the lines' heights add up to
/// the whole's). When the text grows (the old text a prefix of the new), every line but the
/// old last one is kept, and only the last line and the new ones are measured and redrawn;
/// any other change measures it all again. No text draws nothing (height 0).
final class StaticPlainTextView: NSView {
  private var text = ""
  private var lines: [NSAttributedString] = []
  /// Each line's top and height at `width`; as many as `lines` once laid out.
  private var tops: [CGFloat] = []
  private var heights: [CGFloat] = []
  /// Where the last line starts, in UTF-8 bytes of `text`.
  private var lastLineStart = 0
  private var width: CGFloat?
  private(set) var height: CGFloat = 0

  override init(frame: NSRect) {
    super.init(frame: frame)
    StaticRowSetup.apply(to: self)
  }

  required init?(coder: NSCoder) { nil }

  nonisolated override var isFlipped: Bool { true }
  nonisolated override func hitTest(_ point: NSPoint) -> NSView? { nil }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
  }

  /// The new text; lays out what changed when a width is known.
  func set(_ new: String) {
    guard new != text else { return }
    let grows = !text.isEmpty && new.utf8.starts(with: text.utf8)
    let keep = grows ? max(0, lines.count - 1) : 0
    let from = grows ? lastLineStart : 0
    text = new
    let tail = new.utf8.dropFirst(from)
    var start = from
    var newLines: [NSAttributedString] = []
    if !new.isEmpty {
      // A line per `\n`; a text ending in one has an empty last line.
      for piece in Substring(tail).split(separator: "\n", omittingEmptySubsequences: false) {
        lastLineStart = start
        start += piece.utf8.count + 1
        newLines.append(
          NSAttributedString(
            string: String(piece),
            attributes: StaticMarkdownLayout.attributes(StaticMarkdownLayout.bodyFont, NSColor.labelColor)))
      }
    } else {
      lastLineStart = 0
    }
    lines = Array(lines.prefix(keep)) + newLines
    tops = Array(tops.prefix(keep))
    heights = Array(heights.prefix(keep))
    guard let width else { return }
    measure(from: keep, width: width)
  }

  func layout(forWidth width: CGFloat) -> CGFloat {
    if width != self.width {
      self.width = width
      tops = []
      heights = []
      measure(from: 0, width: width)
      needsDisplay = true
    }
    return height
  }

  /// Measures the lines from `index` on, sizes the view, and redraws just them.
  private func measure(from index: Int, width: CGFloat) {
    let top = index > 0 ? tops[index - 1] + heights[index - 1] : 0
    var y = top
    for line in lines[index...] {
      let lineHeight = StaticMarkdownLayout.measure(line, width: width).height
      tops.append(y)
      heights.append(lineHeight)
      y += lineHeight
    }
    let old = height
    height = y
    frame = NSRect(x: 0, y: 0, width: width, height: height)
    if index < lines.count || height < old {
      setNeedsDisplay(NSRect(x: 0, y: top, width: width, height: max(height, old) - top))
    }
  }

  /// Its lines, a line apart (it sits at its row's origin).
  var selectionPieces: [StaticTextPiece] {
    guard let width else { return [] }
    return lines.indices.filter { $0 < tops.count }.map {
      StaticTextPiece(lines[$0], NSRect(x: 0, y: tops[$0], width: width, height: heights[$0]), joiner: .newline)
    }
  }

  override func draw(_ dirtyRect: NSRect) {
    StaticRowDraws.record(self)
    guard let width else { return }
    for (index, line) in lines.enumerated() where index < tops.count {
      let rect = NSRect(x: 0, y: tops[index], width: width, height: heights[index])
      guard rect.intersects(dirtyRect) else { continue }
      StaticMarkdownLayout.drawText(line, in: rect)
    }
  }
}

/// The working line: the agent's sparkle (scopekit's `RowIconView`, item 232958; the cog
/// until then, macs-10), "Working…" or "Connecting…" in the body size and the quiet tone, and
/// the streaming rate in the secondary size with monospaced digits; centred on one line,
/// `innerGap` apart. The sparkle pulses while working, fades while starting, and is kicked
/// by each new thinking dot (`dotTimes`); it moves only while shown.
/// `banked` is kept for the callers: the sparkle's motion needs only the kicks. The sparkle
/// sits in a holder that takes no hits (`HitlessHolder`), so a right-click reaches the row's
/// menu whatever the row's own `hitTest` does. The sparkle is the rows' size (`cogSide`, item
/// 131522), so it grows with the sidebar's icon size, and the row grows to fit it. The
/// `cog` names stay, after the slot they fill (`RowSlot.cog`). While a tool call has run a
/// second or more (`toolStartedAt`, item 140832), the sparkle ticks (Tool running's look)
/// and the label reads "Running a tool…"; a shorter call changes nothing, and the row looks
/// again when the call reaches the second (scopekit's `WorkingToolLook`).
final class StaticWorkingRow: NSView, StaticTranscriptRow {
  private let cog: RowIconView
  private let cogHolder = HitlessHolder()
  private var lastKick: Double?
  private var working: Bool
  private var toolStartedAt: Double?
  /// The oldest open call the summary names (item 114833): the label says it.
  private var openCall: OpenCall?
  private let clock: () -> Double
  private let bookLook: LookBooking
  /// Bumped at each look, so a look-again booked for an older state does nothing.
  private var lookRun = 0
  private var label: NSAttributedString
  private var rateText: NSAttributedString?
  private var height: CGFloat = 0
  /// The panel shows Model Output, which this row stands for (094509): the picked look of any
  /// cell, `clickedFill` outlined in `accent`.
  var isMarked = false {
    didSet { if isMarked != oldValue { needsDisplay = true } }
  }

  /// The cog's side: `RowSlot.cog(_:)` at the sidebar's icon size.
  private(set) var cogSide: CGFloat
  /// The cog's side at the medium icon size, `RowSlot.cog(.medium)`: until the pane knows.
  nonisolated static let mediumCogSide: CGFloat = 16
  /// The rate's minimum width (`frame(minWidth: 90)`), so a change of digits moves nothing.
  private static let rateMinWidth: CGFloat = 90

  /// "≈ 42 tok/s": an estimate from the characters streamed, so marked as one.
  static func rateLabel(_ rate: Double) -> String {
    "≈ \(Int(rate.rounded())) tok/s"
  }

  /// The transcript's own clock, `MicaTranscript.streamClock`'s default.
  nonisolated static func wallClock() -> Double { Date.now.timeIntervalSinceReferenceDate }

  /// Books a look `delay` seconds on, like scopekit's `MicaTranscript.StreamFlushBooking`;
  /// a test passes its own, to run the look by hand.
  typealias LookBooking = (Double, @escaping @MainActor () -> Void) -> Void

  /// The look-again on the main queue, `delay` seconds on.
  nonisolated static func bookOnMain(_ delay: Double, _ look: @escaping @MainActor () -> Void) {
    DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
      MainActor.assumeIsolated { look() }
    }
  }

  init(
    working: Bool, dotTimes: [Double], banked: Double, rate: Double?, shown: Bool,
    cogSide: CGFloat = StaticWorkingRow.mediumCogSide, toolStartedAt: Double? = nil,
    openCall: OpenCall? = nil,
    clock: @escaping () -> Double = StaticWorkingRow.wallClock,
    bookLook: @escaping LookBooking = StaticWorkingRow.bookOnMain
  ) {
    self.cogSide = cogSide
    self.working = working
    self.toolStartedAt = toolStartedAt
    self.openCall = openCall
    self.clock = clock
    self.bookLook = bookLook
    cog = RowIconView(size: cogSide)
    let inToolCall = Self.inToolCall(working: working, toolStartedAt: toolStartedAt, now: clock())
    let look = Self.look(working: working, inToolCall: inToolCall)
    label = Self.label(working: working, inToolCall: inToolCall, openCall: openCall)
    rateText = rate.map(Self.rate)
    super.init(frame: .zero)
    StaticRowSetup.apply(to: self)
    cogHolder.addSubview(cog)
    addSubview(cogHolder)
    lastKick = dotTimes.last
    cog.reset(look: look, lastKick: lastKick)
    cog.isHidden = !shown
    bookLookAgain()
  }

  /// A working agent's sparkle (the agent and worker states design): Waiting on AI's, pulsing,
  /// or Tool running's (`waitingOnWorker`), ticking, in a tool call; a starting one's ticking blue.
  static func look(working: Bool, inToolCall: Bool = false) -> RowIconLook {
    let status: AgentStatus =
      working ? (inToolCall ? .waitingOnWorker : .waitingOnAI) : .starting
    return status.look()
  }

  /// Whether a working agent's call shows: it has run a second at `now` (`WorkingToolLook`).
  static func inToolCall(working: Bool, toolStartedAt: Double?, now: Double) -> Bool {
    working && WorkingToolLook.look(toolStartedAt: toolStartedAt, now: now) == .tool
  }

  /// The sparkle's look now.
  var cogLook: RowIconLook { cog.look }

  /// The label's words now.
  var labelText: String { label.string }

  required init?(coder: NSCoder) { nil }

  nonisolated override var isFlipped: Bool { true }
  nonisolated override func hitTest(_ point: NSPoint) -> NSView? { nil }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
  }

  /// One line: the tallest of the sparkle, the label and the rate. Its height never changes
  /// with the text, so `update` only redraws; only a new icon size (`setCogSide`) changes
  /// it, and the controller lays the row out again then.
  func layout(forWidth width: CGFloat) -> CGFloat {
    let body = StaticMarkdownLayout.lineHeight(StaticMarkdownLayout.bodyFont)
    let small = StaticMarkdownLayout.lineHeight(StaticMarkdownLayout.rateFont)
    height = max(cogSide, body, small)
    setFrameSize(NSSize(width: width, height: height))
    cogHolder.frame = NSRect(x: 0, y: (height - cogSide) / 2, width: cogSide, height: cogSide)
    cog.frame = cogHolder.bounds
    cog.needsLayout = true
    needsDisplay = true
    return height
  }

  /// A new cog size, when the sidebar's icon size changes; true when it changed, and the
  /// row then needs `layout(forWidth:)` again (the controller's `setCogSide`).
  func setCogSide(_ side: CGFloat) -> Bool {
    guard side != cogSide else { return false }
    cogSide = side
    return true
  }

  /// The transcript's state now; cheap: a new dot kicks the sparkle, the text redraws.
  func update(
    working: Bool, dotTimes: [Double], banked: Double, rate: Double?, shown: Bool = true,
    toolStartedAt: Double? = nil, openCall: OpenCall? = nil
  ) {
    self.working = working
    self.toolStartedAt = toolStartedAt
    self.openCall = openCall
    let newRate = rate.map(Self.rate)
    if newRate != rateText {
      rateText = newRate
      needsDisplay = true
    }
    refreshLook()
    if cog.isHidden == shown { cog.isHidden = !shown }
    if let last = dotTimes.last, last != lastKick {
      cog.kick(at: last)
      lastKick = last
    }
  }

  /// The look and the label for the state now, and a look-again when a call nears its second.
  private func refreshLook() {
    let inToolCall = Self.inToolCall(working: working, toolStartedAt: toolStartedAt, now: clock())
    let look = Self.look(working: working, inToolCall: inToolCall)
    if cog.look != look { cog.look = look }
    let newLabel = Self.label(working: working, inToolCall: inToolCall, openCall: openCall)
    if newLabel != label {
      label = newLabel
      needsDisplay = true
    }
    bookLookAgain()
  }

  /// Books one look at the time `WorkingToolLook` gives, if any; a newer look cancels it.
  private func bookLookAgain() {
    lookRun += 1
    guard working, let at = WorkingToolLook.lookAgainAt(toolStartedAt: toolStartedAt, now: clock())
    else { return }
    let run = lookRun
    bookLook(max(0, at - clock())) { [weak self] in
      guard let self, self.lookRun == run else { return }
      self.refreshLook()
    }
  }

  override func draw(_ dirtyRect: NSRect) {
    StaticRowDraws.record(self)
    if isMarked {
      typealias S = StaticTranscriptStyle
      let inset = S.clickedStroke / 2
      let outline = NSBezierPath(
        roundedRect: bounds.insetBy(dx: inset, dy: inset), xRadius: S.cellRadius, yRadius: S.cellRadius)
      S.clickedFill.setFill()
      outline.fill()
      S.accent.setStroke()
      outline.lineWidth = S.clickedStroke
      outline.stroke()
    }
    let gap = CGFloat(TranscriptStyle.innerGap)
    var x = cogSide + gap
    let labelSize = StaticMarkdownLayout.measure(label, width: .greatestFiniteMagnitude)
    StaticMarkdownLayout.drawText(
      label, in: NSRect(x: x, y: (height - labelSize.height) / 2, width: labelSize.width, height: labelSize.height))
    x += labelSize.width + gap
    if let rateText {
      let size = StaticMarkdownLayout.measure(rateText, width: .greatestFiniteMagnitude)
      StaticMarkdownLayout.drawText(
        rateText,
        in: NSRect(x: x, y: (height - size.height) / 2, width: max(size.width, Self.rateMinWidth), height: size.height))
    }
  }

  /// "Running NAME…" while a call shows ("Running a tool…" when the summary names none; scopekit's
  /// `AgentStatus.workingWords`, item 114833), "Working…" while working, else "Connecting…"
  /// (item 153646: "Starting…" read as the agent state Starting).
  static func labelString(working: Bool, inToolCall: Bool, openCall: OpenCall? = nil) -> String {
    guard working else { return "Connecting…" }
    return inToolCall ? AgentStatus.workingWords(openCall: openCall) : "Working…"
  }

  private static func label(
    working: Bool, inToolCall: Bool, openCall: OpenCall?
  ) -> NSAttributedString {
    NSAttributedString(
      string: labelString(working: working, inToolCall: inToolCall, openCall: openCall),
      attributes: StaticMarkdownLayout.attributes(StaticMarkdownLayout.bodyFont, NSColor.secondaryLabelColor))
  }

  private static func rate(_ rate: Double) -> NSAttributedString {
    NSAttributedString(
      string: Self.rateLabel(rate),
      attributes: StaticMarkdownLayout.attributes(StaticMarkdownLayout.rateFont, NSColor.secondaryLabelColor))
  }
}

// MARK: The block stack

/// The setup every row and block view shares (the contract's).
@MainActor
private enum StaticRowSetup {
  static func apply(to view: NSView) {
    view.wantsLayer = true
    view.layerContentsRedrawPolicy = .onSetNeedsDisplay
    // A view that grows keeps what it drew where it was (flipped: from the top), never
    // stretched; the new part is drawn when it is marked.
    view.layerContentsPlacement = .topLeft
  }
}

/// A row's top-level blocks, one view each, stacked `innerGap` apart. Heights are kept per
/// view, so a streaming update lays out only the views it replaced.
@MainActor
private struct StaticBlockStack {
  /// Whether its blocks wrap their long lines (`StaticMarkdownLayout.layout`'s `wraps`).
  let wraps: Bool
  /// Whether a link's file is missing, so it is drawn red (085313); nil: none is.
  let missing: StaticMissingLink?
  /// Whether its prose is set on `lineSpacing` lines (the agent's text cell, 020349).
  let spaced: Bool
  private var views: [StaticMarkdownBlockView] = []
  /// Each view's height at `width`; nil until laid out.
  private var heights: [CGFloat?] = []
  private var width: CGFloat?

  init(wraps: Bool = true, missing: StaticMissingLink? = nil, spaced: Bool = false) {
    self.wraps = wraps
    self.missing = missing
    self.spaced = spaced
  }

  /// Keeps the leading blocks that are unchanged as they are; gives the changed ones to the
  /// views already there (laid out again), removes the views left over, adds the rest.
  mutating func set(_ blocks: [MarkdownBlock], in host: NSView) {
    var keep = 0
    while keep < views.count, keep < blocks.count, views[keep].block == blocks[keep] { keep += 1 }
    let reuse = min(views.count, blocks.count)
    for index in keep..<max(keep, reuse) {
      views[index].block = blocks[index]
      heights[index] = nil
    }
    let kept = max(keep, reuse)
    for view in views[kept...] { view.removeFromSuperview() }
    views.removeSubrange(kept...)
    heights.removeSubrange(kept...)
    for block in blocks[kept...] {
      let view = StaticMarkdownBlockView(block: block, wraps: wraps, missing: missing, spaced: spaced)
      host.addSubview(view)
      views.append(view)
      heights.append(nil)
    }
  }

  /// Lays out what needs it (everything on a new width) and stacks the frames; the total height.
  mutating func layout(width: CGFloat, padding: StaticAnswerRow.Padding = .init()) -> CGFloat {
    if width != self.width {
      self.width = width
      heights = heights.map { _ in nil }
    }
    let gap = CGFloat(TranscriptStyle.innerGap)
    var y = padding.top
    for (index, view) in views.enumerated() {
      if index > 0 { y += gap }
      let height = heights[index] ?? view.layout(forWidth: width)
      heights[index] = height
      let frame = NSRect(x: padding.side, y: y, width: max(width, view.extent), height: height)
      if view.frame != frame { view.frame = frame }
      y += height
    }
    return y + padding.bottom
  }

  /// How wide its widest block drew at the last layout.
  var extent: CGFloat { views.map(\.frame.maxX).max() ?? 0 }

  /// The block whose view holds a point of the host.
  func block(at point: CGPoint) -> MarkdownBlock? {
    views.first { $0.frame.contains(point) }?.block
  }

  /// Every block's text in its host's coordinates, the blocks a blank line apart.
  var selectionPieces: [StaticTextPiece] {
    views.flatMap { view in
      view.selectionPieces.enumerated().map { index, piece in
        StaticTextPiece(
          piece.string, piece.rect.offsetBy(dx: view.frame.minX, dy: view.frame.minY),
          joiner: index == 0 ? .paragraph : piece.joiner)
      }
    }
  }
}

/// One top-level markdown block, drawn from its ops: rendered once into its layer
/// (`StaticRowImage`) until its layout, size, scale or appearance changes.
final class StaticMarkdownBlockView: NSView {
  /// Its block; a new one is drawn at the next `layout(forWidth:)`.
  var block: MarkdownBlock
  /// Whether its long lines wrap (`StaticMarkdownLayout.layout`'s `wraps`).
  let wraps: Bool
  /// Whether a link's file is missing (085313); its link is then drawn red.
  let missing: StaticMissingLink?
  /// Whether its prose is set on `lineSpacing` lines (`StaticMarkdownLayout.layout`'s `spaced`).
  let spaced: Bool
  private var ops: [StaticMarkdownLayout.Op] = []
  /// How wide it drew at the last layout: past the width only when it doesn't wrap.
  private(set) var extent: CGFloat = 0
  let image = StaticRowImage()

  init(block: MarkdownBlock, wraps: Bool = true, missing: StaticMissingLink? = nil, spaced: Bool = false) {
    self.block = block
    self.wraps = wraps
    self.missing = missing
    self.spaced = spaced
    super.init(frame: .zero)
    StaticRowSetup.apply(to: self)
  }

  required init?(coder: NSCoder) { nil }

  nonisolated override var isFlipped: Bool { true }
  nonisolated override func hitTest(_ point: NSPoint) -> NSView? { nil }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    needsDisplay = true
  }

  func layout(forWidth width: CGFloat) -> CGFloat {
    var ops: [StaticMarkdownLayout.Op] = []
    let height = StaticMarkdownLayout.layout(
      block, at: .zero, width: width, wraps: wraps, spaced: spaced, into: &ops)
    if let missing { ops = StaticMarkdownLayout.markMissing(ops, missing: missing) }
    self.ops = ops
    extent = StaticMarkdownLayout.extent(of: ops)
    image.invalidate()
    needsDisplay = true
    return height
  }

  override func viewDidChangeBackingProperties() {
    super.viewDidChangeBackingProperties()
    needsDisplay = true
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if window == nil { image.park(self) } else { image.unpark() }
  }

  override var wantsUpdateLayer: Bool { StaticRowImage.fits(self) }

  override func updateLayer() {
    image.update(self) { [bounds, ops] in StaticMarkdownLayout.draw(ops, dirty: bounds) }
  }

  /// Its text ops, in its own coordinates.
  var selectionPieces: [StaticTextPiece] {
    ops.compactMap { op in
      guard case .text(let string, let rect, let joiner) = op else { return nil }
      return StaticTextPiece(string, rect, joiner: joiner)
    }
  }

  /// Only for a block too big for one bitmap.
  override func draw(_ dirtyRect: NSRect) {
    StaticRowDraws.record(self)
    StaticMarkdownLayout.draw(ops, dirty: dirtyRect)
  }
}

// MARK: Layout and drawing

/// Lays markdown blocks out as drawing ops, in the Mac transcript style, and draws them.
@MainActor
enum StaticMarkdownLayout {
  /// What a block view draws, in its own (flipped) coordinates.
  enum Op {
    /// Text, and what goes before it when it is copied after the text before it
    /// (`StaticTextPiece.Joiner`): a list's lines a line apart, a table's cells a tab.
    case text(NSAttributedString, NSRect, StaticTextPiece.Joiner = .paragraph)
    /// A rounded fill of the text colour at `opacity` (the block fill).
    case fill(NSRect, radius: CGFloat, opacity: CGFloat)
    /// A square fill of the text colour at `opacity` (a hairline).
    case rule(NSRect, opacity: CGFloat)
    /// Clip what follows to a rounded rect, until `endClip`.
    case beginClip(NSRect, radius: CGFloat)
    case endClip
  }

  // MARK: Style

  static var bodySize: CGFloat { CGFloat(MacTranscriptStyle.style.bodySize) }
  static var secondarySize: CGFloat { CGFloat(MacTranscriptStyle.style.secondarySize) }
  static var bodyFont: NSFont { .systemFont(ofSize: bodySize) }
  static var secondaryFont: NSFont { .systemFont(ofSize: secondarySize) }
  static var codeFont: NSFont { .monospacedSystemFont(ofSize: bodySize, weight: .regular) }
  static var rateFont: NSFont { .monospacedDigitSystemFont(ofSize: secondarySize, weight: .regular) }
  static func headingWeight(level: Int) -> NSFont.Weight {
    TranscriptStyle.headingWeight(level: level) == .bold ? .bold : .semibold
  }
  static func headingFont(level: Int) -> NSFont {
    .systemFont(ofSize: bodySize, weight: headingWeight(level: level))
  }

  private static var gap: CGFloat { CGFloat(TranscriptStyle.innerGap) }
  private static var indent: CGFloat { CGFloat(TranscriptStyle.indent) }
  private static var railGap: CGFloat { CGFloat(TranscriptStyle.railGap) }
  private static var padding: CGFloat { CGFloat(TranscriptStyle.blockPadding) }
  private static var radius: CGFloat { CGFloat(TranscriptStyle.cornerRadius) }
  private static var fillOpacity: CGFloat { CGFloat(TranscriptStyle.blockFillOpacity) }
  private static var hairlineOpacity: CGFloat { CGFloat(TranscriptStyle.hairlineOpacity) }

  // MARK: Blocks

  /// Lays `block` out at `origin`, `width` wide, appending its ops; its height. `wraps`
  /// false (View › Wrap Lines off, item 125257): a code block's lines and a table's cells
  /// never wrap, and prose wraps only between words, so a long path runs on whole; the
  /// block's fill runs on with them, and `extent(of:)` says how far. `spaced` (the agent's
  /// text cell, 020349): a paragraph's and a list's lines are `lineSpacing` (18) apart; code,
  /// tables, quotes and headings keep their own.
  static func layout(
    _ block: MarkdownBlock, at origin: CGPoint, width: CGFloat, wraps: Bool = true, spaced: Bool = false,
    into ops: inout [Op]
  ) -> CGFloat {
    let prose: CGFloat? = spaced ? StaticTranscriptStyle.lineSpacing : nil
    switch block.kind {
    case .heading(let level, _, let runs):
      let font = headingFont(level: level)
      let string = attributed(runs, size: bodySize, base: font, weight: headingWeight(level: level))
      return place(string, at: origin, width: proseWidth(string, width, wraps), into: &ops)
    case .paragraph(let runs):
      let string = attributed(runs, size: bodySize, base: bodyFont, lineHeight: prose)
      return place(string, at: origin, width: proseWidth(string, width, wraps), into: &ops)
    case .bulletList(let items):
      return list(
        TranscriptBlockView.bulleted(items), at: origin, width: width, wraps: wraps, spaced: spaced, into: &ops)
    case .numberedList(let items):
      return list(
        TranscriptBlockView.numbered(items), at: origin, width: width, wraps: wraps, spaced: spaced, into: &ops)
    case .quote(let runs):
      let string = attributed(runs, size: bodySize, base: bodyFont)
      let least = wraps ? 0 : widestWord(string)
      return filledBlock(at: origin, width: width, least: least, into: &ops) { inner, innerWidth, ops in
        place(string, at: inner, width: innerWidth, into: &ops)
      }
    case .code(let language, let code):
      let label = language.map {
        NSAttributedString(string: $0, attributes: attributes(secondaryFont, NSColor.secondaryLabelColor))
      }
      let body = NSAttributedString(
        string: code.hasSuffix("\n") ? String(code.dropLast()) : code,
        attributes: attributes(codeFont, NSColor.labelColor))
      let least = wraps ? 0 : max(label.map(unwrappedWidth) ?? 0, unwrappedWidth(body))
      return filledBlock(at: origin, width: width, least: least, into: &ops) { inner, innerWidth, ops in
        var y: CGFloat = 0
        if let label {
          y += place(label, at: inner, width: innerWidth, into: &ops) + gap
        }
        y += place(
          body, at: CGPoint(x: inner.x, y: inner.y + y), width: innerWidth, joiner: .newline, into: &ops)
        return y
      }
    case .table(let header, let alignments, let rows):
      return table(
        header: header, alignments: alignments, rows: rows, at: origin, width: width, wraps: wraps,
        into: &ops)
    case .image(let source, let alt):
      let runs = [MarkdownBlock.Run(text: alt.isEmpty ? source : alt, linkDestination: source)]
      let string = attributed(runs, size: bodySize, base: bodyFont)
      return place(string, at: origin, width: proseWidth(string, width, wraps), into: &ops)
    case .rule:
      ops.append(.rule(NSRect(x: origin.x, y: origin.y, width: width, height: 1), opacity: hairlineOpacity))
      return 1
    }
  }

  /// Text at `origin`, wrapped to `width`; its height.
  private static func place(
    _ string: NSAttributedString, at origin: CGPoint, width: CGFloat,
    joiner: StaticTextPiece.Joiner = .paragraph, into ops: inout [Op]
  ) -> CGFloat {
    let size = measure(string, width: width)
    ops.append(
      .text(
        string, NSRect(x: origin.x, y: origin.y, width: max(width, size.width), height: size.height),
        joiner))
    return size.height
  }

  /// The width prose is laid out at: `width`, or with `wraps` false, as wide as its widest
  /// word, so a long path or URL runs on whole rather than breaking.
  private static func proseWidth(_ string: NSAttributedString, _ width: CGFloat, _ wraps: Bool) -> CGFloat {
    wraps ? width : max(width, widestWord(string))
  }

  /// The widest run of text between spaces or line breaks, as it is set.
  static func widestWord(_ string: NSAttributedString) -> CGFloat {
    let text = string.string as NSString
    let spaces = CharacterSet.whitespacesAndNewlines
    var widest: CGFloat = 0
    var start = 0
    while start < text.length {
      let rest = NSRange(location: start, length: text.length - start)
      let space = text.rangeOfCharacter(from: spaces, options: [], range: rest)
      let end = space.location == NSNotFound ? text.length : space.location
      if end > start {
        widest = max(widest, unwrappedWidth(string.attributedSubstring(from: NSRange(location: start, length: end - start))))
      }
      start = end + max(space.length, 1)
    }
    return widest
  }

  /// The width of the string's longest line, never wrapped, with a point to spare so laying it
  /// out at that width doesn't wrap it.
  static func unwrappedWidth(_ string: NSAttributedString) -> CGFloat {
    string.length == 0 ? 0 : measure(string, width: .greatestFiniteMagnitude).width + 1
  }

  /// How far right the ops reach.
  static func extent(of ops: [Op]) -> CGFloat {
    ops.reduce(0) { widest, op in
      switch op {
      case .text(_, let rect, _), .fill(let rect, _, _), .rule(let rect, _), .beginClip(let rect, _):
        max(widest, rect.maxX)
      case .endClip:
        widest
      }
    }
  }

  /// The one block treatment (`transcriptBlock()`): the content `padding` in, on the block
  /// fill with the one corner radius, full width, or wider when the content needs `least`.
  private static func filledBlock(
    at origin: CGPoint, width: CGFloat, least: CGFloat = 0, into ops: inout [Op],
    content: (CGPoint, CGFloat, inout [Op]) -> CGFloat
  ) -> CGFloat {
    let width = max(width, least + 2 * padding)
    let fillIndex = ops.count
    ops.append(.endClip)  // a placeholder, replaced by the fill below
    let inner = CGPoint(x: origin.x + padding, y: origin.y + padding)
    let height = content(inner, max(1, width - 2 * padding), &ops) + 2 * padding
    ops[fillIndex] = .fill(NSRect(x: origin.x, y: origin.y, width: width, height: height), radius: radius, opacity: fillOpacity)
    return height
  }

  /// A list (`TranscriptListView`): rows `innerGap` apart; the marker in its tone
  /// (`markerTone`: the quiet grey, or the accent for a task in progress), right-aligned in
  /// a column one indent wide, `railGap` before the text; a finished task's text dimmed (the
  /// rows come struck through from `bulleted` and `numbered`); nested blocks under the item,
  /// one indent in. A task's mark copies as its markdown (`StaticCopyText`): `- [x]` as a
  /// bullet's marker, `[x]` leading a numbered item's text.
  private static func list(
    _ rows: [(marker: String, item: MarkdownBlock.Kind.Item)], at origin: CGPoint, width: CGFloat,
    wraps: Bool, spaced: Bool = false, into ops: inout [Op]
  ) -> CGFloat {
    var y: CGFloat = 0
    let textX = indent + railGap
    let prose: CGFloat? = spaced ? StaticTranscriptStyle.lineSpacing : nil
    for (index, row) in rows.enumerated() {
      if index > 0 { y += gap }
      let task = row.item.task
      let markerTone = TranscriptBlockView.markerTone(marker: row.marker, task: task)
      let marker = NSMutableAttributedString(
        string: row.marker,
        attributes: attributes(bodyFont, StaticTranscriptStyle.color(markerTone), lineHeight: prose))
      if let task, row.marker == TranscriptBlockView.taskMark(task) {
        StaticCopyText.mark(marker, as: task, bullet: true)
      }
      let markerSize = measure(marker, width: .greatestFiniteMagnitude)
      ops.append(
        .text(
          marker,
          NSRect(
            x: origin.x + indent - markerSize.width, y: origin.y + y, width: markerSize.width,
            height: markerSize.height),
          .newline))
      let text = NSMutableAttributedString(
        attributedString: attributed(
          row.item.runs, size: bodySize, base: bodyFont,
          color: task?.isFinished == true ? .secondaryLabelColor : .labelColor, lineHeight: prose))
      if let task, row.marker != TranscriptBlockView.taskMark(task) {
        // A numbered task: its mark leads the text (`numbered`).
        StaticCopyText.mark(text, as: task)
      }
      let textHeight = place(
        text, at: CGPoint(x: origin.x + textX, y: origin.y + y),
        width: proseWidth(text, max(1, width - textX), wraps), joiner: .space, into: &ops)
      y += max(textHeight, markerSize.height)
      for nested in row.item.nested {
        y += gap
        let first = ops.count
        y += layout(
          nested, at: CGPoint(x: origin.x + indent, y: origin.y + y), width: max(1, width - indent),
          wraps: wraps, spaced: spaced, into: &ops)
        // A nested block starts on the next line, not a blank line down.
        if let index = ops[first...].firstIndex(where: { if case .text = $0 { true } else { false } }),
          case .text(let string, let rect, _) = ops[index]
        {
          ops[index] = .text(string, rect, .newline)
        }
      }
    }
    return y
  }

  /// A GFM table (`TranscriptTableView`): columns by `TranscriptTable.columnWidths` in the
  /// secondary size, cells padded `blockPadding` across and half that up and down, the
  /// header semibold, a hairline between rows, on the block fill, full width. A column is
  /// never narrower than its widest word, so a table of long paths can run on past the row
  /// even with `wraps`: its fill and clip run on with it, and the row scrolls sideways. With
  /// `wraps` false no cell wraps: each column is as wide as its longest line
  /// (`unwrappedColumnWidths`), and the table runs on past the row.
  private static func table(
    header: [[MarkdownBlock.Run]], alignments: [MarkdownBlock.Alignment], rows: [[[MarkdownBlock.Run]]],
    at origin: CGPoint, width: CGFloat, wraps: Bool, into ops: inout [Op]
  ) -> CGFloat {
    let all = [header] + rows
    let columnCount = all.map(\.count).max() ?? 0
    guard columnCount > 0 else { return 0 }
    let strings = all.enumerated().map { rowIndex, row in
      (0..<columnCount).map { column in
        attributed(
          column < row.count ? row[column] : [], size: bodySize,
          base: rowIndex == 0 ? headerFont : secondaryFont)
      }
    }
    let widths =
      wraps
      ? tableColumnWidths(all.map { $0.map { $0.map(\.text).joined() } }, width: width)
      : unwrappedColumnWidths(strings, width: width)
    let total = widths.reduce(0, +)
    let fillIndex = ops.count
    ops.append(.endClip)  // a placeholder, replaced by the fill below
    ops.append(.endClip)  // a placeholder, replaced by the clip below
    var y: CGFloat = 0
    for rowIndex in all.indices {
      var cells: [(NSAttributedString, NSRect)] = []
      var rowHeight: CGFloat = 0
      var x: CGFloat = 0
      for column in 0..<columnCount {
        let string = strings[rowIndex][column]
        let textWidth = max(1, widths[column] - 2 * padding)
        let size = measure(string, width: textWidth)
        let slack = max(0, textWidth - size.width)
        let shift: CGFloat
        switch column < alignments.count ? alignments[column] : .leading {
        case .leading: shift = 0
        case .center: shift = slack / 2
        case .trailing: shift = slack
        }
        cells.append(
          (
            string,
            NSRect(
              x: origin.x + x + padding + shift, y: origin.y + y + padding / 2, width: textWidth,
              height: size.height)
          ))
        rowHeight = max(rowHeight, size.height + padding)
        x += widths[column]
      }
      // Copied as a row a line, its cells a tab apart.
      ops.append(
        contentsOf: cells.enumerated().map { column, cell in
          .text(cell.0, cell.1, column == 0 ? .newline : .tab)
        })
      y += rowHeight
      if rowIndex < all.count - 1 {
        ops.append(.rule(NSRect(x: origin.x, y: origin.y + y, width: total, height: 1), opacity: hairlineOpacity))
        y += 1
      }
    }
    let frame = NSRect(x: origin.x, y: origin.y, width: max(width, total), height: y)
    ops[fillIndex] = .fill(frame, radius: radius, opacity: fillOpacity)
    ops[fillIndex + 1] = .beginClip(frame, radius: radius)
    ops.append(.endClip)
    return y
  }

  /// The header's face: semibold, in the secondary size.
  static var headerFont: NSFont { .systemFont(ofSize: bodySize, weight: .semibold) }

  /// A table's column widths in `width` points (item 113833): each column is at least its
  /// widest word as the font sets it (the header's semibold, the body's regular), so a
  /// header such as Queue or Paused never breaks its last letter onto a new line.
  static func tableColumnWidths(_ texts: [[String]], width: CGFloat) -> [CGFloat] {
    TranscriptTable.columnWidths(
      rows: texts, available: Double(width),
      charWidth: TranscriptTable.charWidth(fontSize: Double(bodySize)), cellPadding: Double(padding),
      wordWidth: { word, header in
        let font = header ? headerFont : secondaryFont
        return Double(ceil(NSAttributedString(string: word, attributes: [.font: font]).size().width)) + 1
      }
    ).widths.map { CGFloat($0) }
  }

  /// A table's column widths when no cell wraps: each column as wide as its longest line
  /// as set, padded; a table narrower than `width` shares the spare out as
  /// `TranscriptTable.columnWidths` does, in proportion.
  static func unwrappedColumnWidths(_ cells: [[NSAttributedString]], width: CGFloat) -> [CGFloat] {
    let count = cells.map(\.count).max() ?? 0
    var ideal = [CGFloat](repeating: 2 * padding, count: count)
    for row in cells {
      for (column, cell) in row.enumerated() {
        ideal[column] = max(ideal[column], unwrappedWidth(cell) + 2 * padding)
      }
    }
    let total = ideal.reduce(0, +)
    guard total > 0, total < width else { return ideal }
    return ideal.map { $0 + (width - total) * $0 / total }
  }

  // MARK: Missing links (085313)

  /// The ops with each link to a missing file in `MissingLink.color`, not the standard blue.
  /// Its `StaticLink` stays, so the click and the menu are as they were.
  static func markMissing(_ ops: [Op], missing: StaticMissingLink) -> [Op] {
    ops.map { op in
      guard case .text(let string, let rect, let joiner) = op else { return op }
      return .text(markMissing(string, missing: missing), rect, joiner)
    }
  }

  static func markMissing(
    _ string: NSAttributedString, missing: StaticMissingLink
  ) -> NSAttributedString {
    var marked: NSMutableAttributedString?
    string.enumerateAttribute(
      StaticLink.key, in: NSRange(location: 0, length: string.length), options: []
    ) { value, range, _ in
      guard let link = value as? StaticLink, missing(link.target) else { return }
      let result = marked ?? NSMutableAttributedString(attributedString: string)
      result.addAttribute(.foregroundColor, value: MissingLink.color, range: range)
      marked = result
    }
    return marked ?? string
  }

  // MARK: Runs

  /// Inline runs as one attributed string (`TranscriptRunView.styled`): code monospaced,
  /// bold and italic in the system font at `size`, the rest in `base`, in `color`; a link in
  /// the standard blue (`StandardBlue`), with no underline and no `.link` attribute, but its destination as
  /// `StaticLink.key` (the container's click finds it there), a bare URL among them (scki
  /// 6.27.0's `MarkdownBlocks` makes it a link run, as for its own views); struck-through
  /// text struck.
  static func attributed(
    _ runs: [MarkdownBlock.Run], size: CGFloat, base: NSFont, color: NSColor = .labelColor,
    lineHeight: CGFloat? = nil, weight: NSFont.Weight = .regular
  ) -> NSAttributedString {
    let result = NSMutableAttributedString()
    let paragraph = lineStyle(base, lineHeight: lineHeight)
    for run in runs {
      var attributes: [NSAttributedString.Key: Any] = [.paragraphStyle: paragraph]
      if run.inlineCode {
        attributes[.font] = NSFont.systemFont(ofSize: size, weight: weight)
      } else if run.bold || run.italic {
        var font = NSFont.systemFont(ofSize: size, weight: run.bold ? .bold : weight)
        if run.italic {
          font = NSFont(descriptor: font.fontDescriptor.withSymbolicTraits(.italic), size: size) ?? font
        }
        attributes[.font] = font
      } else {
        attributes[.font] = base
      }
      attributes[.foregroundColor] = run.linkDestination == nil ? color : StandardBlue.nsColor
      if let destination = run.linkDestination {
        attributes[StaticLink.key] = StaticLink(.url(destination))
      }
      if run.strikethrough { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
      result.append(NSAttributedString(string: run.text, attributes: attributes))
    }
    return result
  }

  // MARK: Measuring and drawing

  private static let options: NSString.DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]

  /// The string's size wrapped to `width`, rounded up; an empty string is one line of its
  /// font (or the body font) tall, as an empty `Text` is.
  static func measure(_ string: NSAttributedString, width: CGFloat) -> CGSize {
    guard string.length > 0 else {
      return CGSize(width: 0, height: lineHeight(bodyFont))
    }
    let rect = string.boundingRect(
      with: NSSize(width: max(1, width), height: .greatestFiniteMagnitude), options: options)
    return CGSize(width: ceil(rect.width), height: ceil(rect.height))
  }

  /// One line of `font` as SwiftUI sets it: its ascender and descender each rounded up
  /// (13 pt: 16; 11 pt: 14), a point or so more than AppKit's own (engineer-4's measure,
  /// as `StaticTranscriptStyle.lineHeight`).
  static func lineHeight(_ font: NSFont) -> CGFloat {
    ceil(font.ascender) + ceil(-font.descender) + ceil(max(font.leading, 0))
  }

  /// Every line of a text at SwiftUI's height for its base font, wrapping by word (and by
  /// character within a word too long for the line, as SwiftUI does).
  /// `height` set: every line that tall instead (`lineSpacing` in the agent's text cell).
  static func lineStyle(_ font: NSFont, lineHeight height: CGFloat? = nil) -> NSParagraphStyle {
    let style = NSMutableParagraphStyle()
    style.minimumLineHeight = height ?? lineHeight(font)
    style.maximumLineHeight = height ?? lineHeight(font)
    style.lineBreakMode = .byWordWrapping
    return style
  }

  /// One font and colour, at SwiftUI's line height (or `lineHeight`).
  static func attributes(
    _ font: NSFont, _ color: NSColor, lineHeight height: CGFloat? = nil
  ) -> [NSAttributedString.Key: Any] {
    [.font: font, .foregroundColor: color, .paragraphStyle: lineStyle(font, lineHeight: height)]
  }

  static func drawText(_ string: NSAttributedString, in rect: NSRect) {
    string.draw(with: rect, options: options, context: nil)
  }

  /// Draws the ops; text outside `dirty` is skipped. Colours resolve in the view's
  /// appearance (AppKit makes it current around `draw(_:)`).
  static func draw(_ ops: [Op], dirty: NSRect) {
    let text = NSColor.labelColor.usingColorSpace(.sRGB) ?? .black
    for op in ops {
      switch op {
      case .text(let string, let rect, _):
        guard rect.intersects(dirty) else { continue }
        drawText(string, in: rect)
      case .fill(let rect, let radius, let opacity):
        text.withAlphaComponent(text.alphaComponent * opacity).setFill()
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
      case .rule(let rect, let opacity):
        text.withAlphaComponent(text.alphaComponent * opacity).setFill()
        rect.fill(using: .sourceOver)
      case .beginClip(let rect, let radius):
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).addClip()
      case .endClip:
        NSGraphicsContext.restoreGraphicsState()
      }
    }
  }
}

/// A plain view that takes no hits, for a view that would (scopekit's `WorkingCogView`,
/// which is final): a click or right-click on it goes to what is under the holder.
final class HitlessHolder: NSView {
  override var isFlipped: Bool { true }
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
