import AppKit
import MacsShared
import MacsSharedCore
import MicroProtocol

/// One transcript row of the static transcript (`StaticTranscriptController`), drawn in
/// AppKit only: no SwiftUI, no hosting view, nothing active. Built once and kept for the
/// whole scrollback; an entry whose rows would look different (its `TranscriptRows`, or what
/// the row reads beside them: `StaticRowFactory.Inputs`) is built again, not mutated. Clicks
/// and the context menu are the container's: it finds the row under the point and asks it
/// what is there (`StaticLink`, `StaticEntryRow.part(at:)`).
///
/// The row contract (arch, 21 Nov, with the container's additions):
/// - `isFlipped`, layer-backed, `layerContentsRedrawPolicy = .onSetNeedsDisplay`
/// - `hitTest` answers nil; no tracking areas, cursor rects, gesture recognisers or menu
/// - frames set by hand in `layout(forWidth:)`; no Auto Layout constraints
/// - the container owns the outer space: the row is placed at `StaticTranscriptStyle.columnPadding`
///   and given the content width; it returns its content's height, with no outer padding
/// - a height of 0 draws nothing, and gets no gap
@MainActor
protocol StaticTranscriptRow: NSView {
  /// Lay the row out for this width (frames of its subviews) and return its height.
  /// Called once when built and again on each width change; must be cheap and deterministic.
  func layout(forWidth width: CGFloat) -> CGFloat
  /// How wide the row drew at its last layout: more than its width only when something in
  /// it runs on past it (an answer with Wrap Lines off); the container then gives it a wider
  /// frame, and the transcript scrolls sideways. 0 by default: it keeps to its width.
  var extent: CGFloat { get }
}

extension StaticTranscriptRow {
  var extent: CGFloat { 0 }
}

/// The reply as it streams in: the one row that changes in place. `update(text:)` lays it
/// out again at its last width and returns its new height.
@MainActor
protocol StaticTranscriptStreamingRow: StaticTranscriptRow {
  @discardableResult
  func update(text: String) -> CGFloat
}

extension StaticStreamingRow: StaticTranscriptStreamingRow {}

/// An entry's row from its shared rows (`TranscriptRows`, grouped by entry): the one
/// `switch` over the row kinds, calling `StaticSharedRows` and `StaticMarkdownRows`.
@MainActor
enum StaticRowFactory {
  /// What an entry's row shows beyond its rows: the container builds the row again when it
  /// changes. Each entry reads only its own, so the viewer links turning on builds only the
  /// rows they show in.
  struct Inputs: Equatable {
    /// An answer's file links, and a notice's "Opened a viewer:" line.
    var linksOffered = false
    /// A notice's "Opened an editor:" line.
    var editorsOffered = false
    /// The omitted note's Show Earlier, while earlier entries can be asked for.
    var showEarlier = false
    /// An answer's long lines wrap (View › Wrap Lines, `ProtocolPane.renderedWraps`); off,
    /// its code blocks, tables and long paths run on, and the transcript scrolls sideways.
    var wrapsLines = true
    /// A card of shown text is open (`StaticShownRow`): it starts open, and a click on its
    /// header closes it; the container keeps which are closed (`collapsedShown`).
    var shownExpanded = true
    /// A sent line the harness never filed (`ProtocolPane.unsent`, item 112602): its row says
    /// "Not sent".
    var notSent = false
    /// A tool call's chip is the call the Tool Calls panel shows (`ToolCallsPick.markedEntry`,
    /// item 101059): its chip is marked. Set by the container, which finds the call once.
    var selectedCall = false
    /// The pointer is over a tool call's chip: its tint deepens. Set by the container.
    var hoveredCall = false
    /// How the call ended, for the mark ending its cell. Set by the container.
    var callResult = StaticSharedRows.CallResult.done
    /// The entry draws no row: a `[place: …]` notice under the human's message, which the panel
    /// shows (020349, S4.18).
    var drawsNothing = false
  }

  /// `index` is the entry's place among the pane's entries when the caller knows it.
  static func inputs(for entry: MicaTranscript.Entry, at index: Int? = nil, in pane: ProtocolPane) -> Inputs {
    var inputs = Inputs()
    switch entry.content {
    case .notice:
      inputs.drawsNothing = StaticSharedRows.isPlaceUnderMessage(entry, at: index, in: pane.transcript.entries)
      if MicaTranscript.viewerPath(ofNotice: entry.content) != nil {
        inputs.linksOffered = pane.viewerLinks?.offered() == true
      }
      if MicaTranscript.editorPath(ofNotice: entry.content) != nil {
        inputs.editorsOffered = pane.viewerLinks?.editorsOffered() == true
      }
    case .answer:
      inputs.linksOffered = pane.baseURL != nil && pane.viewerLinks?.offered() == true
      inputs.wrapsLines = pane.renderedWraps
    case .shown:
      // A remote pane has no base to open a file by, so a card's file links stay text.
      inputs.linksOffered = pane.baseURL != nil && pane.viewerLinks?.offered() == true
      inputs.wrapsLines = pane.renderedWraps
    case .submission:
      inputs.notSent = pane.unsent.rows.contains(entry.id)
    case .status:
      let transcript = pane.transcript
      inputs.showEarlier = entry.id == transcript.omittedNoteID && transcript.canLoadEarlier
    default:
      break
    }
    return inputs
  }

  /// The entry's row: its rows' parts, stacked.
  static func row(
    for entry: MicaTranscript.Entry, rows: [TranscriptRow], inputs: Inputs, in pane: ProtocolPane
  ) -> StaticEntryRow {
    let check = missingCheck(for: entry, inputs: inputs, in: pane)
    let result = StaticEntryRow(
      rows: rows,
      parts: rows.map { part(for: $0, entry: entry, inputs: inputs, in: pane, check: check) })
    result.linkCheck = check
    return result
  }

