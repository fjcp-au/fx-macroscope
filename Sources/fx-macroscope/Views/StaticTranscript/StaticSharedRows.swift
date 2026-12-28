import AppKit
import MacsShared
import MacsSharedCore
import MicroProtocol

// The static transcript's rows, drawn from scopekit's shared rows (`TranscriptRows`, UX wave
// 4, backlog 20261123215721): the choices of what each entry shows are scopekit's, made once
// for macs and isos; only the drawing is here.
//
// - **The human's words** in the solid bubble, his words alone (the editor context is the panel's).
// - **A reply** as rendered markdown (`StaticAnswerRow`).
// - **Everything else a cell** (the locked mockup's, item 020349): a grey tag with the icon
//   and the tool's name, the details after it in the secondary grey, cut with "…" (a path in
//   its middle), and a call's result mark at its end. Every two rows stand
//   `StaticTranscriptStyle.entryGap` (8) apart. A call that ran outside the sandbox
//   (`TranscriptLine.unsandboxed`) has the yellow badge on its icon.
// - **A divider:** its words, then a hairline to the right.
// - Every part is a `StaticPaintedRow` (or the answer row), drawn once into its layer; an
//   entry's parts stack in one `StaticEntryRow`, the container's row for that entry.

extension TranscriptRow.Kind {
  /// A `label: detail` line.
  var isLine: Bool {
    if case .line = self { return true }
    return false
  }

  /// An event divider (`attached 07:52`, a new day).
  var isDividerRow: Bool {
    if case .divider = self { return true }
    return false
  }
}

extension TranscriptRow {
  /// The row as drawn: its tooltip left out, which changes (a turn's usage landing on its
  /// last row) without changing the drawing.
  var drawn: TranscriptRow {
    var row = self
    row.hover = nil
    return row
  }

  /// A compaction line's summary, the text a click opens; nil for any other row.
  var compactionSummary: String? {
    guard case .line(let line) = kind, case .showCompaction(let summary)? = line.action else { return nil }
    return summary.summary
  }

  /// The shell a command line was run in, by its id (`.goToShell`); nil for any other row.
  var shell: String? {
    guard case .line(let line) = kind, case .goToShell(let shell, _)? = line.action else { return nil }
    return shell
  }
}

@MainActor
enum StaticSharedRows {
  private typealias S = StaticTranscriptStyle

  /// The space between two rows, by their kinds: `lineGap` between two lines, else `entryGap`;
  /// both 8 since 020349 (`svg:132-160`).
  static func gap(after above: TranscriptRow.Kind, before below: TranscriptRow.Kind) -> CGFloat {
    above.isLine && below.isLine ? lineGap : S.entryGap
  }

  static let lineGap = S.entryGap

  /// The rows grouped by the entry they come from, in order; a divider from no entry (a new
  /// day, `attached 07:52`) goes with the entry after it, or, at the very end, after the last
  /// entry's rows (so it draws now, and moves to the next entry when one comes).
  static func grouped(_ rows: [TranscriptRow]) -> [Int: [TranscriptRow]] {
    var result: [Int: [TranscriptRow]] = [:]
    var pending: [TranscriptRow] = []
    var last: Int?
    for row in rows {
      guard let entry = row.entry else {
        pending.append(row)
        continue
      }
      result[entry, default: []] += pending + [row]
      pending = []
      last = entry
    }
    if let last, !pending.isEmpty { result[last, default: []] += pending }
    return result
  }

  /// A running call is waiting when an approval is open and it is the latest call (one
  /// question mark: in a block of several calls the asking one may not be the latest).
  static func waiting(_ result: CallResult, approving: Bool, latestCall: Int?, entry: Int) -> CallResult {
    result == .running && approving && latestCall == entry ? .waiting : result
  }

  /// How a call ended: denied when a folded Approval row says "Denied…" (it never ran), else
  /// from its result (`CallDetail.running`, `ok`; a result that never came reads as done).
  static func callResult(_ detail: CallDetail?, rows: [TranscriptRow]) -> CallResult {
    guard let detail else { return callResult(running: false, ok: nil, rows: rows) }
    return callResult(running: detail.running, ok: detail.ok, rows: rows)
  }

