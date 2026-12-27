import AppKit
import Foundation
import MacsModel
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// The "Updated. Quit and reopen" message is a band of its own (item 20261205004816): it
/// sits under the window's title bar and pushes the panels down, their title bars with
/// them, never drawn over them. A real window on the Mailer's pane, its update watch
/// flipped once the window is up, as an install over the running app does.
///
/// - **Screenshots:** `docs/screenshots/restart-band/`, before and with the message.
/// - **Frames:** what the window's views say of their frames, in `tmp/004816/`, to read
///   when it fails.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideRestartBandTests {
  static let screenshots = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("docs/screenshots/restart-band")
  static let frames = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("tmp/004816")

  /// A window built as `spawnWindow` builds one, on a macrospace with a microspace, its
  /// banners reading `watch`, showing the Mailer's pane.
  static func makeWindow(watch: AppUpdateWatch) throws -> (
    ScratchDir, NSWindow, MainSplitViewController
  ) {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let scratch = try ScratchDir()
    try scratch.dir("ms/.macrospace")
    try scratch.dir("ms/a/.microspace")
    try scratch.dir("user")
    try Data("format = \"fx-macrospace-config\"\nversion = 2\ncoordinator = \"arch\"\n".utf8)
      .write(to: scratch.url.appendingPathComponent("ms/.macrospace/config.toml"))
    let settings = MacroSpaceSettings(defaults: UserDefaults(suiteName: "restart-band-\(UUID())")!)
    let manager = WindowColorLookTests.makeManager(
      user: scratch.url.appendingPathComponent("user"), settings: settings)
    let model = try #require(
      manager.openMacroSpace(at: scratch.url.appendingPathComponent("ms").resolvingSymlinksInPath()))
    model.selectMacromail()
    let window = NSWindow(
      contentRect: NSRect(origin: NSPoint(x: -3000, y: -3000), size: NSSize(width: 1000, height: 640)),
      styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
      backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.animationBehavior = .none
    window.title = "fx-agents"
    window.toolbarStyle = .unified
    window.appearance = NSAppearance(named: .aqua)
    let root = MainSplitViewController(model: model, manager: manager, updateWatch: watch)
    window.contentViewController = root
    root.toolbar.install(in: window)
    window.setContentSize(NSSize(width: 1000, height: 640))
    window.orderFront(nil)
    OutsideFavouritesEdgeTests.settle(1)
    return (scratch, window, root)
  }

  /// Every panel title bar in `view` that is drawn (the Mailer's, an agent's, a file's).
  static func panelHeaders(in view: NSView) -> [NSView] {
    guard !view.isHidden else { return [] }
    if view is SuitePaneHeaderView || view is PaneHeaderView { return [view] }
    return view.subviews.flatMap(panelHeaders)
  }

  static func inWindow(_ view: NSView) -> NSRect { view.convert(view.bounds, to: nil) }

  /// Saves the window's content as `name`.png, and its frames as `name`.txt.
  static func record(_ name: String, window: NSWindow, root: MainSplitViewController) throws {
    let view = try #require(window.contentView)
    view.layoutSubtreeIfNeeded()
    let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: rep)
    try FileManager.default.createDirectory(at: screenshots, withIntermediateDirectories: true)
    try #require(rep.representation(using: .png, properties: [:]))
      .write(to: screenshots.appendingPathComponent(name + ".png"))
    var lines = [OutsideFavouritesEdgeTests.describe(window: window, root: root)]
    if let banners = MainWindowColumnsTests.banners(in: root.splitView) {
      lines.append("banners \(inWindow(banners)), updated \(inWindow(banners.updated)) hidden \(banners.updated.isHidden)")
    }
    for header in panelHeaders(in: view) { lines.append("header \(type(of: header)) \(inWindow(header))") }
    for (index, column) in root.splitView.arrangedSubviews.enumerated() {
      lines.append("column \(index) safe area top \(column.subviews.first?.safeAreaInsets.top ?? -1)")
    }
    try FileManager.default.createDirectory(at: frames, withIntermediateDirectories: true)
    try lines.joined(separator: "\n").write(
      to: frames.appendingPathComponent(name + ".txt"), atomically: true, encoding: .utf8)
  }

  /// The message shows once the window is up: the band lies under the title bar, and the
  /// panels' title bars move down by its height, all of them below it.
  @Test func theUpdateMessagePushesThePanelsDown() async throws {
    let box = MainWindowColumnsTests.IdentityBox()
    let watch = MainWindowColumnsTests.updateWatch(box, updated: false)
    let (scratch, window, root) = try Self.makeWindow(watch: watch)
    defer {
      window.close()
      OutsideFavouritesEdgeTests.settle(0.1)
      _ = scratch
    }
    let content = try #require(window.contentView)
    try Self.record("before", window: window, root: root)
    let before = try #require(Self.panelHeaders(in: content).first, "the Mailer's pane has its title bar")
    let top = Self.inWindow(before).maxY

    MainWindowColumnsTests.replace(box, watch)
    // The banners re-read the watch in a main-actor task (`DetailBanners.track`): await it.
    await OutsideModelSheetsTests.settle(window)
    OutsideFavouritesEdgeTests.settle(0.5)
    try Self.record("updated", window: window, root: root)
    let banners = try #require(MainWindowColumnsTests.banners(in: root.splitView))
    try #require(!banners.updated.isHidden, "the watch says updated")
    let band = Self.inWindow(banners.updated)
    #expect(band.height > 0, "the band has a height")
    let headers = Self.panelHeaders(in: content)
    #expect(!headers.isEmpty, "the panels' title bars are still drawn")
    for header in headers {
      let frame = Self.inWindow(header)
      #expect(
        frame.maxY <= band.minY + 0.5,
        "\(type(of: header)) at \(frame) is below the band at \(band), not under it")
    }
    let after = try #require(headers.first)
    #expect(
      abs(Self.inWindow(after).maxY - (top - band.height)) < 0.5,
      "the title bar moved down by the band's height: \(top) to \(Self.inWindow(after).maxY)")
  }
}
