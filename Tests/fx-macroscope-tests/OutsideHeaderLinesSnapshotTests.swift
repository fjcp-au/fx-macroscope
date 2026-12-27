import AppKit
import Foundation
import MacsModel
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// The line under column 1's headings meets the line under the content panel's title
/// (item 112531), by their pixels: a real main window with the Macromail pane in the detail
/// (its 28 pt header and the `PaneSeparator` under it, AppKit's, since `cacheDisplay` may
/// draw a SwiftUI column blank, as `OutsideWindowColumnsTests` found). In each column the first row that differs
/// from the one above, near where the lines should be, is the line's top; they are the same.
/// Saves the window's top as `docs/screenshots/header-lines/header-lines.png` for the check by
/// eye. `HeaderLinesTests` checks the frames inside the sandbox.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideHeaderLinesSnapshotTests {
  static let directory = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("docs/screenshots/header-lines")

  /// How far either side of the expected line to look, in points.
  static let reach: CGFloat = 5

  /// The first pixel row from `from` to `to` that differs from the row above it, at `x`.
  static func edge(in rep: NSBitmapImageRep, x: Int, from: Int, to: Int) -> Int? {
    var above = rep.colorAt(x: x, y: from - 1)
    for y in from...to {
      let color = rep.colorAt(x: x, y: y)
      if !OutsideWindowColumnsTests.alike(above, color) { return y }
      above = color
    }
    return nil
  }

  @Test func theHeadingsLineMeetsTheContentTitlesLine() async throws {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.settings = MacroSpaceSettings(defaults: UserDefaults(suiteName: "header-lines-\(UUID())")!)
    let model = manager.makeModel()
    model.selectMacromail()
    let (window, root) = MainWindowColumnsTests.window(model: model, manager: manager)
    window.appearance = NSAppearance(named: AppAppearance.name)
    window.orderFront(nil)
    defer { window.close() }
    try await Task.sleep(for: .milliseconds(400))

    let view = root.view
    view.layoutSubtreeIfNeeded()
    let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: rep)
    let scale = CGFloat(rep.pixelsWide) / view.bounds.width

    // The expected line, in points from the view's top (the cache's rows run from the top).
    let lines = try HeaderLinesTests.lines(root)
    let inView = view.convert(NSPoint(x: 0, y: lines.content), from: nil).y
    let fromTop = view.isFlipped ? inView : view.bounds.height - inView
    // The line is the point above where it ends.
    let expected = fromTop - 1
    let from = Int((expected - Self.reach) * scale)
    let to = Int((expected + Self.reach) * scale)
    let columns = root.splitView.arrangedSubviews
    let listX = Int((columns[1].frame.maxX - 12) * scale)
    let contentX = Int(columns[2].frame.midX * scale)
    let list = try #require(Self.edge(in: rep, x: listX, from: from, to: to), "no line under the headings")
    let content = try #require(Self.edge(in: rep, x: contentX, from: from, to: to), "no line under the title")

    let top = try #require(rep.cgImage?.cropping(
      to: CGRect(x: 0, y: 0, width: rep.pixelsWide, height: Int((fromTop + 60) * scale))))
    let png = try #require(NSBitmapImageRep(cgImage: top).representation(using: .png, properties: [:]))
    try FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
    try png.write(to: Self.directory.appendingPathComponent("header-lines.png"))

    #expect(list == content, "the headings' line starts at pixel row \(list), the title's at \(content)")
  }
}
