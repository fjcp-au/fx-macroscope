import AppKit
import EditorCore
import MacroHarness
import MacsShared
import MacsSharedCore
import MacsTerminal
import MacsTestSupport
import Testing

@testable import fx_macroscope
import MacsModel

/// A link's click by its modifier keys, as Safari reads them (045514, the link-clicks
/// design's step macs-1): where each opens, the selection keys, a web link left behind, and
/// the hover hints (085434) and the link menu without subtitles.
@MainActor
struct LinkClickTests {
  typealias FakeConnection = WindowHarnessTests.FakeConnection

  private final class Made { var value: [FakeConnection] = [] }

  // MARK: The keys

  @Test func everyModifierSetOpensWhereTheDesignSays() {
    let rows: [(NSEvent.ModifierFlags, LinkClick)] = [
      ([], .here(otherKind: false)),
      ([.option], .here(otherKind: true)),
      ([.command], .contentPanel(focus: false)),
      ([.shift, .command], .contentPanel(focus: true)),
      ([.option, .command], .newWindow),
      ([.option, .shift, .command], .newWindow),
      // Keys that don't count: caps lock, the function key.
      ([.command, .capsLock, .function], .contentPanel(focus: false)),
    ]
    for (flags, click) in rows {
      #expect(LinkClick(flags) == click, "\(flags.rawValue)")
    }
    #expect(LinkClick.plain == .here(otherKind: false))
  }

  @Test func shiftExtendsTheSelectionOnlyWithoutCommand() {
    #expect(LinkClick.extendsSelection([.shift]))
    #expect(!LinkClick.extendsSelection([.shift, .command]), "⇧⌘ follows the link")
    #expect(!LinkClick.extendsSelection([]))
    #expect(LinkClick.followsAtPress([.shift, .command]))
    #expect(LinkClick.followsAtPress([.command]))
    #expect(!LinkClick.followsAtPress([.shift]), "⇧ alone extends, as before")
    #expect(!LinkClick.followsAtPress([]), "a plain press is the text view's own")
    #expect(!LinkClick.followsAtPress([.control, .command]), "⌃ is the right-click menu")
  }

  @Test func onlyACommandClickLeavesTheOtherAppBehind() {
    #expect(!LinkClick.contentPanel(focus: false).activatesOtherApp)
    #expect(LinkClick.contentPanel(focus: true).activatesOtherApp)
    #expect(LinkClick.plain.activatesOtherApp)
    #expect(LinkClick.newWindow.activatesOtherApp)
  }

