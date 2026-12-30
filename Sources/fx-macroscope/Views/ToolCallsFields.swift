import AppKit
import MacsShared
import MacsSharedCore
import MicroProtocol
import SwiftUI

/// What the Details panel shows under its band (item 020349, package F2; arch's
/// `2026-12-23-020349-transcript-mockup-values-design.md`, "Package F2"): labelled parts, in
/// order. Built from the call or the message (`ToolCallsParts`), placed by `ToolCallsLayout`,
/// drawn by `ToolCallsContentView`.
enum ToolCallsPart: Equatable {
  /// A label, then its value in `primaryInk`: prose, which wraps at the content width.
  case value(label: String, lines: [String])
  /// A label, then "None" in `secondaryInk`: a stream that had nothing (`svg:572-575`).
  case none(label: String)
  /// A label, then a field that never wraps: its own lines, at their own height.
  case field(label: String, lines: [String])
  /// A label, then a stream's field: it fits its lines, and grows until the panel is full,
  /// never under three lines (`svg:439`).
  case stream(label: String, lines: [String])
  /// How the call ended: the word (`Succeeded`), the cell's mark after it, then the exit code.
  case result(word: String, mark: TranscriptGlyph?, exitCode: Int?)
  /// A run-shell's commands, one card each (`Command 1 of 2`), each holding its own parts.
  case cards([[ToolCallsPart]])
}

/// The panel's places and type (`svg:336-402`, `svg:485-580`, `svg:644-671`, `svg:791-826`):
/// down from the band's bottom and in from the panel's left edge.
enum ToolCallsMetrics {
  /// The content's inset, left and right (`svg:336`).
  static let inset: CGFloat = 20
  /// The first label's baseline below the band (`svg:341`).
  static let firstLabel: CGFloat = 30
  /// A label's baseline to its value's first baseline (`svg:349-350`).
  static let labelToValue: CGFloat = 20
  /// A label's baseline to its field's top (`svg:343`).
  static let labelToField: CGFloat = 10
  /// A value's last baseline, or a field's bottom, to the next label's baseline (`svg:349`).
  static let toNextLabel: CGFloat = 32
  /// The result's word to its exit code (`svg:400-402`).
  static let resultToExitCode: CGFloat = 22
  /// The result's word to its mark, and the mark's top above the baseline (`svg:401`).
  static let markGap: CGFloat = 8
  static let markRise: CGFloat = 11
  /// The last baseline to the content's foot (`svg:402`).
  static let bottom: CGFloat = 28
  /// A field: its text's x, its first baseline below its top, its height around its lines
  /// (`svg:343-358`).
  static let fieldTextX: CGFloat = 10
  static let fieldFirstBaseline: CGFloat = 19
  static let fieldPadding: CGFloat = 16
  /// A stream's field is never shorter than this many lines (`svg:439`).
  static let streamMinLines = 3
  /// A card: in from the panel's sides, below the band and apart (`svg:497-499`).
  static let cardInset: CGFloat = 16
  static let cardGap: CGFloat = 16
  /// A card's head band, its words' x and baseline, and "of M" after "Command N" (`svg:500-501`).
  static let cardHead: CGFloat = 32
  static let cardTextX: CGFloat = 12
  static let cardHeadBaseline: CGFloat = 21
  static let cardOfGap: CGFloat = 6
  /// Inside a card: the first label below the head, the foot below the last baseline (`svg:503`).
  static let cardFirstLabel: CGFloat = 30
  static let cardBottom: CGFloat = 20
  /// After the cards, the call's own parts start as under the band.
  static let afterCards: CGFloat = 30
  /// The scrollers' thickness, and their places in a field (`svg:347`, `svg:396`).
  static let scroller: CGFloat = 3
  static let horizontalScrollerX: CGFloat = 8
  static let horizontalScrollerRise: CGFloat = 6
  static let verticalScrollerInset: CGFloat = 7
  static let verticalScrollerTop: CGFloat = 6
  /// A selected line's top above its baseline (`svg:368-369`).
  static let selectionRise: CGFloat = 13

