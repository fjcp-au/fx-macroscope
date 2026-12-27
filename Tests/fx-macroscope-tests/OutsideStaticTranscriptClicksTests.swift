import AppKit
import MacroHarness
import MacsModel
import MacsShared
import MacsSharedCore
import MacsTestSupport
import MicroProtocol
import Testing

@testable import MacsTerminal
@testable import fx_macroscope

/// The static transcript's clicks and context menu (backlog 20261121114153–56, UX wave 2's
/// S1), in a real window, on `OutsideStaticTranscriptTests.Fixture`: the container finds the
/// row under the point and asks it what is there (`StaticTranscriptController.target(at:)`,
/// `click(at:)`, `menu(at:)`), with the rows still taking no events.
///
/// - **A link's point** is found as the container finds a link: through the row's text
///   pieces (`StaticSelectableRow`) and the piece's layout (`StaticTextLayout.rects`).
/// - **A web link is never clicked here** (it would open the browser): its target is checked
///   instead. A viewer link is clicked, into a recording `ViewerLinks`.
///
/// Host-only: it needs a real window.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideStaticTranscriptClicksTests {
  typealias Fixture = OutsideStaticTranscriptTests.Fixture

  /// The middle of the first link drawn in `row` whose target `matches`, in the document's
  /// coordinates.
  private func linkPoint(in row: NSView, matching matches: (StaticLink.Target) -> Bool) -> CGPoint? {
    guard let selectable = row as? any StaticSelectableRow else { return nil }
    for piece in selectable.selectionPieces {
      var found: NSRange?
      piece.string.enumerateAttribute(
        StaticLink.key, in: NSRange(location: 0, length: piece.length)
      ) { value, range, stop in
        if let link = value as? StaticLink, matches(link.target) {
          found = range
          stop.pointee = true
        }
      }
      guard let range = found,
        let rect = StaticTextLayout(piece.string, width: piece.rect.width).rects(for: range).first
      else { continue }
      return CGPoint(
        x: row.frame.minX + piece.rect.minX + rect.midX, y: row.frame.minY + piece.rect.minY + rect.midY)
    }
    return nil
  }

  /// The row view of the entry with `id`.
  private func rowView(_ list: Fixture, entry id: Int) throws -> NSView {
    let index = try #require(list.expectedRows.firstIndex(of: .entry(id)), "entry \(id) has a row")
    return list.rowViews[index]
  }

  private func lastEntryID(_ list: Fixture) throws -> Int {
    try #require(list.transcript.entries.last?.id)
  }

  /// The menu's Copy items: the greyed lines and the separator above them left out.
  private func titles(_ menu: NSMenu?) -> [String] {
    menu?.items.filter { $0.isEnabled && !$0.isSeparatorItem }.map(\.title) ?? []
  }

  /// A pasteboard of the test's own, so the suite never touches the general one.
  private func privateBoard() -> NSPasteboard {
    NSPasteboard(name: NSPasteboard.Name("fx-macroscope-tests-\(UUID().uuidString)"))
  }

  /// Performs each of the menu's items in turn, as a click on it does, and reads what it
  /// put on `board` (nil: nothing): by title (20261123005900: every item copied nothing).
  private func performEach(_ menu: NSMenu?, board: NSPasteboard) throws -> [String: String?] {
    let menu = try #require(menu)
    var copied: [String: String?] = [:]
    for index in menu.items.indices where menu.items[index].isEnabled && !menu.items[index].isSeparatorItem {
      board.clearContents()
      menu.performActionForItem(at: index)
      copied[menu.items[index].title] = board.string(forType: .string)
    }
    return copied
  }

  /// A recording `ViewerLinks`, offering viewers and editors, with no window model: a
  /// link's menu has Copy Link alone (021502).
  @MainActor
  final class Links {
    var opened: [String] = []
    var revealed: [String] = []
    var revealedEditors: [String] = []

    var links: ViewerLinks {
      ViewerLinks(
        offered: { true }, editorsOffered: { true },
        open: { [weak self] file, _, _ in self?.opened.append(file.path) },
        reveal: { [weak self] in self?.revealed.append($0) },
        revealEditor: { [weak self] in self?.revealedEditors.append($0) })
    }

    /// `links` in a window whose microspace is `base`: a file under it is a viewer's
    /// (`isViewerFile`, as `AppModel.viewerLinks` says), so the link policy opens it in a
    /// viewer although it isn't on disk (021406: it was refused since 205003).
    func linksIn(microspace base: URL) -> ViewerLinks {
      var links = self.links
      let root = base.standardizedFileURL.path + "/"
      links.isViewerFile = { $0.standardizedFileURL.path.hasPrefix(root) }
      return links
    }
  }

  // MARK: Links (20261121114153)

  /// A markdown link in an answer leads to its destination; a point beside the text leads
  /// nowhere.
  @Test func anAnswersWebLinkIsWhatAClickOnItFollows() async throws {
    let list = Fixture()
    list.atPrompt()
    list.transcript.apply(.message(.answer(text: "See [the site](https://example.com/page) for more.")))
    list.show()
    defer { list.close() }
    try await list.settle()
    let row = try rowView(list, entry: try lastEntryID(list))
    let point = try #require(linkPoint(in: row) { $0 == .url("https://example.com/page") })
    #expect(list.controller.target(at: point) == .link(.url("https://example.com/page")))
    let beside = CGPoint(x: row.frame.maxX - 2, y: row.frame.midY)
    #expect(list.controller.target(at: beside) == nil)
    #expect(!list.controller.click(at: beside))
  }

  /// A point of the transcript's visible part with no entry at it, more than half an entry
  /// gap beyond the content (below it, or above it when the content sits at the bottom), in
  /// the document's coordinates.
  private func emptyPoint(_ list: Fixture) throws -> CGPoint {
    let document = list.controller.document
    let clip = list.controller.scrollView.contentView
    let visible = document.convert(clip.bounds, from: clip)
    let margin = StaticTranscriptStyle.entryGap / 2 + 4
    if visible.maxY > document.bounds.maxY + margin + 1 {
      return CGPoint(x: visible.midX, y: document.bounds.maxY + margin)
    }
    try #require(visible.minY < document.bounds.minY - margin - 1, "the transcript shows empty room")
    return CGPoint(x: visible.midX, y: document.bounds.minY - margin)
  }

  /// The pointer is the pointing hand over an entry, its link and the rest of its cell alike,
  /// and the arrow where no entry is (082213, 020349): a move as the scroll view's tracking
  /// area hands it on, at the point in the window. The windows take no pointer moves, so the
  /// area is what brings them: it must be there, owned by the pointer, and cover the entry.
  /// Over the transcript the cursor is set at every move, so a view beside it never leaves
  /// its own (the panel's I-beam).
  @Test func thePointerIsAHandOverAnEntryAndAnArrowOffIt() async throws {
    let list = Fixture()
    list.atPrompt()
    list.transcript.apply(.message(.answer(text: "See [the site](https://example.com/page) for more.")))
    list.show()
    defer { list.close() }
    try await list.settle()
    let pointer = try #require(list.controller.linkPointer)
    var cursors: [NSCursor] = []
    pointer.setCursor = { cursors.append($0) }
    let window = try #require(list.controller.document.window)
    let row = try rowView(list, entry: try lastEntryID(list))
    let point = try #require(linkPoint(in: row) { _ in true })
    let beside = CGPoint(x: row.frame.maxX - 2, y: row.frame.midY)
    let scrollView = list.controller.scrollView
    let area = try #require(
      scrollView.trackingAreas.first { $0.owner === pointer && $0.options.contains(.mouseMoved) },
      "the scroll view has a tracking area for pointer moves")
    #expect(area === pointer.trackingArea)
    #expect(area.options.contains(.inVisibleRect), "it covers whatever of the transcript shows")
    #expect(area.options.contains(.activeInActiveApp), "with the window inactive too")
    #expect(scrollView.visibleRect.contains(scrollView.convert(point, from: list.controller.document)))
    func move(to point: CGPoint) {
      pointer.moved(at: list.controller.document.convert(point, to: nil), in: window)
    }
    let empty = try emptyPoint(list)
    move(to: point)
    #expect(cursors == [.pointingHand], "the hand over the link")
    #expect(pointer.isPointing)
    move(to: beside)
    #expect(cursors == [.pointingHand, .pointingHand], "the hand beside the link, in its entry")
    #expect(pointer.isPointing)
    move(to: empty)
    #expect(cursors.last == .arrow, "the arrow where no entry is")
    #expect(!pointer.isPointing)
    move(to: empty)
    #expect(cursors.count == 4, "the arrow is set again at every move over the transcript")
    #expect(cursors.last == .arrow)
    move(to: point)
    pointer.moved(at: list.controller.document.convert(empty, to: nil), in: NSWindow())
    #expect(pointer.isPointing, "a move in another window leaves it alone")
    let exit = try #require(
      NSEvent.enterExitEvent(
        with: .mouseExited, location: .zero, modifierFlags: [], timestamp: 0,
        windowNumber: window.windowNumber, context: nil, eventNumber: 0, trackingNumber: 0,
        userData: nil))
    pointer.mouseExited(with: exit)
    #expect(!pointer.isPointing, "out of the transcript, the hand goes")
    #expect(cursors.last == .arrow)
  }

  /// Hovering a link (085434): after the delay a pop-up shows its target and the click hints;
  /// leaving the link, a quick pass, or a scroll shows or leaves none. The delay is the
  /// test's own, fired by hand.
  @Test func hoveringALinkShowsItsTargetAndHintsAfterTheDelay() async throws {
    let list = Fixture()
    list.atPrompt()
    list.transcript.apply(.message(.answer(text: "See [the site](https://example.com/page) for more.")))
    list.show()
    defer { list.close() }
    try await list.settle()
    let pointer = try #require(list.controller.linkPointer)
    pointer.setCursor = { _ in }
    var timers: [@MainActor () -> Void] = []
    pointer.hover.schedule = { _, action in
      timers.append(action)
      return { timers.removeAll() }
    }
    pointer.hover.buttonIsDown = { false }
    let window = try #require(list.controller.document.window)
    let row = try rowView(list, entry: try lastEntryID(list))
    let point = try #require(linkPoint(in: row) { _ in true })
    let beside = CGPoint(x: row.frame.maxX - 2, y: row.frame.midY)
    func move(to point: CGPoint) {
      pointer.moved(at: list.controller.document.convert(point, to: nil), in: window)
    }
    // On the link: waiting, then showing, in the scroll view.
    move(to: point)
    #expect(pointer.hover.shown == nil, "nothing before the delay")
    #expect(pointer.hover.pending?.target == "https://example.com/page")
    #expect(
      pointer.hover.pending?.hints == "click opens it in the front · ⌘-click opens it behind")
    timers.first?()
    #expect(pointer.hover.shown?.target == "https://example.com/page")
    #expect(pointer.hover.popup.superview === list.controller.scrollView)
    // Off the link: gone at once.
    move(to: beside)
    #expect(pointer.hover.shown == nil)
    #expect(pointer.hover.popup.superview == nil)
    // On and off before the delay: nothing shows, and the timer is cancelled.
    move(to: point)
    move(to: beside)
    #expect(timers.isEmpty)
    #expect(pointer.hover.popup.superview == nil)
    // A scroll hides it.
    move(to: point)
    timers.first?()
    #expect(pointer.hover.popup.superview != nil)
    pointer.scrolled()
    #expect(pointer.hover.popup.superview == nil)
    #expect(pointer.hover.shown == nil)
  }

  /// A notice's "Opened a viewer:" path reveals that viewer; "Opened an editor:" the editor.
  @Test func anOpenedViewerOrEditorNoticeRevealsItOnAClick() async throws {
    let recorder = Links()
    let list = Fixture()
    list.pane.viewerLinks = recorder.links
    list.atPrompt()
    list.transcript.apply(
      .message(.notice(text: "Opened a viewer: docs/x.md", voice: .harness, blankAfter: false, separate: false)))
    let viewer = try lastEntryID(list)
    list.transcript.apply(
      .message(.notice(text: "Opened an editor: docs/y.md", voice: .harness, blankAfter: false, separate: false)))
    let editor = try lastEntryID(list)
    list.show()
    defer { list.close() }
    try await list.settle()
    let viewerPoint = try #require(linkPoint(in: try rowView(list, entry: viewer)) { $0 == .viewer("docs/x.md") })
    let editorPoint = try #require(linkPoint(in: try rowView(list, entry: editor)) { $0 == .editor("docs/y.md") })
    #expect(list.controller.click(at: viewerPoint))
    #expect(list.controller.click(at: editorPoint))
    #expect(recorder.revealed == ["docs/x.md"])
    #expect(recorder.revealedEditors == ["docs/y.md"])
    #expect(recorder.opened.isEmpty)
  }

  /// With selection off, a press acts at once, through the scroll view's mouse-down.
  @Test func withSelectionOffAPressOnALinkActsAtThePress() async throws {
    let recorder = Links()
    let list = Fixture()
    list.controller.selection.isEnabled = { false }
    list.pane.viewerLinks = recorder.links
    list.atPrompt()
    list.transcript.apply(
      .message(.notice(text: "Opened a viewer: docs/x.md", voice: .harness, blankAfter: false, separate: false)))
    list.show()
    defer { list.close() }
    try await list.settle()
    let point = try #require(linkPoint(in: try rowView(list, entry: try lastEntryID(list))) { _ in true })
    let inWindow = list.document.convert(point, to: nil)
    let event = try #require(
      NSEvent.mouseEvent(
        with: .leftMouseDown, location: inWindow, modifierFlags: [], timestamp: 0,
        windowNumber: list.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    #expect(list.scrollView.onMouseDown?(event) == false, "left to the scroll view, as before")
    #expect(recorder.revealed == ["docs/x.md"])
  }

  /// With selection on, the release of a plain click acts; a drag does not.
  @Test func withSelectionOnAPlainClickActsAndADragDoesNot() async throws {
    let recorder = Links()
    let list = Fixture()
    list.controller.selection.isEnabled = { true }
    list.pane.viewerLinks = recorder.links
    list.atPrompt()
    list.transcript.apply(
      .message(.notice(text: "Opened a viewer: docs/x.md", voice: .harness, blankAfter: false, separate: false)))
    list.show()
    defer { list.close() }
    try await list.settle()
    let point = try #require(linkPoint(in: try rowView(list, entry: try lastEntryID(list))) { _ in true })
    let selection = list.controller.selection
    selection.begin(at: point, clickCount: 1, shift: false)
    selection.drag(to: CGPoint(x: point.x + 20, y: point.y))
    selection.end()
    #expect(recorder.revealed.isEmpty, "a drag is not a click")
    selection.clear()
    selection.begin(at: point, clickCount: 1, shift: false)
    selection.end()
    #expect(recorder.revealed == ["docs/x.md"])
    // A shift-click with no selection is not a plain click: it does not act.
    selection.clear()
    selection.begin(at: point, clickCount: 1, shift: true)
    selection.end()
    #expect(recorder.revealed == ["docs/x.md"])
  }

  /// A drag across two cells selects nothing (020349: the entries are buttons, as the mockup
  /// draws them), and a double-click selects no word.
  @Test func aDragAcrossTwoCellsSelectsNothing() async throws {
    let list = Fixture()
    list.controller.selection.isEnabled = { true }
    list.atPrompt()
    list.transcript.apply(
      .message(.notice(text: "The first note, with words", voice: .harness, blankAfter: false, separate: false)))
    list.transcript.apply(
      .message(.notice(text: "The second note, with words", voice: .harness, blankAfter: false, separate: false)))
    list.show()
    defer { list.close() }
    try await list.settle()
    let entries = list.transcript.entries.map(\.id)
    let first = try rowView(list, entry: try #require(entries.dropLast().last))
    let second = try rowView(list, entry: try #require(entries.last))
    let selection = list.controller.selection
    selection.begin(at: CGPoint(x: first.frame.minX + 40, y: first.frame.midY), clickCount: 1, shift: false)
    selection.drag(to: CGPoint(x: second.frame.midX, y: second.frame.midY))
    selection.end(at: CGPoint(x: second.frame.midX, y: second.frame.midY))
    #expect(!selection.hasSelection, "a drag selects nothing")
    #expect(selection.selectedText.isEmpty)
    selection.begin(at: CGPoint(x: first.frame.minX + 40, y: first.frame.midY), clickCount: 2, shift: false)
    selection.end()
    #expect(!selection.hasSelection, "a double-click selects nothing")
  }

  /// The rows move while the button is down (a call above gains its network lines, as one
  /// trimmed from the top or built again moves them): the release acts only on what the
  /// press landed on, and only if it is still under the pointer.
  @Test func aReleaseActsOnlyOnWhatThePressLandedOn() async throws {
    let recorder = Links()
    let list = Fixture()
    list.controller.selection.isEnabled = { true }
    list.pane.viewerLinks = recorder.links
    let tool = try toolTranscript(list)
    list.transcript.apply(
      .message(.notice(text: "Opened a viewer: docs/x.md", voice: .harness, blankAfter: false, separate: false)))
    let notice = try lastEntryID(list)
    list.show()
    defer { list.close() }
    try await list.settle()
    let point = try #require(linkPoint(in: try rowView(list, entry: notice)) { _ in true })
    let selection = list.controller.selection
    selection.begin(at: point, clickCount: 1, shift: false)
    reports(list, call: "toolu_01")
    try #require(list.transcript.network(forEntry: tool) != nil, "the reports are the call's")
    // The new lines come on a later turn (the inputs' observation), so wait for them: the
    // layout before them is already settled.
    let height = try rowView(list, entry: notice).frame.height
    func linkNow() -> CGPoint? {
      (try? rowView(list, entry: notice)).flatMap { linkPoint(in: $0) { _ in true } }
    }
    try await list.wait(for: "the link to move off the point") {
      list.isLaidOut && (linkNow().map { $0.y - point.y > height } ?? false)
    }
    let moved = try #require(linkNow())
    selection.end(at: point)
    #expect(recorder.revealed.isEmpty, "what is under the pointer now is not what was pressed")
    // Pressed and released on the link where it is now: it acts.
    selection.begin(at: moved, clickCount: 1, shift: false)
    selection.end(at: moved)
    #expect(recorder.revealed == ["docs/x.md"])
  }

  /// A file call's line opens the call in the details panel, not the file (113518,
  /// `target(of:entryID:)`): a click anywhere on it shows the call and no viewer opens, while its
  /// menu keeps the file's link items (the design's "their menu items stay").
  @Test func aFileCallsLineShowsTheCallAndKeepsItsMenu() async throws {
    let recorder = Links()
    let list = Fixture()
    let base = URL(fileURLWithPath: "/tmp/static-clicks-ms", isDirectory: true)
    list.pane.launchCommand = LaunchCommand(
      executable: "/usr/bin/true", arguments: [], environment: [:], currentDirectory: base)
    list.pane.viewerLinks = recorder.links
    let shown = ShownCalls()
    list.pane.showCallDetails = { shown.entries.append($0) }
    list.atPrompt()
    list.transcript.apply(
      .message(
        .toolBanner(
          name: "READ FILE", args: "docs/notes.md", attention: .plain, tool: "read-file",
          arguments: ["path": .string("docs/notes.md")], call: "toolu_02")))
    let tool = try lastEntryID(list)
    list.show()
    defer { list.close() }
    try await list.settle()
    let frame = try rowView(list, entry: tool).frame
    let onLine = CGPoint(x: frame.minX + 4, y: frame.midY)
    #expect(list.controller.target(at: onLine) == .callDetails(tool))
    #expect(list.controller.click(at: onLine))
    #expect(shown.entries == [tool], "the click shows the call")
    #expect(recorder.opened.isEmpty, "no viewer opens")
    let menu = list.controller.menu(at: onLine)
    // The link's own item, then a divider (`titles` leaves dividers out).
    #expect(titles(menu).first == "Copy Link")
    let items = try #require(menu?.items)
    let copy = try #require(items.firstIndex { $0.title == "Copy Link" })
    #expect(items.indices.contains(copy + 1) && items[copy + 1].isSeparatorItem)
  }

  /// A markdown link in an answer to a file of the microspace opens the file (macs-6):
  /// relative to the session's folder, in a viewer.
  @Test func anAnswersFileLinkOpensTheFile() async throws {
    let recorder = Links()
    let list = Fixture()
    let base = URL(fileURLWithPath: "/tmp/static-clicks-ms", isDirectory: true)
    list.pane.launchCommand = LaunchCommand(
      executable: "/usr/bin/true", arguments: [], environment: [:], currentDirectory: base)
    list.pane.viewerLinks = recorder.linksIn(microspace: base)
    list.atPrompt()
    list.transcript.apply(.message(.answer(text: "See [the notes](docs/notes.md) first.")))
    list.show()
    defer { list.close() }
    try await list.settle()
    let row = try rowView(list, entry: try lastEntryID(list))
    let point = try #require(linkPoint(in: row) { $0 == .url("docs/notes.md") })
    #expect(list.controller.click(at: point))
    #expect(recorder.opened == [base.appendingPathComponent("docs/notes.md").path])
    // The link's section comes first: with no window model, Copy Link alone (021502;
    // `LinkMenuPlanTests` has the row's plan).
    let menu = list.controller.menu(at: point)
    let items = try #require(menu?.items)
    let copyLink = try #require(items.firstIndex { $0.title == "Copy Link" })
    #expect(items[copyLink + 1].isSeparatorItem, "a separator under the link's section")
  }

  // MARK: Tool rows (20261121114154)

  private func toolTranscript(_ list: Fixture) throws -> Int {
    list.atPrompt()
    list.notes(3)
    list.transcript.apply(
      .message(
        .toolBanner(
          name: "READ FILE", args: "notes.md", attention: .plain, tool: "read-file",
          arguments: ["path": .string("notes.md"), "offset": .number(10), "limit": .number(20)],
          call: "toolu_01")))
    let id = try lastEntryID(list)
    list.notes(3, from: 4)
    return id
  }

  /// A call with nothing to lead to is one line, and a click on it does nothing: nothing
  /// opens in place (no chevrons, backlog 20261123215721).
  @Test func aCallIsOneLineAndTakesNoClick() async throws {
    let list = Fixture()
    list.atPrompt()
    list.transcript.apply(
      .message(
        .toolBanner(
          name: "WEB SEARCH", args: "swift popover", attention: .plain, tool: "web-search",
          arguments: ["query": .string("swift popover")], call: "toolu_03")))
    let tool = try lastEntryID(list)
    list.notes(1)
    list.show()
    defer { list.close() }
    try await list.settle()
    let frame = try rowView(list, entry: tool).frame
    let lineHeight = StaticTranscriptStyle.cellRowHeight
    #expect(abs(frame.height - lineHeight) <= 0.5, "one line")
    #expect(list.controller.target(at: CGPoint(x: frame.minX + 30, y: frame.midY)) == nil)
    #expect(!list.controller.click(at: CGPoint(x: frame.minX + 30, y: frame.midY)))
  }

  /// In an agent's pane, that call's line shows its call in the Tool Calls pane (item
  /// 131708, macs-2): a click on it, and its menu's Show Call Details, which every tool
  /// line has, a file call's too.
  @Test func anAgentsCallLineShowsItsCall() async throws {
    let list = Fixture()
    let shown = ShownCalls()
    list.pane.showCallDetails = { shown.entries.append($0) }
    list.atPrompt()
    list.transcript.apply(
      .message(
        .toolBanner(
          name: "WEB SEARCH", args: "swift popover", attention: .plain, tool: "web-search",
          arguments: ["query": .string("swift popover")], call: "toolu_03")))
    let search = try lastEntryID(list)
    list.transcript.apply(
      .message(
        .toolBanner(
          name: "READ FILE", args: "notes.md", attention: .plain, tool: "read-file",
          arguments: ["path": .string("notes.md")], call: "toolu_04")))
    let read = try lastEntryID(list)
    list.notes(1)
    list.show()
    defer { list.close() }
    try await list.settle()
    let searchFrame = try rowView(list, entry: search).frame
    let onSearch = CGPoint(x: searchFrame.minX + 30, y: searchFrame.midY)
    #expect(list.controller.target(at: onSearch) == .callDetails(search))
    #expect(list.controller.click(at: onSearch))
    #expect(shown.entries == [search], "the click")
    let readFrame = try rowView(list, entry: read).frame
    let menu = list.controller.menu(at: CGPoint(x: readFrame.minX + 4, y: readFrame.midY))
    let item = try #require(menu?.items.last)
    #expect(item.title == ToolCallsLook.showCallDetailsTitle, "last in a file call's menu")
    (item.representedObject as? StaticMenuAction)?.fire(nil)
    #expect(shown.entries == [search, read], "the menu item")
  }

  /// Every entry opens in the detail panel on a click, not only calls: an answer and a note
  /// give `.callDetails(id)` and ask the pane to show that entry.
  @Test func aClickOnAnAnswerOrANoteShowsItInThePanel() async throws {
    let list = Fixture()
    let shown = ShownCalls()
    list.pane.showCallDetails = { shown.entries.append($0) }
    list.atPrompt()
    list.transcript.apply(.message(.answer(text: "A plain reply with no link.")))
    let answer = try lastEntryID(list)
    list.notes(1)
    let note = try lastEntryID(list)
    list.show()
    defer { list.close() }
    try await list.settle()
    for id in [answer, note] {
      let frame = try rowView(list, entry: id).frame
      let point = CGPoint(x: frame.minX + 30, y: frame.midY)
      #expect(list.controller.target(at: point) == .callDetails(id))
      #expect(list.controller.click(at: point))
    }
    #expect(shown.entries == [answer, note])
  }

  /// The calls a pane was asked to show, in order.
  @MainActor
  private final class ShownCalls {
    var entries: [Int] = []
  }

  /// Lines one after another stand `StaticTranscriptStyle.entryGap` apart, across entries,
  /// as the mockup's cells do; a reply stands `entryGap` from the line before it.
  @Test func linesStandLineGapApart() async throws {
    let list = Fixture()
    let tool = try toolTranscript(list)
    list.transcript.apply(.message(.answer(text: "Done.")))
    let answer = try lastEntryID(list)
    list.show()
    defer { list.close() }
    try await list.settle()
    let index = try #require(list.expectedRows.firstIndex(of: .entry(tool)))
    try #require(index > 0 && (list.rowViews[index - 1] as? StaticEntryRow)?.endsWithLine == true, "a line above")
    try #require((list.rowViews[index + 1] as? StaticEntryRow)?.leadsWithLine == true, "a line below")
    let frames = list.rowViews.map(\.frame)
    #expect(abs(frames[index].minY - frames[index - 1].maxY - StaticTranscriptStyle.entryGap) <= 0.5)
    #expect(abs(frames[index + 1].minY - frames[index].maxY - StaticTranscriptStyle.entryGap) <= 0.5)
    let reply = try rowView(list, entry: answer).frame
    let before = try #require(list.rowViews.last { $0.frame.maxY <= reply.minY })
    #expect(abs(reply.minY - before.frame.maxY - StaticTranscriptStyle.entryGap) <= 0.5)
  }

  // MARK: Show Earlier (20261121114155)

  private func replayed(_ list: Fixture, omitted: Int) {
    list.transcript.started()
    for message: MicaMessage in [
      .hello(
        protocolVersion: 2, version: "1.70.0",
        features: [MicaFeature.replayRequests, MicaFeature.liveEntries]),
      .historyBegin(conversation: OutsideStaticTranscriptTests.stamp, reason: .start),
      .history(MicaRecordEntry(seq: omitted + 1, at: "t", body: .assistant(text: "first", calls: 0))),
      .historyDone(omitted: omitted),
      .title(activity: .idle),
      .prompt(percent: 1, provider: "p", conversation: "c"),
    ] {
      list.transcript.apply(.message(message))
    }
  }

  /// Show Earlier asks for the earlier entries; when they come, they go above, the rows
  /// already shown keep their views and their place on screen.
  @Test func showEarlierLoadsAboveAndKeepsTheVisibleRowsWhereTheyAre() async throws {
    let list = Fixture()
    replayed(list, omitted: 5)
    list.notes(30)
    list.show()
    defer { list.close() }
    try await list.settle()
    list.scrollAsUser(to: 0)
    try await list.drain()
    let note = try #require(list.transcript.omittedNoteID)
    let point = try #require(linkPoint(in: try rowView(list, entry: note)) { $0 == .showEarlier })
    #expect(list.controller.target(at: point) == .link(.showEarlier))
    #expect(list.controller.click(at: point))
    #expect(!list.transcript.canLoadEarlier, "the request is on its way")
    // The rows that stay, and where the first answer's row is on screen.
    let first = try #require(
      list.transcript.entries.first { if case .answer = $0.content { true } else { false } }?.id)
    let views = Dictionary(
      uniqueKeysWithValues: zip(list.expectedRows, list.rowViews).map { ($0.0, ObjectIdentifier($0.1)) })
    let firstIndex = try #require(list.expectedRows.firstIndex(of: .entry(first)))
    let top = try #require(list.screenTop(ofRow: firstIndex))
    list.transcript.apply(
      .message(.historyBegin(conversation: OutsideStaticTranscriptTests.stamp, reason: .more)))
    for seq in 1...5 {
      list.transcript.apply(
        .message(.history(MicaRecordEntry(seq: seq, at: "t", body: .assistant(text: "earlier \(seq)", calls: 0)))))
    }
    list.transcript.apply(.message(.historyDone(omitted: 0)))
    try await list.settle()
    let newIndex = try #require(list.expectedRows.firstIndex(of: .entry(first)))
    #expect(newIndex > firstIndex, "the earlier rows are above")
    let newTop = try #require(list.screenTop(ofRow: newIndex))
    #expect(abs(newTop - top) <= 0.5, "the first answer stays where it was on screen")
    for (id, view) in zip(list.expectedRows, list.rowViews) {
      guard let old = views[id], id != .entry(note) else { continue }
      #expect(ObjectIdentifier(view) == old, "\(id) is not built again")
    }
  }

  // MARK: The context menu (20261121114156)

  /// On an answer's link: Copy Link, then the block, the answer and Copy from Here; each
  /// copies what it names.
  @Test func theMenuOnAnAnswersLinkOffersTheLinkTheBlockAndTheRow() async throws {
    let list = Fixture()
    let board = privateBoard()
    defer { board.releaseGlobally() }
    list.controller.pasteboard = board
    list.atPrompt()
    let markdown = "See [the site](https://example.com/page) for more."
    list.transcript.apply(.message(.answer(text: markdown)))
    let answer = try lastEntryID(list)
    list.show()
    defer { list.close() }
    try await list.settle()
    let row = try rowView(list, entry: answer)
    let point = try #require(linkPoint(in: row) { _ in true })
    let menu = list.controller.menu(at: point)
    #expect(titles(menu) == ["Copy Link", "Copy Paragraph", "Copy Answer", "Copy from Here"])
    let copied = try performEach(menu, board: board)
    #expect(copied["Copy Link"] == "https://example.com/page")
    #expect(copied["Copy Paragraph"] == "See the site for more.")
    #expect(copied["Copy Answer"] == list.transcript.text(.answer(markdown)))
    #expect(copied["Copy from Here"] == list.pane.transcriptText(fromEntry: answer))
    #expect(copied.values.allSatisfy { !($0 ?? "").isEmpty }, "\(copied)")
  }

  /// On a code block: Copy Code copies the code alone, with no fence.
  @Test func theMenuOnACodeBlockCopiesTheCode() async throws {
    let list = Fixture()
    let board = privateBoard()
    defer { board.releaseGlobally() }
    list.controller.pasteboard = board
    list.atPrompt()
    list.transcript.apply(.message(.answer(text: "Run this:\n\n```sh\nswift build\nswift test\n```\n\nThen wait.")))
    list.show()
    defer { list.close() }
    try await list.settle()
    let row = try rowView(list, entry: try lastEntryID(list))
    let menu = try #require(
      stride(from: row.frame.minY, to: row.frame.maxY, by: 2).lazy
        .compactMap { list.controller.menu(at: CGPoint(x: row.frame.minX + 40, y: $0)) }
        .first { titles($0).contains("Copy Code") })
    #expect(titles(menu) == ["Copy Code", "Copy Answer", "Copy from Here"])
    let copied = try performEach(menu, board: board)
    #expect(copied["Copy Code"] == "swift build\nswift test")
  }

  /// On another row: its kind's Copy and Copy from Here; with a selection, the selection's
  /// Copy first, and never two items of one name; each copies what it names.
  @Test func theMenuOnANoteOffersTheRowAndASelectionsCopy() async throws {
    let list = Fixture()
    let board = privateBoard()
    defer { board.releaseGlobally() }
    list.controller.pasteboard = board
    list.controller.selection.isEnabled = { true }
    list.atPrompt()
    list.notes(3)
    let note = try lastEntryID(list)
    list.show()
    defer { list.close() }
    try await list.settle()
    let row = try rowView(list, entry: note)
    let point = CGPoint(x: row.frame.midX, y: row.frame.midY)
    #expect(titles(list.controller.menu(at: point)) == ["Copy Status", "Copy from Here"])
    list.controller.selection.selectAll()
    let menu = list.controller.menu(at: point)
    #expect(titles(menu) == ["Copy", "Copy Status", "Copy from Here"])
    let copied = try performEach(menu, board: board)
    let noteText = "note 3 " + String(repeating: "w", count: 40)
    #expect(copied["Copy"]??.contains(noteText) == true, "the selection")
    #expect(copied["Copy Status"] == noteText)
    #expect(copied["Copy from Here"]??.contains(noteText) == true)
  }

  // MARK: Compactions and network reports (20261123005901)

  /// A replay with a compaction (its summary kept), then an answer: the compaction's entry.
  private func compacted(_ list: Fixture, summary: String = "## Before\n\nWhat was said.") throws -> Int {
    list.transcript.started()
    for message: MicaMessage in [
      .hello(
        protocolVersion: 2, version: "1.70.0",
        features: [MicaFeature.replayRequests, MicaFeature.liveEntries]),
      .historyBegin(conversation: OutsideStaticTranscriptTests.stamp, reason: .start),
      .history(
        MicaRecordEntry(
          seq: 1, at: "t",
          body: .compaction(summary: summary, core: "claude", kept: 0, preTokens: 1000, postTokens: 10))),
      .history(MicaRecordEntry(seq: 2, at: "t", body: .assistant(text: "after", calls: 0))),
      .historyDone(omitted: 0),
      .title(activity: .idle),
      .prompt(percent: 1, provider: "p", conversation: "c"),
    ] {
      list.transcript.apply(.message(message))
    }
    return try #require(
      list.transcript.entries.first { list.transcript.compaction(forEntry: $0.id) != nil }?.id)
  }

  /// A click on a compaction's line opens its summary in a popover by the line (the Mac's
  /// viewer for it); the row itself does not change.
  @Test func aClickOnACompactionOpensItsSummary() async throws {
    let list = Fixture()
    let compaction = try compacted(list)
    list.show()
    defer { list.close() }
    try await list.settle()
    let index = try #require(list.expectedRows.firstIndex(of: .entry(compaction)))
    let row = list.rowViews[index]
    let frame = row.frame
    let line = CGPoint(x: frame.minX + 30, y: frame.midY)
    #expect(list.controller.target(at: line) == .compaction(compaction))
    #expect(list.controller.click(at: line))
    let popover = try #require(list.controller.shownSummary)
    #expect(popover.isShown)
    #expect(popover.contentSize.width == StaticTranscriptController.summaryWidth)
    #expect(list.rowViews[index] === row, "the row is not built again")
    #expect(list.rowViews[index].frame == frame)
    popover.performClose(nil)
  }

  /// A live compaction (no summary) is greyed: a click does nothing.
  @Test func aCompactionWithNoSummaryTakesNoClick() async throws {
    let list = Fixture()
    list.atPrompt()
    list.transcript.apply(
      .message(
        .notice(
          text: "[compacted: 266,842 → 5,623 tokens]", voice: .harness, blankAfter: false,
          separate: false)))
    let compaction = try #require(
      list.transcript.entries.first { list.transcript.compaction(forEntry: $0.id) != nil }?.id,
      "the notice is a compaction")
    list.show()
    defer { list.close() }
    try await list.settle()
    let frame = try rowView(list, entry: compaction).frame
    #expect(list.controller.target(at: CGPoint(x: frame.minX + 30, y: frame.midY)) == nil)
    #expect(!list.controller.showSummary(of: compaction))
  }

  // MARK: Shown cards (084235)

  /// The card of a call's shown text is open; a click on its header closes it, and the entry
  /// below moves up; another opens it again; a click on its block does nothing.
  @Test func aClickOnACardsHeaderClosesAndOpensIt() async throws {
    let list = Fixture()
    list.atPrompt()
    list.transcript.apply(
      .message(
        .toolBanner(
          name: "RUN SHELL", args: "cargo test", attention: .plain, tool: "run-shell",
          arguments: ["command": .string("cargo test")], call: "toolu_05")))
    list.transcript.apply(
      .message(
        .toolResult(
          tool: "run-shell", ok: true, summary: "ok", call: "toolu_05",
          show: ShownText(format: .text, text: "one\ntwo\nthree"))))
    let shown = try #require(
      list.transcript.entries.first { if case .shown = $0.content { true } else { false } }?.id)
    list.notes(1)
    let below = try lastEntryID(list)
    list.show()
    defer { list.close() }
    try await list.settle()

    func belowTop() throws -> CGFloat {
      try rowView(list, entry: below).frame.minY
    }
    func card() throws -> (StaticShownRow, CGRect) {
      let row = try #require(try rowView(list, entry: shown) as? StaticEntryRow)
      let card = try #require(row.parts.compactMap { $0 as? StaticShownRow }.first)
      return (card, card.convert(card.bounds, to: row.superview))
    }
    let (open, frame) = try card()
    let belowOpen = try belowTop()
    #expect(open.expanded)
    let header = CGPoint(x: frame.minX + 4, y: frame.minY + 2)
    let block = CGPoint(x: frame.minX + StaticTranscriptStyle.indent + 8, y: frame.maxY - 4)
    #expect(list.controller.target(at: header) == .toggleShown(shown))
    #expect(list.controller.target(at: block) == nil)

    #expect(list.controller.click(at: header))
    try await list.settle()
    let (closed, closedFrame) = try card()
    #expect(!closed.expanded)
    #expect(closedFrame.height < frame.height)
    #expect(try belowTop() < belowOpen, "the entry below moves up")

    #expect(list.controller.click(at: header))
    try await list.settle()
    #expect(try card().0.expanded)
    #expect(try belowTop() == belowOpen)
  }

  /// A link in a markdown card opens its file, against the card's base.
  @Test func aCardsFileLinkOpensTheFile() async throws {
    let recorder = Links()
    let list = Fixture()
    let base = URL(fileURLWithPath: "/tmp/static-clicks-ms", isDirectory: true)
    list.pane.launchCommand = LaunchCommand(
      executable: "/usr/bin/true", arguments: [], environment: [:], currentDirectory: base)
    list.pane.viewerLinks = recorder.linksIn(microspace: base)
    list.atPrompt()
    list.transcript.apply(
      .message(
        .toolBanner(
          name: "READ FILE", args: "docs/index.md", attention: .plain, tool: "read-file",
          arguments: ["path": .string("docs/index.md")], call: "toolu_06")))
    list.transcript.apply(
      .message(
        .toolResult(
          tool: "read-file", ok: true, summary: "ok", call: "toolu_06",
          show: ShownText(text: "See [the notes](notes.md).", base: "$/docs/"))))
    let shown = try #require(
      list.transcript.entries.first { if case .shown = $0.content { true } else { false } }?.id)
    list.show()
    defer { list.close() }
    try await list.settle()
    let row = try rowView(list, entry: shown)
    let point = try #require(linkPoint(in: row) { $0 == .url("$/docs/notes.md") })
    #expect(list.controller.target(at: point) == .link(.url("$/docs/notes.md")))
    #expect(list.controller.click(at: point))
    #expect(recorder.opened == [base.appendingPathComponent("docs/notes.md").path])
  }

  private static let rule = #"{ action = "allow", op = "network", host = "github.com", port = 443 }"#

  /// A tool call with network reports: one host reached, one refusal with a rule.
  private func networkCall(_ list: Fixture) throws -> Int {
    list.atPrompt()
    list.transcript.apply(
      .message(
        .toolBanner(
          name: "FETCH URL", args: "https://api.github.com", attention: .plain, tool: "fetch-url",
          arguments: ["url": .string("https://api.github.com")], call: "toolu_09")))
    let id = try lastEntryID(list)
    reports(list, call: "toolu_09")
    try #require(list.transcript.network(forEntry: id) != nil, "the reports are the row's")
    list.notes(2)
    return id
  }

  /// Network reports for `call`: one host reached, one refusal with a rule.
  private func reports(_ list: Fixture, call: String) {
    for net in [
      NetReport(call: call, verdict: .allowed, host: "api.github.com", port: 443, count: 3),
      NetReport(call: call, verdict: .denied, host: "github.com", port: 443, rule: Self.rule),
    ] {
      list.transcript.apply(
        .message(
          .notice(
            text: "[net: a report]", voice: .harness, blankAfter: false,
            separate: false, net: net)))
    }
  }

  /// A call's network shows as its own lines under the call's (scopekit's: hosts reached,
  /// then each refusal as `blocked:`), and none of them takes a click; the menu copies the
  /// call.
  @Test func aCallsNetworkLinesTakeNoClick() async throws {
    let list = Fixture()
    let board = privateBoard()
    defer { board.releaseGlobally() }
    list.controller.pasteboard = board
    let tool = try networkCall(list)
    list.show()
    defer { list.close() }
    try await list.settle()
    let index = try #require(list.expectedRows.firstIndex(of: .entry(tool)))
    let row = try #require(list.rowViews[index] as? StaticEntryRow)
    #expect(row.rows.map(\.id).first == "\(tool)", "the call's own line first")
    #expect(row.rows.contains { $0.id == "\(tool).network" }, "the hosts reached")
    #expect(row.rows.contains { $0.id.hasPrefix("\(tool).blocked") }, "the refusal")
    // The refusal is the row's last line: nothing on it acts.
    let frame = row.frame
    let refusal = stride(from: frame.minX, to: frame.maxX, by: 3).map { CGPoint(x: $0, y: frame.maxY - 3) }
    #expect(refusal.allSatisfy { list.controller.target(at: $0) == nil })
    let menu = list.controller.menu(at: CGPoint(x: frame.midX, y: frame.maxY - 3))
    #expect(titles(menu) == ["Copy Tool Call", "Copy from Here"])
    let copied = try performEach(menu, board: board)
    #expect(copied["Copy Tool Call"]??.contains("api.github.com") == true, "\(copied)")
  }

  /// A call run in the session's terminal leads to its command there (macs-6): a click on
  /// its line shows the shell in a side slot (macs-9) and reveals the command in its view
  /// (`OutsideShellRevealTests` covers the scroll and the flash themselves).
  @Test func aTerminalCallsLineRevealsItsCommand() async throws {
    let pane = ProtocolPane(activityInterval: 3600)
    let channel = FolderSessionTests.RecordingChannel()
    pane.agentChannel = { channel }
    pane.start(LaunchCommand(executable: "/usr/bin/true", arguments: [], environment: [:]))
    pane.receive(
      .shells([HarnessShell(name: "1"), HarnessShell(name: "2", sandboxed: true, busy: false)]))
    pane.receive(.shell(.output(shell: "2", data: Data("a\r\nb\r\n".utf8))))
    pane.receive(
      .output(
        .message(.toolBanner(name: "RUN SHELL", args: "cargo build", attention: .plain, call: "toolu_01S"))))
    pane.receive(
      .shell(.command(shell: "2", id: "h1", command: "cargo build", origin: .agent, call: "toolu_01S")))
    pane.receive(.shell(.output(shell: "2", data: Data("built\r\n".utf8))))
    pane.receive(.shell(.done(shell: "2", id: "h1", status: 0, durationMs: 5, cwd: ".")))
    let entry = try #require(pane.transcript.entries.last { pane.transcript.shellRun(forEntry: $0.id) != nil })
    pane.showCallDetails = { _ in }
    let list = Fixture(pane: pane)
    list.show()
    defer { list.close() }
    try await list.settle()
    let frame = try rowView(list, entry: entry.id).frame
    let line = CGPoint(x: frame.minX + 30, y: frame.minY + 2)
    // A tool call's click shows the call (113518); its menu's Go to Shell reveals the shell.
    #expect(list.controller.target(at: line) == .callDetails(entry.id))
    var revealed: [String] = []
    pane.shells.onReveal = { revealed.append($0) }
    let menu = try #require(list.controller.menu(at: line))
    let goTo = try #require(menu.items.first { $0.title == "Go to Shell" })
    (goTo.representedObject as? StaticMenuAction)?.fire(nil)
    #expect(revealed == ["2"], "the window shows its shell")
    let view = ShellTerminalView(shell: pane.shells.terminal("2"))
    view.attach()
    defer { view.detach() }
    #expect(view.flashedRows != nil, "the view shown next takes the reveal")
    #expect(list.controller.infoLines(at: line).contains("shell sandboxed-2"), "the menu's greyed lines name the shell")
  }

  /// A `shell-wait` call with a run leads to it too, as a `run-shell` call does (scopekit
  /// 7.3.2 links any call with a run).
  @Test func aShellWaitCallsLineRevealsItsCommand() async throws {
    let pane = ProtocolPane(activityInterval: 3600)
    let channel = FolderSessionTests.RecordingChannel()
    pane.agentChannel = { channel }
    pane.start(LaunchCommand(executable: "/usr/bin/true", arguments: [], environment: [:]))
    pane.receive(
      .shells([HarnessShell(name: "1"), HarnessShell(name: "2", sandboxed: true, busy: false, label: "build")]))
    pane.receive(
      .output(
        .message(
          .toolBanner(name: "SHELL WAIT", args: "2", attention: .plain, tool: "shell-wait", call: "toolu_01W"))))
    pane.receive(
      .shell(.command(shell: "2", id: "h2", command: "cargo test", origin: .agent, call: "toolu_01W")))
    let entry = try #require(pane.transcript.entries.last { pane.transcript.shellRun(forEntry: $0.id) != nil })
    pane.showCallDetails = { _ in }
    let list = Fixture(pane: pane)
    list.show()
    defer { list.close() }
    try await list.settle()
    let frame = try rowView(list, entry: entry.id).frame
    let line = CGPoint(x: frame.minX + 30, y: frame.minY + 2)
    #expect(list.controller.target(at: line) == .callDetails(entry.id))
    #expect(list.controller.infoLines(at: line).contains("shell build"), "the menu's greyed lines name the shell")
    let menu = try #require(list.controller.menu(at: line))
    let greyed = menu.items.prefix { !$0.isEnabled && !$0.isSeparatorItem }.map(\.title)
    #expect(greyed == list.controller.infoLines(at: line), "the menu opens with them")
    #expect(menu.items[greyed.count].isSeparatorItem, "a separator under them")
  }

  /// Between rows, with no selection, there is no menu.
  @Test func thereIsNoMenuOffTheRows() async throws {
    let list = Fixture()
    list.atPrompt()
    list.notes(2)
    list.show()
    defer { list.close() }
    try await list.settle()
    let row = try #require(list.rowViews.last)
    #expect(list.controller.menu(at: CGPoint(x: 1, y: row.frame.midY)) == nil, "in the margin")
  }
}
