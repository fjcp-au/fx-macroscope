import AppKit
import EditorCore
import Foundation
import MacroHarness
import MacsSharedCore
import MacsTestSupport
import Testing

@testable import fx_macroscope
import MacsModel

/// A file row's menu items for links (021502, the navigation-rows design's step macs-8):
/// Open in Viewer (or Editor), Open in Content Panel, a link's line, and the shared builder
/// that draws the plan.
@MainActor
struct RowMenuLinkContextTests {
  typealias FakeConnection = WindowHarnessTests.FakeConnection

  private final class Made { var value: [FakeConnection] = [] }

  /// A window whose harness offers `kinds` (viewers and editors, unless given), its
  /// microspace `ms/a` holding `third.md` and `plan.swift`.
  private func rig(
    kinds: String = #""agent","mover","terminal","viewer","editor""#
  ) async throws -> (AppModel, MicroSpace.ID, URL, ScratchDir) {
    let scratch = try ScratchDir()
    let root = scratch.url.appendingPathComponent("ms").standardizedFileURL
    try scratch.dir("ms/a")
    for file in ["ms/a/third.md", "ms/a/plan.swift"] { try scratch.file(file) }
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.validate = { .success($0) }
    let model = manager.makeModel()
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
    try #require(model.windowHarness).start()
    let connection = try #require(made.value.last)
    connection.feed(
      #"{"type":"hello","protocol":1,"version":"0.9.0","kinds":[\#(kinds)],"root":"\#(root.path)","client":1}"#
    )
    for _ in 0..<3 {
      await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
    }
    let id = try #require(model.store.microspaces.first?.id)
    return (model, id, microspace, scratch)
  }

  /// A file's row, as Files and All list it.
  private func row(_ url: URL, key: String, opens: Bool = true) -> AppModel.SidebarItem {
    let file = AppModel.SidebarFile(key: key, name: url.lastPathComponent, url: url, opens: opens)
    return AppModel.SidebarItem(kind: .file(file), depth: 0, id: AnyHashable(key))
  }

  private func entries(
    _ model: AppModel, _ row: AppModel.SidebarItem, line: EditorPlace? = nil
  ) -> [RowMenuEntry] {
    Array(model.rowMenuPlan(for: [model.target(of: row)], row: row, canRename: false, line: line).joined())
  }

  /// A file that opens has one Open in Content Panel (macs-16: was Open as well), the
  /// selection's; no Edit and no Open in Editor (the menus redesign, macs-15: the viewer's
  /// own button edits).
  @Test func aFileThatOpensHasOneContentPanelItem() async throws {
    let (model, _, microspace, scratch) = try await rig()
    _ = scratch
    let all = entries(model, row(microspace.appendingPathComponent("third.md"), key: "a/third.md"))
    let open = all.filter { $0.command == .openInContentPanel }
    let titles = open.map(\.title)
    #expect(titles == [AppModel.openInContentPanelTitle])
    #expect(open.first?.selectionAction == .open)
    #expect(!all.contains { $0.title == "Open" || $0.title == "Open in Editor" || $0.title == "Edit" })
    let code = entries(model, row(microspace.appendingPathComponent("plan.swift"), key: "a/plan.swift"))
    #expect(code.contains { $0.command == .openInContentPanel })
    #expect(!code.contains { $0.title == "Open in Editor" || $0.title == "Edit" })
  }

  @Test func aFileThatDoesntOpenHasNeither() async throws {
    let (model, _, microspace, scratch) = try await rig()
    _ = scratch
    let all = entries(model, row(microspace.appendingPathComponent("third.md"), key: "a/third.md", opens: false))
    let commands = Set(all.map(\.command))
    #expect(!commands.contains(.openInContentPanel))
  }