  // The panel's frame, band and arrow (package F1, `svg:332-338`), from the frame's top-left.
  /// The frame stands 12 in from the column on every side.
  /// Its corners are `StaticTranscriptStyle.panelRadius`.
  static let frameInset: CGFloat = 12
  /// The band across the frame's top, in `clickedFill`.
  static let band: CGFloat = 44
  /// The band's icon at x 20, centred; the name at x 42, its baseline 27 down; the count 8
  /// after it.
  static let bandIconX: CGFloat = 20
  static let bandNameX: CGFloat = 42
  static let bandBaseline: CGFloat = 27
  static let bandCountGap: CGFloat = 8
  // The outline round the frame and the arrow is `StaticTranscriptStyle.clickedStroke`, in `accent`.
  /// The arrow: its base 16 tall on the frame's left edge, its tip 23 out.
  static let arrowBase: CGFloat = 16
  static let arrowTip: CGFloat = 23
  /// The panel's own scroller: its left edge 6 in from the right, 6 from the band and the
  /// bottom (`svg:585`).
  static let panelScrollerInset: CGFloat = 6

  static let line = StaticTranscriptStyle.lineSpacing
  // Main actor: the transcript style's type is.
  @MainActor static let font = StaticTranscriptStyle.body
  @MainActor static let boldFont = StaticTranscriptStyle.bodyBold
  /// The type's ascender: a SwiftUI text's first baseline below its top.
  @MainActor static var ascender: CGFloat { font.ascender }

  /// A field's height for `lines` lines: 16 + 18 a line.
  static func fieldHeight(lines: Int) -> CGFloat {
    fieldPadding + line * CGFloat(max(lines, 1))
  }

  /// The tallest field of whole lines that fits in `room`, never under `minLines`.
  static func wholeLines(_ room: CGFloat, minLines: Int) -> CGFloat {
    let lines = Int(((room - fieldPadding) / line).rounded(.down))
    return fieldHeight(lines: max(lines, minLines))
  }

  /// `text`'s width in the bold label type.
  @MainActor static func boldWidth(_ text: String) -> CGFloat {
    (text as NSString).size(withAttributes: [.font: boldFont]).width
  }

  /// `text` broken into the lines it takes at `width` in the body type: prose wraps, a hard
  /// line break always breaks.
  @MainActor static func wrap(_ text: String, width: CGFloat) -> [String] {
    text.components(separatedBy: "\n").flatMap { paragraph -> [String] in
      guard !paragraph.isEmpty, width > 0 else { return [paragraph] }
      let string = NSAttributedString(string: paragraph, attributes: [.font: font])
      let setter = CTFramesetterCreateWithAttributedString(string)
      let path = CGPath(rect: CGRect(x: 0, y: 0, width: width, height: 100_000), transform: nil)
      let frame = CTFramesetterCreateFrame(setter, CFRange(location: 0, length: 0), path, nil)
      let lines = (CTFrameGetLines(frame) as? [CTLine]) ?? []
      let ns = paragraph as NSString
      let broken = lines.map { line -> String in
        let range = CTLineGetStringRange(line)
        return ns.substring(with: NSRange(location: range.location, length: range.length))
          .trimmingCharacters(in: .whitespaces)
      }
      return broken.isEmpty ? [paragraph] : broken
    }
  }
}

/// A tool's output, read for its streams (item 020349, F2): MICA's run-shell and script
/// tools send `cwd: …`, `exit code: N`, then `--- stdout ---` and `--- stderr ---` sections; an
/// older or plainer result is its text, perhaps ending `exit code: N`.
struct ToolCallsOutput: Equatable {
  /// One stream: its label and its lines.
  struct Stream: Equatable {
    var label: String
    var lines: [String]
  }

  var cwd: String?
  var exitCode: Int?
  var streams: [Stream]

  static let standardOutput = "Standard output"
  static let standardError = "Standard error"
  static let output = "Output"

  init(cwd: String? = nil, exitCode: Int? = nil, streams: [Stream]) {
    self.cwd = cwd
    self.exitCode = exitCode
    self.streams = streams
  }