  /// 085434: the clicks are named in the hover pop-up, from the one mapping here.
  @Test func theHoverHintsNameTheClicks() {
    let file = URL(fileURLWithPath: "/tmp/a.md")
    #expect(
      LinkClick.hints(for: file, opensInApp: true)
        == "⌘-click opens in the content area · ⌥⌘-click opens in a new window")
    #expect(
      LinkClick.hints(for: URL(string: "https://example.com"), opensInApp: false)
        == "click opens it in the front · ⌘-click opens it behind")
    #expect(LinkClick.hints(for: nil, opensInApp: true) == nil)
  }

  // MARK: Where a file opens

  /// A window whose harness offers viewers and editors, its microspace `ms/a` holding
  /// `notes.md` and `third.md`, and an agent there selected (unless `selecting` is false),
  /// as the drop rigs do: a ⌘-clicked file opens in the selected item's row (153923).
  private func rig(selecting: Bool = true) async throws -> (AppModel, URL, ScratchDir) {
    let scratch = try ScratchDir()
    let root = scratch.url.appendingPathComponent("ms").standardizedFileURL
    try scratch.dir("ms/a")
    for file in ["ms/a/notes.md", "ms/a/third.md"] { try scratch.file(file) }
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.validate = { .success($0) }
    let model = manager.makeModel()
    model.spawnWindow = { _ in }
    model.bringWindowForward = { _ in }
    let made = Made()
    model.makeHarness = { root in
      WindowHarness(root: root) { _, deliver in
        let connection = FakeConnection(deliver: deliver)
        made.value.append(connection)
        return connection
      }
    }
    let microspace = root.appendingPathComponent("a")
    model.openTestMacrospace(root.path, microspaces: [microspace.path])
    let harness = try #require(model.windowHarness)
    try harness.start()
    let connection = try #require(made.value.last)
    connection.feed(
      #"{"type":"hello","protocol":1,"version":"0.9.0","kinds":["agent","mover","terminal","viewer","editor"],"root":"\#(root.path)","client":1}"#
    )
    await settle()
    if selecting {
      // A stamped conversation: the row is keyed by the agent's stamp, and "conv-a" has none.
      let ms = try #require(model.store.microspaces.first?.id)
      let a = try #require(
        model.store.addSession(to: ms, conversation: "2026-12-08-120000+0800", selecting: false)
      ).id
      model.select(a)
      await settle()
      #expect(model.selectedRow != nil, "the agent has a row")
    }
    return (model, microspace, scratch)
  }

  /// The selected row's column of the file at `path` in the rig's microspace.
  private func viewerColumn(_ path: String, in model: AppModel) throws -> RowColumn.Content {
    .viewer(microspace: try #require(model.store.microspaces.first?.id), path: path)
  }

  /// How many of the selected row's columns show `content`.
  private func count(_ content: RowColumn.Content, in model: AppModel) -> Int {
    (model.selectedRow?.columns ?? []).filter { $0.content == content }.count
  }

  private func settle() async {
    for _ in 0..<3 {
      await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
    }
  }

  @Test func aPlainClickSelectsTheFileHereAsBefore() async throws {
    let (model, microspace, scratch) = try await rig()
    _ = scratch
    model.openLinkedFile(microspace.appendingPathComponent("notes.md"), click: .plain)
    #expect(model.selectedViewer?.path == "notes.md")
    #expect(model.stripColumns.isEmpty)
    #expect(model.macroWindows.count == 1)
  }

  @Test func commandClickOpensAColumnAndLeavesTheFocus() async throws {
    let (model, microspace, scratch) = try await rig()
    _ = scratch
    let notes = try viewerColumn("notes.md", in: model)
    model.openLinkedFile(microspace.appendingPathComponent("notes.md"), click: .contentPanel(focus: false))
    #expect(count(notes, in: model) == 1, "a column of the content panel: the row's")
    #expect(model.selectedViewer == nil, "the selection stays")
    #expect(model.macroWindow.columnToFocus == nil, "the focus stays where it was")
    #expect(rowColumnsTakingFocus(model).isEmpty)
    #expect(model.macroWindows.count == 1)
  }

  /// A plain ⌘-click leaves the focus where it was: an older ⇧⌘-click's request, for a
  /// column not drawn yet, goes, so it can't move the focus later (reviewer-3's 124529).
  @Test func aCommandClickDropsAnOlderFocusRequest() async throws {
    let (model, microspace, scratch) = try await rig()
    _ = scratch
    model.macroWindow.columnToFocus = try viewerColumn("third.md", in: model)
    model.openLinkedFile(microspace.appendingPathComponent("notes.md"), click: .contentPanel(focus: false))
    #expect(model.macroWindow.columnToFocus == nil)
  }

  /// 153923's decision (arch, 123350): with no item selected there is no row, so a
  /// ⌘-click opens no column, and an older focus request goes.
  @Test func commandClickWithNothingSelectedOpensNoColumn() async throws {
    let (model, microspace, scratch) = try await rig(selecting: false)
    _ = scratch
    model.macroWindow.columnToFocus = try viewerColumn("third.md", in: model)
    model.openLinkedFile(microspace.appendingPathComponent("notes.md"), click: .contentPanel(focus: true))
    #expect(model.selectedRow == nil)
    #expect(model.stripColumns.isEmpty)
    #expect(model.macroWindow.columnToFocus == nil)
    #expect(model.macroWindows.count == 1)
  }

  @Test func shiftCommandClickOpensAColumnThatTakesTheFocus() async throws {
    let (model, microspace, scratch) = try await rig()
    _ = scratch
    let notes = try viewerColumn("notes.md", in: model)
    model.openLinkedFile(microspace.appendingPathComponent("notes.md"), click: .contentPanel(focus: true))
    #expect(count(notes, in: model) == 1, "the row's viewer column")
    #expect(rowColumnsTakingFocus(model) == [notes], "it takes the focus once drawn")
    // Clicked again, the same column comes forward and takes the focus again.
    model.macroWindow.columnToFocus = nil
    model.openLinkedFile(microspace.appendingPathComponent("notes.md"), click: .contentPanel(focus: true))
    #expect(count(notes, in: model) == 1)
    #expect(rowColumnsTakingFocus(model) == [notes])
  }

  /// A ⇧⌘-clicked link with a line opens the file's editor there, and the editor's column
  /// takes the focus (`rowColumn(showingFile:)`'s editor branch; reviewer-2's 124731).
  @Test func shiftCommandClickWithALineFocusesTheEditorsColumn() async throws {
    let (model, microspace, scratch) = try await rig()
    _ = scratch
    let ms = try #require(model.store.microspaces.first?.id)
    let editor = RowColumn.Content.item(.editor(microspace: ms, path: "notes.md"))
    model.openLinkedFile(
      microspace.appendingPathComponent("notes.md"), click: .contentPanel(focus: true),
      at: EditorPlace(line: 3))
    #expect(count(editor, in: model) == 1, "the editor's column")
    #expect(rowColumnsTakingFocus(model) == [editor], "it takes the focus once drawn")
  }

  @Test func optionCommandClickOpensANewWindowWithTheFileAlone() async throws {
    let (model, microspace, scratch) = try await rig()
    _ = scratch
    let opener = model.macroWindow
    model.openLinkedFile(microspace.appendingPathComponent("third.md"), click: .newWindow)
    #expect(model.macroWindows.count == 2)
    let opened = try #require(model.macroWindows.first { $0 !== opener })
    #expect(opened.navigationHidden, "the item alone")
  }

  /// A viewer of `notes.md`, open in `model`.
  private func viewer(in model: AppModel, at microspace: URL) throws -> ViewerSession {
    let harness = try #require(model.windowHarness)
    let id = try #require(model.store.microspaces.first?.id)
    let handle = HarnessFileSession(
      harness: harness, kind: "viewer", location: microspace.path, path: "notes.md",
      payload: "{}", attachingTo: nil)
    let viewer = ViewerSession(microspaceID: id, path: "notes.md", rootURL: microspace, handle: handle)
    model.viewers.append(viewer)
    return viewer
  }

  @Test func aCommandClickedWebLinkInAViewerOpensBehind() async throws {
    let (model, microspace, scratch) = try await rig()
    _ = scratch
    var front: [URL] = []
    var behind: [URL] = []
    model.openInDefaultApp = { front.append($0) }
    model.openBehind = { behind.append($0) }
    let viewer = try viewer(in: model, at: microspace)
    let url = URL(string: "https://example.com")!
    model.openViewerLink(url.absoluteString, from: viewer, click: .contentPanel(focus: false))
    #expect(behind == [url])
    #expect(front.isEmpty)
    model.openViewerLink(url.absoluteString, from: viewer, click: .plain)
    #expect(front == [url])
  }

  @Test func aClickOnAWikiLinkOfAViewerWithNoWayToAskEndsInOneAction() async throws {
    let (model, microspace, scratch) = try await rig()
    _ = scratch
    let viewer = try viewer(in: model, at: microspace)
    // No `send`: the answer is `.unanswered` and never held, so a click must act on the
    // awaited answer, not read it again (it once looped forever).
    #expect(viewer.document.wikiAnswer("gone") == nil)
    model.openViewerLink(WikiLink.destination(file: "gone"), from: viewer)
    for _ in 0..<50 where model.alert == nil { try await Task.sleep(for: .milliseconds(20)) }
    #expect(model.alert?.title == "Couldn't open “gone”")
  }

  @Test func aCommandClickedLinkInAViewerOpensItsFileInAColumn() async throws {
    let (model, microspace, scratch) = try await rig()
    _ = scratch
    let viewer = try viewer(in: model, at: microspace)
    let before = model.selectedViewer?.id
    model.openViewerLink("third.md", from: viewer, click: .contentPanel(focus: false))
    let third = try viewerColumn("third.md", in: model)
    #expect(count(third, in: model) == 1, "the row's column")
    #expect(model.selectedViewer?.id == before, "the selection stays")
  }

  // MARK: The hover pop-up for a viewer's link (085434)

  @Test func aWebLinkInAViewerHasTheOtherAppHints() async throws {
    let (model, microspace, scratch) = try await rig()
    _ = scratch
    let viewer = try viewer(in: model, at: microspace)
    let content = try #require(model.viewerLinkHover("https://example.com/a", from: viewer))
    #expect(content.target == "https://example.com/a")
    #expect(content.hints == "click opens it in the front · ⌘-click opens it behind")
  }

  @Test func aRelativeFileAViewerOpensHasTheContentAreaHints() async throws {
    let (model, microspace, scratch) = try await rig()
    _ = scratch
    let viewer = try viewer(in: model, at: microspace)
    let content = try #require(model.viewerLinkHover("third.md", from: viewer))
    #expect(content.target == microspace.appendingPathComponent("third.md").standardizedFileURL.path)
    #expect(content.hints == "⌘-click opens in the content area · ⌥⌘-click opens in a new window")
  }

  @Test func aRelativeFileThatIsNotThereSaysNotFoundInRed() async throws {
    let (model, microspace, scratch) = try await rig()
    _ = scratch
    let viewer = try viewer(in: model, at: microspace)
    let content = try #require(model.viewerLinkHover("no-such-file.md", from: viewer))  // 085313
    #expect(content.status == "Not found")
    #expect(content.hints == nil, "a click alerts")
  }

  @Test func otherSchemesAndAnchorsInAViewerHaveNoPopUp() async throws {
    let (model, microspace, scratch) = try await rig()
    _ = scratch
    let viewer = try viewer(in: model, at: microspace)
    #expect(model.viewerLinkHover("javascript:alert(1)", from: viewer) == nil)
    #expect(model.viewerLinkHover("ssh://host/", from: viewer) == nil)
    #expect(model.viewerLinkHover("#top", from: viewer) == nil)
  }

  // MARK: The link menu

  /// 085434: the link menu has no subtitles (the hover pop-up names the clicks); its
  /// titles are as before.
  @Test func theLinkMenusEntriesHaveTheirTitlesAndNoSubtitle() async throws {
    let (model, microspace, scratch) = try await rig()
    _ = scratch
    let url = microspace.appendingPathComponent("third.md")
    let plan = model.linkMenuPlan(to: url, copyText: "third.md").joined()
    let titles = Dictionary(plan.map { ($0.command, $0.title) }, uniquingKeysWith: { a, _ in a })
    #expect(titles[.openInContentPanel] == AppModel.openInContentPanelTitle)
    #expect(titles[.copyLink] == "Copy Link")
    let web = model.linkMenuPlan(to: URL(string: "https://example.com")!, copyText: "x")
    #expect(web.joined().first { $0.command == .openLink }?.title == "Open Link")
  }

  // MARK: The focus

  @Test func aColumnsFocusGoesToItsTextViewInsideItsFrame() {
    let root = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
    let left = NSTextView(frame: NSRect(x: 10, y: 10, width: 100, height: 100))
    let field = NSTextField(frame: NSRect(x: 210, y: 150, width: 100, height: 20))
    let right = NSTextView(frame: NSRect(x: 210, y: 10, width: 100, height: 100))
    for view in [left, field, right] { root.addSubview(view) }
    let column = NSRect(x: 200, y: 0, width: 200, height: 200)
    #expect(ActiveColumnMarkerView.focusTarget(in: root, within: column) === right, "a text view first")
    right.isHidden = true
    #expect(ActiveColumnMarkerView.focusTarget(in: root, within: column) === field)
    field.isHidden = true
    #expect(ActiveColumnMarkerView.focusTarget(in: root, within: column) == nil, "none in the column")
  }
}