  /// The same from a call's state alone, with no `CallDetail` built (140642).
  static func callResult(running: Bool, ok: Bool?, rows: [TranscriptRow]) -> CallResult {
    for row in rows {
      if case .line(let line) = row.kind, line.label == "Approval", line.detail.hasPrefix("Denied") {
        return .denied
      }
    }
    if running { return .running }
    return ok == false ? .failed : .done
  }

  /// Each Approval row moved under the call it answers (113518): the oldest call that asked,
  /// as scopekit matches them (a call asks when its attention is a stop, or it ran outside
  /// the sandbox). This is a copy of scopekit's matching (`TranscriptRowModel.rows`, the
  /// `asking` list and the `.decision` case); `StaticSharedRowsTests` runs both on one transcript. The decision's entry is left with no rows; scopekit's rows stay as they are
  /// for FXIsoscope, which keeps its separate Approved and Denied rows.
  static func folded(_ grouped: [Int: [TranscriptRow]], entries: [MicaTranscript.Entry])
    -> [Int: [TranscriptRow]]
  {
    folded(
      grouped,
      steps: entries.compactMap { entry in
        switch entry.content {
        case .tool(let name, _, let attention, _, let arguments):
          let asks =
            attention == .stop
            || MicaReplay.ranUnsandboxed(
              tool: ToolFormat.normalized(name), arguments: arguments ?? [:])
          return .call(entry.id, asks: asks)
        case .decision:
          return .decision(entry.id)
        default:
          return nil
        }
      })
  }

  /// What the fold reads of an entry: a call, and whether it asks, or a decision.
  enum FoldStep: Equatable {
    case call(Int, asks: Bool)
    case decision(Int)
  }

  /// The fold itself: each decision's rows move under the oldest call that asked and has no
  /// decision yet; a decision with no such call stays where it is.
  static func folded(_ grouped: [Int: [TranscriptRow]], steps: [FoldStep]) -> [Int: [TranscriptRow]] {
    var result = grouped
    var asking: [Int] = []
    for step in steps {
      switch step {
      case .call(let id, let asks):
        if asks { asking.append(id) }
      case .decision(let id):
        guard !asking.isEmpty, let rows = result[id] else { continue }
        let call = asking.removeFirst()
        result[id] = []
        result[call, default: []] += rows.enumerated().map { index, row in
          var moved = row
          moved.id = "\(call).approval\(index)"
          moved.entry = call
          return moved
        }
      }
    }
    return result
  }


  // MARK: The parts

  /// The human's words in the bubble (020349, `svg:197-203`): `humanFill`, radius 10, no outline;
  /// the words `primaryInk`, right-aligned `cellPadding` from the right edge, on the agent's
  /// text cell's baselines (the first 23 from the top, then `lineSpacing`), and its height,
  /// 20 + 18 a line. His words alone: the editor context goes to the panel. A line the harness
  /// never filed (`notSent`, item 112602) ends with "Not sent" on a line of its own, in the
  /// secondary grey. Clicked (`selected`), it keeps its fill and gains the accent outline.
  static func human(_ string: String, notSent: Bool = false, selected: Bool = false) -> StaticPaintedRow {
    let built = S.spacedText(string.isEmpty ? " " : string, color: S.primaryInk, alignment: .right)
    if notSent { built.append(S.spacedText("\n" + notSentWords, color: S.secondaryInk, alignment: .right)) }
    let text = NSAttributedString(attributedString: built)
    return StaticPaintedRow { width in
      let pad = S.cellPadding
      let textWidth = max(width - pad * 2, 1)
      let lines = S.spacedLines(text, width: textWidth)
      let height = S.textCellHeight(lines: lines)
      let box = CGRect(x: 0, y: 0, width: width, height: height)
      var items: [StaticPaintedRow.Item] = [.fill(S.humanFill, box, radius: S.cellRadius)]
      if selected { items.append(.stroke(S.accent, box, radius: S.cellRadius, width: S.clickedStroke)) }
      let top = S.spacedTop(baseline: S.cellBaseline)
      items.append(.text(text, CGRect(x: pad, y: top, width: textWidth, height: CGFloat(lines) * S.lineSpacing)))
      return (height, items)
    }
  }