  /// Reads `text`. With section markers, stdout and stderr are both there (an absent one
  /// empty, so it says None), and any other section by its own name; with none, the text is
  /// one stream, `Output`.
  init(_ text: String) {
    var lines = text.components(separatedBy: "\n")
    while lines.last?.isEmpty == true { lines.removeLast() }
    let marked = lines.contains { Self.section(of: $0) != nil }
    var cwd: String?
    var exitCode: Int?
    if marked {
      var streams: [Stream] = []
      var current: Int?
      for line in lines {
        if let name = Self.section(of: line) {
          let label = Self.label(ofSection: name)
          if let index = streams.firstIndex(where: { $0.label == label }) {
            current = index
          } else {
            streams.append(Stream(label: label, lines: []))
            current = streams.count - 1
          }
        } else if let current {
          streams[current].lines.append(line)
        } else if let value = Self.value(of: line, key: "cwd") {
          cwd = value
        } else if let value = Self.value(of: line, key: "exit code") {
          exitCode = Int(value)
        }
      }
      if !streams.contains(where: { $0.label == Self.standardOutput }) {
        streams.insert(Stream(label: Self.standardOutput, lines: []), at: 0)
      }
      if !streams.contains(where: { $0.label == Self.standardError }) {
        let after = streams.firstIndex { $0.label == Self.standardOutput }.map { $0 + 1 } ?? 0
        streams.insert(Stream(label: Self.standardError, lines: []), at: after)
      }
      self.init(cwd: cwd, exitCode: exitCode, streams: streams.map(Self.trimmed))
    } else {
      if let first = lines.first, let value = Self.value(of: first, key: "cwd") {
        cwd = value
        lines.removeFirst()
      }
      if let last = lines.last, let value = Self.value(of: last, key: "exit code"), let code = Int(value) {
        exitCode = code
        lines.removeLast()
      }
      self.init(
        cwd: cwd, exitCode: exitCode, streams: [Self.trimmed(Stream(label: Self.output, lines: lines))])
    }
  }

  /// `--- stdout ---` gives `stdout`; nil for any other line.
  private static func section(of line: String) -> String? {
    guard line.hasPrefix("--- "), line.hasSuffix(" ---"), line.count > 8 else { return nil }
    let name = line.dropFirst(4).dropLast(4)
    return name.contains(" ---") ? nil : String(name)
  }

  private static func label(ofSection name: String) -> String {
    switch name {
    case "stdout": standardOutput
    case "stderr": standardError
    default: name.prefix(1).uppercased() + name.dropFirst()
    }
  }

  /// `cwd: $/` read for the key `cwd` gives `$/`.
  private static func value(of line: String, key: String) -> String? {
    let prefix = key + ": "
    guard line.hasPrefix(prefix) else { return nil }
    return String(line.dropFirst(prefix.count))
  }

  /// A stream without its blank first and last lines: all blank is empty.
  private static func trimmed(_ stream: Stream) -> Stream {
    var lines = stream.lines
    while lines.first?.trimmingCharacters(in: .whitespaces).isEmpty == true { lines.removeFirst() }
    while lines.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { lines.removeLast() }
    return Stream(label: stream.label, lines: lines)
  }
}

/// The panel's parts for a call or the human's message (item 020349, F2). A part with no data is
/// left out, never a placeholder (the design's 131413 list: From, Model, Instructions, a
/// command's own streams).
enum ToolCallsParts {
  static let commandLabel = "Command"
  static let whereItRanLabel = "Where it ran"
  static let messageLabel = "Message"
  static let sentLabel = "Sent"
  static let placeLabel = "Where you were"
  static let folderLabel = "Working folder"
  static let viewerLabel = "Open in the viewer"
  static let agentLabel = "Agent"
  static let cutLabel = "Left out"

  /// A call's parts: its command (a card each when several), or its other arguments; where
  /// it ran and who approved it; its streams; how it ended.
  /// - `decision`: the approval's row for the call (`decision(for:in:)`), its label and time.
  static func call(
    _ call: CallDetail, sandboxed: Bool?, decision: (label: String, at: Date?)? = nil,
    timeZone: TimeZone = .current
  ) -> [ToolCallsPart] {
    var parts: [ToolCallsPart] = []
    let isShell = ToolFormat.normalized(call.name) == "run-shell"
    let commands = isShell ? ToolCallsLook.commands(in: call.args, arguments: call.arguments) : []
    if commands.count > 1 {
      parts.append(.cards(commands.map { [.field(label: commandLabel, lines: [$0])] }))
    } else if let command = commands.first {
      parts.append(.field(label: commandLabel, lines: [command]))
    } else if !isShell {
      parts += arguments(of: call)
    }
    let output = ToolCallsOutput(call.output)
    let ran = whereItRan(sandboxed: sandboxed, cwd: output.cwd, decision: decision, timeZone: timeZone)
    if !ran.isEmpty { parts.append(.value(label: whereItRanLabel, lines: ran)) }
    let denied = decision.map { $0.label.hasPrefix("Denied") } ?? false
    if !denied, !(call.output.isEmpty && call.running) {
      for stream in output.streams {
        parts.append(
          stream.lines.isEmpty ? .none(label: stream.label) : .stream(label: stream.label, lines: stream.lines))
      }
    }
    if let note = call.cutNote { parts.append(.value(label: cutLabel, lines: [note])) }
    if let result = result(of: call, exitCode: output.exitCode, denied: denied) { parts.append(result) }
    return parts
  }

