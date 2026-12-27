import AppKit
import Foundation
import MacroHarness
import MacsModel
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// Other items' columns in the selected item's row (153923, once the column strip, macs-25,
/// 084224): Open in Content Panel adds a column at the end of the selected item's row, a
/// second open brings it forward, and every column goes and comes back with its item:
/// there are no window-level columns (the human 17:58).
@MainActor
struct ColumnStripTests {
  let model: AppModel
  let wsA = URL(fileURLWithPath: "/tmp/column-strip-ws-\(UUID())")

  init() {
    // Protocol panes: Tabs needs the selected agent's conversation (`setArrangement`).
    model = AppModel(
      factory: ProtocolPaneFactory(),
      launch: { _, microspace, _ in
        LaunchCommand(
          executable: "/nonexistent/fx-microharness", arguments: [], environment: [:],
          currentDirectory: microspace.url ?? URL(fileURLWithPath: "/tmp"))
      },
      validate: { .success($0) })
    model.bringWindowForward = { _ in }
  }

  private var store: MicroSpaceStore { model.store }

  /// Lets work queued for the main queue's next turn run.
  private func settle() async {
    for _ in 0..<2 {
      await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
    }
  }

  /// Three agents with stamps in one microspace (so each has a row), `a` selected.
  private func rig() async throws -> (a: Session.ID, b: Session.ID, c: Session.ID) {
    model.openMicroSpace(at: wsA)
    let ms = try #require(store.microspaces.first?.id)
    let ids = try ["2026-12-02-130000+0800", "2026-12-02-130100+0800", "2026-12-02-130200+0800"].map {
      try #require(model.newSession(in: ms, conversation: $0))
    }
    await settle()
    model.select(ids[0])
    _ = try #require(model.pane(for: ids[0]) as? ProtocolPane)
    return (ids[0], ids[1], ids[2])
  }

