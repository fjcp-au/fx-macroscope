import AppKit
import MacsModel
import SwiftUI
import Testing
import MacsTestSupport

@testable import fx_macroscope

/// The navigation columns' look (the navigation columns design, step 4): column 1's list
/// with Kind showing, drawn dark as the app draws it, at three Last Active widths (the
/// opening width, which fits "59 minutes ago", one that fits "59 min. ago", and a narrow one), saved as
/// `docs/screenshots/navigation-columns/` for the look check by eye. Outside, like the
/// other window tests.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideNavigationColumnsSnapshotTests {
  static let directory = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("docs/screenshots/navigation-columns")

  static let size = NSSize(width: 720, height: 360)
  let root = "/tmp/navigation-columns-ms"

  /// Column 1 over a macrospace with agents active a minute, 40 minutes and a day ago, in
  /// a window dressed as the app is.
  private func navigator() async throws -> (ListNavigatorController, NSWindow) {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.validate = { .success($0) }
    let model = manager.makeModel()
    let now = Date()
    func conversation(_ id: String, minutesAgo: Double) -> Conversation {
      Conversation(id: id, lastActive: now.addingTimeInterval(-minutesAgo * 60), lock: .free)
    }
    model.openTestMacrospace(
      root, microspaces: [root + "/fx-agents-arch", root + "/fx-macroscope", root + "/fx-isoscope"],
      conversations: [
        root + "/fx-agents-arch": [conversation("2026-11-30-101144+1100-arch", minutesAgo: 1)],
        root + "/fx-macroscope": [
          conversation("2026-11-30-220652+1100-navigation-columns", minutesAgo: 40),
          conversation("2026-11-29-090000+1100-older-work", minutesAgo: 60 * 26),
        ],
      ],
      collapsedWrites: CollapsedWrites())
    // A row's key is its path under the root: fx-macroscope opens, so its agents show their times.
    model.setExpanded("fx-macroscope", true)
    let controller = ListNavigatorController(model: model, manager: manager)
    let window = QuietWindow(
      contentRect: NSRect(origin: .zero, size: Self.size), styleMask: [.titled], backing: .buffered,
      defer: false)
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: AppAppearance.name)
    window.contentViewController = controller
    window.setContentSize(Self.size)
    window.orderFront(nil)
    try await Task.sleep(for: .milliseconds(300))
    controller.refresh()
    return (controller, window)
  }

  private func column(_ column: ListColumn, of controller: ListNavigatorController) throws
    -> NSTableColumn
  {
    try #require(
      controller.outline.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier(column.rawValue)))
  }

  /// The list drawn with Last Active at `width`, saved as `name`.
  private func snapshot(lastActive width: CGFloat, as name: String) async throws {
    let (controller, window) = try await navigator()
    defer { window.close() }
    let kind = try column(.kind, of: controller)
    #expect(!kind.isHidden, "Kind shows")
    try column(.time, of: controller).width = width
    controller.fillWidth(to: Self.size.width)
    try await Task.sleep(for: .milliseconds(300))
    let view = controller.view
    view.layoutSubtreeIfNeeded()
    let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: rep)
    let png = try #require(rep.representation(using: .png, properties: [:]))
    try FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
    try png.write(to: Self.directory.appendingPathComponent(name))
    #expect(png.count > 1000)
  }

  @Test func atTheOpeningWidthTheTimesAreInFullWords() async throws {
    try await snapshot(lastActive: ListNavigatorController.openingWidth(of: .time), as: "last-active-full.png")
  }

  /// Room for "59 min. ago" with the cell's margin, measured as `timeWordsWidth` measures
  /// the full words, so the short shot shows the short form whatever the font or language.
  static var shortWordsWidth: CGFloat {
    let words = SessionRowPresentation.relativeTime(
      Date(timeIntervalSinceReferenceDate: 0), now: Date(timeIntervalSinceReferenceDate: 59 * 60),
      style: .short)
    let font = NSFont.preferredFont(forTextStyle: .caption1)
    return ((words as NSString).size(withAttributes: [.font: font]).width + 8).rounded(.up)
  }

  @Test func atAMiddleWidthTheTimesAreShort() async throws {
    #expect(Self.shortWordsWidth < ListNavigatorController.timeWordsWidth, "the full words don't fit")
    try await snapshot(lastActive: Self.shortWordsWidth, as: "last-active-short.png")
  }

  @Test func atANarrowWidthTheTimesAreCompact() async throws {
    try await snapshot(lastActive: 32, as: "last-active-compact.png")
  }
}
