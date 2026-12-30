import AppKit
import MacsShared
import MicroProtocol
import SwiftUI

/// Which call an agent's Tool Calls shows (item 131708, macs-2): one picked from the
/// transcript, else the latest. Kept on the agent's pane, so its tab agrees in whichever
/// window.
@MainActor
@Observable
final class ToolCallsPick {
  /// The tool row's entry id of the call picked from the transcript; nil follows the latest.
  var entry: Int? {
    didSet { if entry != nil { modelOutput = false } }
  }
  /// The panel shows Model Output (094509), the model's thinking and reply so far, picked by a
  /// click on the working row. Cleared by Follow or by picking any entry.
  private(set) var modelOutput = false
  /// The Tool Calls tab is on screen (its view is showing): set by the tab's view. Only then
  /// does the transcript mark a chip (item 101059).
  var onScreen = false
  /// Where the marked cell's middle is, down from the window's top, so the panel's edge can
  /// point at it; nil when the cell is out of view (the edge is then straight). Set by the
  /// transcript as it scrolls.
  var arrowY: CGFloat?
  /// The window of the transcript that set `arrowY`: the arrow is drawn only in that window
  /// (a panel opened in another window has no cell beside it).
  var arrowWindow: ObjectIdentifier?
  /// Counts clicks on the panel's band: each one asks the transcript to scroll the marked
  /// cell back into view (113518; the band since 020349, F1).
  private(set) var scrollBackRequests = 0

  /// Whether the watched transcript was working when last looked at.
  @ObservationIgnored private var wasWorking = false
  /// The transcript whose turns the running watch follows; nil when none runs.
  @ObservationIgnored private var watched: ObjectIdentifier?

  /// The working row was clicked: the panel shows Model Output. A new turn clears it, seen
  /// here whether or not any transcript view is showing (its text is gone with the old turn).
  func showModelOutput(watching transcript: MicaTranscript? = nil) {
    entry = nil
    modelOutput = true
    guard let transcript else { return }
    wasWorking = transcript.isWorking
    // One chain per transcript: a second click while it still runs only re-uses it.
    guard watched != ObjectIdentifier(transcript) else { return }
    watched = ObjectIdentifier(transcript)
    watchTurns(of: transcript)
  }

  /// A turn start while Model Output is picked clears the pick; `working` is the transcript's now.
  func turnChanged(working: Bool) {
    if modelOutput, !wasWorking, working { follow() }
    wasWorking = working
  }

  private func watchTurns(of transcript: MicaTranscript) {
    withObservationTracking {
      _ = transcript.isWorking
    } onChange: { [weak self, weak transcript] in
      DispatchQueue.main.async {
        MainActor.assumeIsolated {
          guard let self, let transcript else { return }
          self.turnChanged(working: transcript.isWorking)
          if self.modelOutput {
            self.watchTurns(of: transcript)
          } else {
            self.watched = nil
          }
        }
      }
    }
  }

  /// Follow: back to the latest call, from a picked entry or from Model Output.
  func follow() {
    entry = nil
    modelOutput = false
  }

  /// The working row is the marked one: Model Output is shown and the tab is on screen.
  var markedWorking: Bool { onScreen && modelOutput }

  /// The panel's band was clicked: the transcript scrolls the marked cell back into view.
  func requestScrollBack() { scrollBackRequests += 1 }

  /// Whether a band click came after the count a controller started with or last answered.
  func hasRequests(after answered: Int) -> Bool { scrollBackRequests != answered }

  /// The tool row's entry id of the call the transcript marks: the one the tab shows (the
  /// pick, else the latest while Follow is on), while the tab is on screen; else nil.
  func markedEntry(in transcript: MicaTranscript?) -> Int? {
    guard onScreen, !modelOutput else { return nil }
    // Any entry can be picked (113518), so a picked entry that is no call is marked too.
    if let entry, transcript?.entries.contains(where: { $0.id == entry }) == true { return entry }
    return shown(in: transcript).call?.entryID
  }

  /// The call to show, and whether it is a picked one: the picked call while the transcript
  /// still has it, else the latest (a pick gone from the replay's window follows again).
  func shown(in transcript: MicaTranscript?) -> (call: CallDetail?, picked: Bool) {
    if let entry, let call = transcript?.callDetail(forEntry: entry) { return (call, true) }
    return (transcript?.latestCall, false)
  }
}

