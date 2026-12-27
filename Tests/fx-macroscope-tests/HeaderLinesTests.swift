import AppKit
import Foundation
import MacsModel
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// The line under column 1's headings meets the line under the content panel's title
/// (item 112531), by the frames of a main window that is never shown. The content's line is
/// the 1 pt divider under its 28 pt `ColumnHeader`; AppKit's headings were 28 with their line
/// inside, a point higher. AppKit draws its line half a point above the headings' bottom
/// (`ListHeaderView.lineLift`), so the headings end that much below the content's line. The
/// content's line is worked out (the safe area's top, less 28, less 1), not measured: a green
/// run here doesn't say the pixels match.
/// `OutsideHeaderLinesSnapshotTests` looks at the real divider's pixels.
@MainActor
struct HeaderLinesTests {
  /// Where the two lines end, in window points from the bottom: under column 1's headings,
  /// and under a column header drawn at the top of the detail.
  struct Lines {
    let list: CGFloat
    let content: CGFloat
  }

  /// The first subview of `type` under `view`, depth first.
  static func find<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
    if let match = view as? T { return match }
    for child in view.subviews {
      if let match = find(type, in: child) { return match }
    }
    return nil
  }

  static func lines(_ root: MainSplitViewController) throws -> Lines {
    let header = try #require(find(ListHeaderView.self, in: root.splitView.arrangedSubviews[1]))
    let list = header.convert(header.bounds, to: nil).minY
    let split = root.splitView
    let top = split.convert(split.bounds, to: nil).maxY - split.safeAreaInsets.top
    return Lines(list: list, content: top - ColumnHeaderLook.height - 1)
  }

  @Test func theHeadingsAreAColumnHeaderAndItsLineTall() {
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    let list = ListNavigatorController(model: manager.makeModel(), manager: manager)
    _ = list.view
    #expect(
      list.outline.headerView?.frame.height
        == ColumnHeaderLook.height + 1 + ListHeaderView.lineLift)
  }

  @Test func theHeadingsLineMeetsTheContentTitlesLine() throws {
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.settings = MacroSpaceSettings(defaults: UserDefaults(suiteName: "header-lines-\(UUID())")!)
    let model = manager.makeModel()
    let (window, root) = MainWindowColumnsTests.window(model: model, manager: manager)
    defer { window.close() }
    let lines = try Self.lines(root)
    #expect(
      lines.list + ListHeaderView.lineLift == lines.content,
      "the headings end at \(lines.list), the title's line at \(lines.content)")
  }
}