  /// A row that draws nothing (height 0, so it takes no gap): a folded Approval row, whose
  /// approver and time the panel shows (S5.4), and a `[place: …]` notice under the human's
  /// message, which the panel shows too (S4.18).
  static func nothing() -> StaticPaintedRow {
    StaticPaintedRow { _ in (0, []) }
  }

  /// Whether `row` is an Approval row folded under its call (`folded`).
  static func isFoldedApproval(_ row: TranscriptRow, entry: Int) -> Bool {
    row.id.hasPrefix("\(entry).approval")
  }

  /// Whether `entry` is a `[place: …]` notice whose nearest earlier entry, past other
  /// notices and the editor context, is the human's message (S4.18): the panel shows it there.
  /// It looks for the entry's place in `entries` only once it knows it is a place notice, so
  /// building every row stays linear. A caller that already knows the entry's place passes
  /// `index`, so no search for it is made (140642).
  static func isPlaceUnderMessage(
    _ entry: MicaTranscript.Entry, at known: Int? = nil, in entries: [MicaTranscript.Entry]
  ) -> Bool {
    guard case .notice(let text, _, _) = entry.content, text.hasPrefix(TurnContext.placeNotePrefix) else {
      return false
    }
    let found: Int?
    if let known, entries.indices.contains(known), entries[known].id == entry.id {
      found = known
    } else {
      WorkCounts.placeSearches += 1
      found = entries.lastIndex(where: { $0.id == entry.id })
    }
    guard let index = found else { return false }
    for entry in entries[..<index].reversed() {
      switch entry.content {
      case .notice, .editorContext: continue
      case .submission: return true
      default: return false
      }
    }
    return false
  }

  /// What a never-filed line's row says under it.
  static let notSentWords = "Not sent"

  /// A real event: its words in the secondary tone, then a hairline to the right edge,
  /// `innerGap` after them (`TranscriptEventDivider`).
  static func divider(_ words: String) -> StaticPaintedRow {
    let text = S.text(words, font: S.secondary, color: S.color(.secondary), lineBreak: .byTruncatingTail)
    let ideal = S.idealWidth(text)
    return StaticPaintedRow { width in
      let height = S.lineHeight(S.secondary)
      let textWidth = min(ideal, width)
      let lineX = textWidth + S.innerGap
      var items: [StaticPaintedRow.Item] = [.text(text, CGRect(x: 0, y: 0, width: textWidth, height: height))]
      if lineX < width {
        items.append(
          .fill(S.hairline, CGRect(x: lineX, y: floor((height - 1) / 2), width: width - lineX, height: 1), radius: 0))
      }
      return (height, items)
    }
  }

  /// A note or a line of text as a cell (113518, 020349): the same cell as a tool call, its tag
  /// the line's label ("Note") with the info icon, and no result mark. `link`, when given, is
  /// where a click on it leads (a notice's opened viewer or editor).
  static func line(_ line: TranscriptLine, link: StaticLink.Target? = nil) -> StaticPaintedRow {
    cell(line, name: tagName(line.label), icon: .info, link: link, state: ChipState())
  }

  /// A label as the tag shows it: without the colon it may end with.
  static func tagName(_ label: String) -> String {
    var name = label.trimmingCharacters(in: .whitespaces)
    while name.hasSuffix(":") { name.removeLast() }
    return name
  }

  /// The tool's name as the tag shows it (020349, S1.7, S5.3): `ToolFormat.normalized` of the
  /// entry's own name, with no colon and no "-unsandboxed" (the badge says that); never
  /// scopekit's label, which FXIsoscope keeps.
  static func toolName(_ name: String) -> String {
    let normal = ToolFormat.normalized(name)
    let suffix = "-unsandboxed"
    return normal.hasSuffix(suffix) ? String(normal.dropLast(suffix.count)) : normal
  }

