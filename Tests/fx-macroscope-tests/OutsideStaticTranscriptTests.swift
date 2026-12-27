import AppKit
import MacsSharedCore
import MacsTestSupport
import MicroProtocol
import Testing

@testable import fx_macroscope

/// The static transcript's container (`StaticTranscriptController`) in a real window
/// (macs/tester, 21 Nov), written from the engineer's brief and the controller at
/// `4472352`, in the way the AppKit list's outside tests drove it (deleted in macs-5): the controller is
/// made as `TranscriptContainerView` makes it, `start()` called before there is a
/// window (as the container's init), its scroll view a window's content view, `onFollowChange` set
/// as the container sets it.
///
/// - **The human's own scrolling** is `scrollView.onUserEvent?()` (what a wheel event or a key
///   calls first) and then a bounds change of the clip view.
/// - **The rows are painted views with no text to read,** so a row is named by its place in
///   `TranscriptRowID.rows(...)` (every test's entries draw something, so each has a row
///   of height above 0, and the controller's rows, mounted or not, are in that order); the
///   tests only ever append at the end, so an entry's index does not move. Only the rows
///   near the viewport are the document's subviews (`mountedRows`).
/// - **Nothing is waited on by time** except a check that nothing happened, where there is
///   nothing to wait for: those wait a short fixed time and say so.
///
/// Host-only: it needs a real window.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideStaticTranscriptTests {
  static let size = NSSize(width: 500, height: 400)
  static let stamp = "2026-11-21-120000+1100"

  /// A change of following, as `onFollowChange` told it.
  struct Change: Equatable {
    var held: Bool
    var after: Int?
  }

  /// A clock the test moves, so each streamed delta is drawn at once (the transcript draws
  /// at most one in `streamRedrawInterval`).
  @MainActor
  final class Clock {
    var now = 1_000.0
  }

  /// One static transcript in a window of its own.
  @MainActor
  final class Fixture {
    let pane: ProtocolPane
    let controller: StaticTranscriptController
    let window: QuietWindow
    let clock = Clock()
    var changes: [Change] = []

    /// With `key`, the pane is that conversation's, and its places and reveals are in
    /// `places` (a store of the test's own, not the app's).
    init(
      pane: ProtocolPane = ProtocolPane(activityInterval: 3600),
      places: TranscriptPlaces = TranscriptPlaces(), key: AgentLayoutKey? = nil
    ) {
      self.pane = pane
      if let key { pane.layoutKey = { key } }
      controller = StaticTranscriptController(pane: pane, places: places)
      window = quietWindow(size: OutsideStaticTranscriptTests.size, styleMask: [.titled, .resizable])
      window.isReleasedWhenClosed = false
      controller.onFollowChange = { [weak self] held, after in
        self?.changes.append(Change(held: held, after: after))
      }
      let clock = clock
      pane.transcript.streamClock = { clock.now }
      // As `makeNSView`: started before it has a window, so before it has a width.
      controller.start()
    }

    /// Puts the transcript in the window (in `content`'s view, when the test gives one).
    func show(in content: NSView? = nil) {
      if let content {
        window.contentView = content
      } else {
        controller.scrollView.frame = NSRect(origin: .zero, size: OutsideStaticTranscriptTests.size)
        window.contentView = controller.scrollView
      }
      window.orderFront(nil)
    }

    func close() { window.close() }

    var transcript: MicaTranscript { pane.transcript }
    var document: StaticTranscriptDocument { controller.document }
    var scrollView: TranscriptScrollView { controller.scrollView }
    var clip: NSClipView { controller.scrollView.contentView }
    var indent: CGFloat { StaticTranscriptStyle.columnPadding }
    var gap: CGFloat { StaticTranscriptStyle.entryGap }
    var rowWidth: CGFloat {
      StaticTranscriptStack.rowWidth(paneWidth: clip.bounds.width, indent: StaticTranscriptStyle.columnPadding)
    }

    // MARK: The rows

    /// The rows the document should have: one per `TranscriptRowID.rows(...)`.
    var expectedRows: [TranscriptRowID] {
      TranscriptRowID.rows(
        entries: transcript.entries.map(\.id), streaming: transcript.streamingText != nil,
        working: transcript.isWorking)
    }

    /// Every row's view, top to bottom, mounted or not.
    var rowViews: [NSView] { controller.rowsInOrder.map { $0 as NSView } }

    /// The row views that are the document's subviews now.
    var mountedRows: [NSView] { document.subviews.filter { $0 is any StaticTranscriptRow } }

    /// Where the row at `index` starts, against the viewport's top.
    func screenTop(ofRow index: Int) -> CGFloat? {
      let rows = rowViews
      guard rows.indices.contains(index) else { return nil }
      return rows[index].frame.minY - clip.bounds.minY
    }

    /// The first row that draws something and reaches below the viewport's top, and where
    /// it starts against that top.
    var firstVisible: (index: Int, top: CGFloat)? {
      for (index, row) in rowViews.enumerated()
      where row.frame.height > 0 && row.frame.maxY > clip.bounds.minY {
        return (index, row.frame.minY - clip.bounds.minY)
      }
      return nil
    }

    /// Every row has its view, in order, and each is where the stack puts it: at the indent,
    /// at the row width, at `StaticTranscriptStack.place` of the rows' own heights; the
    /// document as tall as the stack and as wide as the pane.
    var isLaidOut: Bool {
      let rows = rowViews
      guard rows.count == expectedRows.count, rowWidth > 0 else { return false }
      // Two lines next to each other stand `lineGap` apart (macs-5), as the container stacks them.
      let edges = rows.map { row in
        (row as? StaticEntryRow).map {
          StaticTranscriptStack.Edges(leadsWithLine: $0.leadsWithLine, endsWithLine: $0.endsWithLine)
        } ?? .plain
      }
      let stack = StaticTranscriptStack.place(heights: rows.map(\.frame.height), edges: edges)
      for (row, place) in zip(rows, stack.placements) {
        guard abs(row.frame.minY - place.top) <= 0.5, abs(row.frame.height - place.height) <= 0.5,
          abs(row.frame.minX - indent) <= 0.5, abs(row.frame.width - rowWidth) <= 0.5
        else { return false }
      }
      return abs(document.frame.height - stack.height) <= 0.5
        && abs(document.frame.width - clip.bounds.width) <= 0.5
    }

    /// Every row at the current width (the width settled), and laid out.
    var isAtCurrentWidth: Bool {
      rowViews.allSatisfy { abs($0.frame.width - rowWidth) <= 0.5 } && isLaidOut
    }

    /// The viewport's bottom at the document's (or the document shorter than the viewport).
    var isAtEnd: Bool {
      clip.bounds.maxY >= document.frame.height - 1 || document.frame.height <= clip.bounds.height
    }

    // MARK: the human

    /// The human scrolling to `offset` (the document's, flipped: 0 is the top): what a wheel
    /// event or a key does, an event first and then the bounds change.
    func scrollAsUser(to offset: CGFloat) {
      scrollView.onUserEvent?()
      clip.setBoundsOrigin(NSPoint(x: clip.bounds.origin.x, y: offset))
      scrollView.reflectScrolledClipView(clip)
    }

    /// The middle of the document, held there by the human.
    func holdMidway() {
      scrollAsUser(to: ((document.frame.height - clip.bounds.height) / 2).rounded())
    }

    // MARK: Waiting

    /// Waits for `done`, laying the window out and drawing it each time it looks; fails,
    /// saying what never came, at the deadline.
    func wait(for what: String, seconds: Double = 5, until done: () -> Bool) async throws {
      let deadline = ContinuousClock.now + .seconds(seconds)
      while true {
        window.layoutIfNeeded()
        window.displayIfNeeded()
        if done() { return }
        try #require(ContinuousClock.now < deadline, "\(what): not within \(seconds) s")
        try await Task.sleep(for: .milliseconds(50))
      }
    }

    /// The main queue's pending turns run: `onFollowChange` is told on the next one.
    func drain() async throws {
      try await Task.sleep(for: .milliseconds(30))
    }

    /// Shown, with every row, at its place.
    func settle(_ what: String = "the transcript to settle") async throws {
      try await wait(for: what) { isLaidOut }
    }

    // MARK: Making a transcript

    func notes(_ count: Int, from first: Int = 1, length: Int = 40) {
      for index in first..<(first + count) {
        transcript.note("note \(index) " + String(repeating: "w", count: length))
      }
    }

    /// A transcript at its open prompt, as a start replay leaves it, with nothing shown.
    func atPrompt() {
      transcript.started()
      for message: MicaMessage in [
        .hello(
          protocolVersion: 2, version: "1.70.0",
          features: [MicaFeature.replayRequests, MicaFeature.liveEntries]),
        .historyBegin(conversation: OutsideStaticTranscriptTests.stamp, reason: .start),
        .historyDone(omitted: 0),
        .title(activity: .idle),
        .prompt(percent: 1, provider: "p", conversation: "c"),
      ] {
        transcript.apply(.message(message))
      }
    }

    /// The record time of entry `seq`: a minute apart, so they sort as the entries do.
    static func at(_ seq: Int) -> String {
      String(format: "2026-11-26T%02d:%02d:00+08:00", seq / 60, seq % 60)
    }

    /// Timed entries `seqs`: a user line each, or a call where `calls` names one.
    static func records(_ seqs: ClosedRange<Int>, calls: [Int: String]) -> [MicaRecordEntry] {
      seqs.map { seq in
        let body: MicaRecordEntry.Body =
          calls[seq].map { .toolCall(callID: $0, tool: "read-file", arguments: [:]) }
          ?? .user(text: "user \(seq) " + String(repeating: "w", count: 60))
        return MicaRecordEntry(seq: seq, at: at(seq), body: body)
      }
    }

    /// A running agent's start replay of the timed entries `seqs`, with `omitted` before
    /// them, at its open prompt.
    func replay(_ seqs: ClosedRange<Int>, calls: [Int: String] = [:], omitted: Int = 0) {
      transcript.started()
      var messages: [MicaMessage] = [
        .hello(
          protocolVersion: 2, version: "1.70.0",
          features: [MicaFeature.replayRequests, MicaFeature.liveEntries]),
        .historyBegin(conversation: OutsideStaticTranscriptTests.stamp, reason: .start),
      ]
      messages += Self.records(seqs, calls: calls).map { MicaMessage.history($0) }
      messages += [
        .historyDone(omitted: omitted),
        .title(activity: .idle),
        .prompt(percent: 1, provider: "p", conversation: "c"),
      ]
      for message in messages { transcript.apply(.message(message)) }
    }

    /// What the agent answers a request for earlier entries with.
    func more(_ seqs: ClosedRange<Int>, calls: [Int: String] = [:], omitted: Int) {
      transcript.apply(
        .message(.historyBegin(conversation: OutsideStaticTranscriptTests.stamp, reason: .more)))
      for entry in Self.records(seqs, calls: calls) { transcript.apply(.message(.history(entry))) }
      transcript.apply(.message(.historyDone(omitted: omitted)))
    }

    /// The row index of entry `id`.
    func rowIndex(ofEntry id: Int) -> Int? { expectedRows.firstIndex(of: .entry(id)) }

    /// One more delta of the streaming reply, drawn at once.
    func stream(_ delta: String) {
      clock.now += 10
      transcript.apply(.message(.answerDelta(text: delta)))
    }
  }

  // MARK: The document

  /// Every point inside the document hits the scroll view; every point outside it, nothing.
  @Test func theDocumentsHitTestReturnsTheScrollViewInsideAndNilOutside() async throws {
    let list = Fixture()
    list.notes(40)
    list.show()
    defer { list.close() }
    try await list.settle()
    let frame = list.document.frame
    // `hitTest` takes the superview's (the clip view's) coordinates, as `frame` is in them.
    for point in [
      NSPoint(x: frame.minX + 1, y: frame.minY + 1), NSPoint(x: frame.midX, y: frame.midY),
      NSPoint(x: frame.maxX - 1, y: frame.maxY - 1), NSPoint(x: list.indent + 5, y: 100),
    ] {
      #expect(list.document.hitTest(point) === list.scrollView, "inside: \(point)")
    }
    for point in [
      NSPoint(x: frame.minX - 5, y: frame.midY), NSPoint(x: frame.maxX + 5, y: frame.midY),
      NSPoint(x: frame.midX, y: frame.minY - 5), NSPoint(x: frame.midX, y: frame.maxY + 5),
      NSPoint(x: -1_000, y: -1_000),
    ] {
      #expect(list.document.hitTest(point) == nil, "outside: \(point)")
    }
  }

  /// No row answers a hit test over its own area, so AppKit never walks into one.
  @Test func noRowAnswersAHitTest() async throws {
    let list = Fixture()
    list.notes(30)
    list.show()
    defer { list.close() }
    try await list.settle()
    for row in list.rowViews {
      let inside = NSPoint(x: row.frame.midX, y: row.frame.midY)
      #expect(row.hitTest(inside) == nil, "a row at \(row.frame)")
    }
  }

  /// Through the window, a point over the transcript is the scroll view's, not a row's.
  @Test func aPointOverTheTranscriptInTheWindowHitsTheScrollView() async throws {
    let list = Fixture()
    list.notes(40)
    list.show()
    defer { list.close() }
    try await list.settle()
    let inScroll = NSPoint(x: list.scrollView.bounds.midX - 40, y: list.scrollView.bounds.midY)
    let inParent = list.scrollView.convert(inScroll, to: list.scrollView.superview)
    #expect(list.scrollView.hitTest(inParent) === list.scrollView)
  }

  /// Nothing in the document has a tracking area: not the document, not a row, not a
  /// row's own views; and none appears after more rows and a scroll.
  @Test func noViewUnderTheDocumentHasATrackingArea() async throws {
    let list = Fixture()
    list.notes(60)
    list.show()
    defer { list.close() }
    try await list.settle()
    func walk(_ view: NSView, _ visit: (NSView) -> Void) {
      visit(view)
      for child in view.subviews { walk(child, visit) }
    }
    var seen = 0
    // The document and every row, mounted or not (only the rows near the view are its
    // subviews).
    let check: (NSView) -> Void = { view in
      seen += 1
      #expect(view.trackingAreas.isEmpty, "\(type(of: view)) has \(view.trackingAreas.count)")
    }
    check(list.document)
    for row in list.rowViews { walk(row, check) }
    #expect(seen > 60, "the walk reached the rows: \(seen) views")
    list.notes(10, from: 500)
    try await list.settle()
    list.holdMidway()
    try await list.settle()
    walk(list.document) { view in
      #expect(view.trackingAreas.isEmpty, "\(type(of: view)) after a scroll")
    }
  }

  /// The document as the row contract has it: flipped, layer-backed, never first responder;
  /// and each row flipped and layer-backed, drawn on request.
  @Test func theDocumentAndRowsFollowTheContract() async throws {
    let list = Fixture()
    list.notes(5)
    list.show()
    defer { list.close() }
    try await list.settle()
    #expect(list.document.isFlipped)
    #expect(list.document.wantsLayer)
    #expect(!list.document.acceptsFirstResponder)
    for row in list.rowViews {
      #expect(row.isFlipped)
      #expect(row.wantsLayer)
      #expect(row.layerContentsRedrawPolicy == .onSetNeedsDisplay)
    }
  }

  // MARK: The rows

  /// One view per entry, in order, at the stack's places.
  @Test func everyEntryHasARowViewInOrderAtTheStacksPlaces() async throws {
    let list = Fixture()
    list.notes(80)
    list.show()
    defer { list.close() }
    try await list.settle()
    let rows = list.rowViews
    #expect(rows.count == list.expectedRows.count)
    #expect(rows.count >= 80)
    #expect(list.document.frame.height > list.clip.bounds.height, "more than a screenful")
    // The first row starts the column's padding below the top, and the document ends the
    // same padding below the last (020349: 16 above and below, as at the sides).
    #expect(abs((rows.first?.frame.minY ?? 0) - list.indent) <= 0.5)
    #expect(abs(list.document.frame.height - ((rows.last?.frame.maxY ?? 0) + list.indent)) <= 0.5)
    // Every row has the width the stack gives it, at the indent, and is drawn.
    for row in rows {
      #expect(abs(row.frame.width - list.rowWidth) <= 0.5)
      #expect(abs(row.frame.minX - list.indent) <= 0.5)
      #expect(row.frame.height > 0)
      #expect(!row.isHidden)
    }
    // Rows are a gap apart and never overlap: every two entries the same 8 (020349), lines
    // or not.
    for (above, below) in zip(rows, rows.dropFirst()) {
      #expect(abs(below.frame.minY - above.frame.maxY - list.gap) <= 0.5)
    }
  }

  /// Every row is a view, always: far more rows than the window holds are all views, with
  /// no recycling (a transcript the old cap would have trimmed keeps its rows).
  @Test func everyRowIsAViewWhateverTheCount() async throws {
    let list = Fixture()
    list.transcript.maxEntries = PaneRowCap.unbounded
    list.notes(400)
    list.show()
    defer { list.close() }
    try await list.settle()
    #expect(list.transcript.entries.count >= 400)
    #expect(list.rowViews.count == list.expectedRows.count)
    #expect(list.rowViews.count >= 400)
  }

  /// Only the rows near the viewport are the document's subviews: every row in view is
  /// mounted, none far from it is, and a scroll to the top mounts the top's rows and
  /// detaches the end's, the same views (never built again).
  @Test func onlyTheRowsNearTheViewportAreMounted() async throws {
    let list = Fixture()
    list.transcript.maxEntries = PaneRowCap.unbounded
    list.notes(400)
    list.show()
    defer { list.close() }
    try await list.settle()
    let all = list.rowViews
    func check() {
      let mounted = Set(list.mountedRows.map(ObjectIdentifier.init))
      let view = list.clip.bounds
      let height = view.height
      for row in all {
        let ref = ObjectIdentifier(row)
        if row.frame.height > 0, row.frame.maxY > view.minY, row.frame.minY < view.maxY {
          #expect(mounted.contains(ref), "a row in view is mounted")
        }
        if row.frame.maxY < view.minY - 2 * height || row.frame.minY > view.maxY + 2 * height {
          #expect(!mounted.contains(ref), "a row far from view is detached")
        }
      }
      #expect(mounted.count < all.count / 4)
    }
    check()
    list.scrollView.onUserEvent?()
    list.clip.setBoundsOrigin(.zero)
    list.scrollView.reflectScrolledClipView(list.clip)
    check()
    #expect(list.rowViews.map(ObjectIdentifier.init) == all.map(ObjectIdentifier.init))
  }

  /// Entries made before there is a window show once there is one.
  @Test func entriesMadeBeforeTheWindowShowWhenItComes() async throws {
    let list = Fixture()
    list.notes(10)
    #expect(list.rowViews.isEmpty, "nothing is built before there is a width")
    list.show()
    defer { list.close() }
    try await list.settle()
    #expect(list.rowViews.count == list.expectedRows.count)
    #expect(list.rowViews.count >= 10)
  }

  // MARK: Following

  /// Following, every append ends with the viewport at the end, and nothing is told.
  @Test func appendingWhileFollowingKeepsTheViewportAtTheEnd() async throws {
    let list = Fixture()
    list.notes(60)
    list.show()
    defer { list.close() }
    try await list.settle()
    try await list.wait(for: "the end") { list.isAtEnd }
    for round in 0..<3 {
      list.notes(8, from: 200 + round * 10, length: 150)
      try await list.settle("round \(round)")
      try await list.wait(for: "the end after round \(round)") { list.isAtEnd }
    }
    #expect(list.controller.isFollowing)
    try await list.drain()
    #expect(list.changes.isEmpty, "following never changed")
  }

  /// The human scrolls up: held, once, told with the last entry's id.
  @Test func aUserScrollUpHoldsTheTranscript() async throws {
    let list = Fixture()
    list.notes(80)
    list.show()
    defer { list.close() }
    try await list.settle()
    try await list.wait(for: "the end") { list.isAtEnd }
    list.holdMidway()
    #expect(!list.controller.isFollowing)
    let last = try #require(list.transcript.entries.last?.id)
    try await list.drain()
    #expect(list.changes == [Change(held: true, after: last)])
  }

  /// A move that is not his (no event, no live scroll) does not hold it.
  @Test func aMoveThatIsNotHisDoesNotHoldTheTranscript() async throws {
    let list = Fixture()
    list.notes(80)
    list.show()
    defer { list.close() }
    try await list.settle()
    try await list.wait(for: "the end") { list.isAtEnd }
    // Long enough since the controller's own last move for it not to look like his.
    list.clip.setBoundsOrigin(.zero)
    list.scrollView.reflectScrolledClipView(list.clip)
    #expect(list.controller.isFollowing)
    try await list.drain()
    #expect(list.changes.isEmpty)
    list.notes(1, from: 900)
    try await list.settle()
    try await list.wait(for: "the end again") { list.isAtEnd }
  }

  /// Held, an append below leaves the first visible row where it was on screen.
  @Test func appendingWhileHeldKeepsTheFirstVisibleRowWhereItWas() async throws {
    let list = Fixture()
    list.notes(100)
    list.show()
    defer { list.close() }
    try await list.settle()
    list.holdMidway()
    let first = try #require(list.firstVisible)
    let origin = list.clip.bounds.origin.y
    list.notes(6, from: 300, length: 200)
    try await list.settle("the appended rows")
    let after = try #require(list.screenTop(ofRow: first.index))
    #expect(abs(after - first.top) <= 1, "row \(first.index) moved from \(first.top) to \(after)")
    #expect(abs(list.clip.bounds.origin.y - origin) <= 1)
    #expect(!list.controller.isFollowing)
    try await list.drain()
    #expect(list.changes.count == 1, "nothing more was told")
  }

  /// Jump to Latest: back to the end, following, told once; a second call tells nothing.
  @Test func followGoesBackToTheEndAndTellsOnce() async throws {
    let list = Fixture()
    list.notes(100)
    list.show()
    defer { list.close() }
    try await list.settle()
    list.scrollAsUser(to: 0)
    let held = try #require(list.transcript.entries.last?.id)
    try await list.drain()
    #expect(list.changes == [Change(held: true, after: held)])
    list.notes(3, from: 400)
    try await list.settle()
    #expect(!list.isAtEnd)
    list.controller.follow()
    try await list.wait(for: "the end") { list.isAtEnd }
    #expect(list.controller.isFollowing)
    try await list.drain()
    #expect(list.changes == [Change(held: true, after: held), Change(held: false, after: nil)])
    list.controller.follow()
    try await list.drain()
    #expect(list.changes.count == 2, "already following: nothing to tell")
    // And it goes on following.
    list.notes(4, from: 500, length: 120)
    try await list.settle()
    try await list.wait(for: "the end after an append") { list.isAtEnd }
    try await list.drain()
    #expect(list.changes.count == 2)
  }

  /// His own message follows, wherever he had scrolled to.
  @Test func hisOwnSendFollowsWhateverHeScrolledTo() async throws {
    let list = Fixture()
    list.atPrompt()
    list.notes(100)
    list.show()
    defer { list.close() }
    try await list.settle()
    list.holdMidway()
    #expect(!list.controller.isFollowing)
    let before = list.transcript.entries.count
    // At the open prompt a `/` line is filed as an entry of his own.
    _ = list.transcript.submit("/hello there")
    try #require(list.transcript.entries.count == before + 1, "the submission became an entry")
    try await list.settle("his message's row")
    try await list.wait(for: "the end") { list.isAtEnd }
    #expect(list.controller.isFollowing)
    try await list.drain()
    #expect(list.changes.last == Change(held: false, after: nil))
  }

  /// A focus request (an agent switch) pins a following transcript, and leaves a held one.
  @Test func aFocusRequestPinsAFollowingTranscriptAndLeavesAHeldOne() async throws {
    let list = Fixture()
    list.notes(100)
    list.show()
    defer { list.close() }
    try await list.settle()
    try await list.wait(for: "the end") { list.isAtEnd }
    // Off the end by a move that is not his: still following.
    list.clip.setBoundsOrigin(NSPoint(x: 0, y: list.clip.bounds.origin.y - 500))
    list.scrollView.reflectScrolledClipView(list.clip)
    #expect(list.controller.isFollowing && !list.isAtEnd)
    list.transcript.requestFocus()
    try await list.wait(for: "the request to put it at the end") { list.isAtEnd }
    // Held: the viewport stays.
    list.holdMidway()
    let first = try #require(list.firstVisible)
    list.transcript.requestFocus()
    // Nothing to wait for: a request that does nothing has no sign to wait on.
    try await Task.sleep(for: .milliseconds(200))
    list.window.layoutIfNeeded()
    let after = try #require(list.screenTop(ofRow: first.index))
    #expect(abs(after - first.top) <= 1)
    #expect(!list.controller.isFollowing)
  }

  // MARK: Streaming

  /// A reply growing at the end, followed: the viewport stays at the end as it grows.
  @Test func aGrowingReplyKeepsAFollowingViewportAtTheEnd() async throws {
    let list = Fixture()
    list.atPrompt()
    list.notes(60)
    list.show()
    defer { list.close() }
    try await list.settle()
    try await list.wait(for: "the end") { list.isAtEnd }
    let before = list.document.frame.height
    let delta = String(repeating: "streaming words ", count: 12)
    for round in 1...8 {
      list.stream(delta)
      try #require(list.transcript.streamingText != nil, "round \(round) drew")
      try await list.settle("round \(round)'s row")
      try await list.wait(for: "the end after round \(round)") { list.isAtEnd }
    }
    #expect(list.expectedRows.contains(.streaming))
    #expect(list.document.frame.height > before + 50, "the reply grew the document")
    #expect(list.controller.isFollowing)
    try await list.drain()
    #expect(list.changes.isEmpty)
  }

  /// Held, a growing reply below moves nothing on screen.
  @Test func aGrowingReplyLeavesAHeldViewportWhereItWas() async throws {
    let list = Fixture()
    list.atPrompt()
    list.notes(100)
    list.show()
    defer { list.close() }
    try await list.settle()
    list.holdMidway()
    let first = try #require(list.firstVisible)
    let delta = String(repeating: "streaming words ", count: 12)
    for round in 1...5 {
      list.stream(delta)
      try #require(list.transcript.streamingText != nil, "round \(round) drew")
      try await list.settle("round \(round)'s row")
    }
    let after = try #require(list.screenTop(ofRow: first.index))
    #expect(abs(after - first.top) <= 1, "row \(first.index) moved from \(first.top) to \(after)")
    #expect(!list.controller.isFollowing)
    try await list.drain()
    #expect(list.changes.count == 1)
  }

  /// The reply's end: its answer replaces the streaming row, and a following viewport is
  /// still at the end.
  @Test func theAnswerReplacingTheReplyStaysAtTheEnd() async throws {
    let list = Fixture()
    list.atPrompt()
    list.notes(60)
    list.show()
    defer { list.close() }
    try await list.settle()
    try await list.wait(for: "the end") { list.isAtEnd }
    let delta = String(repeating: "streaming words ", count: 12)
    for _ in 1...3 { list.stream(delta) }
    try await list.settle("the reply's row")
    list.transcript.apply(.message(.answer(text: String(repeating: delta, count: 3))))
    try await list.wait(for: "the answer's row") {
      list.transcript.streamingText == nil && list.isLaidOut
    }
    try await list.wait(for: "the end") { list.isAtEnd }
    #expect(!list.expectedRows.contains(.streaming))
    #expect(list.controller.isFollowing)
  }

  // MARK: Width

  /// The document and the rows in view take the pane's width at once; the rest keep theirs
  /// until the width has settled (`widthSettle`), and then are laid out at the new one.
  @Test func aWidthChangeLaysTheRowsOutAtTheNewWidthAfterItSettles() async throws {
    let list = Fixture()
    // Row 0: an answer that wraps when the pane is narrow (a note is one line since macs-5).
    list.atPrompt()
    list.transcript.apply(
      .message(
        .answer(
          text: "a long answer that must wrap when narrow. "
            + String(repeating: "wrap me. ", count: 30))))
    list.notes(40)
    list.show()
    defer { list.close() }
    try await list.settle()
    let wideRowWidth = list.rowWidth
    let wideHeight = try #require(list.rowViews.first).frame.height
    list.window.setContentSize(NSSize(width: 260, height: OutsideStaticTranscriptTests.size.height))
    list.window.layoutIfNeeded()
    // At once: the document is the pane's width, and so is the last row, in view.
    #expect(abs(list.document.frame.width - list.clip.bounds.width) <= 0.5)
    #expect(list.clip.bounds.width < 300)
    let inView = try #require(list.rowViews.last)
    #expect(abs(inView.frame.width - list.rowWidth) <= 0.5, "the rows in view at once")
    // Then, once the width has settled: every row at the new width.
    try await list.wait(for: "the rows at the new width") { list.isAtCurrentWidth }
    #expect(list.rowWidth < wideRowWidth - 100)
    let narrowHeight = try #require(list.rowViews.first).frame.height
    #expect(narrowHeight > wideHeight, "\(wideHeight) pt wide, \(narrowHeight) pt narrow")
    // And back: the height returns.
    list.window.setContentSize(OutsideStaticTranscriptTests.size)
    try await list.wait(for: "the rows wide again") {
      abs(list.rowWidth - wideRowWidth) <= 0.5 && list.isAtCurrentWidth
    }
    let again = try #require(list.rowViews.first).frame.height
    #expect(abs(again - wideHeight) <= 1)
  }

  /// A width that changes again before it settles is laid out at the last width.
  @Test func aWidthChangedAgainBeforeItSettlesIsLaidOutAtTheLast() async throws {
    let list = Fixture()
    list.notes(40)
    list.show()
    defer { list.close() }
    try await list.settle()
    for width in [450, 400, 350, 300] as [CGFloat] {
      list.window.setContentSize(NSSize(width: width, height: OutsideStaticTranscriptTests.size.height))
      list.window.layoutIfNeeded()
    }
    #expect(abs(list.clip.bounds.width - 300) <= 1)
    try await list.wait(for: "the rows at the last width") { list.isAtCurrentWidth }
    #expect(abs(list.rowWidth - StaticTranscriptStack.rowWidth(paneWidth: 300)) <= 1)
  }

  /// Following stays at the end through a width change.
  @Test func aWidthChangeKeepsAFollowingViewportAtTheEnd() async throws {
    let list = Fixture()
    list.notes(60)
    list.show()
    defer { list.close() }
    try await list.settle()
    try await list.wait(for: "the end") { list.isAtEnd }
    list.window.setContentSize(NSSize(width: 280, height: OutsideStaticTranscriptTests.size.height))
    try await list.wait(for: "the rows at the new width") { list.isAtCurrentWidth }
    try await list.wait(for: "the end") { list.isAtEnd }
    #expect(list.controller.isFollowing)
    try await list.drain()
    #expect(list.changes.isEmpty)
  }

  /// Held, a width change leaves the first visible row where it was on screen.
  @Test func aWidthChangeKeepsAHeldViewportOnItsRow() async throws {
    let list = Fixture()
    list.notes(60)
    list.show()
    defer { list.close() }
    try await list.settle()
    list.holdMidway()
    let first = try #require(list.firstVisible)
    list.window.setContentSize(NSSize(width: 280, height: OutsideStaticTranscriptTests.size.height))
    try await list.wait(for: "the rows at the new width") { list.isAtCurrentWidth }
    let after = try #require(list.screenTop(ofRow: first.index))
    #expect(abs(after - first.top) <= 1, "row \(first.index) moved from \(first.top) to \(after)")
    #expect(!list.controller.isFollowing)
  }

  // MARK: The working cog's size

  /// A new cog size (the sidebar's icon size changed, item 131522): the working row is laid
  /// out again to fit the bigger cog, and a following viewport stays at the end.
  @Test func aNewCogSizeLaysTheWorkingRowOutAgainAtTheEnd() async throws {
    let list = Fixture()
    list.transcript.started()
    list.notes(60)
    list.show()
    defer { list.close() }
    try await list.settle()
    try #require(list.expectedRows.last == .working, "the agent is working")
    try await list.wait(for: "the end") { list.isAtEnd }
    let before = try #require(list.rowViews.last).frame.height
    // The large icon size's cog (`RowSlot.cog(.large)`).
    list.controller.setCogSide(18)
    try await list.settle("the working row at its new height")
    let after = try #require(list.rowViews.last).frame.height
    #expect(after >= 18)
    #expect(after >= before)
    try await list.wait(for: "the end") { list.isAtEnd }
    #expect(list.controller.isFollowing)
  }

  /// Held, a new cog size leaves the first visible row where it was on screen.
  @Test func aNewCogSizeKeepsAHeldViewportOnItsRow() async throws {
    let list = Fixture()
    list.transcript.started()
    list.notes(60)
    list.show()
    defer { list.close() }
    try await list.settle()
    try #require(list.expectedRows.last == .working, "the agent is working")
    list.holdMidway()
    let first = try #require(list.firstVisible)
    list.controller.setCogSide(18)
    try await list.settle("the working row at its new height")
    let after = try #require(list.screenTop(ofRow: first.index))
    #expect(abs(after - first.top) <= 1, "row \(first.index) moved from \(first.top) to \(after)")
    #expect(!list.controller.isFollowing)
  }

  // MARK: The window and the pane

  /// Held, out of the window and back: the same row at the same place, and again a turn
  /// later.
  @Test func aHeldTranscriptBackInTheWindowIsWhereItWas() async throws {
    let list = Fixture()
    list.notes(100)
    let container = NSView(frame: NSRect(origin: .zero, size: OutsideStaticTranscriptTests.size))
    list.scrollView.frame = container.bounds
    container.addSubview(list.scrollView)
    list.show(in: container)
    defer { list.close() }
    try await list.settle()
    list.holdMidway()
    let first = try #require(list.firstVisible)
    list.scrollView.removeFromSuperview()
    #expect(list.document.window == nil)
    list.notes(3, from: 700)
    container.addSubview(list.scrollView)
    try await list.settle("the rows added while out")
    let after = try #require(list.screenTop(ofRow: first.index))
    #expect(abs(after - first.top) <= 1, "row \(first.index) moved from \(first.top) to \(after)")
    #expect(!list.controller.isFollowing)
    // Nothing to wait for: the restore runs once more on the next turn; check it held.
    try await Task.sleep(for: .milliseconds(100))
    list.window.layoutIfNeeded()
    let later = try #require(list.screenTop(ofRow: first.index))
    #expect(abs(later - first.top) <= 1, "a turn later: \(first.top) to \(later)")
    try await list.drain()
    #expect(list.changes.count == 1, "held once, nothing more")
  }

  /// A following transcript back in its window is at the end.
  @Test func aFollowingTranscriptBackInTheWindowIsAtTheEnd() async throws {
    let list = Fixture()
    list.notes(80)
    list.show()
    defer { list.close() }
    try await list.settle()
    try await list.wait(for: "the end") { list.isAtEnd }
    let scrollView = list.scrollView
    list.window.contentView = NSView(frame: NSRect(origin: .zero, size: OutsideStaticTranscriptTests.size))
    list.notes(3, from: 700, length: 200)
    list.window.contentView = scrollView
    try await list.settle("the rows added while out")
    try await list.wait(for: "the end") { list.isAtEnd }
    #expect(list.controller.isFollowing)
    try await list.drain()
    #expect(list.changes.isEmpty)
  }

  /// Hidden, nothing is applied; shown, every row is there, following at the end.
  @Test func aHiddenPaneBuildsNothingUntilItIsShown() async throws {
    let list = Fixture()
    list.notes(60)
    list.show()
    defer { list.close() }
    try await list.settle()
    try await list.wait(for: "the end") { list.isAtEnd }
    let before = list.rowViews.count
    list.controller.setShown(false)
    list.notes(5, from: 500)
    // Nothing to wait for: give the observation's turn a chance to (wrongly) build rows.
    try await Task.sleep(for: .milliseconds(200))
    #expect(list.rowViews.count == before, "no rows built while hidden")
    list.controller.setShown(true)
    try await list.settle("every row once shown")
    try await list.wait(for: "the end") { list.isAtEnd }
    #expect(list.rowViews.count == before + 5)
    #expect(list.controller.isFollowing)
  }

  /// Held, hidden and shown: the same row at the same place, rows added meanwhile below it.
  @Test func aHeldTranscriptShownAgainIsWhereItWasHidden() async throws {
    let list = Fixture()
    list.notes(100)
    list.show()
    defer { list.close() }
    try await list.settle()
    list.holdMidway()
    let first = try #require(list.firstVisible)
    list.controller.setShown(false)
    list.notes(5, from: 500, length: 150)
    // Nothing to wait for: nothing is applied while hidden.
    try await Task.sleep(for: .milliseconds(100))
    list.controller.setShown(true)
    try await list.settle("every row once shown")
    let after = try #require(list.screenTop(ofRow: first.index))
    #expect(abs(after - first.top) <= 1, "row \(first.index) moved from \(first.top) to \(after)")
    #expect(!list.controller.isFollowing)
    try await list.drain()
    #expect(list.changes.count == 1)
  }

  // MARK: Remembered places (scroll-position-memory design)

  static let key = AgentLayoutKey(microspace: "/ms", stamp: stamp)

  /// Held, the pane torn down and a new one built over a rebuilt transcript: the same row
  /// at the same place, held, the "N new" count after the same entry.
  @Test func aHeldPlaceComesBackHeldInARebuiltPane() async throws {
    let places = TranscriptPlaces()
    let first = Fixture(places: places, key: Self.key)
    first.replay(1...80)
    first.show()
    try await first.settle()
    first.holdMidway()
    let top = try #require(first.firstVisible)
    first.controller.savePlace()
    first.close()
    #expect(places.memory.place(for: TranscriptPlaces.key(Self.key)) != nil)

    let again = Fixture(places: places, key: Self.key)
    again.replay(1...80)
    again.show()
    defer { again.close() }
    try await again.settle()
    try await again.wait(for: "row \(top.index) back at \(top.top)") {
      guard let now = again.screenTop(ofRow: top.index) else { return false }
      return abs(now - top.top) <= 1
    }
    #expect(!again.controller.isFollowing)
    try await again.drain()
    #expect(again.changes == [Change(held: true, after: again.transcript.entries.last?.id)])
  }

  /// Following, torn down and rebuilt: following at the end, nothing told.
  @Test func aFollowingPlaceComesBackFollowing() async throws {
    let places = TranscriptPlaces()
    let first = Fixture(places: places, key: Self.key)
    first.replay(1...80)
    first.show()
    try await first.settle()
    try await first.wait(for: "the end") { first.isAtEnd }
    first.controller.savePlace()
    first.close()
    #expect(places.memory.place(for: TranscriptPlaces.key(Self.key)) == .following)

    let again = Fixture(places: places, key: Self.key)
    again.replay(1...80)
    again.show()
    defer { again.close() }
    try await again.settle()
    try await again.wait(for: "the end") { again.isAtEnd }
    #expect(again.controller.isFollowing)
    try await again.drain()
    #expect(again.changes.isEmpty)
  }

  // MARK: Show in Transcript, Show in Tool Calls (audit-call-link design, design 133730)

  /// A reveal waiting as the pane is built: the call's row a third of the way down, held,
  /// flashed.
  @Test func aRevealWaitingAsThePaneIsBuiltShowsTheCall() async throws {
    let places = TranscriptPlaces()
    places.reveal("toolu_x", in: TranscriptPlaces.key(Self.key))
    let list = Fixture(places: places, key: Self.key)
    list.replay(1...80, calls: [30: "toolu_x"])
    list.show()
    defer { list.close() }
    try await list.settle()
    let id = try #require(list.transcript.entryID(forCall: "toolu_x"))
    try await list.wait(for: "the call flashed") { list.controller.flashedRow == .entry(id) }
    let index = try #require(list.rowIndex(ofEntry: id))
    try await list.wait(for: "the call a third down") {
      guard let top = list.screenTop(ofRow: index) else { return false }
      return abs(top - list.clip.bounds.height / 3) <= 1
    }
    #expect(!list.controller.isFollowing)
    #expect(!places.hasReveal(for: TranscriptPlaces.key(Self.key)))
    try await list.drain()
    #expect(list.changes == [Change(held: true, after: list.transcript.entries.last?.id)])
  }

  /// A reveal for a pane already built and shown is seen and taken.
  @Test func aRevealForABuiltPaneShowsTheCall() async throws {
    let places = TranscriptPlaces()
    let list = Fixture(places: places, key: Self.key)
    list.replay(1...80, calls: [20: "toolu_y"])
    list.show()
    defer { list.close() }
    try await list.settle()
    try await list.wait(for: "the end") { list.isAtEnd }
    places.reveal("toolu_y", in: TranscriptPlaces.key(Self.key))
    let id = try #require(list.transcript.entryID(forCall: "toolu_y"))
    try await list.wait(for: "the call flashed") { list.controller.flashedRow == .entry(id) }
    #expect(!list.controller.isFollowing)
  }

  /// Show the Call on an agent waiting for approval: his request wins over following the
  /// approval (macs-27; arch, 5 Dec). The call's row is shown and flashed, held there.
  @Test func aRevealWinsOverAnOpenApproval() async throws {
    let places = TranscriptPlaces()
    places.reveal("toolu_x", in: TranscriptPlaces.key(Self.key))
    let list = Fixture(places: places, key: Self.key)
    list.replay(1...80, calls: [30: "toolu_x"])
    list.transcript.apply(.message(.approve(command: "git push", detail: "what git push does")))
    let approvalOpen = if case .approve? = list.transcript.gate { true } else { false }
    try #require(approvalOpen, "precondition: the approval open")
    list.show()
    defer { list.close() }
    try await list.settle()
    let id = try #require(list.transcript.entryID(forCall: "toolu_x"))
    try await list.wait(for: "the call flashed") { list.controller.flashedRow == .entry(id) }
    #expect(!list.controller.isFollowing)
  }

  /// A call earlier than anything that can load: the note, and the transcript as it was.
  @Test func aCallThatCantBeReachedGivesTheNote() async throws {
    let places = TranscriptPlaces()
    places.reveal("toolu_gone", in: TranscriptPlaces.key(Self.key))
    let list = Fixture(places: places, key: Self.key)
    var notes: [String] = []
    list.controller.onNote = { notes.append($0) }
    list.replay(1...80)
    list.show()
    defer { list.close() }
    try await list.settle()
    try await list.wait(for: "the note") { !notes.isEmpty }
    #expect(notes == [StaticTranscriptController.unreachableNote])
    #expect(list.controller.flashedRow == nil)
    #expect(list.controller.isFollowing)
  }

  /// Show in Tool Calls: once the reveal finds the call, the pane is asked for its Tool
  /// Calls tab at the call's entry; a plain reveal asks nothing.
  @Test func aToolCallsRevealOpensTheTabAtTheCall() async throws {
    let places = TranscriptPlaces()
    places.reveal("toolu_x", in: TranscriptPlaces.key(Self.key), toolCalls: true)
    let list = Fixture(places: places, key: Self.key)
    var asked: [Int] = []
    list.pane.showCallDetails = { asked.append($0) }
    list.replay(1...80, calls: [30: "toolu_x"])
    list.show()
    defer { list.close() }
    try await list.settle()
    let id = try #require(list.transcript.entryID(forCall: "toolu_x"))
    try await list.wait(for: "the tab asked for") { asked == [id] }
    #expect(list.controller.flashedRow == .entry(id))
  }

  /// Show in Tool Calls for a call that can't be reached: the note, and no tab.
  @Test func aToolCallsRevealThatCantReachItsCallOpensNoTab() async throws {
    let places = TranscriptPlaces()
    places.reveal("toolu_gone", in: TranscriptPlaces.key(Self.key), toolCalls: true)
    let list = Fixture(places: places, key: Self.key)
    var notes: [String] = []
    var asked: [Int] = []
    list.controller.onNote = { notes.append($0) }
    list.pane.showCallDetails = { asked.append($0) }
    list.replay(1...80)
    list.show()
    defer { list.close() }
    try await list.settle()
    try await list.wait(for: "the note") { !notes.isEmpty }
    #expect(asked.isEmpty)
  }

  /// Earlier entries asked for, then the human scrolls before they come: the reveal is
  /// dropped, and the call, once loaded, is not jumped to.
  @Test func hisScrollDropsARevealStillLoading() async throws {
    let places = TranscriptPlaces()
    places.reveal("toolu_old", in: TranscriptPlaces.key(Self.key))
    let list = Fixture(places: places, key: Self.key)
    list.replay(41...120, omitted: 40)
    list.show()
    defer { list.close() }
    try await list.settle()
    try await list.wait(for: "earlier entries asked for") { list.transcript.isLoadingEarlier }
    list.holdMidway()
    list.more(1...40, calls: [10: "toolu_old"], omitted: 0)
    try await list.settle("the earlier rows")
    // Nothing to wait for: give the arrival a chance to (wrongly) reveal.
    try await Task.sleep(for: .milliseconds(200))
    #expect(list.controller.flashedRow == nil)
  }

  /// In the plain-text mode a reveal only opens the transcript: it is taken, nothing moves.
  @Test func theTextModeDropsAReveal() async throws {
    let places = TranscriptPlaces()
    let list = Fixture(places: places, key: Self.key)
    list.controller.isTextMode = true
    list.replay(1...80, calls: [20: "toolu_t"])
    list.show()
    defer { list.close() }
    try await list.settle()
    places.reveal("toolu_t", in: TranscriptPlaces.key(Self.key))
    try await list.wait(for: "the reveal taken") {
      !places.hasReveal(for: TranscriptPlaces.key(Self.key))
    }
    #expect(list.controller.flashedRow == nil)
    #expect(list.controller.isFollowing)
  }

  // MARK: Hidden, detached by the deck, attached again (094904)

  /// A held transcript hidden, its view taken out of the window (the deck detaches a pane it
  /// has not shown for a while), then put back and shown again: the same row at the same place.
  /// `attachFirst`: the view is back in the window before it is shown (the other order shows
  /// it while it has no window).
  private func detachedAndBack(attachFirst: Bool) async throws {
    let list = Fixture()
    list.notes(100)
    list.show()
    defer { list.close() }
    try await list.settle()
    list.holdMidway()
    let first = try #require(list.firstVisible)
    list.controller.setShown(false)
    list.window.contentView = NSView()
    // Nothing to wait for: the move out of the window has no event to wait on.
    try await Task.sleep(for: .milliseconds(100))
    if attachFirst {
      list.controller.scrollView.frame = NSRect(origin: .zero, size: Self.size)
      list.window.contentView = list.controller.scrollView
      try await Task.sleep(for: .milliseconds(100))
      list.controller.setShown(true)
    } else {
      list.controller.setShown(true)
      list.controller.scrollView.frame = NSRect(origin: .zero, size: Self.size)
      list.window.contentView = list.controller.scrollView
    }
    try await list.settle("every row once back")
    try await list.drain()
    try await list.wait(for: "row \(first.index) back at \(first.top)") {
      guard let now = list.screenTop(ofRow: first.index) else { return false }
      return abs(now - first.top) <= 1
    }
    #expect(!list.controller.isFollowing)
  }

  @Test func aHeldTranscriptDetachedWhileHiddenAndAttachedThenShownIsWhereItWas() async throws {
    try await detachedAndBack(attachFirst: true)
  }

  @Test func aHeldTranscriptDetachedWhileHiddenAndShownThenAttachedIsWhereItWas() async throws {
    try await detachedAndBack(attachFirst: false)
  }
}
