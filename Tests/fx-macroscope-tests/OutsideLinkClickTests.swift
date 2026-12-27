import AppKit
import MacsModel
import MacsSharedCore
import MacsTerminal
import MacsTestSupport
import MicroProtocol
import Testing

@testable import fx_macroscope

/// Clicks on links with modifier keys (045514), in real windows: what `LinkClickTests` can't
/// reach without one.
///
/// - **The focus:** a ⌘-clicked link's column leaves the keyboard focus where it was; a
///   ⇧⌘-clicked one's column takes it, once its text view is drawn
///   (`ActiveColumnMarkerView.takeFocus`, which tries again while it isn't).
/// - **⇧⌘ with a selection:** in the formatted transcript, the markdown viewer and the Mailer
///   pane's lines, it follows the link and never extends the selection; ⇧ alone still
///   extends it and follows nothing.
/// - **The keys:** each press carries its own (`NSEvent.mouseEvent`); the link's open gets
///   its click from the keys held now (`LinkClick.current`), which a test can't set, so only
///   that it opened is checked here.
///
/// Host-only: it needs a real window.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideLinkClickTests {
  typealias Fixture = OutsideStaticTranscriptTests.Fixture
  typealias Links = OutsideStaticTranscriptClicksTests.Links

  // MARK: Helpers

  private func wait(for what: String, until done: () -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(5)
    while !done() {
      try #require(ContinuousClock.now < deadline, "\(what): not within 5 s")
      try await Task.sleep(for: .milliseconds(20))
    }
  }

  private func mouse(
    _ type: NSEvent.EventType, at point: NSPoint, in window: NSWindow,
    keys: NSEvent.ModifierFlags = [], clicks: Int = 1
  ) throws -> NSEvent {
    try #require(
      NSEvent.mouseEvent(
        with: type, location: point, modifierFlags: keys,
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
        context: nil, eventNumber: 0, clickCount: clicks, pressure: type == .leftMouseDown ? 1 : 0))
  }

  /// A press at `point` (window coordinates) with `keys`, handed to `handle`: its release is
  /// queued first, for a press that tracks the mouse, and one left queued is taken after.
  private func press(
    at point: NSPoint, in window: NSWindow, keys: NSEvent.ModifierFlags, _ handle: (NSEvent) -> Void
  ) throws {
    NSApp.postEvent(try mouse(.leftMouseUp, at: point, in: window, keys: keys), atStart: false)
    handle(try mouse(.leftMouseDown, at: point, in: window, keys: keys))
    _ = NSApp.nextEvent(matching: .leftMouseUp, until: .distantPast, inMode: .default, dequeue: true)
  }

  /// The middle of a text view's first link, in its window's coordinates.
  private func linkPoint(in textView: NSTextView) throws -> NSPoint {
    let storage = try #require(textView.textStorage)
    let container = try #require(textView.textContainer)
    textView.layoutManager?.ensureLayout(for: container)
    var found: NSRange?
    storage.enumerateAttribute(.link, in: NSRange(location: 0, length: storage.length)) {
      value, range, stop in
      if value != nil {
        found = range
        stop.pointee = true
      }
    }
    let range = try #require(found, "the text has a link")
    let middle = NSRange(location: range.location + range.length / 2, length: 1)
    let onScreen = textView.firstRect(forCharacterRange: middle, actualRange: nil)
    let window = try #require(textView.window)
    let rect = window.convertFromScreen(onScreen)
    return NSPoint(x: rect.midX, y: rect.midY)
  }

  /// A window showing `view` alone, at `size`.
  private func hostWindow(showing view: NSView, size: NSSize) -> QuietWindow {
    let window = quietWindow(size: size, styleMask: [.titled, .resizable])
    window.isReleasedWhenClosed = false
    view.frame = NSRect(origin: .zero, size: size)
    window.contentView = view
    window.makeKeyAndOrderFront(nil)
    return window
  }

  // MARK: The focus

  /// The window of a column test: a text view on the left with the focus, and a column's
  /// marker on the right, empty until the test draws its text view.
  @MainActor
  private final class Columns {
    let window: QuietWindow
    let root = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 300))
    let here = NSTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 300))
    let marker = ActiveColumnMarkerView(frame: NSRect(x: 300, y: 0, width: 300, height: 300))
    let columnText = NSTextView(frame: NSRect(x: 300, y: 0, width: 300, height: 300))
    var focusedCount = 0

    init() {
      window = quietWindow(size: root.frame.size, styleMask: [.titled, .resizable])
      window.isReleasedWhenClosed = false
      root.addSubview(here)
      root.addSubview(marker)
      window.contentView = root
      window.makeKeyAndOrderFront(nil)
      window.makeFirstResponder(here)
      marker.focused = { [weak self] in self?.focusedCount += 1 }
    }

    /// The column's text view, drawn now.
    func drawColumn() { root.addSubview(columnText) }
  }

  /// ⌘: the column is opened and drawn, and its marker asked for no focus
  /// (`.contentPanel(focus: false)`); the focus stays put.
  @Test func aCommandClickedColumnLeavesTheFocusWhereItWas() async throws {
    let columns = Columns()
    defer { columns.window.close() }
    columns.drawColumn()
    ActiveColumnMarker(
      activate: {}, deactivate: {}, focus: false,
      focused: { [weak columns] in columns?.focusedCount += 1 }
    ).apply(to: columns.marker)
    try await Task.sleep(for: .milliseconds(ActiveColumnMarkerView.focusTryLimit * 50 + 200))
    #expect(columns.window.firstResponder === columns.here)
    #expect(columns.focusedCount == 0)
  }

  /// ⇧⌘: the column takes the focus once its text view is drawn, a few tries in; `focused`
  /// is told once.
  @Test func aShiftCommandClickedColumnTakesTheFocusOnceDrawn() async throws {
    let columns = Columns()
    defer { columns.window.close() }
    columns.marker.takeFocus()
    // Not drawn yet: the first tries find nothing, and the focus stays.
    try await Task.sleep(for: .milliseconds(120))
    #expect(columns.window.firstResponder === columns.here)
    #expect(columns.focusedCount == 0)
    columns.drawColumn()
    try await wait(for: "the column's text view to take the focus") {
      columns.window.firstResponder === columns.columnText
    }
    try await wait(for: "focused") { columns.focusedCount == 1 }
    try await Task.sleep(for: .milliseconds(200))
    #expect(columns.focusedCount == 1, "told once")
  }

  /// ⇧⌘ on a column with nothing that takes typing: it gives up, says so, and leaves the
  /// focus.
  @Test func aColumnWithNothingToFocusGivesUpAndLeavesTheFocus() async throws {
    let columns = Columns()
    defer { columns.window.close() }
    columns.marker.takeFocus()
    try await wait(for: "the tries to end") { columns.focusedCount == 1 }
    #expect(columns.window.firstResponder === columns.here)
  }

  // MARK: ⇧⌘ with a selection: the formatted transcript

  /// The microspace the answer's file link resolves against.
  private let base = URL(fileURLWithPath: "/tmp/link-click-ms", isDirectory: true)
  /// The answer's file: one the viewer shows (`isViewerFile`), so the link policy opens it in
  /// a viewer although it isn't on disk.
  private var notes: URL { base.appendingPathComponent("docs/notes.md") }

  /// What the link policy sends past the viewers (`LinkOpener`): opened, revealed or
  /// refused, recorded rather than beeped, so a wrong route shows.
  @MainActor
  final class Elsewhere {
    var routes: [String] = []

    var opener: LinkOpener {
      LinkOpener(
        open: { [unowned self] in routes.append("open \($0.path)") },
        reveal: { [unowned self] in routes.append("reveal \($0.path)") },
        refuse: { [unowned self] in routes.append("refuse") })
    }
  }

  /// A transcript showing an answer with a file link after a word ("See [the notes](docs/
  /// notes.md) first."), with selection on, settled; its row, the link's middle and its
  /// first character's, in the document's coordinates. Not a viewer notice: its link is the
  /// whole line.
  private func answer(
    _ recorder: Links, _ elsewhere: Elsewhere
  ) async throws -> (Fixture, link: CGPoint, start: CGPoint) {
    let list = Fixture()
    list.controller.selection.isEnabled = { true }
    list.controller.linkOpener = elsewhere.opener
    list.pane.launchCommand = LaunchCommand(
      executable: "/usr/bin/true", arguments: [], environment: [:], currentDirectory: base)
    var links = recorder.links
    let notesPath = notes.path
    links.isViewerFile = { $0.path == notesPath }
    list.pane.viewerLinks = links
    list.atPrompt()
    list.transcript.apply(.message(.answer(text: "See [the notes](docs/notes.md) first.")))
    list.show()
    try await list.settle()
    let id = try #require(list.transcript.entries.last?.id)
    let index = try #require(list.expectedRows.firstIndex(of: .entry(id)), "the answer has a row")
    let row = list.rowViews[index]
    let selectable = try #require(row as? any StaticSelectableRow)
    for piece in selectable.selectionPieces {
      var found: NSRange?
      piece.string.enumerateAttribute(StaticLink.key, in: NSRange(location: 0, length: piece.length)) {
        value, range, stop in
        if value is StaticLink {
          found = range
          stop.pointee = true
        }
      }
      guard let range = found, range.location > 0 else { continue }
      let layout = StaticTextLayout(piece.string, width: piece.rect.width)
      let linkRect = try #require(layout.rects(for: range).first)
      let firstRect = try #require(layout.rects(for: NSRange(location: 0, length: 1)).first)
      func inDocument(_ rect: CGRect) -> CGPoint {
        CGPoint(x: row.frame.minX + piece.rect.minX + rect.midX, y: row.frame.minY + piece.rect.minY + rect.midY)
      }
      return (list, inDocument(linkRect), inDocument(firstRect))
    }
    list.close()
    Issue.record("no piece with text before its link")
    throw CancellationError()
  }

  /// A press through `handleMouseDown`, as the scroll view hands it on.
  private func press(
    _ list: Fixture, at point: CGPoint, keys: NSEvent.ModifierFlags
  ) throws {
    let inWindow = list.document.convert(point, to: nil)
    try press(at: inWindow, in: list.window, keys: keys) { event in
      #expect(list.controller.selection.handleMouseDown(event))
    }
  }

  @Test func inTheTranscriptShiftCommandFollowsTheLinkAndDoesntExtend() async throws {
    let recorder = Links()
    let elsewhere = Elsewhere()
    let (list, link, start) = try await answer(recorder, elsewhere)
    defer { list.close() }
    let selection = list.controller.selection
    // No mouse selection in the transcript (020349): a double-click selects nothing.
    selection.begin(at: start, clickCount: 2, shift: false)
    selection.end()
    #expect(selection.selectedText.isEmpty, "a double-click selects nothing")
    try press(list, at: link, keys: [.shift, .command])
    #expect(recorder.opened == [notes.path], "followed, in a viewer")
    #expect(elsewhere.routes.isEmpty)
    #expect(selection.selectedText.isEmpty, "never a selection")
  }

  @Test func inTheTranscriptShiftAloneExtendsAndFollowsNothing() async throws {
    let recorder = Links()
    let elsewhere = Elsewhere()
    let (list, link, start) = try await answer(recorder, elsewhere)
    defer { list.close() }
    let selection = list.controller.selection
    // ⌘A is the one way to a selection now (020349); ⇧ then extends it, following nothing.
    selection.selectAll()
    let all = selection.selectedText
    #expect(!all.isEmpty, "everything selected")
    _ = start
    try press(list, at: link, keys: [.shift])
    #expect(selection.selectedText.contains("the"), "the link's text is in the selection")
    #expect(recorder.opened.isEmpty)
    #expect(elsewhere.routes.isEmpty)
  }

  // MARK: ⇧⌘ with a selection: the markdown viewer

  /// A viewer's page showing a link after a few words, in a window, "Some" selected.
  private func viewerPage() -> (MarkdownDocumentView, QuietWindow, opened: () -> [String]) {
    let page = MarkdownDocumentView()
    final class Opened { var links: [String] = [] }
    let opened = Opened()
    page.open = { link, _ in opened.links.append(link) }
    let window = hostWindow(showing: page, size: NSSize(width: 600, height: 300))
    page.show(markdown: "Some words, then [the other page](docs/other.md) to read.", revision: 1)
    page.layoutSubtreeIfNeeded()
    page.pageTextView.setSelectedRange(NSRange(location: 0, length: 4))
    return (page, window, { opened.links })
  }

  @Test func inTheViewerShiftCommandFollowsTheLinkAndKeepsTheSelection() throws {
    let (page, window, opened) = viewerPage()
    defer { window.close() }
    let textView = page.pageTextView
    let point = try linkPoint(in: textView)
    try press(at: point, in: window, keys: [.shift, .command]) { textView.mouseDown(with: $0) }
    #expect(opened() == ["docs/other.md"])
    #expect(textView.selectedRange() == NSRange(location: 0, length: 4), "not extended")
  }

  @Test func inTheViewerShiftAloneExtendsAndFollowsNothing() throws {
    let (page, window, opened) = viewerPage()
    defer { window.close() }
    let textView = page.pageTextView
    let point = try linkPoint(in: textView)
    try press(at: point, in: window, keys: [.shift]) { textView.mouseDown(with: $0) }
    #expect(opened().isEmpty)
    #expect(textView.selectedRange().location == 0)
    #expect(textView.selectedRange().length > 4, "extended")
  }

  // MARK: ⇧⌘ with a selection: the Mailer pane's lines

  /// A Mailer attention line naming a file as a link, in a window, "Mail" selected.
  private func mailerLine() -> (AttentionLineView, QuietWindow, opened: () -> [String]) {
    let text = NSMutableAttributedString(string: "Mail from arch: see notes.md soon")
    let range = (text.string as NSString).range(of: "notes.md")
    text.addAttribute(.link, value: URL(fileURLWithPath: "/ms/notes.md"), range: range)
    let line = AttentionLineView(text)
    final class Opened { var paths: [String] = [] }
    let opened = Opened()
    line.onOpen = { path, _ in opened.paths.append(path) }
    let window = hostWindow(showing: line, size: NSSize(width: 500, height: 60))
    line.layoutSubtreeIfNeeded()
    line.setSelectedRange(NSRange(location: 0, length: 4))
    return (line, window, { opened.paths })
  }

  @Test func inTheMailerShiftCommandFollowsTheLinkAndKeepsTheSelection() throws {
    let (line, window, opened) = mailerLine()
    defer { window.close() }
    let point = try linkPoint(in: line)
    try press(at: point, in: window, keys: [.shift, .command]) { line.mouseDown(with: $0) }
    #expect(opened() == ["/ms/notes.md"])
    #expect(line.selectedRange() == NSRange(location: 0, length: 4), "not extended")
  }

  @Test func inTheMailerShiftAloneExtendsAndFollowsNothing() throws {
    let (line, window, opened) = mailerLine()
    defer { window.close() }
    let point = try linkPoint(in: line)
    try press(at: point, in: window, keys: [.shift]) { line.mouseDown(with: $0) }
    #expect(opened().isEmpty)
    #expect(line.selectedRange().location == 0)
    #expect(line.selectedRange().length > 4, "extended")
  }
}