/// The words and text of an agent's Tool Calls (item 131708, fx-agents-arch's
/// `2026-12-02-tool-details-pane-design.md`, macs-1 and macs-2; a tab of the agent's pane
/// since design 133730): one call in full, the agent's latest, or one picked from the
/// transcript.
enum ToolCallsLook {
  /// The tab's and the place's name (title style: it names a place).
  static let rowTitle = "Details"
  /// The tool icon: every tool call's in the transcript, the Audit rows' tool-call icon, the tab's, and the header button's while the tab is hidden.
  static let symbol = "wrench.and.screwdriver"
  /// The agent's menu's item, and the header's button's tooltip while the tab is hidden.
  static let showTitle = "Show Details"
  /// The header's button's tooltip while the tab shows, and the tab's close box's.
  static let hideTitle = "Hide Details"
  static let emptyWords = "Click an entry to see it here"
  /// The header's button that leaves a picked call for the latest (title style: it acts).
  static let followTitle = "Follow"
  /// The band's tooltip: a click scrolls the marked cell back into view.
  static let scrollBackHelp = "Scroll the transcript to this entry"
  static let followHelp = "Show the latest call as it comes"
  /// The transcript's context-menu item that shows a tool line's call in the pane.
  static let showCallDetailsTitle = "Show Details"

  /// The pane's accessibility title: `engineer · Tool Calls`.
  static func title(agent: String) -> String {
    agent.isEmpty ? rowTitle : "\(agent) · \(rowTitle)"
  }

  /// The header's button's icon: filled while the tab shows.
  static func buttonSymbol(shown: Bool) -> String { shown ? symbol + ".fill" : symbol }

  /// The header's button's tooltip.
  static func buttonTitle(shown: Bool) -> String { shown ? hideTitle : showTitle }

  /// How the call stands: `running`, `ok` or `failed`, with its summary when it has one.
  static func state(of call: CallDetail) -> String {
    let word =
      if call.running { "running" } else {
        switch call.ok {
        case true?: "ok"
        case false?: "failed"
        case nil: "ended"
        }
      }
    let summary = call.summary.trimmingCharacters(in: .whitespacesAndNewlines)
    return call.running || summary.isEmpty ? word : "\(word): \(summary)"
  }

  /// Where the call ran, from its banner's `sandboxed`: nil when MICA said nothing.
  static func place(sandboxed: Bool?) -> String? {
    sandboxed.map { $0 ? "in the sandbox" : "on the host" }
  }

  /// A run-shell's commands: the non-blank lines of its `command` argument when it sent
  /// one (so `unsandboxed: true` and the other arguments are no command, 020349 F1), else of
  /// its display arguments. The one place the transcript's lines, the panel's cards and the
  /// approval's fields split them.
  static func commands(in args: String, arguments: [String: MicaJSONValue]? = nil) -> [String] {
    var text = args
    if case .string(let command)? = arguments?["command"] { text = command }
    return text.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
  }

  /// The band's count after a run-shell's name: `2 commands`; nil for one command or none.
  static func commandCount(_ count: Int) -> String? {
    count > 1 ? "\(count) commands" : nil
  }

  /// The band's name for the human's message (`svg:664`).
  static let human = "Human"
}

/// An agent's Details panel (item 131708, the Tool Calls tab of its pane's right side since
/// design 133730; the mockup's frame since 020349, F1). Under the column header (its title,
/// close box and Follow) stands a frame 12 in from the column: its band names the call, or
/// "Human" for his message, and a click on it scrolls the transcript back to the entry; its
/// body holds the call's or the message's parts (`ToolCallsContentView`). The frame's left
/// edge juts out as an arrow at the marked cell while that cell is in view in this window.
/// It follows the latest call as the transcript grows, until an entry is picked from the
/// transcript (`ToolCallsPick`); then it shows that one, and Follow goes back to the latest.
struct ToolCallsSlotView: View {
  /// The agent's pane, whose transcript holds the calls.
  let pane: ProtocolPane?
  /// The agent's name, as its row shows it.
  let agent: String
  /// Who the agent is under the human's message: its address, role and working folder.
  var who = ToolCallsWho()
  /// Hides the tab (`AgentPanels.hideToolCalls`).
  let hide: () -> Void
  /// The tab is in front (its column is shown): a tab behind another stays in the hierarchy,
  /// so appearing alone doesn't tell it.
  var isShown = true
  /// The pane whose `onScreen` this set, to clear when the pane or the tab changes.
  @State private var marking: ProtocolPane?
  /// Where the panel's frame is, for the arrow: its window, and its top.
  @State private var place = ToolCallsPanelPlace()

