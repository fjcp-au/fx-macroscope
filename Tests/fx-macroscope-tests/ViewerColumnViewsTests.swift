import Foundation
import MacroHarness
import MacsModel
import Testing

@testable import fx_macroscope

/// Files in the selected item's row (153923, once macs-28's viewer views, 084224). Open in
/// Content Panel on a file adds a `.viewer` column at the end of the selected item's row, or
/// brings it forward: never a copy. The column is the row's own side viewer, with a session
/// of its own, never the file's list session.
///
/// - **A file opened from the list** has its list session and its row: a column of the file
///   elsewhere neither holds it nor lets it go.
/// - **A file opened only for a column** opens no list session: it has no open row until its
///   row is clicked.
/// - **Rows outlive windows:** a column stays in its item's row when its window closes, and
///   comes back when the item is selected again.
@MainActor
struct ViewerColumnViewsTests {
  typealias FakeConnection = WindowHarnessTests.FakeConnection

  private final class Made { var value: [FakeConnection] = [] }
  private let made = Made()
  /// A root of its own on disk: a row drops a viewer column whose file has gone
  /// (`placePending`).
  let root = FileManager.default.temporaryDirectory
    .appendingPathComponent("macs-viewer-views-\(UUID().uuidString)").standardizedFileURL.path

  private var microspaceID: MicroSpace.ID { MicroSpace(url: URL(fileURLWithPath: root + "/ms")).id }
  private var fileURL: URL { URL(fileURLWithPath: root + "/ms/a.md") }
  /// `a.md`'s column in a row.
  private var column: RowColumn.Content { .viewer(microspace: microspaceID, path: "a.md") }

  /// A window over a harness that offers viewers and editors, its microspace `ms` holding
  /// `a.md`.
  private func rig() async throws -> (AppModel, FakeConnection) {
    try FileManager.default.createDirectory(
      atPath: root + "/ms", withIntermediateDirectories: true)
    try Data("# a\n".utf8).write(to: fileURL)
    let model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    model.bringWindowForward = { _ in }
    let made = self.made
    model.makeHarness = { root in
      WindowHarness(root: root) { _, deliver in
        let connection = FakeConnection(deliver: deliver)
        made.value.append(connection)
        return connection
      }
    }
    model.openTestMacrospace(root, microspaces: [root + "/ms"])
    try #require(model.windowHarness).start()
    let c = try #require(made.value.last)
    c.feed(
      #"{"type":"hello","protocol":1,"version":"0.9.0","kinds":["agent","mover","terminal","viewer","editor"],"root":"\#(root)","client":1}"#
    )
    await settleMainQueue()
    return (model, c)
  }