  /// A call that isn't a run-shell: each argument under its own name, in a field (a value
  /// is never wrapped); with no arguments sent, its display arguments.
  static func arguments(of call: CallDetail) -> [ToolCallsPart] {
    guard let arguments = call.arguments else {
      let lines = call.args.components(separatedBy: "\n")
      return call.args.isEmpty ? [] : [.field(label: "Arguments", lines: lines)]
    }
    return arguments.keys.sorted().map { key in
      let shown = Self.text(of: arguments[key]!)
      return .field(label: label(ofKey: key), lines: shown.components(separatedBy: "\n"))
    }
  }

  /// An argument's value: a string whole, anything else as compact JSON.
  static func text(of value: MicaJSONValue) -> String {
    switch value {
    case .null: "null"
    case .bool(let flag): flag ? "true" : "false"
    case .number(let number):
      number.rounded() == number && abs(number) < 1e15 ? String(Int64(number)) : String(number)
    case .string(let string): string
    case .array(let items): "[" + items.map(json).joined(separator: ",") + "]"
    case .object(let fields):
      "{" + fields.keys.sorted().map { json(.string($0)) + ":" + json(fields[$0]!) }.joined(separator: ",") + "}"
    }
  }

  /// A value as JSON: a string quoted.
  private static func json(_ value: MicaJSONValue) -> String {
    guard case .string(let string) = value else { return text(of: value) }
    let data = try? JSONEncoder().encode(string)
    return data.flatMap { String(data: $0, encoding: .utf8) } ?? "\"\(string)\""
  }

  /// `read_pass_host` gives `Read pass host`.
  static func label(ofKey key: String) -> String {
    let words = key.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ")
    return words.prefix(1).uppercased() + words.dropFirst()
  }

  /// "In the sandbox, in $/", then "Approved by the human at 23:12:05" when approved: empty when
  /// nothing is known (`svg:800-802`).
  static func whereItRan(
    sandboxed: Bool?, cwd: String?, decision: (label: String, at: Date?)?, timeZone: TimeZone
  ) -> [String] {
    var first = [sandboxed.map { $0 ? "in the sandbox" : "outside the sandbox" }, cwd.map { "in \($0)" }]
      .compactMap { $0 }.joined(separator: ", ")
    first = first.prefix(1).uppercased() + first.dropFirst()
    var lines = first.isEmpty ? [] : [first]
    if let decision {
      let verb: String? =
        decision.label.hasPrefix("Denied") ? "Denied" : decision.label.hasPrefix("Approved") ? "Approved" : nil
      if let verb {
        lines.append(decision.at.map { "\(verb) by the human at \(clock($0, timeZone: timeZone))" } ?? "\(verb) by the human")
      }
    }
    return lines
  }

  /// How the call ended: Succeeded or Failed with the cell's mark and the exit code, Denied
  /// with its mark, Running; nil when its result never came.
  static func result(of call: CallDetail, exitCode: Int?, denied: Bool) -> ToolCallsPart? {
    if denied { return .result(word: "Denied", mark: .markDenied, exitCode: nil) }
    if call.running { return .result(word: "Running", mark: nil, exitCode: nil) }
    switch call.ok {
    case true?: return .result(word: "Succeeded", mark: .markOK, exitCode: exitCode)
    case false?: return .result(word: "Failed", mark: .markFailed, exitCode: exitCode)
    case nil: return nil
    }
  }

