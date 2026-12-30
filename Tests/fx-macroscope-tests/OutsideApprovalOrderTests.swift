import AppKit
import MacsTestSupport
import MicroProtocol
import Observation
import SwiftUI
import Testing

@testable import fx_macroscope

/// An approval card opens under its tool call's row, and that row is in view above the card
/// (macs-17, item 144031: the human saw the approval first and the call only after; the design is
/// fx-agents-arch's `docs/2026-12-05-approval-order-design.md`). MICA sends the tool's
/// banner, then the approval; the card is the bottom bar, below the list, and grows it
/// shorter.
/// - The transcript ends at its end, the tool row, and follows: when it was following,
///   scrolled up or hidden, with a turn running, when the card grows after, and As Text.
/// - Not here: an agent switched back to with its approval open (its pane swapped). It
///   showed the call before the fix too, so it reproduced nothing.
/// - Only an approval jumps: a question (`.reply`) leaves a scrolled-up transcript held.
///
/// The lines go in as MICA's reach the app (`ProtocolPane.receive`). Saves
/// `tmp/approval-order/<case>.png` for review. Outside: it needs a real window.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideApprovalOrderTests {
  static let repo = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

  /// The pane the body shows, and whether it is shown, as the folder pane gives them
  /// (`AgentPaneBodyView.show(_:shown:)`, through `paneShown`).
  @Observable
  @MainActor
  final class HostState {
    let pane: ProtocolPane
    var shown = true
    init(_ pane: ProtocolPane) { self.pane = pane }
  }

  private struct Host: View {
    let state: HostState

    var body: some View {
      AgentPaneBody(pane: state.pane)
        .environment(\.paneShown, state.shown)
        .environment(\.controlActiveState, .key)
    }
  }

  /// One pane in a window, drawn and following its end.
  @MainActor
  struct Scene {
    let window: NSWindow
    /// The pane the scene opened with.
    let pane: ProtocolPane
    let host: HostState
    let body: AgentPaneBodyView
    var rows: StaticTranscriptController { body.transcriptView.rows }
    var scroll: TranscriptScrollView { rows.scrollView }
    var document: NSView { scroll.documentView ?? scroll.contentView }
    var isHeld: Bool { body.transcriptView.isHeld }
    /// The list's last entry's row that draws something: the tool's, once the call is drawn
    /// (a working line may follow it; an entry with no rows has no height).
    var lastEntryRow: StaticEntryRow? {
      rows.rowsInOrder.compactMap { $0 as? StaticEntryRow }.last { $0.frame.height > 0 }
    }
    /// Whether `row` is the call's own (`sendCallAndApproval`'s `toolu_01`).
    func isCallRow(_ row: StaticEntryRow?) -> Bool {
      guard let row, let call = pane.transcript.entryID(forCall: "toolu_01") else { return false }
      return row.rows.contains { $0.entry == call }
    }

    /// The viewport reaches the document's end: the last row, the tool's, wholly in view.
    var atEnd: Bool { scroll.contentView.bounds.maxY >= document.frame.maxY - 1 }
  }

  /// A wait that ran out: a precondition, not the finding.
  struct WaitTimeout: Error {}

  /// Polls `done`; at the deadline it records which wait ran out, with `what` read then
  /// (so it can say what it saw), and throws.
  private func wait(
    for what: @autoclosure () -> String, seconds: Double = 5, until done: () -> Bool
  ) async throws {
    let deadline = ContinuousClock.now + .seconds(seconds)
    while !done() {
      guard ContinuousClock.now < deadline else {
        Issue.record("precondition: \(what()): not within \(seconds) s")
        throw WaitTimeout()
      }
      try await Task.sleep(for: .milliseconds(50))
    }
  }

  private func paneBody(in view: NSView) -> AgentPaneBodyView? {
    if let body = view as? AgentPaneBodyView { return body }
    return view.subviews.lazy.compactMap { paneBody(in: $0) }.first
  }

  /// The channels of `view`'s drawing at `point` (points, from its top left), as drawn.
  /// The picture is device RGB, read byte for byte: `colorAt` already counts rows from the
  /// top (flipping `point.y` read the mirrored row), and `usingColorSpace(.sRGB)` goes
  /// through the display's profile, moving every value past the tolerance.
  private func colour(of view: NSView, at point: CGPoint) throws -> [Int] {
    let scale: CGFloat = 2
    let rep = try #require(
      NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width * scale),
        pixelsHigh: Int(view.bounds.height * scale), bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
        bitsPerPixel: 0))
    rep.size = view.bounds.size
    view.cacheDisplay(in: view.bounds, to: rep)
    let x = Int(point.x * scale)
    let y = Int(point.y * scale)
    try #require(x >= 0 && y >= 0 && x < rep.pixelsWide && y < rep.pixelsHigh, "\(point) is in the view")
    var pixel = [Int](repeating: 0, count: 4)
    rep.getPixel(&pixel, atX: x, y: y)
    return Array(pixel.prefix(3))
  }

  /// `actual` within 3 of `hex`'s channels.
  private func near(_ actual: [Int], _ hex: Int) -> Bool {
    let expected = [(hex >> 16) & 0xFF, (hex >> 8) & 0xFF, hex & 0xFF]
    return zip(actual, expected).allSatisfy { abs($0 - $1) <= 3 }
  }

  private func snapshot(_ view: NSView, to name: String) throws {
    let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: rep)
    let png = try #require(rep.representation(using: .png, properties: [:]))
    let directory = Self.repo.appendingPathComponent("tmp/approval-order")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try png.write(to: directory.appendingPathComponent(name + ".png"))
  }

  /// A pane of 60 notes.
  private func notesPane() -> ProtocolPane {
    let pane = ProtocolPane(activityInterval: 3600)
    for index in 1...60 {
      pane.transcript.note("note \(index): " + String(repeating: "words ", count: 12))
    }
    return pane
  }

  /// A pane of notes in a 600x500 window, drawn and at its end. The caller closes the
  /// window.
  private func scene() async throws -> Scene {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let pane = notesPane()
    let host = HostState(pane)
    let window = QuietWindow(
      contentRect: NSRect(x: 100, y: 100, width: 600, height: 500),
      styleMask: [.titled, .closable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: Host(state: host))
    window.orderFront(nil)
    let content = try #require(window.contentView)
    var found: AgentPaneBodyView?
    try await wait(for: "the pane's body") {
      found = paneBody(in: content)
      return found != nil
    }
    let scene = Scene(window: window, pane: pane, host: host, body: try #require(found))
    try await waitDrawn(scene)
    return scene
  }

  private func waitDrawn(_ scene: Scene) async throws {
    try await wait(for: "the list drawn and at its end") {
      scene.document.frame.height > scene.scroll.contentView.bounds.height * 2 && scene.atEnd
    }
  }

  /// The human scrolls up by Page Up, or to the top by Home: `TranscriptScrollView`'s own key
  /// paths, which tell the controller it is his move. Then it is held, the Jump to Latest
  /// capsule shown.
  private func scrollUp(_ scene: Scene, toTop: Bool = false) async throws {
    if toTop {
      scene.scroll.scrollToBeginningOfDocument(nil)
    } else {
      scene.scroll.scrollPageUp(nil)
    }
    try await wait(for: "held, the Jump to Latest capsule shown, after the scroll up") { scene.isHeld }
    try #require(!scene.atEnd, "precondition: scrolled up from the end")
  }

  /// MICA's tool banner, then (after `settle` ms, or at once) its approval. `detailLines`: the
  /// approval's detail, which the card no longer shows (020349 E), so it never changes the
  /// card's height.
  private func sendCallAndApproval(
    _ pane: ProtocolPane, settle: Int = 0, detailLines: Int = 1
  ) async throws {
    pane.receive(
      .output(
        .message(.toolBanner(name: "RUN SHELL", args: "git push", attention: .plain, call: "toolu_01"))))
    if settle > 0 { try await Task.sleep(for: .milliseconds(settle)) }
    let detail = (1...detailLines).map { "line \($0) of what git push does" }.joined(separator: "\n")
    pane.receive(.output(.message(.approve(command: "git push", detail: detail))))
    try await wait(for: "the approval gate") {
      if case .approve? = pane.transcript.gate { true } else { false }
    }
  }

  /// The card laid out: first the bar leaving the composer's height (allowed not to, a card
  /// may match it), then the same height across two polls.
  private func settleBar(_ scene: Scene, composerHeight: CGFloat) async throws {
    let bar = scene.body.barView
    let leaveBy = ContinuousClock.now + .seconds(1)
    while bar.frame.height == composerHeight, ContinuousClock.now < leaveBy {
      try await Task.sleep(for: .milliseconds(50))
    }
    var lastHeight: CGFloat = -1
    try await wait(for: "the bar's height to settle") {
      let height = bar.frame.height
      defer { lastHeight = height }
      return height == lastHeight
    }
    try await Task.sleep(for: .milliseconds(300))
  }

  /// `view`'s frame in the window, ending above the card, not under it.
  private func expectAboveTheCard(_ scene: Scene, _ view: NSView, _ name: String) {
    let viewport = view.convert(view.bounds, to: nil)
    let bar = scene.body.barView.convert(scene.body.barView.bounds, to: nil)
    #expect(viewport.minY >= bar.maxY - 1, "\(name): the list \(viewport) runs under the card \(bar)")
  }

  /// The end, the tool row, wholly in view above the card, and following with no capsule.
  /// `lastBefore`: the last entry's row before the call; the tool's comes after it (the
  /// document may not grow: a stream can go as the call comes).
  private func expectCallInView(
    _ scene: Scene, lastBefore: StaticEntryRow?, _ name: String
  ) throws {
    try snapshot(try #require(scene.window.contentView), to: name)
    let last = scene.lastEntryRow
    #expect(
      scene.isCallRow(last) && last !== lastBefore,
      "\(name): the last row is not the call's: \(last?.rows.map(\.id) ?? [])")
    #expect(
      scene.atEnd,
      "\(name): the clip \(scene.scroll.contentView.bounds) stops short of the end \(scene.document.frame.maxY)")
    #expect(scene.rows.isFollowing, "\(name): not following")
    #expect(!scene.isHeld, "\(name): held, with the capsule")
    expectAboveTheCard(scene, scene.scroll, name)
  }

  // MARK: Following

  /// Following: `settledFirst`, the banner drawn before the approval comes, or both in one go
  /// (as MICA sends them, back to back). `detailLines`: the approval's detail, not shown.
  @Test(arguments: [(false, 1), (true, 1), (false, 12), (true, 12)])
  func theToolRowStaysInViewAboveItsApprovalCard(settledFirst: Bool, detailLines: Int) async throws {
    let scene = try await scene()
    defer { scene.window.close() }
    let lastBefore = scene.lastEntryRow
    let composerHeight = scene.body.barView.frame.height
    try await sendCallAndApproval(scene.pane, settle: settledFirst ? 500 : 0, detailLines: detailLines)
    try await settleBar(scene, composerHeight: composerHeight)
    try expectCallInView(
      scene, lastBefore: lastBefore, "\(settledFirst ? "settled" : "together")-\(detailLines)")
  }

  /// A turn running: a streamed reply and the working cog at the end. Then the reply's
  /// answer, the banner and the approval back to back, as MICA sends them: the stream ends,
  /// the cog goes and the card opens together.
  @Test func theToolRowStaysInViewWhenATurnIsRunning() async throws {
    let scene = try await scene()
    defer { scene.window.close() }
    scene.pane.receive(.output(.message(.title(activity: .working))))
    var streamed = ""
    for index in 0..<120 {
      let piece = "word\(index)" + (index % 30 == 29 ? "\n\n" : " ")
      streamed += piece
      scene.pane.receive(.output(.message(.answerDelta(text: piece))))
      try await Task.sleep(for: .milliseconds(10))
    }
    try await wait(for: "the streamed reply drawn, at the end") {
      scene.pane.transcript.streamingText == streamed && scene.atEnd
    }
    let lastBefore = scene.lastEntryRow
    let composerHeight = scene.body.barView.frame.height
    scene.pane.receive(.output(.message(.answer(text: streamed))))
    try await sendCallAndApproval(scene.pane)
    try await settleBar(scene, composerHeight: composerHeight)
    try expectCallInView(scene, lastBefore: lastBefore, "working")
  }

  /// The card grows after it opens: MICA asks again, now with a second command, so a
  /// second field and its caption come (Show Details, which grew it before, is gone: 020349
  /// E). The card takes its commands from the waiting call's banner (S5.3), so the call's
  /// banner comes again first, with both commands (the same call id, so its row is still
  /// "the call's"). The list grows shorter again, and its end stays in view.
  @Test func theToolRowStaysInViewWhenTheCardGrows() async throws {
    let scene = try await scene()
    defer { scene.window.close() }
    let lastBefore = scene.lastEntryRow
    let composerHeight = scene.body.barView.frame.height
    try await sendCallAndApproval(scene.pane)
    try await settleBar(scene, composerHeight: composerHeight)
    let one = scene.body.barView.frame.height
    scene.pane.receive(
      .output(
        .message(
          .toolBanner(
            name: "RUN SHELL", args: "git push\ngit push --tags", attention: .plain,
            call: "toolu_01"))))
    scene.pane.receive(.output(.message(.approve(command: "git push\ngit push --tags", detail: ""))))
    try await settleBar(scene, composerHeight: one)
    let grown = scene.body.barView.frame.height
    try #require(grown > one, "precondition: the card grew (\(one) high, now \(grown))")
    try expectCallInView(scene, lastBefore: lastBefore, "second-command")
  }

  // MARK: The mockup's card

  /// The card for the mockup's section 5 approval (020349 E, `svg:758-783`): an unsandboxed
  /// run-shell of two commands, with five minutes offered. It is the mockup's height, its
  /// heading is the tool's name in bold and where it runs, and its fields and buttons are
  /// where and as the mockup draws them (the scene test's probes check the rest).
  @Test func theCardTakesTheMockupsShape() async throws {
    let scene = try await scene()
    defer { scene.window.close() }
    let composerHeight = scene.body.barView.frame.height
    let command = "macmon pipe -s 1 --soc-info\npmset -g therm"
    scene.pane.receive(
      .output(
        .message(
          .toolBanner(
            name: "RUN SHELL", args: command, attention: .plain, tool: "run-shell",
            arguments: ["command": .string(command), "unsandboxed": .bool(true)], call: "n4",
            sandboxed: false))))
    scene.pane.receive(
      .output(.message(.approve(command: command, detail: "", fiveMinutes: true))))
    try await wait(for: "the approval gate") {
      if case .approve? = scene.pane.transcript.gate { true } else { false }
    }
    try await settleBar(scene, composerHeight: composerHeight)
    try snapshot(try #require(scene.window.contentView), to: "mockup-card")
    let bar = scene.body.barView
    #expect(bar.frame.height == ApprovalCardMetrics.height(commands: 2), "the card is \(bar.frame.height) high")

    let waiting = try #require(ApprovalWaitingCall(scene.pane.transcript))
    #expect(waiting.tool == "run-shell")
    #expect(waiting.unsandboxed)
    let heading = ApprovalCard.heading(waiting: waiting, fallback: "")
    let runs = heading.runs.map { String(heading[$0.range].characters) }
    let bold = heading.runs.map { $0.inlinePresentationIntent == .stronglyEmphasized }
    #expect(runs == ["run-shell", " needs your approval to run outside the sandbox"])
    #expect(bold == [true, false])

    // Away from text: each field's right end, the left of each button.
    let width = bar.bounds.width
    let tops = ApprovalCardMetrics.fieldTops(commands: 2)
    for top in tops {
      let field = try colour(of: bar, at: CGPoint(x: width - 28, y: top + 4))
      #expect(near(field, 0x18191C), "the field at \(top) is \(field)")
    }
    let comment = try colour(of: bar, at: CGPoint(x: width - 28, y: ApprovalCardMetrics.commentTop(commands: 2) + 4))
    #expect(near(comment, 0x18191C), "the comment field is \(comment)")
    let buttonY = ApprovalCardMetrics.buttonsTop(commands: 2) + 15
    let approve = try colour(of: bar, at: CGPoint(x: width - 16 - 84 + 4, y: buttonY))
    #expect(near(approve, 0x0A84FF), "Approve is \(approve)")
    let fiveMinutes = try colour(of: bar, at: CGPoint(x: width - 16 - 84 - 8 - 168 + 4, y: buttonY))
    #expect(near(fiveMinutes, 0x48484A), "Approve for 5 Minutes is \(fiveMinutes)")
    let deny = try colour(of: bar, at: CGPoint(x: width - 16 - 84 - 8 - 168 - 8 - 64 + 4, y: buttonY))
    #expect(near(deny, 0x48484A), "Deny is \(deny)")
  }

  // MARK: Scrolled up

  /// Scrolled up, by Page Up or to the top: the approval brings the transcript to its end and
  /// it follows again (the design: only an approval jumps). Fails before the fix.
  @Test(arguments: [false, true])
  func anApprovalBringsAScrolledUpTranscriptToItsCall(toTop: Bool) async throws {
    let scene = try await scene()
    defer { scene.window.close() }
    try await scrollUp(scene, toTop: toTop)
    let lastBefore = scene.lastEntryRow
    let composerHeight = scene.body.barView.frame.height
    try await sendCallAndApproval(scene.pane)
    try await settleBar(scene, composerHeight: composerHeight)
    try expectCallInView(scene, lastBefore: lastBefore, toTop ? "held-top" : "held-page")
  }

  /// A question (`.reply`) doesn't jump: scrolled up, the transcript stays where the human left
  /// it, held, the capsule shown. Passes today, and must still pass after the fix.
  @Test func aQuestionLeavesAScrolledUpTranscriptWhereItIs() async throws {
    let scene = try await scene()
    defer { scene.window.close() }
    try await scrollUp(scene)
    let clipBefore = scene.scroll.contentView.bounds.minY
    let composerHeight = scene.body.barView.frame.height
    scene.pane.receive(
      .output(
        .message(.toolBanner(name: "ASK HUMAN", args: "which branch?", attention: .plain, call: "toolu_02"))))
    scene.pane.receive(.output(.message(.reply(request: "Which branch should I push?"))))
    try await wait(for: "the question gate") {
      if case .reply? = scene.pane.transcript.gate { true } else { false }
    }
    try await settleBar(scene, composerHeight: composerHeight)
    try snapshot(try #require(scene.window.contentView), to: "question-held")
    #expect(scene.isHeld, "still held, the capsule shown")
    #expect(!scene.rows.isFollowing)
    #expect(!scene.atEnd, "not moved to the end")
    #expect(
      abs(scene.scroll.contentView.bounds.minY - clipBefore) < 1,
      "the clip stays at \(clipBefore), now \(scene.scroll.contentView.bounds.minY)")
  }

  // MARK: Hidden

  /// Hidden when the approval opens (another agent's pane in front), following or scrolled
  /// up before: shown again, it is at its end, the tool row above the card. Fails before the
  /// fix when it was scrolled up.
  @Test(arguments: [false, true])
  func aHiddenPaneShowsItsCallWhenShownAgain(heldFirst: Bool) async throws {
    let scene = try await scene()
    defer { scene.window.close() }
    if heldFirst { try await scrollUp(scene) }
    let lastBefore = scene.lastEntryRow
    let composerHeight = scene.body.barView.frame.height
    scene.host.shown = false
    try await Task.sleep(for: .milliseconds(300))
    try await sendCallAndApproval(scene.pane)
    try await Task.sleep(for: .milliseconds(300))
    scene.host.shown = true
    try await settleBar(scene, composerHeight: composerHeight)
    try expectCallInView(scene, lastBefore: lastBefore, "hidden-\(heldFirst ? "held" : "following")")
  }

  // MARK: As Text

  /// As Text (`PlainTranscriptController`), following or scrolled up: the approval's line
  /// and its call at the end, in view above the card, and following. The design review's
  /// finding 2: the text has no frame-change pin, so the growing card may cover the end.
  @Test(arguments: [false, true])
  func asTextShowsTheCallAboveTheCard(heldFirst: Bool) async throws {
    let scene = try await scene()
    defer { scene.window.close() }
    let name = "text-\(heldFirst ? "held" : "following")"
    scene.pane.transcriptViewMode = .text
    var found: PlainTranscriptController?
    try await wait(for: textState(scene.body.transcriptView.text?.controller)) {
      found = scene.body.transcriptView.text?.controller
      guard let text = found else { return false }
      let height = text.scrollView.documentView?.frame.height ?? 0
      return height > text.scrollView.contentView.bounds.height * 2
    }
    let text = try #require(found)
    let clip = text.scrollView.contentView
    if !heldFirst {
      // Opened following, it is at its end (item 124321).
      let leaveBy = ContinuousClock.now + .seconds(2)
      while !text.isAtBottom, ContinuousClock.now < leaveBy {
        try await Task.sleep(for: .milliseconds(50))
      }
      // A plain Bool: `#expect` on `text.isAtBottom` dumps the whole controller.
      let openedAtEnd = text.isAtBottom
      #expect(openedAtEnd, "\(name): As Text opened away from its end: \(textState(text))")
    }
    if heldFirst {
      // 200 points short of the end.
      let height = text.scrollView.documentView?.frame.height ?? 0
      let top = max(0, height - clip.bounds.height - 200)
      clip.scroll(to: NSPoint(x: clip.bounds.minX, y: top))
      text.scrollView.reflectScrolledClipView(clip)
      try await wait(for: "the text held, its capsule shown") { scene.body.transcriptView.isTextHeld }
      try #require(!text.isAtBottom, "precondition: scrolled up from the end")
    }
    let endBefore = text.scrollView.documentView?.frame.maxY ?? 0
    let composerHeight = scene.body.barView.frame.height
    try await sendCallAndApproval(scene.pane, detailLines: 12)
    try await settleBar(scene, composerHeight: composerHeight)
    try snapshot(try #require(scene.window.contentView), to: name)
    let endAfter = text.scrollView.documentView?.frame.maxY ?? 0
    #expect(endAfter > endBefore, "\(name): the call's lines were not added")
    let atEnd = text.isAtBottom
    let readingUp = text.isReadingUp
    #expect(atEnd, "\(name): the clip \(clip.bounds) stops short of the end \(endAfter)")
    #expect(!readingUp, "\(name): not following")
    #expect(!scene.body.transcriptView.isTextHeld, "\(name): held, with the capsule")
    expectAboveTheCard(scene, text.scrollView, name)
  }

  /// The text's size and place, for a wait's message.
  private func textState(_ text: PlainTranscriptController?) -> String {
    guard let text else { return "the text panel: none" }
    let clip = text.scrollView.contentView.bounds
    let height = text.scrollView.documentView?.frame.height ?? 0
    return "the text \(height) high, the clip \(clip), at the end \(text.isAtBottom), "
      + "reading up \(text.isReadingUp)"
  }
}