  /// A call's details as its cell shows them (020349, S1.12): the value alone where scopekit's
  /// headline reads `key: value` and `key` is one of the call's arguments; for `mail-send` and
  /// `mail-reply`, the address, then ", copy to " and the copies. With no arguments (an older
  /// MICA), the headline as it is.
  static func cellDetail(_ headline: String, tool: String, arguments: [String: MicaJSONValue]?) -> String {
    guard let arguments else { return headline }
    if tool == "mail-send" || tool == "mail-reply", let address = arguments["address"]?.string {
      let copies = addresses(arguments["cc"])
      return copies.isEmpty ? address : address + ", copy to " + copies.joined(separator: ", ")
    }
    if let colon = headline.range(of: ": "), arguments[String(headline[..<colon.lowerBound])] != nil {
      return String(headline[colon.upperBound...])
    }
    return headline
  }

  /// The addresses of a `cc` argument: a list, or one string of them separated by commas.
  static func addresses(_ value: MicaJSONValue?) -> [String] {
    switch value {
    case .string(let text)?:
      text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    case .array(let items)?:
      items.compactMap(\.string)
    default:
      []
    }
  }

  /// How a call ended, for the mark that ends its cell: still running (a dotted circle), ended
  /// well (a tick), failed (a cross), or denied, so it never ran (a grey circle with a slash).
  enum CallResult: Equatable {
    case running, done, failed, denied
    /// Asking the human: a yellow outline and a yellow question mark where the tick will go.
    case waiting
  }

  /// How a tool call's cell is marked: `selected` is the entry the detail panel shows (picked
  /// from the transcript), the clicked look; `hovered` is the cell under the pointer.
  struct ChipState: Equatable {
    var selected = false
    var hovered = false
    var result = CallResult.done
    /// A run-shell's commands after the first: each has its own row under a faint rule.
    var moreCommands: [String] = []
    /// The tag's name (`toolName`); nil: the line's label, without its colon.
    var name: String?
    /// The tag's icon (`TranscriptGlyph.icon(forTool:)`); nil: the terminal.
    var icon: TranscriptGlyph?
  }

  /// A cell's colours in each state (020349, `svg:4-15`, `svg:269-270`, `svg:344-347`,
  /// `svg:766-767`): clicked wins, then waiting, then hovered.
  struct CellLook: Equatable {
    var fill: NSColor
    var tag: NSColor
    var ink: NSColor
    var outline: NSColor
    var outlineWidth: CGFloat
  }

  static func cellLook(_ state: ChipState) -> CellLook {
    if state.selected {
      return CellLook(fill: S.clickedFill, tag: S.accent, ink: S.clickedInk, outline: S.accent, outlineWidth: S.clickedStroke)
    }
    if state.result == .waiting {
      return CellLook(fill: S.cellFill, tag: S.tagFill, ink: S.tagInk, outline: S.waitingStroke, outlineWidth: S.hairlineWidth)
    }
    if state.hovered {
      return CellLook(fill: S.hoverFill, tag: S.tagHoverFill, ink: S.tagInk, outline: S.hoverStroke, outlineWidth: S.hairlineWidth)
    }
    return CellLook(fill: S.cellFill, tag: S.tagFill, ink: S.tagInk, outline: S.cellStroke, outlineWidth: S.hairlineWidth)
  }

  /// The mark ending a call's cell (C's glyphs): denied, waiting, failed, running (the
  /// spinner, which the row turns), else the tick.
  static func mark(_ result: CallResult, failed: Bool) -> TranscriptGlyph {
    switch (result, failed) {
    case (.denied, _): .markDenied
    case (.waiting, _): .markWaiting
    case (_, true): .markFailed
    case (.running, _): .spinner(step: 0)
    default: .markOK
    }
  }