  /// Agent `id`'s column, as another item's row holds it.
  private func column(_ id: Session.ID) throws -> RowColumn.Content {
    RowColumn.Content(placed: try #require(model.placed(id)))
  }

  private var contents: [RowColumn.Content]? { model.selectedRow?.columns.map(\.content) }

  /// `item`'s row as saved: its conversation, then `columns`; then shown, as selecting the
  /// item shows it (`loadStrip`, the swap's).
  private func showRow(_ columns: [RowColumn.Content], of item: ItemKey) {
    model.layouts.setRow(
      ItemRow(columns: [RowColumn(.conversation)] + columns.map { RowColumn($0) }), for: item)
    model.loadStrip(of: item, in: model.macroWindow)
  }

  // MARK: Open in Content Panel (macs-25, on the row)

  @Test func anAgentOpensAtTheEndOfTheSelectedItemsRow() async throws {
    let (_, b, c) = try await rig()
    model.openInColumn(try #require(model.placed(b)))
    model.openInColumn(try #require(model.placed(c)))
    #expect(contents == [.conversation, try column(b), try column(c)])
    let item = try #require(model.selectedItemKey)
    #expect(model.macroWindow.activeColumn == .row(item, try column(c)), "the column opened last is active")
    #expect(model.activeRowColumn == 2)
  }

  @Test func aSecondOpenAddsNoColumnAndBringsItForward() async throws {
    let (_, b, c) = try await rig()
    model.openInColumn(try #require(model.placed(b)))
    model.openInColumn(try #require(model.placed(c)))
    model.setArrangement(.tabs)
    model.selectRowFront(0)
    model.openInColumn(try #require(model.placed(b)))
    #expect(contents == [.conversation, try column(b), try column(c)])
    #expect(model.selectedRow?.frontIndex == 1)
  }

  /// The selected agent is its own row's conversation: opening it adds no column.
  @Test func theSelectedAgentOpensNoColumnOfItsOwn() async throws {
    let (a, _, _) = try await rig()
    model.openInColumn(try #require(model.placed(a)))
    #expect(contents == [.conversation])
  }

  /// An agent in another item's row keeps running and keeps its own row: selected, it shows
  /// that row; the other item's row keeps its column.
  @Test func anOpenedAgentRunsOnAndKeepsItsOwnRow() async throws {
    let (a, b, _) = try await rig()
    model.openInColumn(try #require(model.placed(b)))
    model.select(b)
    await settle()
    #expect(contents == [.conversation], "b's own row")
    #expect(store.session(b) != nil)
    model.select(a)
    await settle()
    #expect(contents == [.conversation, try column(b)], "still in a's row")
  }

  /// The human 17:58: A's conversation and a file; B's conversation at the far right. Select
  /// another item and all of them go; select A again and all three come back.
  @Test func everyColumnGoesAndComesBackWithItsItem() async throws {
    let (a, b, c) = try await rig()
    let ms = try #require(store.microspaces.first?.id)
    let file = RowColumn.Content.viewer(microspace: ms, path: "notes.md")
    model.showInRow(file)
    model.openInColumn(try #require(model.placed(b)))
    #expect(contents == [.conversation, file, try column(b)])
    model.select(c)
    await settle()
    #expect(contents == [.conversation], "no column stays when the selection changes")
    model.selectMacromail()
    #expect(contents == [.conversation])
    model.select(a)
    await settle()
    #expect(contents == [.conversation, file, try column(b)], "all three come back")
  }

  /// An agent's row and a file agent's have Open in Content Panel (macs-7), which opens the
  /// column in the selected item's row.
  @Test func anAgentsRowOpensItInANewColumn() async throws {
    let (_, b, _) = try await rig()
    let row = AppModel.SidebarItem(kind: .session(b), depth: 0, id: AnyHashable("b"))
    let plan = model.rowMenuPlan(for: [.session(b)], row: row)
    let open = try #require(plan.joined().first { $0.command == .openInContentPanel })
    #expect(open.title == AppModel.openInContentPanelTitle)
    #expect(open.run == .column(try #require(model.placed(b))))
    model.perform(open)
    #expect(contents == [.conversation, try column(b)])
  }

  /// A saved column whose agent or microspace has gone is left out when its item shows.
  @Test func aColumnWhoseItemIsGoneIsLeftOut() async throws {
    let (a, b, c) = try await rig()
    let ms = try #require(store.microspaces.first?.id)
    let item = try #require(model.selectedItemKey)
    model.select(c)
    await settle()
    model.layouts.setRow(
      ItemRow(columns: [
        RowColumn(.conversation),
        RowColumn(.item(.item(.agent(microspace: ms, stamp: "no-such-agent")))),
        RowColumn(.viewer(microspace: "/tmp/no-such-microspace", path: "a.md")),
        RowColumn(try column(b)),
      ]), for: item)
    model.select(a)
    await settle()
    let expected: [RowColumn.Content] = [.conversation, try column(b)]
    let shown = contents
    #expect(shown == expected)
  }

  // MARK: Dividers (043519)

  /// A divider is all grab zone: its line and `PanelDivider.grab` either side.
  @Test func aColumnsDividerIsAGapOfItsGrabZone() {
    #expect(SideColumnLayout.divider == PanelDivider.line + 2 * PanelDivider.grab)
    #expect(PanelDivider.overhang(width: SideColumnLayout.divider) == 0)
  }

  // MARK: Fresh agents (macs-33)
  // 153923: a row saves a fresh agent's placeholder as an `.item` column; the pure ones
  // stay as they are.

  /// A new agent with no stamp yet is saved as a fresh agent in the folder it was started
  /// in (macs-33); one whose session has gone is left out.
  @Test func aNewAgentIsSavedAsAFreshAgentInItsFolder() async throws {
    _ = try await rig()
    let ms = try #require(store.microspaces.first?.id)
    let docs = wsA.appendingPathComponent("docs").path
    let fresh = try #require(store.addSession(to: ms, directory: docs, selecting: false)).id
    #expect(
      model.savedItem(.item(.newAgent(session: fresh.uuidString)))
        == .item(.freshAgent(microspace: ms, folder: "docs")))
    #expect(model.savedItem(.item(.newAgent(session: UUID().uuidString))) == nil)
  }

  /// A fresh agent in a row comes back as its placeholder while its folder is there (the
  /// root always is); one whose folder has gone is left out.
  @Test func aFreshAgentComesBackWhileItsFolderIsThere() async throws {
    _ = try await rig()
    let ms = try #require(store.microspaces.first?.id)
    let item = try #require(model.selectedItemKey)
    let root = Placed.item(.freshAgent(microspace: ms, folder: ""))
    let gone = Placed.item(.freshAgent(microspace: ms, folder: "no-such-folder"))
    showRow([.item(root), .item(gone)], of: item)
    #expect(model.stripColumns.map(\.item) == [root])
    let shown = contents
    #expect(shown == [.conversation, .item(root)])
    guard case .freshAgent(let microspace, let folder) = model.columnContent(root) else {
      Issue.record("not a fresh agent")
      return
    }
    #expect(microspace == ms)
    #expect(folder.isEmpty)
  }

  /// The row's item column hands a fresh agent its Start, as the strip's columns did
  /// (153923): without one, the column's Start button stays disabled.
  @Test func theRowsColumnHandsAFreshAgentItsStart() async throws {
    _ = try await rig()
    let ms = try #require(store.microspaces.first?.id)
    let item = try #require(model.selectedItemKey)
    let fresh = Placed.item(.freshAgent(microspace: ms, folder: ""))
    showRow([.item(fresh)], of: item)
    #expect(RowColumnView.startFresh(nil, model: model, window: model.macroWindow) == nil, "no column, no Start")
    let start = try #require(
      RowColumnView.startFresh(model.columnShowing(fresh), model: model, window: model.macroWindow),
      "the column's Start is enabled")
    let before = Set(store.sessions(in: wsA.path).map(\.id))
    start()
    let started = try #require(store.sessions(in: wsA.path).map(\.id).first { !before.contains($0) })
    #expect(store.selectedSessionID == started, "Start starts the agent and selects it")
    #expect(
      model.layouts.row(for: item).columns.map(\.content)
        == [.conversation, .item(.item(.newAgent(session: started.uuidString)))],
      "in the fresh agent's column")
  }

  /// Start on a fresh agent's placeholder starts an agent whose new-agent item takes the
  /// same column of the row, and keeps it once its stamp arrives (macs-33). Start selects
  /// the new agent (`addSession`), so the strip shows its own row, its conversation alone;
  /// back on the item, the strip shows the agent in the placeholder's place.
  @Test func startOnAFreshAgentStartsItInItsColumn() async throws {
    let (a, _, _) = try await rig()
    let ms = try #require(store.microspaces.first?.id)
    let item = try #require(model.selectedItemKey)
    showRow([.item(.item(.freshAgent(microspace: ms, folder: "")))], of: item)
    let showing = try #require(model.stripColumns.first)
    let before = Set(store.sessions(in: wsA.path).map(\.id))
    model.startFreshAgent(in: showing)
    let started = try #require(store.sessions(in: wsA.path).map(\.id).first { !before.contains($0) })
    let fresh = RowColumn.Content.item(.item(.newAgent(session: started.uuidString)))
    var row = model.layouts.row(for: item).columns.map(\.content)
    #expect(row == [.conversation, fresh], "the placeholder's column")
    #expect(store.selectedSessionID == started, "Start selects the new agent")
    #expect(model.selectedItemKey != item)
    #expect(model.macroWindow.stripItem == model.selectedItemKey, "the strip follows it")
    #expect(model.stripColumns.isEmpty, "the new agent's own row: its conversation alone")
    await settle()
    row = model.layouts.row(for: item).columns.map(\.content)
    #expect(row == [.conversation, fresh], "its own row didn't take it")

    let stamp = "2026-12-02-140000+0800"
    store.recordConversation(started, conversation: stamp, stamp: stamp)
    await settle()
    row = model.layouts.row(for: item).columns.map(\.content)
    #expect(row == [.conversation, .item(.item(.agent(microspace: ms, stamp: stamp)))])
    #expect(store.selectedSessionID == started, "still the new agent")
    #expect(model.stripColumns.isEmpty, "its own row, still its conversation alone")

    model.select(a)
    #expect(model.selectedItemKey == item)
    #expect(
      model.stripColumns.map(\.item) == [.item(.agent(microspace: ms, stamp: stamp))],
      "back on the item, the agent in the placeholder's column")
  }

  @Test func aFreshAgentsFolderIsRelativeToItsMicrospace() {
    let root = URL(fileURLWithPath: "/ms")
    #expect(AppModel.relativeFolder("/ms/docs/a", under: root) == "docs/a")
    #expect(AppModel.relativeFolder("/ms", under: root) == "")
    #expect(AppModel.relativeFolder("/msx/docs", under: root) == "")
    #expect(AppModel.relativeFolder(nil, under: root) == "")
    #expect(AppModel.relativeFolder("/ms/docs", under: nil) == "")
    #expect(AppModel.freshAgentDirectory("docs", under: root) == "/ms/docs")
    #expect(AppModel.freshAgentDirectory("", under: root) == nil)
  }

  // MARK: Editors' columns (macs-28, macs-33)
  // 153923: a file's viewer is a `.viewer` column of the row (the side viewer's tests);
  // its editor is an `.item` column, opened as the strip's was (`openColumnFiles`).

  /// An editor's column in a row comes back as its editor's (macs-33), not its viewer's.
  @Test func anEditorsColumnComesBackAsAnEditors() async throws {
    _ = try await rig()
    let ms = try #require(store.microspaces.first?.id)
    let item = try #require(model.selectedItemKey)
    let editor = Placed.editor(microspace: ms, path: "a.md")
    showRow([.item(editor)], of: item)
    #expect(model.stripColumns.map(\.item) == [editor])
    #expect(contents == [.conversation, .item(editor)])
  }

  /// An editor's column shows "Opening" until the harness offers viewers.
  @Test func anEditorsColumnWaitsForViewers() async throws {
    _ = try await rig()
    let ms = try #require(store.microspaces.first?.id)
    let item = try #require(model.selectedItemKey)
    let editor = Placed.editor(microspace: ms, path: "notes.md")
    #expect(!model.offersViewers)
    showRow([.item(editor)], of: item)
    guard case .opening(let path) = model.columnContent(editor) else {
      Issue.record("not opening")
      return
    }
    #expect(path == "notes.md")
  }

  /// Once the harness offers viewers, an editor's column whose file has gone is dropped
  /// from the row; another item's column stays.
  @Test func anEditorsColumnWhoseFileHasGoneIsDropped() async throws {
    let (_, b, _) = try await rig()
    let ms = try #require(store.microspaces.first?.id)
    let gone = Placed.editor(microspace: ms, path: "also-gone.md")
    model.openInColumn(gone)
    model.openInColumn(try #require(model.placed(b)))
    #expect(contents == [.conversation, .item(gone), try column(b)])
    model.offersViewers = true
    model.openColumnFiles()
    let expected: [RowColumn.Content] = [.conversation, try column(b)]
    let shown = contents
    #expect(shown == expected)
  }

  /// A window over a harness that offers viewers (macs-28's rig, `ViewerColumnViewsTests`),
  /// its microspace `ms` a real folder holding `a.md`; the microspace's id.
  private func viewerRig(
    _ scratch: ScratchDir, kinds: String = #""agent","viewer","editor""#
  ) async throws -> MicroSpace.ID {
    final class Made { var value: [WindowHarnessTests.FakeConnection] = [] }
    let root = scratch.url.path
    let folder = try scratch.dir("ms")
    try Data("# a\n".utf8).write(to: folder.appendingPathComponent("a.md"))
    let made = Made()
    model.makeHarness = { root in
      WindowHarness(root: root) { _, deliver in
        let connection = WindowHarnessTests.FakeConnection(deliver: deliver)
        made.value.append(connection)
        return connection
      }
    }
    model.openTestMacrospace(root, microspaces: [folder.path])
    try #require(model.windowHarness).start()
    let c = try #require(made.value.last)
    c.feed(
      #"{"type":"hello","protocol":1,"version":"0.9.0","kinds":[\#(kinds)],"root":"\#(root)","client":1}"#
    )
    await settle()
    return MicroSpace(url: folder).id
  }

  /// An editor's column in Macromail's row comes back as its editor's (macs-33), and a
  /// file not open before opens only for its column: no open row (macs-28).
  @Test func anEditorsColumnComesBackOpenOnlyForIt() async throws {
    let scratch = try ScratchDir()
    let ms = try await viewerRig(scratch)
    #expect(model.offersViewers)
    model.selectMacromail()
    let item = try #require(model.selectedItemKey)
    let editor = Placed.editor(microspace: ms, path: "a.md")
    showRow([.item(editor)], of: item)
    #expect(model.stripColumns.map(\.item) == [editor])
    #expect(model.viewers.count == 1, "the editor")
    #expect(model.viewers.allSatisfy { $0.columnOnly })
    #expect(model.viewers.contains { $0.kind == .editor })
    guard case .file = model.columnContent(editor) else {
      Issue.record("not open")
      return
    }
  }

  /// A harness that starts no editors gives an editor's column its file's viewer instead:
  /// the row's column flips to the file's view, in place.
  @Test func anEditorsColumnFallsBackToItsViewerWithoutEditors() async throws {
    let scratch = try ScratchDir()
    let ms = try await viewerRig(scratch, kinds: #""agent","viewer""#)
    #expect(!model.offersEditors)
    model.selectMacromail()
    let item = try #require(model.selectedItemKey)
    showRow([.item(.editor(microspace: ms, path: "a.md"))], of: item)
    let shown = contents
    #expect(shown == [.conversation, .viewer(microspace: ms, path: "a.md")])
    #expect(model.viewers.count == 1)
  }

  // MARK: An agent in a tab (macs-26)

  /// An agent's tab behind the front one is hidden, so AppKit moves the keyboard off it,
  /// and only a shown column hands its pane the keyboard.
  @Test func anAgentInATabBehindNeverTakesTheKeyboard() async {
    let pane = FakeSessionPane()
    var embeds = 0
    pane.onEmbed = { embeds += 1 }
    let container = ColumnPaneContainer()
    container.adopt(pane, shown: false)
    await settle()
    #expect(pane.view.superview === container)
    #expect(container.isHidden)
    #expect(embeds == 0, "a tab behind doesn't take the keyboard")

    container.adopt(pane, shown: true)
    await settle()
    #expect(!container.isHidden)
    #expect(embeds == 1, "brought to the front, it does")
    container.adopt(pane, shown: true)
    await settle()
    #expect(embeds == 1, "a redraw while shown doesn't take it again")

    container.adopt(pane, shown: false)
    #expect(container.isHidden)
  }
}