  /// As File › Open in Content Panel, which is greyed there (macs-16).
  @Test func noContentPanelItemWhereTheColumnCantShowTheFile() async throws {
    let (model, _, microspace, scratch) = try await rig(kinds: #""agent","editor""#)
    _ = scratch
    let file = row(microspace.appendingPathComponent("third.md"), key: "a/third.md")
    #expect(!entries(model, file).contains { $0.command == .openInContentPanel })
    #expect(!model.canOpenInContentPanel(file.kind))
  }

  @Test func aLinksLineGoesToOpenInContentPanel() async throws {
    let (model, _, microspace, scratch) = try await rig()
    _ = scratch
    let url = microspace.appendingPathComponent("third.md")
    let line = EditorPlace(line: 42)
    let linked = entries(model, row(url, key: "a/third.md"), line: line)
    let runs = linked.filter { $0.command == .openInContentPanel }.map(\.run)
    #expect(runs == [.file(url, line: line)])
    let plain = entries(model, row(url, key: "a/third.md"))
    let open = try #require(plain.first { $0.command == .openInContentPanel })
    guard case .selection(.open, _) = open.run else {
      Issue.record("with no line, Open in Content Panel is the selection's: \(open.run)")
      return
    }
  }

  /// Open in Content Panel puts the file in a column at the end of the selected item's row
  /// (macs-25, 153923: there is no window-level strip), its viewer the row's own column.
  @Test func openInNewColumnShowsTheFileInAColumn() async throws {
    let (model, id, microspace, scratch) = try await rig()
    _ = scratch
    model.selectMacromail()
    let all = entries(model, row(microspace.appendingPathComponent("third.md"), key: "a/third.md"))
    model.perform(try #require(all.first { $0.command == .openInContentPanel }))
    #expect(
      model.selectedRow?.columns.map(\.content)
        == [.conversation, .viewer(microspace: id, path: "third.md")])
    #expect(model.stripColumns.isEmpty, "no window-level column")
  }

  /// With nothing selected there is no row to open it in: nothing opens (153923).
  @Test func openInNewColumnWithNothingSelectedOpensNothing() async throws {
    let (model, _, microspace, scratch) = try await rig()
    _ = scratch
    model.openFileInColumn(url: microspace.appendingPathComponent("third.md"))
    #expect(model.selectedRow == nil)
    #expect(model.stripColumns.isEmpty)
    // Opened only for a column it never got, it is shown nowhere: macs lets go of it
    // (macs-28).
    #expect(model.viewers.isEmpty, "no file left open for no column")
  }

  /// The file's column is the row's own viewer, with no list session (153923): its ✕
  /// takes it out of the row and ends that viewer.
  @Test func closingTheFilesColumnEndsItsViewer() async throws {
    let (model, id, microspace, scratch) = try await rig()
    _ = scratch
    model.selectMacromail()
    model.openFileInColumn(url: microspace.appendingPathComponent("third.md"))
    let content = RowColumn.Content.viewer(microspace: id, path: "third.md")
    try #require(model.selectedRow?.columns.map(\.content) == [.conversation, content])
    #expect(model.viewers.isEmpty, "no list session")
    try #require(model.rowViewer(content) != nil)
    model.closeRowColumn(at: 1)
    #expect(model.selectedRow?.columns.map(\.content) == [.conversation])
    #expect(model.rowViewer(content) == nil)
  }

  /// The builder draws the plan: its titles in order, a divider between groups, and the
  /// file's items aimed at the builder.
  @Test func theBuilderDrawsThePlan() async throws {
    let (model, _, microspace, scratch) = try await rig()
    _ = scratch
    let file = row(microspace.appendingPathComponent("third.md"), key: "a/third.md")
    let line = EditorPlace(line: 7)
    let builder = RowMenuBuilder(model: model)
    let menu = NSMenu()
    builder.fillRowMenu(menu, rows: [file], canRename: false, line: line)
    let plan = model.rowMenuPlan(for: [model.target(of: file)], row: file, canRename: false, line: line)
    let expected = plan.map { $0.map(\.title) }.joined(separator: ["-"])
    #expect(menu.items.map { $0.isSeparatorItem ? "-" : $0.title } == Array(expected))
    let open = try #require(menu.items.first { $0.title == AppModel.openInContentPanelTitle })
    #expect(open.target === builder)
    #expect((open.representedObject as? RowMenuEntry)?.run == .file(file.kind.fileURL!, line: line))
  }
}

extension AppModel.SidebarItem.Kind {
  /// A file row's file, for the tests.
  fileprivate var fileURL: URL? {
    if case .file(let file) = self { return file.url }
    return nil
  }
}
