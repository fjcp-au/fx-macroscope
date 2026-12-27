import AppKit
import MacroHarness
import MacsModel
import MacsTestSupport
import MicroProtocol
import QuartzCore
import SwiftUI
import Testing

@testable import fx_macroscope
@testable import MacsTerminal

/// Round 9 (22 Nov), scroll B: the tracking-area and cursor-rect upkeep while the static
/// transcript scrolls (macs/tester, from arch's `20261121112201-arch-macs` and its scroll
/// sample, `macs-scroll-static.txt`). Since AppKit 3 the pane holds no hosting view over
/// the transcript, so its moves are the transcript's own (the old move filter is gone).
///
/// - **The pane is built as the app builds it** (as the deleted `OutsideTranscriptHitTestTests.shown` built it): a
///   `ProtocolPane` whose view is an `NSHostingView` over `AgentPaneBody`, with the
///   AppKit transcript in it, as the window's content view.
/// - **A tracking area "covers the transcript"** when its rect, in window coordinates,
///   holds a point inside the transcript's scroll view, away from its edges (so a legacy
///   scroller's own strip does not count).
///
/// Host-only: it needs a real window.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideStaticTranscriptMouseTests {
  typealias SilentChannel = OutsideTranscriptSnapshotTests.SilentChannel

  /// Whether the pane is shown (`paneShown`), for the test to flip.
  @MainActor @Observable final class Shown {
    var isShown = true
  }

  /// The app's transcript view, under a `paneShown` the test holds.
  struct Root: View {
    let pane: ProtocolPane
    let flag: Shown

    var body: some View {
      AgentPaneBody(pane: pane)
        .environment(\.controlActiveState, .key)
        .environment(\.paneShown, flag.isShown)
    }
  }

  /// A `QuietWindow` (off-screen, never takes focus; the same overrides) that counts the
  /// calls AppKit makes to keep its cursor rects. `QuietWindow` can't be subclassed outside
  /// `MacsTestSupport`, so this one repeats what it does, for the tests that need the counts.
  final class CountingWindow: NSWindow {
    var invalidations = 0
    var discards = 0
    var resets = 0
    var total: Int { invalidations + discards + resets }

    override init(
      contentRect: NSRect, styleMask style: NSWindow.StyleMask,
      backing backingStoreType: NSWindow.BackingStoreType, defer flag: Bool
    ) {
      super.init(contentRect: contentRect, styleMask: style, backing: backingStoreType, defer: flag)
      isReleasedWhenClosed = false
      animationBehavior = .none
      park()
    }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func orderFront(_ sender: Any?) {
      park()
      super.orderFront(sender)
    }

    private func park() {
      if !QuietWindow.staysOnScreen, frame.origin.x > -10_000 {
        setFrameOrigin(QuietWindow.offscreenOrigin)
      }
    }

    override func invalidateCursorRects(for view: NSView) {
      invalidations += 1
      super.invalidateCursorRects(for: view)
    }

    override func discardCursorRects() {
      discards += 1
      super.discardCursorRects()
    }

    override func resetCursorRects() {
      resets += 1
      super.resetCursorRects()
    }
  }

  /// A tracking area, as the window sees it.
  struct Area: CustomStringConvertible {
    var view: NSView
    var area: NSTrackingArea
    /// In window coordinates.
    var rect: NSRect

    var owner: String { area.owner.map { String(describing: type(of: $0)) } ?? "nil" }
    var isHostingViewsOwn: Bool {
      (area.owner as? NSView) === view && String(describing: type(of: view)).contains("HostingView")
    }
    var asksForMoves: Bool { area.options.contains(.mouseMoved) }

    var description: String {
      "\(String(describing: type(of: view))) owner \(owner) options "
        + TrackingAreaLog.words(area.options) + " rect \(rect)"
    }
  }

  /// A pane at rest in the app's shape, drawn with the static list, in a window.
  struct Scene {
    var pane: ProtocolPane
    var window: CountingWindow
    var scrollView: TranscriptScrollView
    var document: StaticTranscriptDocument
  }

  private func wait(
    for what: String, seconds: Double = 5, until done: () -> Bool
  ) async throws {
    let deadline = ContinuousClock.now + .seconds(seconds)
    while !done() {
      try #require(ContinuousClock.now < deadline, "\(what): not within \(seconds) s")
      try await Task.sleep(for: .milliseconds(50))
    }
  }

  private func firstView<V: NSView>(_ type: V.Type, in view: NSView) -> V? {
    if let match = view as? V { return match }
    return view.subviews.lazy.compactMap { firstView(type, in: $0) }.first
  }

  /// The mix a working transcript has: answers with a list and inline code, and finished
  /// tool rows; at rest, so nothing animates.
  private func shown(entries count: Int = 120) async throws -> Scene {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let flag = Shown()
    let pane = ProtocolPane {
      NSHostingView(rootView: Root(pane: $0, flag: flag))
    }
    pane.agentChannel = { SilentChannel() }
    pane.start(LaunchCommand(executable: "/usr/bin/true", arguments: [], environment: [:]))
    pane.receive(.output(.message(.title(activity: .working))))
    var index = 0
    while pane.transcript.entries.count < count, index < count * 4 {
      switch index % 3 {
      case 0:
        let text =
          "Reply \(index): a paragraph with `inline code` and **bold** words.\n\n"
          + "- one point\n- another point\n\nA closing line."
        pane.receive(.output(.message(.answer(text: text))))
      default:
        let call = "call-\(index)"
        let name = index % 3 == 1 ? "READ FILE" : "RUN SHELL"
        pane.receive(
          .output(
            .message(
              .toolBanner(name: name, args: "Sources/file\(index).swift", attention: .plain, call: call))))
        pane.receive(
          .output(.message(.toolResult(tool: "read-file", ok: true, summary: "42 lines", call: call))))
      }
      index += 1
    }
    pane.receive(.output(.message(.title(activity: .idle))))
    let window = CountingWindow(
      contentRect: NSRect(x: 100, y: 100, width: 700, height: 600),
      styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    window.contentView = pane.view
    window.orderFront(nil)
    var scene: Scene?
    try await wait(for: "the static transcript in the window") {
      window.layoutIfNeeded()
      window.displayIfNeeded()
      guard let scroll = firstView(TranscriptScrollView.self, in: pane.view),
        let document = scroll.documentView as? StaticTranscriptDocument,
        // Only the rows near the viewport are mounted; the cells (113518) are taller than the
        // old chips, so fewer fit than the 20 this once asked for.
        document.subviews.count >= 10, document.frame.height > scroll.contentView.bounds.height
      else { return false }
      scene = Scene(pane: pane, window: window, scrollView: scroll, document: document)
      return true
    }
    return try #require(scene)
  }

  // MARK: What is over the transcript

  /// Points inside the transcript's scroll view, in window coordinates: the middle and four
  /// points inset from the corners (clear of a scroller's strip and the edges).
  private func probes(_ scene: Scene) -> [NSPoint] {
    let frame = scene.scrollView.convert(scene.scrollView.bounds, to: nil)
    let inset: CGFloat = 40
    let box = frame.insetBy(dx: inset, dy: inset)
    return [
      NSPoint(x: frame.midX, y: frame.midY), NSPoint(x: box.minX, y: box.minY),
      NSPoint(x: box.maxX, y: box.minY), NSPoint(x: box.minX, y: box.maxY),
      NSPoint(x: box.maxX, y: box.maxY),
    ]
  }

  /// Every tracking area under the window's content view that is not in the transcript's
  /// own document, with its rect in window coordinates.
  private func areas(in scene: Scene) -> [Area] {
    var found: [Area] = []
    func visit(_ view: NSView) {
      if view === scene.document { return }
      for area in view.trackingAreas {
        let rect = area.options.contains(.inVisibleRect) ? view.visibleRect : area.rect
        found.append(Area(view: view, area: area, rect: view.convert(rect, to: nil)))
      }
      view.subviews.forEach(visit)
    }
    if let content = scene.window.contentView { visit(content) }
    return found
  }

  /// The areas that hold a point over the transcript.
  private func covering(_ areas: [Area], _ scene: Scene) -> [Area] {
    let points = probes(scene)
    return areas.filter { area in points.contains { area.rect.contains($0) } }
  }

  private func describe(_ areas: [Area]) -> String {
    areas.isEmpty ? "none" : "\n  " + areas.map(\.description).joined(separator: "\n  ")
  }

  /// The areas under the transcript's own scroll view and document: none, and still none
  /// after the document has scrolled and the window has been laid out again.
  @Test func nothingInsideTheTranscriptTracksAndItsScrollViewHasNoCursor() async throws {
    let scene = try await shown()
    defer { scene.window.close() }
    func walk(_ view: NSView, _ visit: (NSView) -> Void) {
      visit(view)
      view.subviews.forEach { walk($0, visit) }
    }
    walk(scene.document) { view in
      #expect(view.trackingAreas.isEmpty, "\(type(of: view)) in the document has an area")
    }
    #expect(scene.scrollView.documentCursor == nil, "a document cursor means cursor rects over every row")
    // Scrolled: the document does not grow areas, the scroll view no cursor.
    let clip = scene.scrollView.contentView
    clip.setBoundsOrigin(NSPoint(x: 0, y: 0))
    scene.scrollView.reflectScrolledClipView(clip)
    scene.window.layoutIfNeeded()
    scene.window.displayIfNeeded()
    walk(scene.document) { view in
      #expect(view.trackingAreas.isEmpty, "\(type(of: view)) in the document, after a scroll")
    }
    #expect(scene.scrollView.documentCursor == nil)
  }

  /// A hit test at a point over the transcript, from the window's content view (what a
  /// pointer move starts with), is the transcript's scroll view or something inside it: no
  /// SwiftUI view stands in the way. Expected to hold already at 1.163.0 (the document
  /// answers for itself); it guards the fixes from moving the transcript under SwiftUI.
  @Test func aHitTestOverTheTranscriptLandsOnItsScrollView() async throws {
    let scene = try await shown()
    defer { scene.window.close() }
    guard let content = scene.window.contentView, let parent = content.superview else {
      Issue.record("the window has no content view")
      return
    }
    for window in probes(scene) {
      let point = parent.convert(window, from: nil)
      let hit = content.hitTest(point)
      #expect(
        hit === scene.scrollView || hit?.isDescendant(of: scene.scrollView) == true,
        "at \(window): \(hit.map { String(describing: type(of: $0)) } ?? "nil")")
    }
  }

  // MARK: Scroll B: upkeep while the transcript scrolls

  /// One step of scrolling as the human does it, then what AppKit and Core Animation would do
  /// for it before the next frame (a layout, a display, a commit, a turn).
  private func scroll(_ window: NSWindow, _ scroll: NSScrollView, to offset: CGFloat) async {
    (scroll as? TranscriptScrollView)?.onUserEvent?()
    let clip = scroll.contentView
    clip.setBoundsOrigin(NSPoint(x: clip.bounds.origin.x, y: offset))
    scroll.reflectScrolledClipView(clip)
    window.layoutIfNeeded()
    window.displayIfNeeded()
    CATransaction.flush()
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
      DispatchQueue.main.async { continuation.resume() }
    }
  }

  /// The offsets of a trip down the document and back, a step apiece.
  private func trip(_ scroll: NSScrollView, step: CGFloat = 90) -> [CGFloat] {
    let end = max(0, (scroll.documentView?.frame.height ?? 0) - scroll.contentView.bounds.height)
    var down = Array(stride(from: CGFloat(0), through: end, by: step))
    if down.last != end { down.append(end) }
    return down + down.reversed()
  }

  /// A few turns for what a layout settling starts (the first display of a new window
  /// invalidates cursor rects and updates areas once): after them, the counts are the
  /// steady state's.
  private func quiesce(_ scene: Scene) async {
    for _ in 0..<5 {
      scene.window.layoutIfNeeded()
      scene.window.displayIfNeeded()
      CATransaction.flush()
      await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
        DispatchQueue.main.async { continuation.resume() }
      }
    }
  }

  /// The number of tracking areas in the window does not change while the transcript
  /// scrolls: none is added, none removed (the scroll sample's upkeep rebuilds them).
  /// Expected red at 1.163.0 only if something rebuilds them on a scroll; it may already
  /// hold, and then the sample (`displayCycleUpdateStructuralRegions`) is about the walk,
  /// not the count; see the next two tests.
  @Test func scrollingChangesNoTrackingAreaCount() async throws {
    let scene = try await shown()
    defer { scene.window.close() }
    await quiesce(scene)
    let rest = areas(in: scene).count
    var counts: [CGFloat: Int] = [:]
    for offset in trip(scene.scrollView) {
      await scroll(scene.window, scene.scrollView, to: offset)
      counts[offset] = areas(in: scene).count
    }
    for (offset, count) in counts.sorted(by: { $0.key < $1.key }) {
      #expect(count == rest, "at \(offset): \(count) tracking areas, \(rest) at rest")
    }
  }

  /// No cursor rect is discarded or reset while the transcript scrolls
  /// (`updateTrackingAreasWithInvalidCursorRects`, `setCursorForMouseLocation`). Expected
  /// red at 1.163.0 if AppKit invalidates them on every scroll frame; green with engineer-4's
  /// fix. (It passes vacuously if this window never invalidates any: the control below says
  /// the counters work.)
  @Test func scrollingInvalidatesNoCursorRects() async throws {
    let scene = try await shown()
    defer { scene.window.close() }
    await quiesce(scene)
    let before = (scene.window.invalidations, scene.window.discards, scene.window.resets)
    for offset in trip(scene.scrollView) {
      await scroll(scene.window, scene.scrollView, to: offset)
    }
    // Not `invalidations`: AppKit invalidates a view's cursor rects as `mount()` attaches it
    // (75 to 485 over this trip in the 1.164.0 integration run). The rows add no rects, so
    // each costs a call (engineer-4 measured it cheap), and it scales with the rows mounted
    // on the way, not with the scrollback.
    _ = before.0
    #expect(scene.window.discards == before.1, "cursor rects discarded while scrolling")
    #expect(scene.window.resets == before.2, "cursor rects reset while scrolling")
  }

  /// The control for the test above: the window's counters do count.
  @Test func theWindowCountsCursorRectInvalidations() async throws {
    let scene = try await shown()
    defer { scene.window.close() }
    await quiesce(scene)
    let before = scene.window.invalidations
    scene.window.invalidateCursorRects(for: scene.scrollView)
    #expect(scene.window.invalidations == before + 1)
  }

  /// A view standing over the transcript (as the pane's view is in the window) is not asked
  /// to update its tracking areas, or to reset its cursor rects, while the transcript
  /// scrolls: the transcript alone in an AppKit container, with nothing of SwiftUI about
  /// it. Expected green with engineer-4's fix; red at 1.163.0 if AppKit walks the ancestors
  /// on every scroll frame.
  @Test func anAncestorIsNotAskedToUpdateItsTrackingAreasWhileTheTranscriptScrolls() async throws {
    final class Container: NSView {
      var updates = 0
      var resets = 0
      override func updateTrackingAreas() {
        updates += 1
        super.updateTrackingAreas()
      }
      override func resetCursorRects() {
        resets += 1
        super.resetCursorRects()
      }
    }
    let list = OutsideStaticTranscriptTests.Fixture()
    list.notes(120)
    let container = Container(frame: NSRect(origin: .zero, size: OutsideStaticTranscriptTests.size))
    list.scrollView.frame = container.bounds
    list.scrollView.autoresizingMask = [.width, .height]
    container.addSubview(list.scrollView)
    list.show(in: container)
    defer { list.close() }
    try await list.settle()
    for _ in 0..<5 {
      list.window.layoutIfNeeded()
      list.window.displayIfNeeded()
      try await list.drain()
    }
    let before = (container.updates, container.resets)
    for offset in trip(list.scrollView) {
      await scroll(list.window, list.scrollView, to: offset)
    }
    #expect(container.updates == before.0, "the container updated its tracking areas while scrolling")
    #expect(container.resets == before.1, "the container reset its cursor rects while scrolling")
  }
}