  /// The commands of a run-shell call after its first, one per non-blank line; none for any
  /// other entry or a one-command call.
  static func moreCommands(of content: MicaTranscript.Content) -> [String] {
    guard case .tool(let name, let args, _, _, let arguments) = content,
      ToolFormat.normalized(name) == "run-shell"
    else { return [] }
    return Array(ToolCallsLook.commands(in: args, arguments: arguments).dropFirst())
  }

  /// Whether `row` is a tool call's own line, the one drawn with a tool's tag: scopekit gives a
  /// call's own line the entry's id, and its extra lines (network) a suffix
  /// (`TranscriptRowModel`, `add(_:suffix:)`).
  static func isCallLine(_ row: TranscriptRow, entry: Int, content: MicaTranscript.Content) -> Bool {
    guard case .tool = content, case .line = row.kind else { return false }
    return row.id == "\(entry)"
  }

  /// The details cut to `columns` characters: a path in its middle (`TranscriptLine.cut`), the
  /// reason after two spaces while there is room; never a failure's words (020349, S5.6: the
  /// cross is the only sign).
  static func fittedDetail(_ line: TranscriptLine, columns: Int) -> String {
    let whole = line.reason.map { line.detail + "  " + $0 } ?? line.detail
    guard whole.count > columns else { return whole }
    guard line.detail.count < columns else {
      return line.cut == .middle
        ? TranscriptLine.cutMiddle(line.detail, to: columns) : TranscriptLine.cutTail(line.detail, to: columns)
    }
    return TranscriptLine.cutTail(whole, to: columns)
  }

  /// The details as drawn: the body font in `secondaryInk`, cut to `room` by measured width
  /// (the cut is by characters, so the columns are narrowed until the text fits).
  private static func detailText(_ line: TranscriptLine, link: StaticLink.Target?, room: CGFloat) -> NSAttributedString {
    let room = max(room, charWidth)
    func drawn(_ cols: Int) -> NSMutableAttributedString {
      S.text(fittedDetail(line, columns: cols), font: S.body, color: S.secondaryInk, lineBreak: .byTruncatingTail)
    }
    var cols = columns(room)
    var plain = drawn(cols)
    for _ in 0..<6 {
      let ideal = S.idealWidth(plain)
      guard ideal > room, cols > 1 else { break }
      cols = max(1, min(cols - 1, Int(CGFloat(cols) * room / ideal)))
      plain = drawn(cols)
    }
    return link.map { StaticLink.mark(plain, $0) } ?? plain
  }

  /// A one-line body text's rect, from its x to `right`, its baseline at `baseline`.
  private static func textRect(x: CGFloat, baseline: CGFloat, right: CGFloat) -> CGRect {
    CGRect(
      x: x, y: baseline - S.baseline(S.body), width: max(right - x, 0), height: S.lineHeight(S.body))
  }

  /// A tool call as a full-width cell (113518, 020349's table): the tag, the details after it
  /// cut with "…" and never wrapped, and the result mark at the end. A failed call is a plain
  /// cell: C's cross is the only sign. `link` is where a click leads.
  static func chip(
    _ line: TranscriptLine, link: StaticLink.Target? = nil, state: ChipState = ChipState()
  ) -> StaticPaintedRow {
    cell(
      line, name: state.name ?? tagName(line.label), icon: state.icon ?? .terminal, link: link, state: state,
      showsResult: true)
  }

