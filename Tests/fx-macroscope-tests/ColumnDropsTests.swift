import AppKit
import Foundation
import MacroHarness
import MacsModel
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// Drops on a window's detail (macs-27, 084224; on the row since 153923): where a drop lands
/// in the selected item's row, what the private type and a file URL place, which drops are
/// refused, and a column moved alone to a new window.
@MainActor
struct ColumnDropsTests {
  let model: AppModel
  let root = "/tmp/column-drops-macro"
  private let spawned = Spawned()

  init() {
    model = AppModel(factory: FakeSessionPaneFactory(), validate: { .success($0) })
    model.bringWindowForward = { _ in }
    model.spawnWindow = { [spawned] window in spawned.windows.append(window) }
  }

  private var store: MicroSpaceStore { model.store }

  /// Lets work queued for the main queue's next turn run.
  private func settle() async {
    for _ in 0..<2 {
      await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
    }
  }

  /// A macrospace (so drags carry its root) with a microspace of three new agents (none has
  /// a row of its own until its stamp comes), Macromail selected in the first window, its
  /// row the conversation and `b`'s column; `a` and `c` shown nowhere; and a second window.
  private func rig() async throws -> (one: MacroWindow, two: MacroWindow, a: Placed, b: Placed, c: Placed) {
    model.openTestMacrospace(root, microspaces: [root + "/ws-a"])
    let ms = try #require(store.microspaces.first?.id)
    let a = try #require(store.addSession(to: ms, conversation: "conv-a", selecting: false)).id
    let b = try #require(store.addSession(to: ms, conversation: "conv-b", selecting: false)).id
    let c = try #require(store.addSession(to: ms, conversation: "conv-c", selecting: false)).id
    let one = model.macroWindow
    model.selectMacromail()
    await settle()
    let placedA = try #require(model.placed(a))
    let placedB = try #require(model.placed(b))
    let placedC = try #require(model.placed(c))
    // Open in Column refuses a new agent: `b` joins the row as the row's own column.
    model.showInRow(.item(placedB))
    let two = model.addWindow()
    await settle()
    model.activate(one)
    #expect(row(in: one) == [.conversation, .item(placedB)], "the rig's row")
    return (one, two, placedA, placedB, placedC)
  }

  private var here: String { model.macrospace?.root.standardizedFileURL.path ?? "" }

  private func columns(of window: MacroWindow) -> [Showing] {
    model.placements.window(window.id).columns
  }

  /// The selected item's row in `window`, by its columns' content.
  private func row(in window: MacroWindow) -> [RowColumn.Content]? {
    model.within(window) { model.selectedRow?.columns.map(\.content) }
  }

  /// The files the active window's slots show.
  private func slotFiles() -> [String?] {
    model.macroWindow.panels.slots.map { $0?.viewer?.place.path }
  }