  /// What draws an answer's or a card's link to a missing file red (085313): one per row
  /// build, so each path is looked up once; nil when the row's links aren't offered, or the
  /// pane has no base to resolve them by (a remote microspace).
  static func missingCheck(
    for entry: MicaTranscript.Entry, inputs: Inputs, in pane: ProtocolPane
  ) -> MissingLinkCheck? {
    guard inputs.linksOffered, let base = pane.baseURL, let links = pane.viewerLinks else { return nil }
    switch entry.content {
    case .answer, .shown:
      return MissingLinkCheck(base: base, macrospace: links.macrospaceRoot, roots: links.linkRoots)
    default:
      return nil
    }
  }

  static func part(
    for row: TranscriptRow, entry: MicaTranscript.Entry, inputs: Inputs, in pane: ProtocolPane,
    check: MissingLinkCheck? = nil
  ) -> any StaticTranscriptRow {
    let missing: StaticMissingLink? = check.map { check in { check.isMissing($0) } }
    // A place notice under the human's message, and a folded Approval row (its call still reads
    // denied: `StaticSharedRows.callResult`), are the panel's to show (020349, S4.18, S5.4).
    if inputs.drawsNothing || StaticSharedRows.isFoldedApproval(row, entry: entry.id) {
      return StaticSharedRows.nothing()
    }
    switch row.kind {
    case .human(let text, _):
      // His words alone: the editor context is the panel's (020349, S1.26).
      return StaticSharedRows.human(text, notSent: inputs.notSent, selected: inputs.selectedCall)
    case .answer(let text):
      // File links wear the link colour and carry their target (`StaticLink`).
      if inputs.linksOffered, let base = pane.baseURL {
        return StaticMarkdownRows.answer(
          TranscriptFileLinks.linkify(
            text, base: base, macrospace: pane.viewerLinks?.macrospaceRoot, isFile: isFile), wraps: inputs.wrapsLines,
          missing: missing, cell: true, selected: inputs.selectedCall, hovered: inputs.hoveredCall)
      }
      return StaticMarkdownRows.answer(
        text, wraps: inputs.wrapsLines, missing: missing, cell: true, selected: inputs.selectedCall,
        hovered: inputs.hoveredCall)
    case .line(let line):
      let link = noticeLink(entryID: entry.id, content: entry.content, row: row, inputs: inputs)
      // A tool call's own line is a chip; its extra lines (network, a failure's) stay lines.
      if StaticSharedRows.isCallLine(row, entry: entry.id, content: entry.content),
        case .tool(let name, _, _, _, let arguments) = entry.content
      {
        let tool = StaticSharedRows.toolName(name)
        var shown = line
        shown.detail = StaticSharedRows.cellDetail(line.detail, tool: tool, arguments: arguments)
        return StaticSharedRows.chip(
          shown, link: link, state: .init(
            selected: inputs.selectedCall, hovered: inputs.hoveredCall, result: inputs.callResult,
            moreCommands: StaticSharedRows.moreCommands(of: entry.content), name: tool,
            icon: TranscriptGlyph.icon(forTool: tool)))
      }
      return StaticSharedRows.line(line, link: link)
    case .divider(let words):
      return StaticSharedRows.divider(words)
    case .shown(let label, let shown):
      return StaticShownRow(
        label: label, shown: shown, expanded: inputs.shownExpanded, wraps: inputs.wrapsLines,
        filesLinked: inputs.linksOffered, missing: missing)
    }
  }

  /// Where a click on a notice's line leads: the viewer or editor it says was opened, while
  /// they are offered; the omitted note's Show Earlier, while it can be asked for.
  /// Only the entry's own line (its id the entry's) carries it, never a call's extra lines.
  static func noticeLink(
    entryID: Int, content: MicaTranscript.Content, row: TranscriptRow, inputs: Inputs
  ) -> StaticLink.Target? {
    guard row.id == "\(entryID)" else { return nil }
    if inputs.showEarlier { return .showEarlier }
    if inputs.linksOffered, let path = MicaTranscript.viewerPath(ofNotice: content) {
      return .viewer(path)
    }
    if inputs.editorsOffered, let path = MicaTranscript.editorPath(ofNotice: content) {
      return .editor(path)
    }
    return nil
  }

  /// The reply so far: plain body text, today's look (arch, 21 Nov: not rendered as
  /// markdown until it is the answer).
  static func streaming(text: String) -> any StaticTranscriptStreamingRow {
    StaticMarkdownRows.streaming(text)
  }

  /// The working line, with the transcript's state now; `StaticTranscriptController`
  /// feeds it `update` as that changes; `cogSide` is the rows' cog size.
  static func working(
    in transcript: MicaTranscript, shown: Bool, cogSide: CGFloat = StaticWorkingRow.mediumCogSide,
    openCall: OpenCall? = nil
  ) -> StaticWorkingRow {
    StaticMarkdownRows.working(
      working: transcript.activity == .working, dotTimes: transcript.dotTimes,
      banked: transcript.banked, rate: transcript.streamingRate, shown: shown, cogSide: cogSide,
      toolStartedAt: transcript.toolStartedAt, openCall: openCall, clock: transcript.streamClock)
  }

  /// A file (not a folder) on disk, as `EntryView` decided for an answer's links.
  private static func isFile(_ url: URL) -> Bool {
    var isDirectory: ObjCBool = false
    return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
      && !isDirectory.boolValue
  }
}