  /// The approval's row for the call: the first decision after its tool row, before the
  /// next call or message.
  @MainActor static func decision(forEntry id: Int, in transcript: MicaTranscript) -> (label: String, at: Date?)? {
    let entries = transcript.entries
    guard let index = entries.firstIndex(where: { $0.id == id }) else { return nil }
    for entry in entries[(index + 1)...] {
      switch entry.content {
      case .decision(let label): return (label, entry.at)
      case .tool, .submission: return nil
      default: continue
      }
    }
    return nil
  }

  /// The human's message: his words, when he sent it, where he was, the agent's working folder,
  /// the file open in the viewer and the agent (`svg:644-671`).
  /// - `agent`: the agent's address; `role`: its role, left out when nil.
  /// - `folder`: the working folder's words (`workingFolder`), left out when nil.
  @MainActor static func message(
    _ entry: MicaTranscript.Entry, in transcript: MicaTranscript, agent: String, role: String?,
    folder: String? = nil, timeZone: TimeZone = .current
  ) -> [ToolCallsPart] {
    guard case .submission(let words) = entry.content else { return [] }
    var parts: [ToolCallsPart] = [.value(label: messageLabel, lines: [words])]
    if let at = entry.at { parts.append(.value(label: sentLabel, lines: [sent(at, timeZone: timeZone)])) }
    var place: String?
    var viewer: String?
    let entries = transcript.entries
    if let index = entries.firstIndex(where: { $0.id == entry.id }) {
      for other in entries[(index + 1)...] {
        if case .editorContext(let chip) = other.content {
          viewer = viewer ?? chip
        } else if case .notice(let text, _, _) = other.content {
          if place == nil, let words = placeWords(text) { place = words }
        } else {
          break
        }
      }
    }
    if let place { parts.append(.value(label: placeLabel, lines: [place])) }
    if let folder { parts.append(.value(label: folderLabel, lines: [folder])) }
    if let viewer { parts.append(.value(label: viewerLabel, lines: [viewer])) }
    if !agent.isEmpty {
      parts.append(.value(label: agentLabel, lines: [[agent, role].compactMap { $0 }.joined(separator: ", ")]))
    }
    return parts
  }

  /// The agent's working folder as the message shows it (`svg:664-665`): its microspace's
  /// folder, then the subdirectory it works in, and "(the agent's home)" when that is its home
  /// (`fx-agents-arch (the agent's home)`). `workdir` and `home` are in `Workdir`'s form; nil
  /// is the root.
  static func workingFolder(microspace: String, workdir: String?, home: String?) -> String {
    let here = WorkdirTree.key(workdir)
    let folder = here.map { microspace + "/" + $0 } ?? microspace
    return WorkdirTree.key(home) == here ? folder + " (the agent's home)" : folder
  }

  /// `[place: time zone Australia/Sydney; from the iPhone at 22:30+11:00]` gives "Time
  /// zone Australia/Sydney, shared from the iPhone at 22:30"; nil for any other notice.
  static func placeWords(_ notice: String) -> String? {
    let prefix = TurnContext.placeNotePrefix
    guard notice.hasPrefix(prefix), notice.hasSuffix("]") else { return nil }
    var words = String(notice.dropFirst(prefix.count).dropLast())
    words = words.replacingOccurrences(of: "; from ", with: ", shared from ")
    words = words.replacingOccurrences(
      of: #"(\d{1,2}:\d{2}(?::\d{2})?)[+-]\d{2}:?\d{2}"#, with: "$1", options: .regularExpression)
    return words.prefix(1).uppercased() + words.dropFirst()
  }

  /// "Tuesday 22 December 2026, 22:36:40+11:00" (`svg:656`).
  static func sent(_ date: Date, timeZone: TimeZone) -> String {
    format(date, "EEEE d MMMM yyyy, HH:mm:ssxxx", timeZone: timeZone)
  }

  /// "23:12:05" (`svg:802`).
  static func clock(_ date: Date, timeZone: TimeZone) -> String {
    format(date, "HH:mm:ss", timeZone: timeZone)
  }

  private static func format(_ date: Date, _ pattern: String, timeZone: TimeZone) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = timeZone
    formatter.dateFormat = pattern
    return formatter.string(from: date)
  }
}