  /// A window over a harness that offers viewers (`ColumnStripTests`' rig), its macrospace
  /// the scratch folder and its microspace `ms` a real folder holding `a.md` and `b.md`;
  /// Macromail selected when `selecting`, so the window has a row. The microspace's id.
  private func viewerRig(_ scratch: ScratchDir, selecting: Bool = true) async throws -> MicroSpace.ID {
    final class Made { var value: [WindowHarnessTests.FakeConnection] = [] }
    let root = scratch.url.path
    let folder = try scratch.dir("ms")
    try Data("# a\n".utf8).write(to: folder.appendingPathComponent("a.md"))
    try Data("# b\n".utf8).write(to: folder.appendingPathComponent("b.md"))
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
      #"{"type":"hello","protocol":1,"version":"0.9.0","kinds":["agent","viewer","editor"],"root":"\#(root)","client":1}"#
    )
    await settle()
    if selecting { model.selectMacromail() }
    return MicroSpace(url: folder).id
  }

  /// A Finder file URL's pasteboard item.
  private func fileURLItem(_ url: URL) -> NSPasteboardItem {
    let item = NSPasteboardItem()
    item.setString(url.absoluteString, forType: .fileURL)
    return item
  }

  private func pasteboardItem(_ carried: ListDragItem) throws -> NSPasteboardItem {
    let item = NSPasteboardItem()
    item.setData(try JSONEncoder().encode(carried), forType: ListDragItem.type)
    return item
  }

  // MARK: Where a drop lands

  private let divider = SideColumnLayout.divider

  /// A row of columns laid out as `ItemRowView` lays it out, `total` wide.
  private func frames(
    _ widths: [CGFloat?], least: [CGFloat]? = nil, tabs: Bool = false, total: CGFloat
  ) -> ItemRowLayout.Frames {
    ItemRowLayout.frames(
      widths: widths, least: least ?? widths.map { _ in SideColumnLayout.minimumWidth }, tabs: tabs,
      front: 0, total: total, height: 0, divider: divider, bar: 0)
  }

  @Test func aDropLandsBeforeAColumnOnItsLeftHalfAndAfterItOnItsRight() {
    let laid = frames([nil, 300, nil], total: 1200)
    func spot(_ x: CGFloat) -> Int { ItemRowLayout.dropIndex(atX: x, in: laid) }
    for (index, column) in laid.columns.enumerated() {
      #expect(spot(column.rect.minX + 10) == index, "column \(index)'s left half")
      #expect(spot(column.rect.maxX - 10) == index + 1, "column \(index)'s right half")
    }
    #expect(spot(-20) == 0, "left of every column: the start")
    #expect(spot(1300) == 3, "right of every column: the end")
  }

  @Test func aDropOnADividersGapLandsBeforeTheColumnRightOfIt() throws {
    // Column 1 dragged to 300 pt: its midpoint is at its own 150 pt.
    let laid = frames([nil, 300, nil], total: 1200)
    func spot(_ x: CGFloat) -> Int { ItemRowLayout.dropIndex(atX: x, in: laid) }
    let gap = try #require(laid.columns[1].divider)
    #expect(spot(gap - 1) == 1, "column 0's right half")
    #expect(spot(gap) == 1)
    #expect(spot(gap + divider - 1) == 1)
    let start = laid.columns[1].rect.minX
    #expect(laid.columns[1].rect.width == CGFloat(300))
    #expect(spot(start + 140) == 1)
    #expect(spot(start + 160) == 2)
  }

  @Test func aDropOnTheSpilledTabsLandsBeforeTheHostOrAfterTheLastTab() throws {
    let laid = frames([nil, nil, nil, nil], total: 600)
    #expect(laid.tabs == [1, 2, 3], "two fit: the second hosts the rest")
    func spot(_ x: CGFloat) -> Int { ItemRowLayout.dropIndex(atX: x, in: laid) }
    let host = laid.columns[1].rect
    #expect(spot(host.minX + 1) == 1)
    #expect(spot(host.maxX - 1) == 4)
    #expect(spot(laid.columns[0].rect.maxX - 1) == 1)
  }

  @Test func aDropInTabsLandsBeforeTheFirstTabOrAfterTheLast() {
    let laid = frames([nil, nil, nil], tabs: true, total: 900)
    func spot(_ x: CGFloat) -> Int { ItemRowLayout.dropIndex(atX: x, in: laid) }
    #expect(spot(10) == 0)
    #expect(spot(440) == 0)
    #expect(spot(460) == 3)
    #expect(spot(890) == 3)
  }

  @Test func aWindowWithNoRowTakesADropInItsSidePanel() {
    #expect(model.selectedItemKey == nil)
    #expect(model.dropSpot(atX: 10, width: 1000) == .sidePanel)
    #expect(model.dropSpot(atX: 990, width: 1000) == .sidePanel)
  }

  /// The reviewer's must-fix (121350): the spot is the row's index, the conversation
  /// counted, as the row view draws it; no band at the edge.
  @Test func theDropSpotIsTheRowsIndexTheConversationCounted() async throws {
    let (one, _, _, _, _) = try await rig()
    let room = 1200 - divider
    func spot(_ x: CGFloat) -> DropSpot { model.within(one) { model.dropSpot(atX: x, width: 1200) } }
    #expect(spot(10) == .row(at: 0), "before the conversation")
    #expect(spot(room / 2 - 10) == .row(at: 1), "the conversation's right half")
    #expect(spot(room / 2 + divider + 10) == .row(at: 1), "b's left half")
    #expect(spot(1190) == .row(at: 2), "after b")
  }

  // MARK: What a drop carries

  @Test func aRowsAgentPlacesItsItem() async throws {
    let (_, _, _, _, c) = try await rig()
    guard case .item(let key) = c else { Issue.record("an agent's item"); return }
    let drop = model.columnDrop(try pasteboardItem(ListDragItem(macrospace: here, item: key)), at: .row(at: 1))
    #expect(drop == .move(MoveSubject(item: c)))
  }

  @Test func aHeaderPlacesItsViewByItsID() async throws {
    let (one, _, _, b, _) = try await rig()
    let column = try #require(columns(of: one).first)
    let written = try #require(ColumnDragHandleView.pasteboardItem(of: column, model: model))
    #expect(written.types == [ListDragItem.type], "a header carries the private type alone, never a file URL")
    #expect(model.columnDrop(written, at: .sidePanel) == .move(MoveSubject(item: b, showing: column.id)))
  }

  @Test func dropsTheRowCannotTakeAreRefused() async throws {
    let (_, _, _, _, c) = try await rig()
    guard case .item(let key) = c else { Issue.record("an agent's item"); return }
    let elsewhere = ListDragItem(macrospace: "/tmp/another-macro", item: key)
    #expect(model.columnDrop(try pasteboardItem(elsewhere), at: .row(at: 1)) == nil, "another macrospace's")
    let folder = ListDragItem(macrospace: here, item: nil)
    #expect(model.columnDrop(try pasteboardItem(folder), at: .row(at: 1)) == nil, "a folder's")
    let mail = ListDragItem(macrospace: here, item: .macromail)
    #expect(model.columnDrop(try pasteboardItem(mail), at: .row(at: 1)) == nil, "Macromail's")
    let gone = ListDragItem(macrospace: here, item: key, showing: UUID())
    #expect(model.columnDrop(try pasteboardItem(gone), at: .row(at: 1)) == nil, "a closed column's")
    let file = NSPasteboardItem()
    file.setString(URL(fileURLWithPath: root + "/ws-a/README.md").absoluteString, forType: .fileURL)
    #expect(model.columnDrop(file, at: .sidePanel) == nil, "a file URL off the row")
  }

  /// The selected item's own row can't show it: its drop there is refused, and placing it
  /// changes nothing. A file alone is selected: its row is its own `.viewer` key's.
  @Test func theSelectedItemOnItsOwnRowIsRefused() async throws {
    let scratch = try ScratchDir()
    let ms = try await viewerRig(scratch, selecting: false)
    let one = model.macroWindow
    let file = try #require(model.openForColumn(microspace: ms, path: "a.md"))
    let viewer = try #require(model.viewers.first)
    model.selectViewer(viewer.id, keepingTab: true)
    await settle()
    let key = ItemKey.viewer(microspace: ms, path: "a.md")
    try #require(model.selectedItemKey == key)
    let before = row(in: one)
    let carried = try pasteboardItem(ListDragItem(macrospace: here, item: key))
    #expect(model.columnDrop(carried, at: .row(at: 1)) == nil)
    #expect(model.columnDrop(carried, at: .sidePanel) == .move(MoveSubject(item: file)), "its side panel takes it")
    let url = scratch.url.appendingPathComponent("ms/a.md")
    #expect(model.columnDrop(fileURLItem(url), at: .row(at: 1)) == nil, "its Finder file too")
    model.performDrop(.move(MoveSubject(item: file)), at: .row(at: 1), in: one)
    model.performDrop(.open(microspace: ms, path: "a.md"), at: .row(at: 0), in: one)
    #expect(row(in: one) == before)
  }

  // MARK: Where it is placed

  @Test func aRowDroppedBetweenTheConversationAndAColumnGoesThere() async throws {
    let (one, _, _, b, c) = try await rig()
    model.performDrop(.move(MoveSubject(item: c)), at: .row(at: 1), in: one)
    #expect(row(in: one) == [.conversation, .item(c), .item(b)])
  }

  @Test func aRowDroppedAtTheRowsStartGoesFirst() async throws {
    let (one, _, _, b, c) = try await rig()
    model.performDrop(.move(MoveSubject(item: c)), at: .row(at: 0), in: one)
    #expect(row(in: one) == [.item(c), .conversation, .item(b)])
  }

  @Test func aRowDroppedAtTheRowsEndGoesLast() async throws {
    let (one, _, _, b, c) = try await rig()
    model.performDrop(.move(MoveSubject(item: c)), at: .row(at: 2), in: one)
    #expect(row(in: one) == [.conversation, .item(b), .item(c)])
  }

  @Test func aHeaderDroppedWithinItsRowMovesThereKeepingItsView() async throws {
    let (one, _, _, b, _) = try await rig()
    let column = try #require(columns(of: one).first)
    model.performDrop(.move(MoveSubject(item: b, showing: column.id)), at: .row(at: 0), in: one)
    #expect(row(in: one) == [.item(b), .conversation])
    #expect(columns(of: one).map(\.id) == [column.id])
  }

  @Test func aFinderFileInTheMacrospaceIsAViewerColumnAtTheSpot() async throws {
    let scratch = try ScratchDir()
    let ms = try await viewerRig(scratch)
    let one = model.macroWindow
    for name in ["b.md", "a.md"] {
      let url = scratch.url.appendingPathComponent("ms/" + name)
      let drop = try #require(model.columnDrop(fileURLItem(url), at: .row(at: 1)))
      #expect(drop == .open(microspace: ms, path: name))
      model.performDrop(drop, at: .row(at: 1), in: one)
    }
    let a = RowColumn.Content.viewer(microspace: ms, path: "a.md")
    let b = RowColumn.Content.viewer(microspace: ms, path: "b.md")
    #expect(row(in: one) == [.conversation, a, b], "each lands where it was dropped")
    #expect(model.viewers.allSatisfy { !$0.columnOnly }, "the row's own viewer: no column-only list session")
    #expect(Set(slotFiles().compactMap { $0 }) == ["a.md", "b.md"], "the slots show them")
  }

  @Test func aFinderFileOutsideTheMacrospaceOrOneNoViewerOpensIsRefused() async throws {
    let scratch = try ScratchDir()
    _ = try await viewerRig(scratch)
    let elsewhere = try ScratchDir()
    let outside = elsewhere.url.appendingPathComponent("c.md")
    try Data("# c\n".utf8).write(to: outside)
    #expect(model.columnDrop(fileURLItem(outside), at: .row(at: 1)) == nil, "outside the macrospace")
    let missing = scratch.url.appendingPathComponent("ms/missing.md")
    #expect(!model.canOpenViewer(of: missing))
    #expect(model.columnDrop(fileURLItem(missing), at: .row(at: 1)) == nil, "one no viewer opens")
  }

  /// An open file's row places its viewer (103935: a file runs no agent of its own, so its
  /// row is the only one that carries it), as the row's own viewer column.
  @Test func anOpenFilesRowPlacesItsViewer() async throws {
    let scratch = try ScratchDir()
    let ms = try await viewerRig(scratch)
    let one = model.macroWindow
    let file = try #require(model.openForColumn(microspace: ms, path: "a.md"))
    let key = ItemKey.viewer(microspace: ms, path: "a.md")
    let drop = try #require(model.columnDrop(try pasteboardItem(ListDragItem(macrospace: here, item: key)), at: .row(at: 0)))
    #expect(drop == .move(MoveSubject(item: file)))
    model.performDrop(drop, at: .row(at: 0), in: one)
    #expect(row(in: one) == [.viewer(microspace: ms, path: "a.md"), .conversation])
  }

  @Test func aClosedFilesRowShowsItInTheRowAndGoesWithItsColumn() async throws {
    let scratch = try ScratchDir()
    let ms = try await viewerRig(scratch)
    let one = model.macroWindow
    let carried = ListDragItem(macrospace: here, item: .viewer(microspace: ms, path: "a.md"))
    let drop = try #require(model.columnDrop(try pasteboardItem(carried), at: .row(at: 1)))
    #expect(drop == .open(microspace: ms, path: "a.md"))
    model.performDrop(drop, at: .row(at: 1), in: one)
    #expect(row(in: one) == [.conversation, .viewer(microspace: ms, path: "a.md")])
    #expect(model.viewers.allSatisfy { !$0.columnOnly }, "no column-only list session")
    #expect(slotFiles().contains("a.md"))
    model.within(one) { model.closeRowColumn(at: 1) }
    #expect(row(in: one) == [.conversation])
    #expect(!slotFiles().contains("a.md"), "its slot closed with it")
  }

  @Test func aFileAlreadyInTheRowMovesToTheSpot() async throws {
    let scratch = try ScratchDir()
    let ms = try await viewerRig(scratch)
    let one = model.macroWindow
    let a = RowColumn.Content.viewer(microspace: ms, path: "a.md")
    let b = RowColumn.Content.viewer(microspace: ms, path: "b.md")
    model.showInRow(a)
    model.showInRow(b)
    model.performDrop(.open(microspace: ms, path: "a.md"), at: .row(at: 3), in: one)
    #expect(row(in: one) == [.conversation, b, a])
    model.performDrop(.open(microspace: ms, path: "a.md"), at: .row(at: 0), in: one)
    #expect(row(in: one) == [a, .conversation, b])
  }

  /// 050702: an item with a content tree takes a drop on a leaf's edge as a split there; one
  /// with none keeps the row's spots.
  @Test func aDropOnALeafsEdgeSplitsItAndTheMiddleTakesNothing() async throws {
    let scratch = try ScratchDir()
    let ms = try await viewerRig(scratch)
    let one = model.macroWindow
    let size = CGSize(width: 1000, height: 600)
    #expect(model.within(one) { model.dropSpot(at: CGPoint(x: 10, y: 300), size: size) } == .row(at: 0), "no tree yet")
    model.within(one) { model.setSelectedTree(.single(.conversation)) }
    #expect(model.within(one) { model.dropSpot(at: CGPoint(x: 500, y: 300), size: size) } == nil)
    let spot = try #require(model.within(one) { model.dropSpot(at: CGPoint(x: 990, y: 300), size: size) })
    #expect(spot == .leafEdge(anchor: .conversation, axis: .row, side: .after))
    let a = RowColumn.Content.viewer(microspace: ms, path: "a.md")
    model.performDrop(.open(microspace: ms, path: "a.md"), at: spot, in: one)
    let tree = try #require(model.within(one) { model.selectedTree })
    #expect(tree == .split(axis: .row, parts: [.init(node: .single(.conversation)), .init(node: .single(a))]))
    // a content dropped on the edge of the leaf that is its only home changes nothing
    let before = model.within(one) { model.selectedTree }
    model.within(one) { model.splitLeaf(holding: .conversation, along: .row, side: .after, showing: .conversation) }
    #expect(model.within(one) { model.selectedTree } == before, "its own leaf's only tab")
  }

  @Test func anAnonymousWindowsHeaderDragsWithinIt() throws {
    model.settings = MacroSpaceSettings(defaults: UserDefaults(suiteName: "column-drops-\(UUID())")!)
    model.openAnonymous()
    #expect(model.dragMacrospace == AnonymousMacroSpace.settingsKey)
    let file = Placed.item(.viewer(microspace: MicroSpace(url: URL(fileURLWithPath: "/tmp/anon-ms")).id, path: "a.md"))
    let id = model.macroWindow.id
    var next = model.placements
    next.show(file, at: .sidePanel(id))
    model.placements = next
    let column = try #require(model.placements.showing(at: .sidePanel(id)))
    let written = try #require(ColumnDragHandleView.pasteboardItem(of: column, model: model), "it writes the private type")
    #expect(model.columnDrop(written, at: .sidePanel) == .move(MoveSubject(item: file, showing: column.id)))
    let fromAMacrospace = ListDragItem(macrospace: "/tmp/another-macro", item: nil, showing: column.id)
    #expect(model.columnDrop(try pasteboardItem(fromAMacrospace), at: .sidePanel) == nil)
  }

  @Test func aHeaderDroppedInAnotherWindowKeepsItsView() async throws {
    let (one, two, _, b, _) = try await rig()
    model.within(two) { model.selectAudit() }
    let column = try #require(columns(of: one).first)
    model.performDrop(.move(MoveSubject(item: b, showing: column.id)), at: .row(at: 1), in: two)
    #expect(columns(of: one).isEmpty)
    #expect(row(in: one) == [.conversation])
    #expect(columns(of: two).map(\.id) == [column.id])
    #expect(row(in: two) == [.conversation, .item(b)])
    #expect(model.macroWindow === two, "the window it lands in comes forward")
  }

  @Test func aHeaderDroppedOnTheSidePanelLeavesTheRow() async throws {
    let (one, _, _, b, _) = try await rig()
    let column = try #require(columns(of: one).first)
    model.performDrop(.move(MoveSubject(item: b, showing: column.id)), at: .sidePanel, in: one)
    #expect(columns(of: one).isEmpty)
    #expect(model.layouts.row(for: .macromail) == .conversationOnly)
    #expect(model.placements.place(of: b) == .sidePanel(one.id))
  }

  // MARK: The private type

  @Test func aRowsOlderPrivateTypeReadsWithNoView() throws {
    let data = Data(#"{"macrospace":"/tmp/m"}"#.utf8)
    let read = try JSONDecoder().decode(ListDragItem.self, from: data)
    #expect(read == ListDragItem(macrospace: "/tmp/m", item: nil))
  }
}

/// The windows `spawnWindow` was asked to make real.
@MainActor
private final class Spawned {
  var windows: [MacroWindow] = []
}
