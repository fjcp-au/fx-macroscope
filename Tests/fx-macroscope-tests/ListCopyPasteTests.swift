import AppKit
import MacsModel
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// Item 103850: ⌘C, ⌘V and ⌘⌥V in the navigation list. The paste is the drop's own path
/// (`ListDropTests` covers the verdicts); these cover the menu, the list's answers, what ⌘C
/// writes and where a paste goes. The pasteboard is a named one, never the general one; the ones that read it back run in the
/// outside half (`.pasteboard`: the sandbox's pasteboard reads nothing).
@MainActor
struct ListCopyPasteTests {

  @Test func moveItemHereIsPastesOptionAlternate() throws {
    let bar = MainMenu.build(file: NSMenu(title: "File"))
    let edit = try #require(bar.items.first { $0.title == "Edit" }?.submenu)
    let paste = try #require(edit.items.firstIndex { $0.title == "Paste" })
    let move = edit.items[paste + 1]
    #expect(move.title == MainMenu.moveItemHereTitle)
    #expect(move.isAlternate)
    #expect(move.keyEquivalent == "v" && move.keyEquivalentModifierMask == [.command, .option])
    #expect(move.action == #selector(ListOutlineView.moveItemHere(_:)))
    #expect(move.target == nil, "the responder chain finds the list")
  }

  @Test func theListForwardsPasteAndMoveAndValidatesThem() {
    let list = ListOutlineView()
    var pasted: [Bool] = []
    list.pasteRows = { pasted.append($0) }
    list.canPasteRows = { false }
    list.paste(nil)
    list.moveItemHere(nil)
    #expect(pasted == [false, true])
    let moveItem = NSMenuItem(
      title: "Move", action: #selector(ListOutlineView.moveItemHere(_:)), keyEquivalent: "v")
    #expect(!list.validateUserInterfaceItem(moveItem), "nothing on the pasteboard to take")
    list.canPasteRows = { true }
    #expect(list.validateUserInterfaceItem(moveItem))
  }

  // MARK: The controller

  private func rig() async throws -> (ListNavigatorController, AppModel, ScratchDir, NSPasteboard) {
    let (model, scratch) = try await RowMenuPlanTests.diskModel()
    let manager = WindowManager(notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    let list = ListNavigatorController(model: model, manager: manager)
    _ = list.view
    list.refresh()
    let board = NSPasteboard(name: NSPasteboard.Name("list-copy-paste-\(UUID())"))
    list.pasteboard = board
    return (list, model, scratch, board)
  }

  private func select(_ keys: [String], in list: ListNavigatorController) throws {
    let outline = list.outline
    var rows = IndexSet()
    for key in keys {
      rows.insert(
        try #require(
          (0..<outline.numberOfRows).first {
            (outline.item(atRow: $0) as? ListNode)?.item.id == AnyHashable(key)
          }, "row \(key)"))
    }
    outline.selectRowIndexes(rows, byExtendingSelection: false)
  }

  private func urls(on board: NSPasteboard) -> [String] {
    let read = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
    return (read ?? []).map(\.lastPathComponent)
  }

  @Test(.pasteboard) func copyWritesAFileURLAndTheDragItemForEachRowWithAFile() async throws {
    let (list, _, scratch, board) = try await rig()
    defer { _ = scratch }
    try select(["a/README.md", "a/src"], in: list)
    #expect(list.canCopySelectedRows)
    #expect(list.copySelectedRows())
    #expect(board.pasteboardItems?.count == 2)
    #expect(urls(on: board) == ["README.md", "src"])
    #expect((board.pasteboardItems ?? []).allSatisfy { ListDragItem($0) != nil })
  }

  @Test(.pasteboard) func copyIsOffWithNothingSelected() async throws {
    let (list, _, scratch, board) = try await rig()
    defer { _ = scratch }
    list.outline.deselectAll(nil)
    #expect(!list.canCopySelectedRows)
    #expect(!list.copySelectedRows())
    #expect(board.pasteboardItems?.isEmpty ?? true)
  }

  @Test(.pasteboard) func pasteCopiesIntoTheSelectedFolder() async throws {
    let (list, _, scratch, _) = try await rig()
    defer { _ = scratch }
    try select(["a/README.md"], in: list)
    #expect(list.copySelectedRows())
    try select(["docs"], in: list)
    #expect(list.canPasteRows)
    list.pasteRows(move: false)
    let docs = scratch.url.appendingPathComponent("ms/docs/README.md")
    #expect(FileManager.default.fileExists(atPath: docs.path), "copied in")
    #expect(
      FileManager.default.fileExists(atPath: scratch.url.appendingPathComponent("ms/a/README.md").path),
      "the original stays")
  }

  @Test(.pasteboard) func moveItemHereMovesAndTheCopyIsSpent() async throws {
    let (list, _, scratch, _) = try await rig()
    defer { _ = scratch }
    try select(["a/README.md"], in: list)
    #expect(list.copySelectedRows())
    try select(["docs"], in: list)
    list.pasteRows(move: true)
    #expect(FileManager.default.fileExists(atPath: scratch.url.appendingPathComponent("ms/docs/README.md").path))
    #expect(!FileManager.default.fileExists(atPath: scratch.url.appendingPathComponent("ms/a/README.md").path))
    #expect(!list.canPasteRows, "the moved file no longer exists, so a second paste finds nothing")
  }

  @Test(.pasteboard) func severalRowsPasteIntoTheFirstOnesFolder() async throws {
    let (list, _, scratch, _) = try await rig()
    defer { _ = scratch }
    try select(["a/README.md"], in: list)
    #expect(list.copySelectedRows())
    try select(["docs", "a/src"], in: list)
    list.pasteRows(move: false)
    // The first selected row in list order is a/src (it sits above docs).
    #expect(FileManager.default.fileExists(atPath: scratch.url.appendingPathComponent("ms/a/src/README.md").path))
    #expect(!FileManager.default.fileExists(atPath: scratch.url.appendingPathComponent("ms/docs/README.md").path))
  }

  @Test(.pasteboard) func noSelectionPastesIntoTheMacrospaceRoot() async throws {
    let (list, _, scratch, _) = try await rig()
    defer { _ = scratch }
    try select(["a/README.md"], in: list)
    #expect(list.copySelectedRows())
    list.outline.deselectAll(nil)
    list.pasteRows(move: false)
    #expect(FileManager.default.fileExists(atPath: scratch.url.appendingPathComponent("ms/README.md").path))
  }
}