  /// The cell (020349, `svg:58-60`, `svg:132-155`), from its top left:
  /// - 38 tall a row, one row per command, the rows touching, a `rule` between them from the
  ///   tag's edge
  /// - the tag 0 to 118, full height, rounded on the left as the cell is, square on the right
  /// - the icon 14 × 14 at (10, 11) for one row, else centred; the name at x 30, baseline the
  ///   icon's y + 12, cut 8 before the tag's edge
  /// - the details at x 130, baseline 23 a row, cut 8 before the mark (12 before the edge
  ///   with no mark); the mark 14 × 14 at the width less 26, y 12 a row
  private static func cell(
    _ line: TranscriptLine, name: String, icon: TranscriptGlyph, link: StaticLink.Target?, state: ChipState,
    showsResult: Bool = false
  ) -> StaticPaintedRow {
    let flat = flattened(line)
    let failed = flat.failure != nil || flat.isProblem || state.result == .failed
    let result = mark(state.result, failed: failed)
    let look = cellLook(state)
    let nameText = S.text(name, font: S.body, color: look.ink, lineBreak: .byTruncatingTail)
    let commands = state.moreCommands.map {
      S.text(oneLine($0), font: S.body, color: S.secondaryInk, lineBreak: .byTruncatingTail)
    }
    return StaticPaintedRow { width in
      let rows = 1 + commands.count
      let height = S.cellRowHeight * CGFloat(rows)
      let box = CGRect(x: 0, y: 0, width: width, height: height)
      let tagWidth = min(S.tagWidth, width)
      var items: [StaticPaintedRow.Item] = [
        .fill(look.fill, box, radius: S.cellRadius),
        .fill(look.tag, CGRect(x: 0, y: 0, width: tagWidth, height: height), radius: S.cellRadius),
        .fill(
          look.tag, CGRect(x: max(tagWidth - S.cellRadius, 0), y: 0, width: min(S.cellRadius, tagWidth), height: height),
          radius: 0),
      ]
      for row in 1..<rows {
        items.append(
          .fill(
            S.rule,
            CGRect(
              x: tagWidth, y: S.cellRowHeight * CGFloat(row) - S.hairlineWidth / 2,
              width: max(width - tagWidth, 0), height: S.hairlineWidth), radius: 0))
      }
      items.append(.stroke(look.outline, box, radius: S.cellRadius, width: look.outlineWidth))
      let iconY = rows == 1 ? S.oneLineIconY : (height - S.glyphSide) / 2
      let iconFrame = CGRect(x: S.tagIconX, y: iconY, width: S.glyphSide, height: S.glyphSide)
      items.append(.glyph(icon, iconFrame, look.ink))
      if flat.unsandboxed {
        items.append(
          .glyph(.badgeUnsandboxed, iconFrame.offsetBy(dx: S.badgeOffset.x, dy: S.badgeOffset.y), look.ink))
      }
      items.append(.text(nameText, textRect(x: S.tagNameX, baseline: iconY + 12, right: tagWidth - 8)))
      let markX = width - S.markInset
      let right = showsResult ? markX - 8 : width - S.cellPadding
      items.append(
        .text(
          detailText(flat, link: link, room: right - S.detailX),
          textRect(x: S.detailX, baseline: S.cellBaseline, right: right)))
      for (index, command) in commands.enumerated() {
        let baseline = S.cellBaseline + S.cellRowHeight * CGFloat(index + 1)
        items.append(.text(command, textRect(x: S.detailX, baseline: baseline, right: right)))
      }
      if showsResult {
        // One answer covers the whole run, so every row of a waiting call asks (162410).
        for row in 0..<(state.result == .waiting ? rows : 1) {
          let top = S.markTop + S.cellRowHeight * CGFloat(row)
          items.append(.glyph(result, CGRect(x: markX, y: top, width: S.glyphSide, height: S.glyphSide), look.ink))
        }
      }
      return (height, items)
    }
  }

  /// How many of the body font's average characters fit in `width` (the cut itself is by the
  /// text's tail truncation, so a wide letter never runs past the cell).
  static func columns(_ width: CGFloat) -> Int {
    max(Int((width / charWidth).rounded(.down)), 1)
  }

  /// One character's advance in the body font, averaged over lower-case letters (a
  /// proportional font has no one width).
  static let charWidth: CGFloat = {
    let sample = "abcdefghijklmnopqrstuvwxyz"
    let width = (sample as NSString).size(withAttributes: [.font: S.body]).width / CGFloat(sample.count)
    return width > 0 ? width : CGFloat(TranscriptTable.charWidth(fontSize: Double(S.bodySize)))
  }()

  /// The line with its text on one line: a newline in a note or a command reads as a space.
  static func flattened(_ line: TranscriptLine) -> TranscriptLine {
    var flat = line
    flat.detail = oneLine(line.detail)
    flat.reason = line.reason.map(oneLine)
    return flat
  }

