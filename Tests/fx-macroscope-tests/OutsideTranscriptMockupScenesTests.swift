import AppKit
import MacsSharedCore
import MacsSharedSwiftUI
import MacsTestSupport
import MicroProtocol
import SwiftUI
import Testing

@testable import fx_macroscope
import MacsModel
@testable import MacsTerminal

/// The transcript as it really draws, in the five scenes of arch's locked mockup
/// (`fx-agents-arch/docs/designs/mockups/2026-12-22-113518-transcript-mockup.svg`), for item
/// 020349: the human's gap list is checked against these pictures, not the code, and each fix is
/// shown by drawing the same scenes again.
///
/// - **The views are the app's own:** the agent's pane (`AgentPaneBody`, so the transcript, its
///   approval area and the composer) on the left, the Details panel (`ToolCallsSlotView`) on the
///   right, at the mockup's widths (640 and 520 points), dark appearance.
/// - **A click is the transcript's own:** a mouse-down event at the entry, through the scroll
///   view's `onMouseDown`, as a real click goes.
/// - **The cursor can't show in a picture,** so each scene writes what the transcript's pointer
///   code sets over each entry (`StaticLinkPointer.setCursor`) to a text file beside it.
/// - **The pictures** go to `tmp/transcript-mockup-scenes/section-N.png` (2x, set beside the
///   mockup's crop at the same scale) and `section-N@1x.png`, with `section-N-cursors.txt`.
/// - **The probes** (`Fixtures/transcripts/mockup-probes-<package>.json`, one file per package of
///   the 020349 design, so no two packages edit one file) are checked against each section's
///   drawing: colours, frames and cursors; see `Probes`.
///
/// Outside: it needs a real window.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideTranscriptMockupScenesTests {
  static let directory = OutsideTranscriptSnapshotTests.repo
    .appendingPathComponent("tmp/transcript-mockup-scenes")
  /// The mockup's window, less its 36-point title bar (the window's own, not the app's).
  static let transcriptWidth: CGFloat = 640
  static let panelWidth: CGFloat = 520
  static let height: CGFloat = 884
  /// Scenes 1 to 4 are taller by the two rows the app draws below the human's message and the
  /// mockup leaves out: the replay's "attached" line and the working line under the running
  /// call. With them the list fits, so it starts at the top as the mockup's does, and every
  /// probe (none below y 652) lands where the mockup puts it.
  static let conversationHeight: CGFloat = height + 64
  /// Scene 5's window is shorter in the mockup.
  static let approvalsHeight: CGFloat = 682

  /// Which entry a scene clicks: the first whose text has `marker`.
  enum Click {
    case none
    case call(containing: String)
    case human
  }

  /// One scene: the agent's pane in a window, maybe with the Details panel beside it.
  @MainActor
  final class Scene {
    let pane: ProtocolPane
    let window: QuietWindow
    let content: NSView

    init(fixture: String, panel: Bool, height: CGFloat) throws {
      _ = NSApplication.shared
      NSApp.setActivationPolicy(.accessory)
      pane = ProtocolPane(activityInterval: 3600) {
        NSHostingView(
          rootView: AgentPaneBody(pane: $0)
            // Drawn as in the window in front, so the colours are those the human sees.
            .environment(\.controlActiveState, .key))
      }
      pane.agentChannel = { OutsideTranscriptSnapshotTests.SilentChannel() }
      pane.start(LaunchCommand(executable: "/usr/bin/true", arguments: [], environment: [:]))
      let text = try String(
        contentsOf: OutsideTranscriptSnapshotTests.fixtures.appendingPathComponent(fixture + ".jsonl"),
        encoding: .utf8)
      // The mockup's evening, not today: what comes after the replay (its "attached" line, the
      // live calls) is stamped by the transcript's clock, and today's date would add a date
      // line the mockup hasn't got, pushing the first cell off the top.
      let stamps = text.matches(of: /"at": "([^"]+)"/).compactMap {
        ISO8601DateFormatter().date(from: String($0.output.1))
      }
      let evening = try #require(stamps.max(), "\(fixture) has times").addingTimeInterval(1)
      pane.transcript.now = { evening }
      for line in text.split(separator: "\n") {
        let message = try #require(MicaMessage(line: String(line)), "a fixture line: \(line)")
        pane.receive(.output(.message(message)))
      }
      let width = OutsideTranscriptMockupScenesTests.transcriptWidth
      let full = width + (panel ? OutsideTranscriptMockupScenesTests.panelWidth : 0)
      content = NSView(frame: NSRect(x: 0, y: 0, width: full, height: height))
      let left = pane.view
      left.frame = NSRect(x: 0, y: 0, width: width, height: height)
      left.autoresizingMask = [.height]
      content.addSubview(left)
      // As the app does for every wired pane, panel shown or not (`AppModel.wireShells`,
      // `showToolCalls(of:entry:)`): a click picks the entry for the panel. The transcript
      // offers the pointing hand only while this is set, so scene 1 needs it too.
      let picked = pane.toolCallsPick
      pane.showCallDetails = { picked.entry = $0 }
      if panel {
        let host = NSHostingView(
          // Who the mockup's agent is (`svg:684-691`): the app reads these from the session.
          rootView: ToolCallsSlotView(
            pane: pane, agent: "transcript-mockup",
            who: ToolCallsWho(
              address: "arch/transcript-mockup", role: "designer", folder: "fx-agents-arch (the agent's home)"),
            hide: {})
            .environment(\.controlActiveState, .key))
        host.frame = NSRect(
          x: width, y: 0, width: OutsideTranscriptMockupScenesTests.panelWidth, height: height)
        host.autoresizingMask = [.height, .minXMargin]
        content.addSubview(host)
      }
      window = QuietWindow(
        contentRect: content.frame, styleMask: [.titled, .closable, .resizable],
        backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      window.title = "transcript-mockup"
      // The human runs dark, and the mockup is dark.
      window.appearance = NSAppearance(named: .darkAqua)
      window.contentView = content
      window.orderFront(nil)
    }

    func close() { window.close() }

    var transcript: MicaTranscript { pane.transcript }

    /// The transcript's controller, inside the pane's view.
    var controller: StaticTranscriptController? {
      func find(_ view: NSView) -> StaticTranscriptController? {
        if let container = view as? TranscriptContainerView { return container.rows }
        return view.subviews.lazy.compactMap(find).first
      }
      return find(content)
    }

    /// The rows the transcript has, in order, as `TranscriptRowID`s.
    var rowIDs: [TranscriptRowID] {
      TranscriptRowID.rows(
        entries: transcript.entries.map(\.id), streaming: transcript.streamingText != nil,
        working: transcript.isWorking)
    }

    /// The id of the entry a scene clicks.
    func entry(for click: Click) -> Int? {
      switch click {
      case .none: return nil
      case .human:
        return transcript.entries.last { if case .submission = $0.content { true } else { false } }?.id
      case .call(let marker):
        return transcript.entries.first { entry in
          guard case .tool(_, let args, _, _, _) = entry.content else { return false }
          return args.contains(marker)
        }?.id
      }
    }

    /// The row view of entry `id`.
    func row(ofEntry id: Int) -> NSView? {
      guard let controller, let index = rowIDs.firstIndex(of: .entry(id)) else { return nil }
      let rows = controller.rowsInOrder
      return rows.indices.contains(index) ? rows[index] : nil
    }

    /// A click on entry `id`, near its left edge (on the tool's name for a call), as a real
    /// mouse-down goes: through the scroll view.
    func click(entry id: Int) throws {
      let controller = try #require(controller)
      let row = try #require(row(ofEntry: id), "entry \(id) has a row")
      let point = CGPoint(x: row.frame.minX + 40, y: row.frame.midY)
      let inWindow = controller.document.convert(point, to: nil)
      let event = try #require(
        NSEvent.mouseEvent(
          with: .leftMouseDown, location: inWindow, modifierFlags: [], timestamp: 0,
          windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
          pressure: 1))
      _ = controller.scrollView.onMouseDown?(event)
    }

    /// Waits a little, laying the window out and drawing it.
    func settle(_ milliseconds: Int = 900) async throws {
      let deadline = ContinuousClock.now + .milliseconds(milliseconds)
      while ContinuousClock.now < deadline {
        window.layoutIfNeeded()
        window.displayIfNeeded()
        try await Task.sleep(for: .milliseconds(50))
      }
    }
  }

  /// The view drawn at `scale` (1 or 2), as PNG, over the window's background colour: parts
  /// with no background of their own (the Details panel's header) show the window behind them
  /// in the app, and would otherwise come out transparent (white in a viewer).
  private func png(_ view: NSView, scale: CGFloat) throws -> Data {
    let size = view.bounds.size
    func bitmap() throws -> NSBitmapImageRep {
      let rep = try #require(
        NSBitmapImageRep(
          bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale),
          pixelsHigh: Int(size.height * scale), bitsPerSample: 8, samplesPerPixel: 4,
          hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
          bitsPerPixel: 0))
      rep.size = size
      return rep
    }
    let drawn = try bitmap()
    view.cacheDisplay(in: view.bounds, to: drawn)
    let out = try bitmap()
    let context = try #require(NSGraphicsContext(bitmapImageRep: out))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    (view.window?.effectiveAppearance ?? view.effectiveAppearance).performAsCurrentDrawingAppearance {
      NSColor.windowBackgroundColor.setFill()
      NSRect(origin: .zero, size: size).fill()
    }
    drawn.draw(in: NSRect(origin: .zero, size: size), from: .zero, operation: .sourceOver,
      fraction: 1, respectFlipped: false, hints: nil)
    NSGraphicsContext.restoreGraphicsState()
    return try #require(out.representation(using: .png, properties: [:]))
  }

  /// A short name for an entry, for the cursor file.
  private func describe(_ entry: MicaTranscript.Entry) -> String {
    let words: String
    switch entry.content {
    case .tool(let name, let args, _, _, _): words = "\(name) \(args)"
    case .submission(let text): words = "The human: \(text)"
    case .answer(let text): words = "answer: \(text)"
    case .notice(let text, _, _): words = "notice: \(text)"
    case .decision(let text): words = "decision: \(text)"
    default: words = "\(entry.content)"
    }
    let line = words.replacingOccurrences(of: "\n", with: " ⏎ ")
    return line.count > 70 ? String(line.prefix(69)) + "…" : line
  }

  private func cursorName(_ cursor: NSCursor?) -> String {
    switch cursor {
    case nil: "nothing set (the cursor stays as it was)"
    case NSCursor.pointingHand?: "pointing hand"
    case NSCursor.arrow?: "arrow"
    case NSCursor.iBeam?: "I-beam"
    default: "another cursor"
    }
  }

  /// The view the window would hand a pointer at `location` (window coordinates), as AppKit's
  /// own cursor rects see it: its class, and a text view under it, which shows an I-beam
  /// over its text whatever the transcript's code sets.
  private func under(_ location: NSPoint, in window: NSWindow) -> String {
    guard let content = window.contentView else { return "no content view" }
    let point = content.superview.map { $0.convert(location, from: nil) } ?? location
    guard let hit = content.hitTest(point) else { return "no view" }
    var chain: [NSView] = []
    var view: NSView? = hit
    while let next = view, next !== content {
      chain.append(next)
      view = next.superview
    }
    let text = chain.first { view in
      if let text = view as? NSTextView { return text.isSelectable || text.isEditable }
      if let field = view as? NSTextField { return field.isSelectable || field.isEditable }
      return false
    }
    let name = String(describing: type(of: hit))
    let short = name.count > 48 ? String(name.prefix(47)) + "…" : name
    return text.map { "\(short), in a selectable \(type(of: $0)) (I-beam)" } ?? short
  }

  /// What the transcript's pointer code sets at the left (the name), middle and right (the
  /// mark) of every drawn row, and in the gap under it; one line each.
  private func cursors(in scene: Scene) throws -> String {
    let controller = try #require(scene.controller)
    let pointer = try #require(controller.linkPointer)
    var set: NSCursor?
    pointer.setCursor = { set = $0 }
    let clip = controller.scrollView.contentView
    var lines = [
      "What the transcript's own pointer code (StaticLinkPointer) sets as the pointer moves",
      "over each entry. A render can't show the cursor; this is what the code asks for.",
      "Every point starts from no hand (the pointer reset first). 'nothing set' means the code",
      "leaves the cursor as it was; the scroll view has no documentCursor of its own.",
      "",
    ]
    let entries = Dictionary(uniqueKeysWithValues: scene.transcript.entries.map { ($0.id, $0) })
    for (id, row) in zip(scene.rowIDs, controller.rowsInOrder) {
      let frame = row.frame
      guard frame.height > 0, frame.intersects(clip.bounds) else { continue }
      let name: String
      switch id {
      case .entry(let entry): name = entries[entry].map(describe) ?? "entry \(entry)"
      case .streaming: name = "the streaming reply"
      case .working: name = "the working cog"
      }
      var results: [String] = []
      for (place, x, y) in [
        ("left", frame.minX + 30, frame.midY), ("middle", frame.midX, frame.midY),
        ("right", frame.maxX - 14, frame.midY), ("gap below", frame.midX, frame.maxY + 2),
      ] {
        pointer.reset()
        set = nil
        let location = controller.document.convert(CGPoint(x: x, y: y), to: nil)
        pointer.moved(at: location, in: scene.window)
        results.append(
          "\(place): \(cursorName(set)) (under it: \(under(location, in: scene.window)))")
      }
      lines.append("- \(name)\n    " + results.joined(separator: "\n    "))
    }
    // A pointer moving straight down the transcript, with no reset between: what a move
    // from an entry into the gap after it sets.
    lines.append("")
    lines.append("Moving straight down the middle, 4 points a step, the changes only:")
    pointer.reset()
    var last = ""
    var y = clip.bounds.minY + 1
    while y < clip.bounds.maxY {
      set = nil
      let location = controller.document.convert(CGPoint(x: clip.bounds.midX, y: y), to: nil)
      pointer.moved(at: location, in: scene.window)
      if let set {
        let now = cursorName(set)
        if now != last {
          lines.append("- at \(Int(y - clip.bounds.minY)) points from the top: \(now)")
          last = now
        }
      }
      y += 4
    }
    // The rest of the window: the Details panel and the composer, by the view under the
    // pointer (the transcript's code doesn't reach them).
    if let content = scene.window.contentView {
      lines.append("")
      lines.append("Outside the transcript, the view under the pointer (window points, from the top):")
      let height = content.bounds.height
      for x in [CGFloat(320), OutsideTranscriptMockupScenesTests.transcriptWidth + 260]
      where x < content.bounds.width {
        for top in stride(from: CGFloat(20), to: height, by: 80) {
          let location = content.convert(CGPoint(x: x, y: height - top), to: nil)
          lines.append("- x \(Int(x)), y \(Int(top)): \(under(location, in: scene.window))")
        }
      }
    }
    lines.append("")
    lines.append(
      "The scroll view's documentCursor: \(cursorName(controller.scrollView.documentCursor))")
    return lines.joined(separator: "\n") + "\n"
  }

  /// Saves section `section`'s pictures and cursor notes, then checks its probes.
  private func save(_ scene: Scene, section: Int) throws {
    let name = "section-\(section)"
    try FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
    let view = try #require(scene.window.contentView)
    let one = try png(view, scale: 1)
    let two = try png(view, scale: 2)
    #expect(one.count > 10_000, "\(name) drew")
    try one.write(to: Self.directory.appendingPathComponent(name + "@1x.png"))
    try two.write(to: Self.directory.appendingPathComponent(name + ".png"))
    try cursors(in: scene).write(
      to: Self.directory.appendingPathComponent(name + "-cursors.txt"), atomically: true,
      encoding: .utf8)
    let picture = try #require(NSBitmapImageRep(data: two), "\(name): the 2x picture reads back")
    try check(Probes.load(), section: section, in: scene, picture: picture)
  }

  /// The probes of every package, from `Fixtures/transcripts/mockup-probes-*.json`.
  ///
  /// - **Points and rects** are in the mockup window's points, from the top-left of its content
  ///   (under the window's 36-point title bar), which is the scene window's content view.
  /// - **A colour probe** passes within 3 per sRGB channel; put it away from text and on a
  ///   straight run of an outline, so font smoothing doesn't move it.
  /// - **A frame probe** names an entry by text it holds (`entry`) and a `part`; `cell` is the
  ///   entry's row box; a package that needs a finer part adds it to `frame(of:)`. It passes
  ///   within 0.5 pt.
  /// - **A cursor probe** names `pointingHand`, `arrow` or `iBeam`: in the transcript, what its
  ///   pointer code sets there; elsewhere, `iBeam` over selectable text and `arrow` otherwise.
  struct Probes: Decodable {
    struct Colour: Decodable {
      let section: Int
      let x: CGFloat
      let y: CGFloat
      let hex: String
      let what: String?
    }
    struct Frame: Decodable {
      let section: Int
      let entry: String
      let part: String
      let x: CGFloat
      let y: CGFloat
      let width: CGFloat
      let height: CGFloat
    }
    struct Cursor: Decodable {
      let section: Int
      let x: CGFloat
      let y: CGFloat
      let cursor: String
      let what: String?
    }
    var colours: [Colour] = []
    var frames: [Frame] = []
    var cursors: [Cursor] = []

    init() {}

    init(from decoder: Decoder) throws {
      let keys = try decoder.container(keyedBy: Keys.self)
      colours = try keys.decodeIfPresent([Colour].self, forKey: .colours) ?? []
      frames = try keys.decodeIfPresent([Frame].self, forKey: .frames) ?? []
      cursors = try keys.decodeIfPresent([Cursor].self, forKey: .cursors) ?? []
    }

    private enum Keys: String, CodingKey { case colours, frames, cursors }

    /// Every package's file, merged.
    static func load() throws -> Probes {
      let folder = OutsideTranscriptSnapshotTests.fixtures
      let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        .filter { $0.hasPrefix("mockup-probes-") && $0.hasSuffix(".json") }.sorted()
      var all = Probes()
      for file in files {
        let one = try JSONDecoder().decode(
          Probes.self, from: Data(contentsOf: folder.appendingPathComponent(file)))
        all.colours += one.colours
        all.frames += one.frames
        all.cursors += one.cursors
      }
      return all
    }
  }

  /// `hex` (`#RRGGBB`) as three 0-255 channels.
  private func channels(_ hex: String) -> [Int]? {
    let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
    guard digits.count == 6, let value = Int(digits, radix: 16) else { return nil }
    return [(value >> 16) & 0xFF, (value >> 8) & 0xFF, value & 0xFF]
  }

  /// The channels of `picture` (drawn at 2x) at `point` (points, from the top-left), as the
  /// PNG holds them. Never through `NSColor.usingColorSpace(.sRGB)`: the picture is device
  /// RGB, and that conversion goes through the display's profile, moving every probe by more
  /// than its tolerance though the PNG has the mockup's very values.
  private func sample(_ picture: NSBitmapImageRep, at point: CGPoint) -> [Int]? {
    let x = Int(point.x * 2)
    let y = Int(point.y * 2)
    guard x >= 0, y >= 0, x < picture.pixelsWide, y < picture.pixelsHigh else { return nil }
    var pixel = [Int](repeating: 0, count: max(picture.samplesPerPixel, 4))
    picture.getPixel(&pixel, atX: x, y: y)
    return Array(pixel.prefix(3))
  }

  /// The rect, in the content view's points from the top-left, of an entry's `part`.
  private func frame(of part: String, entry marker: String, in scene: Scene) -> CGRect? {
    guard part == "cell", let controller = scene.controller,
      let entry = scene.transcript.entries.first(where: { describe($0).contains(marker) }),
      let row = scene.row(ofEntry: entry.id), let content = scene.window.contentView
    else { return nil }
    let inContent = content.convert(row.frame, from: controller.document)
    return CGRect(
      x: inContent.minX, y: content.bounds.height - inContent.maxY, width: inContent.width,
      height: inContent.height)
  }

  /// The cursor's probe name at `point` (content points, from the top-left).
  private func cursorProbe(at point: CGPoint, in scene: Scene) throws -> String {
    let content = try #require(scene.window.contentView)
    let location = content.convert(CGPoint(x: point.x, y: content.bounds.height - point.y), to: nil)
    if let controller = scene.controller, let pointer = controller.linkPointer {
      let inDocument = controller.document.convert(location, from: nil)
      if controller.scrollView.contentView.bounds.contains(inDocument) {
        var set: NSCursor?
        pointer.setCursor = { set = $0 }
        pointer.reset()
        pointer.moved(at: location, in: scene.window)
        switch set {
        case NSCursor.pointingHand?: return "pointingHand"
        case NSCursor.arrow?: return "arrow"
        case NSCursor.iBeam?: return "iBeam"
        case nil: return "nothing set"
        default: return "another cursor"
        }
      }
    }
    return under(location, in: scene.window).hasSuffix("(I-beam)") ? "iBeam" : "arrow"
  }

  /// Checks section `section`'s probes against its drawing.
  private func check(_ probes: Probes, section: Int, in scene: Scene, picture: NSBitmapImageRep)
    throws
  {
    for probe in probes.colours where probe.section == section {
      let label = "section \(section), \(probe.what ?? "colour") at (\(probe.x), \(probe.y))"
      let want = try #require(channels(probe.hex), "\(label): a #RRGGBB colour")
      let got = try #require(sample(picture, at: CGPoint(x: probe.x, y: probe.y)), "\(label): inside")
      let off = zip(want, got).map { abs($0 - $1) }.max() ?? 0
      var dump = ""
      if probe.what?.contains("003615") == true {
        for yy in stride(from: 419.0, to: 433.0, by: 0.5) {
          var row = ""
          for xx in stride(from: 16.0, to: 24.0, by: 0.5) {
            let g = sample(picture, at: CGPoint(x: xx, y: yy))?[0] ?? 0
            row += String(g, radix: 16).count == 1 ? "0" + String(g, radix: 16) : String(g, radix: 16)
          }
          dump += "\nMAP " + row
        }
      }
      #expect(off <= 3, "\(label): want \(probe.hex), got \(got)\(dump)")
    }
    for probe in probes.frames where probe.section == section {
      let label = "section \(section), \(probe.entry)'s \(probe.part)"
      let got = try #require(frame(of: probe.part, entry: probe.entry, in: scene), "\(label): found")
      let want = CGRect(x: probe.x, y: probe.y, width: probe.width, height: probe.height)
      let off = [
        got.minX - want.minX, got.minY - want.minY, got.width - want.width,
        got.height - want.height,
      ].map(abs).max() ?? 0
      #expect(off <= 0.5, "\(label): want \(want), got \(got)")
    }
    for probe in probes.cursors where probe.section == section {
      let got = try cursorProbe(at: CGPoint(x: probe.x, y: probe.y), in: scene)
      #expect(
        got == probe.cursor,
        "section \(section), \(probe.what ?? "cursor") at (\(probe.x), \(probe.y)): want \(probe.cursor), got \(got)"
      )
    }
  }

  /// The run-shell still running at the end of the mockup's conversation: three commands, no
  /// result yet, the agent working. The app draws a working line under it, which the mockup
  /// leaves out (`conversationHeight` makes room for it); without the working title the line
  /// read "Connecting…", which no running call shows.
  private func runningCall(in pane: ProtocolPane) {
    let command = [
      "image-tools convert --input docs/designs/mockups/2026-12-22-113518-transcript-mockup.svg --output \"$MICA_AGENT_TMP/mock.png\" --scale 1.5",
      "magick \"$MICA_AGENT_TMP/mock.png\" -crop 1000x560+60+260 \"$MICA_AGENT_TMP/crop.png\"",
      "magick \"$MICA_AGENT_TMP/mock.png\" -resize 50% \"$MICA_AGENT_TMP/half.png\"",
    ].joined(separator: "\n")
    pane.receive(.output(.message(.title(activity: .working))))
    pane.receive(
      .output(
        .message(
          .toolBanner(
            name: "RUN SHELL", args: command, attention: .plain, tool: "run-shell",
            arguments: ["command": .string(command)], call: "c9", sandboxed: true))))
  }

  /// Scenes 1 to 4: the mockup's conversation; scene 1 with no panel, the others with one
  /// entry clicked.
  @Test(arguments: [
    (1, Click.none),
    (2, Click.call(containing: "--scale 1.5")),  // c2: the first call to hold it
    (3, Click.call(containing: "-crop 560x260")),
    (4, Click.human),
  ] as [(Int, Click)])
  func theConversationScenesAreDrawn(_ section: Int, _ click: Click) async throws {
    let name = "section \(section)"
    let panel = if case .none = click { false } else { true }
    let scene = try Scene(
      fixture: "mockup-conversation", panel: panel, height: Self.conversationHeight)
    defer { scene.close() }
    runningCall(in: scene.pane)
    try await scene.settle()
    if let entry = scene.entry(for: click) {
      try scene.click(entry: entry)
      try await scene.settle(600)
      #expect(scene.pane.toolCallsPick.entry == entry, "\(name): the click picked the entry")
    } else {
      #expect(!panel, "\(name): the entry to click is in the fixture")
    }
    try save(scene, section: section)
  }

  /// Scene 5: one approval waiting (two commands), one approved and clicked, one denied.
  @Test func theApprovalsSceneIsDrawn() async throws {
    let scene = try Scene(fixture: "mockup-approvals", panel: true, height: Self.approvalsHeight)
    defer { scene.close() }
    let command = "macmon pipe -s 1 --soc-info\npmset -g therm"
    scene.pane.receive(
      .output(
        .message(
          .toolBanner(
            name: "RUN SHELL", args: command, attention: .plain, tool: "run-shell",
            arguments: ["command": .string(command), "unsandboxed": .bool(true)], call: "n4",
            sandboxed: false))))
    scene.pane.receive(
      .output(
        .message(
          .approve(
            command: command, detail: "run-shell needs your approval to run outside the sandbox",
            fiveMinutes: true))))
    scene.pane.receive(.output(.message(.title(activity: .approval))))
    try await scene.settle()
    let approved = try #require(scene.entry(for: .call(containing: "system_profiler")))
    try scene.click(entry: approved)
    try await scene.settle(600)
    #expect(scene.pane.toolCallsPick.entry == approved, "the click picked the approved call")
    try save(scene, section: 5)
  }
}
