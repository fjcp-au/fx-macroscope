import AppKit
import MacroHarness
import MacsModel
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// 130530: every resizable table saves and restores its column widths. The tests use their
/// own autosave names and remove the preferences they write.
@MainActor
@Suite("ColumnAutosave", .serialized)
struct ColumnAutosaveTests {
  private static let testName = "au.fjcp.fx-macroscope.columns.test-130530"

  private static let sources = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("Sources/fx-macroscope")

  /// Files that make a table with no saved widths, and why.
  private static let exempt: [String: String] = [
    "CPUListFixture.swift": "a screenshot fixture with no header, so no resizing"
  ]

  private func forget(_ name: String) {
    UserDefaults.standard.removeObject(forKey: "NSTableView Columns \(name)")
  }

  private func makeModel() -> AppModel {
    WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil)
    ).makeModel()
  }

  /// A new table can't be added without saved widths: every source that makes one calls
  /// `ColumnAutosave`, or is listed in `exempt`.
  @Test func everyTableSavesItsWidths() throws {
    let files = FileManager.default.enumerator(at: Self.sources, includingPropertiesForKeys: nil)
    var scanned = 0
    var makers: [String] = []
    var missing: [String] = []
    while let url = files?.nextObject() as? URL {
      guard url.pathExtension == "swift" else { continue }
      scanned += 1
      let text = try String(contentsOf: url, encoding: .utf8)
      let makes = text.range(
        of: #"\b(NSTableView|NSOutlineView|ListOutlineView)\("#, options: .regularExpression) != nil
      guard makes else { continue }
      makers.append(url.lastPathComponent)
      if text.contains("ColumnAutosave") || Self.exempt[url.lastPathComponent] != nil { continue }
      missing.append(url.lastPathComponent)
    }
    #expect(scanned > 100)
    #expect(makers.count >= 5)
    #expect(missing.isEmpty, "tables with no ColumnAutosave: \(missing)")
  }

  @Test func auditTrailTableTakesTestName() {
    defer { forget(Self.testName) }
    let list = AuditTrailList(model: makeModel(), columnsName: Self.testName)
    #expect(list.table.autosaveTableColumns)
    #expect(list.table.autosaveName == Self.testName)
  }

  @Test func microboxTableTakesTestName() {
    defer { forget(Self.testName) }
    let table = MicroboxTableView(columnsName: Self.testName)
    #expect(table.table.autosaveTableColumns)
    #expect(table.table.autosaveName == Self.testName)
  }

  @Test func unreadTableTakesTestName() {
    defer { forget(Self.testName) }
    let unread = UnreadTableView(inset: 8, columnsName: Self.testName)
    #expect(unread.table.autosaveTableColumns)
    #expect(unread.table.autosaveName == Self.testName)
  }

  @Test func appTablesSaveUnderTheirMacrospace() {
    let model = makeModel()
    let table = NSTableView()
    ColumnAutosave.apply(to: table, name: ColumnAutosave.name(ColumnAutosave.unread, for: model))
    // A bare window has no macrospace yet: nothing is saved.
    #expect(!table.autosaveTableColumns)
    #expect(table.autosaveName == nil)
  }

  @Test func namesAreDistinct() {
    let names = [
      ColumnAutosave.list, ColumnAutosave.auditTrail, ColumnAutosave.microboxes,
      ColumnAutosave.unread,
    ]
    #expect(Set(names).count == names.count)
  }

  /// A width set in one table comes back in a new one under the same name, after layout
  /// (the table's autoresizing doesn't undo it).
  @Test func widthComesBack() throws {
    forget(Self.testName)
    defer { forget(Self.testName) }
    func laidOut() -> MicroboxTableView {
      let table = MicroboxTableView(columnsName: Self.testName)
      table.frame = NSRect(x: 0, y: 0, width: 900, height: 300)
      table.layoutSubtreeIfNeeded()
      return table
    }
    let first = laidOut()
    let state = try #require(first.table.tableColumn(withIdentifier: .init("State")))
    let before = state.width
    state.width = before + 40
    let second = laidOut()
    let restored = try #require(second.table.tableColumn(withIdentifier: .init("State")))
    #expect(restored.width == before + 40)
  }
}