  /// What decides whether the transcript marks a chip: the pane and whether the tab is in front.
  private struct OnScreenKey: Equatable {
    var pane: ObjectIdentifier?
    var shown: Bool
  }

  var body: some View {
    let transcript = pane?.transcript
    let pick = pane?.toolCallsPick
    let shown = pick?.shown(in: transcript) ?? (call: nil, picked: false)
    let modelOutput = pick?.modelOutput == true
    // Any entry can be picked (113518): the human's message shows its parts, and any other entry
    // its text.
    let picked = pick?.entry.flatMap { id in
      transcript?.callDetail(forEntry: id) == nil ? transcript?.entries.first { $0.id == id } : nil
    }
    // The marked cell's middle, down from the frame's top, when the cell is in this window.
    let arrowY: CGFloat? =
      if let y = pick?.arrowY, let window = pick?.arrowWindow, window == place.window { y - place.top } else { nil }
    VStack(spacing: 0) {
      ColumnHeader(
        symbol: ToolCallsLook.symbol,
        close: ColumnHeaderClose(title: ToolCallsLook.hideTitle, action: hide),
        popOut: nil
      ) {
        ColumnHeaderTitle(title: agent)
        Text("·").foregroundStyle(.secondary)
        Text(modelOutput ? ModelOutputLook.title : ToolCallsLook.rowTitle)
      } actions: {
        if shown.picked || picked != nil || modelOutput {
          Button(ToolCallsLook.followTitle) { pane?.toolCallsPick.follow() }
            .buttonStyle(.borderless)
            .help(ToolCallsLook.followHelp)
        }
      }
      .accessibilityLabel(
        modelOutput
          ? ModelOutputLook.title(agent: agent) : ToolCallsLook.title(agent: agent))
      Divider()
      if modelOutput {
        // Before the call and entry branches (094509).
        // In the frame, its arrow at the working row; the band scrolls back to the row.
        // With nothing sent yet, its label says None, as an empty stream does.
        let empty = transcript?.modelOutput?.isEmpty ?? true
        ToolCallsPanel(
          band: .modelOutput, parts: empty ? [.none(label: ModelOutputLook.label)] : [], follow: true,
          arrowY: arrowY, scrollBack: { pick?.requestScrollBack() },
          text: empty ? nil : ModelOutputLook.styled(of: transcript)
        )
        .padding(ToolCallsMetrics.frameInset)
        .background(ToolCallsPlaceReader(place: $place, arrowY: arrowY).padding(ToolCallsMetrics.frameInset))
      } else if let picked, let transcript {
        ToolCallsPanel(
          band: ToolCallsBand(entry: picked), parts: ToolCallsLook.parts(of: picked, in: transcript, agent: who.address ?? agent, role: who.role, folder: who.folder),
          follow: false, arrowY: arrowY, scrollBack: { pick?.requestScrollBack() }
        )
        .padding(ToolCallsMetrics.frameInset)
        .background(ToolCallsPlaceReader(place: $place, arrowY: arrowY).padding(ToolCallsMetrics.frameInset))
      } else if let call = shown.call {
        let sandboxed = transcript?.entries.first { $0.id == call.entryID }?.sandboxed
        let decision = transcript.flatMap { ToolCallsParts.decision(forEntry: call.entryID, in: $0) }
        ToolCallsPanel(
          band: ToolCallsBand(call: call, sandboxed: sandboxed),
          parts: ToolCallsParts.call(call, sandboxed: sandboxed, decision: decision),
          follow: !shown.picked, arrowY: arrowY, scrollBack: { pick?.requestScrollBack() }
        )
        .padding(ToolCallsMetrics.frameInset)
        .background(ToolCallsPlaceReader(place: $place, arrowY: arrowY).padding(ToolCallsMetrics.frameInset))
      } else {
        Text(ToolCallsLook.emptyWords)
          .font(.callout)
          .foregroundStyle(.secondary)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    .background(Color(nsColor: StaticTranscriptStyle.columnFill))
    // The transcript marks the call this shows only while it is on screen (101059).
    // (Two windows showing one pane share the flag: one closing clears it; the next change
    // sets it again.)
    .onChange(of: OnScreenKey(pane: pane.map(ObjectIdentifier.init), shown: isShown), initial: true) {
      if marking !== pane {
        marking?.toolCallsPick.onScreen = false
        marking = pane
      }
      pane?.toolCallsPick.onScreen = isShown
    }
    .onDisappear {
      marking?.toolCallsPick.onScreen = false
      marking = nil
    }
  }
}

extension ToolCallsLook {
  /// The label of a picked entry's text when it is neither a call nor the human's message.
  static let textLabel = "Text"

  /// A picked entry's parts: the human's message's (`ToolCallsParts.message`), else the entry's
  /// copy text in a field.
  @MainActor static func parts(
    of entry: MicaTranscript.Entry, in transcript: MicaTranscript, agent: String, role: String?,
    folder: String? = nil
  ) -> [ToolCallsPart] {
    let message = ToolCallsParts.message(entry, in: transcript, agent: agent, role: role, folder: folder)
    if !message.isEmpty { return message }
    let text = TranscriptCopyText.row(entry.content, in: transcript)
    return text.isEmpty ? [] : [.field(label: textLabel, lines: text.components(separatedBy: "\n"))]
  }
}

/// What the panel's band shows (020349, F1, `svg:357-358`, `svg:511`, `svg:664`).
enum ToolCallsBand: Equatable {
  /// A call: its icon (with the cell's unsandboxed badge), its name, and a run-shell's
  /// `2 commands` when it has several.
  case call(tool: String, unsandboxed: Bool, count: String?)
  /// The human's message: "Human", with no icon.
  case human
  /// Any other entry: the band stays empty.
  case empty
  /// Model Output (094509): the working row's sparkle, then "Model Output".
  case modelOutput

  /// A call's band; `sandboxed` is MICA's flag on its tool row, when it sent one.
  @MainActor init(call: CallDetail, sandboxed: Bool?) {
    let normalized = ToolFormat.normalized(call.name)
    let count =
      normalized == "run-shell"
      ? ToolCallsLook.commandCount(ToolCallsLook.commands(in: call.args, arguments: call.arguments).count) : nil
    self = .call(
      tool: StaticSharedRows.toolName(call.name),
      unsandboxed: sandboxed.map { !$0 }
        ?? MicaReplay.ranUnsandboxed(tool: normalized, arguments: call.arguments ?? [:]),
      count: count)
  }

  /// A picked entry that is no call.
  @MainActor init(entry: MicaTranscript.Entry) {
    if case .submission = entry.content { self = .human } else { self = .empty }
  }
}

/// The panel's frame (020349, F1): the band over the body, in a rounded frame filled
/// `panelFill` and outlined in `accent`, its left edge jutting out as an arrow at the
/// marked cell.
struct ToolCallsPanel: View {
  let band: ToolCallsBand
  let parts: [ToolCallsPart]
  /// The panel follows the latest call (its fields show from their ends).
  let follow: Bool
  /// The marked cell's middle, down from the frame's top; nil: a straight edge.
  let arrowY: CGFloat?
  let scrollBack: () -> Void
  /// Model Output's text (094509), shown in place of `parts` when set.
  var text: NSAttributedString? = nil
  private typealias M = ToolCallsMetrics
  private typealias S = StaticTranscriptStyle

  var body: some View {
    let frame = ToolCallsPanelShape(arrowY: arrowY)
    VStack(spacing: 0) {
      ToolCallsBandView(band: band, scrollBack: scrollBack)
      if let text {
        // Its label as the other parts' first label, then the text, wrapping.
        BaselineRow(height: M.firstLabel + M.labelToValue / 2, baseline: M.firstLabel, x: M.inset) {
          Text(ModelOutputLook.label)
            .font(ToolCallsItemView.bold)
            .foregroundStyle(Color(nsColor: S.secondaryInk))
        }
        ToolCallsText(text: text.string, styled: text)
      } else {
        ToolCallsContentView(parts: parts, follow: follow)
      }
    }
    .clipShape(RoundedRectangle(cornerRadius: S.panelRadius))
    // One path round the frame and the arrow: filled under the content, outlined over it.
    .background { frame.fill(Color(nsColor: S.panelFill)) }
    .overlay {
      frame.stroke(Color(nsColor: S.accent), style: StrokeStyle(lineWidth: S.clickedStroke, lineJoin: .round))
        .allowsHitTesting(false)
    }
  }
}

/// The band across the panel's top, in `clickedFill`: a click scrolls the transcript back to
/// the entry (this click moved here from the column header, F1).
struct ToolCallsBandView: View {
  let band: ToolCallsBand
  let scrollBack: () -> Void
  private typealias M = ToolCallsMetrics
  private typealias S = StaticTranscriptStyle

  var body: some View {
    ZStack(alignment: .topLeading) {
      Color(nsColor: S.clickedFill)
      switch band {
      case .call(let tool, let unsandboxed, let count):
        TranscriptGlyphImage(glyph: .icon(forTool: tool), badge: unsandboxed, color: S.secondaryInk)
          .frame(width: S.glyphSide, height: S.glyphSide)
          .offset(x: M.bandIconX, y: (M.band - S.glyphSide) / 2)
        BaselineRow(height: M.band, baseline: M.bandBaseline, x: M.bandNameX) {
          HStack(alignment: .firstTextBaseline, spacing: M.bandCountGap) {
            Text(tool).foregroundStyle(Color(nsColor: S.primaryInk))
            if let count { Text(count).foregroundStyle(Color(nsColor: S.secondaryInk)) }
          }
          .font(ToolCallsItemView.regular)
          .lineLimit(1)
        }
      case .human:
        BaselineRow(height: M.band, baseline: M.bandBaseline, x: M.bandIconX) {
          Text(ToolCallsLook.human)
            .font(ToolCallsItemView.regular)
            .foregroundStyle(Color(nsColor: S.primaryInk))
        }
      case .modelOutput:
        Image(systemName: ModelOutputLook.sparkleSymbol)
          .resizable()
          .scaledToFit()
          .foregroundStyle(Color(nsColor: S.secondaryInk))
          .frame(width: S.glyphSide, height: S.glyphSide)
          .offset(x: M.bandIconX, y: (M.band - S.glyphSide) / 2)
        BaselineRow(height: M.band, baseline: M.bandBaseline, x: M.bandNameX) {
          Text(ModelOutputLook.title)
            .font(ToolCallsItemView.regular)
            .foregroundStyle(Color(nsColor: S.primaryInk))
            .lineLimit(1)
        }
      case .empty:
        EmptyView()
      }
    }
    .frame(height: M.band)
    .contentShape(Rectangle())
    .onTapGesture(perform: scrollBack)
    .pointerStyle(.link)
    .help(ToolCallsLook.scrollBackHelp)
    .accessibilityAddTraits(.isButton)
  }
}

/// The panel's outline: a rectangle with radius 12 corners, its left edge jutting out as an
/// arrow at `arrowY` (down from the top) when the arrow's base fits between the corners.
struct ToolCallsPanelShape: Shape {
  var arrowY: CGFloat?

  /// The arrow's points, from the frame's top-left, in the order the outline runs up the
  /// left edge: the base's lower end, the tip 23 out, the base's upper end.
  static func arrowPoints(at y: CGFloat) -> [CGPoint] {
    let half = ToolCallsMetrics.arrowBase / 2
    return [CGPoint(x: 0, y: y + half), CGPoint(x: -ToolCallsMetrics.arrowTip, y: y), CGPoint(x: 0, y: y - half)]
  }

  /// Whether the arrow shows: the cell is in view, and the base clears both left corners.
  static func showsArrow(at y: CGFloat?, height: CGFloat) -> Bool {
    guard let y else { return false }
    let half = ToolCallsMetrics.arrowBase / 2
    let radius = StaticTranscriptStyle.panelRadius
    return y - half >= radius && y + half <= height - radius
  }

  func path(in rect: CGRect) -> Path {
    let radius = StaticTranscriptStyle.panelRadius
    let topLeft = CGPoint(x: rect.minX, y: rect.minY)
    let topRight = CGPoint(x: rect.maxX, y: rect.minY)
    let bottomRight = CGPoint(x: rect.maxX, y: rect.maxY)
    let bottomLeft = CGPoint(x: rect.minX, y: rect.maxY)
    var path = Path()
    path.move(to: CGPoint(x: rect.minX + radius, y: rect.minY))
    path.addArc(tangent1End: topRight, tangent2End: bottomRight, radius: radius)
    path.addArc(tangent1End: bottomRight, tangent2End: bottomLeft, radius: radius)
    path.addArc(tangent1End: bottomLeft, tangent2End: topLeft, radius: radius)
    if let arrowY, Self.showsArrow(at: arrowY, height: rect.height) {
      for point in Self.arrowPoints(at: arrowY) {
        path.addLine(to: CGPoint(x: rect.minX + point.x, y: rect.minY + point.y))
      }
    }
    path.addArc(tangent1End: topLeft, tangent2End: topRight, radius: radius)
    path.closeSubpath()
    return path
  }
}

/// Where the panel's frame is: its window, and its top down from the top of the window's
/// content view (the frame `StaticTranscriptController.updateArrow` measures the cell in).
struct ToolCallsPanelPlace: Equatable {
  var window: ObjectIdentifier?
  var top: CGFloat = 0
}

/// Reports where the panel's frame is: as it moves into a window, lays out, or its window
/// resizes, and on each update (the arrow moving redraws the panel).
struct ToolCallsPlaceReader: NSViewRepresentable {
  @Binding var place: ToolCallsPanelPlace
  /// Read only so an arrow that moves updates the reader, which measures again.
  var arrowY: CGFloat?

  final class Reader: NSView {
    var report: (ToolCallsPanelPlace) -> Void = { _ in }
    /// The place the panel holds now, as its last update gave it.
    var bound: ToolCallsPanelPlace?
    /// The place last reported (read by the tests).
    private(set) var reported: ToolCallsPanelPlace?
    /// The arrow and the place the panel last drew with (read by the tests).
    fileprivate(set) var drawn: (arrowY: CGFloat?, place: ToolCallsPanelPlace)?
    private var resizes: NSObjectProtocol?

    /// The frame's place now: its top is the content view's height less its window
    /// coordinates' top, as `updateArrow` measures the cell's middle.
    func measure() {
      var place = ToolCallsPanelPlace()
      if let window, let content = window.contentView {
        place.window = ObjectIdentifier(window)
        place.top = content.bounds.height - convert(bounds, to: nil).maxY
      }
      // Reported again while the panel's copy differs: a report can be lost (020349: Model
      // Output's frame kept an empty place, and so no arrow, though it had measured its own).
      guard place != reported || (bound != nil && place != bound) else { return }
      reported = place
      // Not during SwiftUI's update.
      DispatchQueue.main.async { [report] in report(place) }
    }

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      if let resizes { NotificationCenter.default.removeObserver(resizes) }
      resizes = window.map { window in
        NotificationCenter.default.addObserver(
          forName: NSWindow.didResizeNotification, object: window, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.measure() } }
      }
      measure()
    }

    override func layout() {
      super.layout()
      measure()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
  }

  func makeNSView(context: Context) -> Reader {
    let view = Reader()
    view.report = { place = $0 }
    return view
  }

  func updateNSView(_ view: Reader, context: Context) {
    view.report = { place = $0 }
    view.bound = place
    view.drawn = (arrowY, place)
    view.measure()
  }
}

/// Model Output's text in the panel's frame (094509): a read-only, selectable text view in the
/// transcript's body font, the thinking in the secondary color. It stays at the end as the output grows, unless
/// scrolled up, and shows from its end when Model Output is picked.
struct ToolCallsText: NSViewRepresentable {
  /// The plain string of `styled`, which tells a change.
  let text: String
  let styled: NSAttributedString

  func makeNSView(context: Context) -> NSScrollView {
    let scroll = NSTextView.scrollableTextView()
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    // The frame's panelFill shows through.
    scroll.drawsBackground = false
    if let view = scroll.documentView as? NSTextView {
      view.drawsBackground = false
      view.isEditable = false
      view.isSelectable = true
      view.isRichText = false
      view.font = StaticTranscriptStyle.body
      view.textColor = .labelColor
      // The text starts at the parts' inset (less the line's own padding).
      view.textContainerInset = NSSize(
        width: ToolCallsMetrics.inset - (view.textContainer?.lineFragmentPadding ?? 0), height: 0)
      view.setAccessibilityIdentifier(ToolCallsText.identifier)
    }
    return scroll
  }

  func updateNSView(_ scroll: NSScrollView, context: Context) {
    guard let view = scroll.documentView as? NSTextView, view.string != text else { return }
    let visible = scroll.contentView.bounds
    let atEnd = view.string.isEmpty || visible.maxY >= view.frame.height - 1
    view.textStorage?.setAttributedString(styled)
    if atEnd { view.scrollToEndOfDocument(nil) }
  }

  /// The text view's accessibility identifier, for the tests.
  static let identifier = "toolCallsText"
}