  /// Answers the window's latest start of `kind` as session `session`.
  private func answerStart(_ c: FakeConnection, kind: String, session: String) async {
    await settleMainQueue()
    let start = c.requests.last { $0["type"] as? String == "start" && $0["kind"] as? String == kind }
    let req = start?["req"] as? String ?? "?"
    c.feed(#"{"type":"started","req":"\#(req)","session":"\#(session)","kind":"\#(kind)","location":"ms"}"#)
    await settleMainQueue()
  }

  /// `a.md` opened from the list (a click on its row), started as `v1`; its viewer's item.
  private func openFromList(_ model: AppModel, _ c: FakeConnection) async throws -> Placed {
    let viewer = try #require(model.openViewer(path: "a.md", in: microspaceID))
    await answerStart(c, kind: "viewer", session: "v1")
    return .item(.viewer(microspace: viewer.microspaceID, path: viewer.path))
  }

  /// Macromail selected, and `a.md` opened in a column of its row (Open in Content Panel on
  /// the file's row), its side viewer started as `s1`.
  private func openInMacromailsRow(_ model: AppModel, _ c: FakeConnection) async throws {
    model.selectMacromail()
    model.openFileInContentPanel(url: fileURL)
    await answerStart(c, kind: "viewer", session: "s1")
    try #require(contents(model) == [.conversation, column])
  }

  private func contents(_ model: AppModel) -> [RowColumn.Content]? {
    model.selectedRow?.columns.map(\.content)
  }

  /// The column the window's Close Column acts on, if it is a row's.
  private func activeRowContent(_ model: AppModel) -> RowColumn.Content? {
    guard case .row(_, let content) = model.macroWindow.activeColumn else { return nil }
    return content
  }

  /// The last stop or detach the window sent.
  private func lastRelease(_ c: FakeConnection) -> [String: Any]? {
    c.requests.last { ["stop", "detach"].contains($0["type"] as? String ?? "") }
  }

  /// Open in Content Panel (macs-7) on a file the selected row shows already brings that
  /// column forward: no second column, from the file's row or its open row. A column
  /// showing the file as its editor counts too (review R2).
  @Test func openInContentPanelBringsTheFilesColumnForward() async throws {
    let (model, c) = try await rig()
    try await openInMacromailsRow(model, c)
    let item = Placed.item(.viewer(microspace: microspaceID, path: "a.md"))
    model.macroWindow.activeColumn = nil
    model.openFileInContentPanel(url: fileURL)
    #expect(contents(model) == [.conversation, column])
    #expect(activeRowContent(model) == column, "brought forward")
    model.macroWindow.activeColumn = nil
    model.openInContentPanel(item)
    #expect(contents(model) == [.conversation, column])
    #expect(activeRowContent(model) == column)
    // The column flipped to the file's editor (View › Editor): opening the file again
    // brings the editor's column forward, adding none.
    model.flipRowColumn(at: 1, to: .editor)
    await answerStart(c, kind: "editor", session: "e1")
    let editor = RowColumn.Content.item(.editor(microspace: microspaceID, path: "a.md"))
    try #require(contents(model) == [.conversation, editor])
    model.openFileInContentPanel(url: fileURL)
    #expect(contents(model) == [.conversation, editor], "the editor's column, no new one")
  }

  /// A file shown in one window's side panel keeps it there while another window's row
  /// shows it in a column.
  @Test func theSidePanelKeepsItsViewBesideTheColumn() async throws {
    let (model, c) = try await rig()
    let one = model.macroWindow
    let item = try await openFromList(model, c)
    let side = Placements.Place.sidePanel(one.id)
    #expect(model.placements.shown(at: side) == item)
    let two = model.addWindow()
    await settleMainQueue()
    model.within(two) {
      model.selectMacromail()
      model.openInColumn(item)
    }
    await answerStart(c, kind: "viewer", session: "s1")
    #expect(model.within(two) { contents(model) } == [.conversation, column])
    #expect(model.placements.shown(at: side) == item, "not moved to the column")
    #expect(model.within(one) { model.sidePanelColumn } == nil, "no placeholder: the side panel shows the file")
  }

  /// A file opened only for a column opens no list session, so it has no open row until
  /// its row is clicked.
  @Test func aFileOpenedOnlyForAColumnHasNoOpenRowUntilItsRowIsClicked() async throws {
    let (model, c) = try await rig()
    try await openInMacromailsRow(model, c)
    #expect(model.viewers.isEmpty, "no list session")
    #expect(model.sideViewer(for: column) != nil, "the row's own viewer")
    #expect(model.sidebarViewers(in: microspaceID, folder: nil).isEmpty, "its plain row stays")
    let viewer = try #require(model.openViewer(path: "a.md", in: microspaceID))
    #expect(model.sidebarViewers(in: microspaceID, folder: nil).map(\.id) == [viewer.id], "a click on its row gives it one")
  }

  /// The ✕ on a file's column takes it out of the row and ends its side viewer; the file had
  /// no list session to keep or let go.
  @Test func closingTheFilesColumnEndsItsViewer() async throws {
    let (model, c) = try await rig()
    try await openInMacromailsRow(model, c)
    try #require(model.sideViewer(for: column) != nil)
    model.closeRowColumn(at: 1)
    await settleMainQueue()
    #expect(contents(model) == [.conversation])
    #expect(model.sideViewer(for: column) == nil, "its viewer went with it")
    #expect(model.viewers.isEmpty)
  }

  /// The reviewer's M3, on the row: a file's list session, shown in one window's side
  /// panel, outlives another window's column of it.
  @Test func aFileWithARowKeepsItsSessionWhenAColumnOfItCloses() async throws {
    let (model, c) = try await rig()
    _ = try await openFromList(model, c)
    let two = model.addWindow()
    await settleMainQueue()
    model.within(two) {
      model.selectMacromail()
      model.openFileInContentPanel(url: fileURL)
    }
    await answerStart(c, kind: "viewer", session: "s1")
    let listBefore = c.lastReq(of: "list")
    model.within(two) { model.closeRowColumn(at: 1) }
    await settleMainQueue()
    #expect(model.within(two) { contents(model) } == [.conversation])
    let viewer = try #require(model.viewers.first, "the session stays")
    #expect(model.sidebarViewers(in: microspaceID, folder: nil).map(\.id) == [viewer.id], "and its row")
    // The column's own viewer asks whether another client watches it, then is released;
    // the list session is not.
    let list = try #require(c.lastReq(of: "list"), "the column's viewer asks before it goes")
    #expect(list != listBefore)
    let v1 =
      #"{"session":"v1","kind":"viewer","location":"ms","watchers":1,"summary":{"path":"a.md","microspace":"ms","state":"ok"}}"#
    let s1 =
      #"{"session":"s1","kind":"viewer","location":"ms","watchers":1,"summary":{"path":"a.md","microspace":"ms","state":"ok"}}"#
    c.feed(#"{"type":"sessions","req":"\#(list)","sessions":[\#(v1),\#(s1)]}"#)
    await settleMainQueue()
    await settleMainQueue()
    #expect(lastRelease(c)?["session"] as? String == "s1", "the column's viewer is released")
    let releasedV1 = c.requests.contains {
      ["stop", "detach"].contains($0["type"] as? String ?? "") && $0["session"] as? String == "v1"
    }
    #expect(!releasedV1, "the list session is kept")
  }

  /// 103321: a file shown only in the side panel, replaced there by another click, is let
  /// go: its session closes (nothing pins it: no other window).
  @Test func aFileOnlyInTheSidePanelIsLetGoWhenReplaced() async throws {
    let (model, c) = try await rig()
    let item = try await openFromList(model, c)
    let side = Placements.Place.sidePanel(model.macroWindow.id)
    #expect(model.placements.shown(at: side) == item)
    model.select(nil)
    await settleMainQueue()
    #expect(model.placements.shown(at: side) != item)
    #expect(model.viewers.isEmpty, "the session closed")
    let list = c.lastReq(of: "list") ?? "?"
    let v1 =
      #"{"session":"v1","kind":"viewer","location":"ms","watchers":1,"summary":{"path":"a.md","microspace":"ms","state":"ok"}}"#
    c.feed(#"{"type":"sessions","req":"\#(list)","sessions":[\#(v1)]}"#)
    await settleMainQueue()
    await settleMainQueue()
    let release = try #require(lastRelease(c), "and was released")
    #expect(release["type"] as? String == "stop")
    #expect(release["session"] as? String == "v1")
  }

  /// Rows outlive windows (153923, the human: select an item again and its columns come back):
  /// a file's column stays in its item's row when the window that showed it closes.
  /// - **Its viewer is let go:** the column's own viewer `s1` was that window's alone, so it
  ///   is released, as the column's ✕ releases it; nothing else holds it.
  /// - **It comes back:** a window that selects the item again draws the column with a
  ///   viewer of its own.
  @Test func aFilesColumnStaysInItsRowWhenItsWindowCloses() async throws {
    let (model, c) = try await rig()
    let one = model.macroWindow
    let two = model.addWindow()
    await settleMainQueue()
    model.within(two) { model.selectMacromail() }
    let key = try #require(model.within(two) { model.selectedItemKey })
    model.within(two) { model.openFileInContentPanel(url: fileURL) }
    await answerStart(c, kind: "viewer", session: "s1")
    let listBefore = c.lastReq(of: "list")
    model.removeWindow(two)
    await settleMainQueue()
    #expect(model.layouts.row(for: key).columns.map(\.content) == [.conversation, column])
    // A viewer that closes unless watched asks first (`watchedHereAlone`): answer it.
    if let list = c.lastReq(of: "list"), list != listBefore {
      let s1 =
        #"{"session":"s1","kind":"viewer","location":"ms","watchers":1,"summary":{"path":"a.md","microspace":"ms","state":"ok"}}"#
      c.feed(#"{"type":"sessions","req":"\#(list)","sessions":[\#(s1)]}"#)
      await settleMainQueue()
      await settleMainQueue()
    }
    #expect(lastRelease(c)?["session"] as? String == "s1", "the closed window's viewer is let go")
    model.within(one) { model.selectMacromail() }
    await settleMainQueue()
    #expect(model.within(one) { contents(model) } == [.conversation, column], "it comes back")
    #expect(model.within(one) { model.sideViewer(for: column) } != nil, "with a viewer of its own")
  }

  /// One editor per file (macs-29): the ✕ on the column of an editor that is its file's
  /// only session, with its row, hides it: the session, its row and agent stay, shown
  /// nowhere, and nothing is released.
  @Test func anOnlyEditorsColumnCrossHidesIt() async throws {
    let (model, c) = try await rig()
    let editor = try #require(model.openEditor(path: "a.md", in: microspaceID, selecting: false))
    await answerStart(c, kind: "editor", session: "e1")
    let placed = Placed.editor(microspace: editor.microspaceID, path: editor.path)
    model.selectMacromail()
    model.openInColumn(placed)
    try #require(contents(model) == [.conversation, .item(placed)])
    model.closeRowColumn(at: 1)
    await settleMainQueue()
    #expect(contents(model) == [.conversation])
    #expect(model.viewers.map(\.id) == [editor.id], "the editor stays open, its row with it")
    #expect(model.isHidden(editor))
    #expect(model.placements.place(of: placed) == nil)
    #expect(lastRelease(c) == nil, "nothing released")
  }
}