/// A field of the panel (item 020349, F2; `svg:342-396`): a command or a stream, in its own
/// scroll view. Nothing wraps: it clips, with the mockup's thin scrollers. Its text is
/// selectable, whole lines 18 tall from edge to edge in `selection`.
struct ToolCallsField: NSViewRepresentable {
  let lines: [String]
  /// The panel follows the latest call: a new text shows from its end, not its top (macs-2).
  var follow = false

  func makeNSView(context: Context) -> ToolCallsFieldView { ToolCallsFieldView() }

  func updateNSView(_ view: ToolCallsFieldView, context: Context) {
    view.show(lines.joined(separator: "\n"), follow: follow)
  }
}

final class ToolCallsFieldView: NSScrollView {
  private typealias M = ToolCallsMetrics
  let textView = NSTextView(frame: .zero)
  private var shown: String?

  override init(frame: NSRect) {
    super.init(frame: frame)
    drawsBackground = false
    borderType = .noBorder
    // The box (fill and outline) is drawn behind it, by `ToolCallsItemView.fieldBox`; the
    // layer only rounds the clip, so a selection stays inside the corners.
    wantsLayer = true
    layer?.cornerRadius = StaticTranscriptStyle.fieldRadius
    layer?.masksToBounds = true
    scrollerStyle = .overlay
    horizontalScroller = ToolCallsScroller()
    verticalScroller = ToolCallsScroller()
    hasHorizontalScroller = true
    hasVerticalScroller = true
    autohidesScrollers = true
    contentView.drawsBackground = false

    textView.isEditable = false
    textView.isSelectable = true
    textView.isRichText = false
    textView.drawsBackground = false
    textView.insertionPointColor = .clear
    textView.selectedTextAttributes = [.backgroundColor: StaticTranscriptStyle.selection]
    // A whole line's selection runs from 1 in (the line fragment's start, padding included)
    // to the field's edge; the text starts 10 in, its first line's top 6 down.
    textView.textContainerInset = NSSize(width: 1, height: M.fieldFirstBaseline - M.selectionRise)
    textView.textContainer?.lineFragmentPadding = M.fieldTextX - 1
    textView.textContainer?.widthTracksTextView = false
    textView.textContainer?.containerSize = NSSize(
      width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    textView.isHorizontallyResizable = true
    textView.isVerticallyResizable = true
    textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    textView.autoresizingMask = []
    textView.setAccessibilityIdentifier(Self.identifier)
    documentView = textView
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  /// The text's attributes: 18 a line, the baseline 13 below each line's top, a tab 16 wide
  /// (`svg:371`: a tabbed line starts at x 26).
  static var attributes: [NSAttributedString.Key: Any] {
    let style = NSMutableParagraphStyle()
    style.minimumLineHeight = M.line
    style.maximumLineHeight = M.line
    style.tabStops = []
    style.defaultTabInterval = 16
    style.lineBreakMode = .byClipping
    let descent = -M.font.descender
    return [
      .font: M.font, .foregroundColor: StaticTranscriptStyle.primaryInk, .paragraphStyle: style,
      .baselineOffset: M.line - descent - M.selectionRise,
    ]
  }

  /// The text view's accessibility identifier, for the tests.
  static let identifier = "toolCallsField"

  /// Shows `text`. A stream that grew stays at its end if it was there; a new text shows from
  /// its top, or from its end when the panel follows the latest call (macs-2).
  func show(_ text: String, follow: Bool = false) {
    guard text != shown else { return }
    let grew = shown.map { !$0.isEmpty && text.hasPrefix($0) } ?? false
    let atEnd = contentView.bounds.maxY >= textView.frame.height - 1
    shown = text
    textView.textStorage?.setAttributedString(NSAttributedString(string: text, attributes: Self.attributes))
    textView.sizeToFit()
    // Down to the last line, never across to its end: a long command line still opens at its
    // start (020349's test review, finding 1).
    if grew ? atEnd : follow {
      if !grew { putCursorOnLastLine() }
      showLastLine(x: grew ? contentView.bounds.minX : 0)
    } else if !grew {
      pendingEndX = nil
      // The cursor to the top too, or one left on a followed call's last line pulls it down.
      textView.setSelectedRange(NSRange(location: 0, length: 0))
      textView.scroll(.zero)
    }
  }

  /// The x to show the last line at until the field has settled in its window; nil when
  /// nothing waits.
  private var pendingEndX: CGFloat?
  /// Set while scrolling to the end, so a tile inside the scroll can't come back here.
  private var scrollingToEnd = false

  /// The cursor (hidden) to the last line's start. A text view keeps its cursor in view after
  /// its text changes, so a cursor left at the top scrolled a field that follows back up
  /// (020349, OutsideToolCallsPaneTests:132); at the last line's start it keeps the end in view
  /// and each line's start (finding 1).
  private func putCursorOnLastLine() {
    let text = textView.string as NSString
    let last = text.lineRange(for: NSRange(location: text.length, length: 0)).location
    textView.setSelectedRange(NSRange(location: last, length: 0))
  }

  /// Shows the text's last line, at `x`, now and again until the field has settled: on each
  /// tile, on joining a window, and once after the current update has run its course, when it
  /// is in a window with a height. SwiftUI and the text view may still move it in the same
  /// pass, and a field not laid out yet has no height to measure the end by.
  private func showLastLine(x: CGFloat) {
    pendingEndX = x
    scrollToEnd(x: x)
    settleSoon()
  }

  private func scrollToEnd(x: CGFloat) {
    scrollingToEnd = true
    defer { scrollingToEnd = false }
    contentView.scroll(to: NSPoint(x: x, y: Self.endY(of: self)))
    reflectScrolledClipView(contentView)
  }

  private func settleSoon() {
    DispatchQueue.main.async { [weak self] in
      guard let self, let x = self.pendingEndX, self.window != nil, self.contentView.bounds.height > 0 else { return }
      self.pendingEndX = nil
      self.scrollToEnd(x: x)
    }
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if let x = pendingEndX, window != nil { showLastLine(x: x) }
  }

  /// His own scroll wins over an end still waiting to be shown.
  override func scrollWheel(with event: NSEvent) {
    pendingEndX = nil
    super.scrollWheel(with: event)
  }

  /// The top of the view that shows the text's last line (the text view is flipped).
  static func endY(of field: ToolCallsFieldView) -> CGFloat {
    max(0, field.textView.frame.height - field.contentView.bounds.height)
  }

  /// The scrollers where the mockup draws them: the horizontal one 8 in and 6 above the
  /// bottom, the vertical one 7 in from the right and from 6 below the top; the text under
  /// the whole field. An end still waiting to be shown is shown now the field has its size.
  override func tile() {
    defer { if let x = pendingEndX, !scrollingToEnd { scrollToEnd(x: x); settleSoon() } }
    super.tile()
    contentView.frame = bounds
    let flip = isFlipped
    if let bar = horizontalScroller {
      let y = flip ? bounds.height - M.horizontalScrollerRise - M.scroller : M.horizontalScrollerRise
      bar.frame = CGRect(
        x: M.horizontalScrollerX, y: y, width: max(bounds.width - 2 * M.horizontalScrollerX, 0), height: M.scroller)
    }
    if let bar = verticalScroller {
      bar.frame = CGRect(
        x: bounds.width - M.verticalScrollerInset - M.scroller, y: M.verticalScrollerTop, width: M.scroller,
        height: max(bounds.height - 2 * M.verticalScrollerTop, 0))
    }
  }
}

/// The mockup's scroller (`svg:18`): a 3-point bar in `scroller`, rounded, with no track.
final class ToolCallsScroller: NSScroller {
  override class var isCompatibleWithOverlayScrollers: Bool { true }

  override class func scrollerWidth(for controlSize: NSControl.ControlSize, scrollerStyle: NSScroller.Style) -> CGFloat {
    ToolCallsMetrics.scroller
  }

  override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {}

  override func draw(_ dirtyRect: NSRect) { drawKnob() }

  override func drawKnob() {
    let knob = rect(for: .knob)
    guard knob.width > 0, knob.height > 0 else { return }
    let side = ToolCallsMetrics.scroller
    let bar =
      bounds.width >= bounds.height
      ? CGRect(x: knob.minX, y: bounds.midY - side / 2, width: knob.width, height: side)
      : CGRect(x: bounds.midX - side / 2, y: knob.minY, width: side, height: knob.height)
    StaticTranscriptStyle.scroller.setFill()
    NSBezierPath(roundedRect: bar, xRadius: side / 2, yRadius: side / 2).fill()
  }
}