  private static func oneLine(_ text: String) -> String {
    guard text.contains(where: \.isNewline) else { return text }
    return text.split(whereSeparator: \.isNewline).joined(separator: " ")
  }
}

/// One entry's rows (`TranscriptRows`, grouped by entry), stacked as the transcript stacks
/// them: two lines `lineGap` apart, anything else `entryGap`. The container's row for the
/// entry; an entry with no rows (a turn's usage, the progress line) has height 0. The parts
/// are its subviews, each drawn once; a click, the hover and the selection ask which part is
/// under the point (`part(at:)`).
@MainActor
final class StaticEntryRow: NSView, StaticSelectableRow {
  /// The rows, as built (their tooltips as they were then: the container keeps the current).
  let rows: [TranscriptRow]
  let parts: [any StaticTranscriptRow]
  /// What drew its links to missing files red (085313); the container asks it at a turn's end.
  var linkCheck: MissingLinkCheck?

  init(rows: [TranscriptRow], parts: [any StaticTranscriptRow]) {
    self.rows = rows
    self.parts = parts
    super.init(frame: .zero)
    wantsLayer = true
    layerContentsRedrawPolicy = .onSetNeedsDisplay
    for part in parts { addSubview(part) }
  }

  required init?(coder: NSCoder) { nil }

  nonisolated override var isFlipped: Bool { true }
  nonisolated override func hitTest(_ point: NSPoint) -> NSView? { nil }

  /// Whether its first (last) row is a line: the stack puts `lineGap` between it and a line
  /// next to it.
  var leadsWithLine: Bool { rows.first?.kind.isLine == true }
  var endsWithLine: Bool { rows.last?.kind.isLine == true }

  /// The widest of its shown parts, past the width only when one runs on (Wrap Lines off).
  var extent: CGFloat {
    parts.filter { !$0.isHidden }.map { $0.frame.minX + $0.extent }.max() ?? 0
  }

  func layout(forWidth width: CGFloat) -> CGFloat {
    var y: CGFloat = 0
    var above: TranscriptRow.Kind?
    for (row, part) in zip(rows, parts) {
      let height = part.layout(forWidth: width)
      guard height > 0 else {
        part.isHidden = true
        continue
      }
      part.isHidden = false
      if let above { y += StaticSharedRows.gap(after: above, before: row.kind) }
      part.setFrameOrigin(CGPoint(x: 0, y: y))
      y += height
      above = row.kind
    }
    setFrameSize(NSSize(width: max(width, extent), height: y))
    return y
  }

  /// The part under `point` (the row's own coordinates), by index; nil between parts.
  func part(at point: CGPoint) -> Int? {
    parts.firstIndex { !$0.isHidden && $0.frame.contains(point) }
  }

  /// The reply under `point`, and the point in its own coordinates (its menu's blocks).
  func answer(at point: CGPoint) -> (row: StaticAnswerRow, local: CGPoint)? {
    guard let index = part(at: point), let answer = parts[index] as? StaticAnswerRow else { return nil }
    return (answer, CGPoint(x: point.x - answer.frame.minX, y: point.y - answer.frame.minY))
  }

  /// The parts' text in order, in this row's coordinates; a divider's words are left out.
  var selectionPieces: [StaticTextPiece] {
    var pieces: [StaticTextPiece] = []
    for (row, part) in zip(rows, parts) where !row.kind.isDividerRow && !part.isHidden {
      guard let selectable = part as? any StaticSelectableRow else { continue }
      let origin = part.frame.origin
      for (index, piece) in selectable.selectionPieces.enumerated() {
        let joiner: StaticTextPiece.Joiner = index == 0 && !pieces.isEmpty ? .paragraph : piece.joiner
        pieces.append(
          StaticTextPiece(piece.string, piece.rect.offsetBy(dx: origin.x, dy: origin.y), joiner: joiner))
      }
    }
    return pieces
  }
}
