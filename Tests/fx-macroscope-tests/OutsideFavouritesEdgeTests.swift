import AppKit
import Foundation
import MacsModel
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// Favourites' right edge (fx-agents-arch `docs/2026-12-06-title-bar-design.md`): the
/// toolbar's items start there, and a line runs down it from the title bar's line to the
/// window's foot.
///
/// - **Items:** the tracking separator on the first divider keeps them over the list, clear
///   of the traffic lights, at every width of Favourites (160821).
/// - **The line** (044406): gone while Favourites was AppKit's sidebar, which under the macOS
///   27 SDK floats on glass and draws clear in `cacheDisplay`; a plain column shows the split
///   view's divider.
/// - **No mask:** no title bar layer carries one (macs-26 dropped `TitleBarEdge`).
/// - What the window's views say of their frames is saved in `tmp/142137/`, to read when it
///   fails; the shots in `tmp/044406/`.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideFavouritesEdgeTests {
  static let directory = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("tmp/142137")

  /// How far the line must differ from Favourites beside it, and how far it must lie outside the two columns'
  /// colours: the runner's light line is #ebebeb between Favourites #f0f0f0 and a white list (224501, run
  /// 52214412129: left/right #f0f0f0/#ffffff at the top and foot, #f0f0f0/#f6f7f7 half way; dark #1a1a1a/#282828
  /// and #1a1a1a/#363636 with a #444444 line).
  static let faint: CGFloat = 0.01

  /// At every width Favourites can be dragged to (the human's screenshot: about 121 pt), its
  /// narrowest and widest included (a width past them stops at them).
  @Test(arguments: [80, 121, 150, 200, 300] as [CGFloat])
  func theToolbarsItemsStartAtFavouritesEdge(width: CGFloat) throws {
    let (scratch, window, root) = try Self.makeWindow()
    defer {
      window.close()
      Self.settle(0.1)
      _ = scratch
    }
    root.splitView.setPosition(width, ofDividerAt: 0)
    Self.settle(0.5)
    try FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
    try Self.describe(window: window, root: root)
      .write(
        to: Self.directory.appendingPathComponent("frames-\(Int(width)).txt"), atomically: true,
        encoding: .utf8)
    let edge = try #require(root.favouritesEdge, "Favourites is hidden")
    let buttons = try #require(OutsideTitleBarBandTests.historyButtons(in: window), "no Back and Forward")
    let title = try #require(root.toolbar.titleView)
    let lights = window.standardWindowButton(.zoomButton).map { $0.convert($0.bounds, to: nil).maxX } ?? 0
    let start = max(edge, lights)
    #expect(buttons.back.minX >= start, "at \(width): Back starts at \(buttons.back.minX), before \(start)")
    #expect(title.convert(title.bounds, to: nil).minX >= start, "at \(width): the title starts before \(start)")
    #expect(Self.titleBarLayers(of: window).allSatisfy { $0.mask == nil }, "no title bar layer is masked")
  }

  /// With Favourites hidden (View › Hide Favourites) there is no edge to start at: Back and
  /// Forward still start clear of the traffic lights. Their group is not navigational
  /// (021403), so this rests on AppKit keeping the window buttons' room, not on our code.
  @Test func withFavouritesHiddenBackStartsPastTheTrafficLights() throws {
    let (scratch, window, root) = try Self.makeWindow()
    defer {
      window.close()
      Self.settle(0.1)
      _ = scratch
    }
    root.splitViewItems[0].isCollapsed = true
    Self.settle(0.5)
    try FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
    try Self.describe(window: window, root: root)
      .write(to: Self.directory.appendingPathComponent("frames-hidden.txt"), atomically: true, encoding: .utf8)
    let buttons = try #require(OutsideTitleBarBandTests.historyButtons(in: window), "no Back and Forward")
    let zoom = try #require(window.standardWindowButton(.zoomButton), "no zoom button")
    let lights = zoom.convert(zoom.bounds, to: nil).maxX
    #expect(buttons.back.minX >= lights, "Favourites hidden: Back starts at \(buttons.back.minX), before \(lights)")
  }

  /// 044406: a line runs down Favourites' right edge, from just under the title bar's line
  /// to the window's foot, in light and dark: a point within a point and a half of the edge
  /// differs from Favourites beside it (a little: the line is faint against it) and clearly
  /// from the list beside it.
  @Test(arguments: [0, 1])
  func aLineRunsDownFavouritesEdge(mode: Int) throws {
    let (name, appearance) = OutsideTitleBarBandTests.modes[mode]
    let (scratch, window, root) = try Self.makeWindow()
    defer {
      window.close()
      Self.settle(0.1)
      _ = scratch
    }
    window.appearance = NSAppearance(named: appearance)
    Self.settle(0.5)
    let shot = try OutsideTitleBarBandTests.capture(window)
    let shots = Self.directory.deletingLastPathComponent().appendingPathComponent("044406")
    try FileManager.default.createDirectory(at: shots, withIntermediateDirectories: true)
    try #require(shot.representation(using: .png, properties: [:]))
      .write(to: shots.appendingPathComponent("\(name).png"))
    let edge = try #require(root.favouritesEdge, "Favourites is hidden")
    let sample = { (x: CGFloat, y: CGFloat) in
      OutsideTitleBarBandTests.colour(in: shot, window: window, at: NSPoint(x: x, y: y))
    }
    let top = window.contentLayoutRect.maxY
    var notes = ""
    for y in [top - 12, top / 2, 12] {
      let left = sample(edge - 8, y)
      let right = sample(edge + 8, y)
      let line = stride(from: edge - 1.5, through: edge + 1.5, by: 0.5).map { sample($0, y) }
      notes += "\(name): y \(y): left \(OutsideTitleBarBandTests.text(left)), right "
        + "\(OutsideTitleBarBandTests.text(right)), edge \(line.map(OutsideTitleBarBandTests.text))\n"
      #expect(
        line.contains {
          let nearLeft = OutsideTitleBarBandTests.distance($0, left)
          let nearRight = OutsideTitleBarBandTests.distance($0, right)
          // Beyond both columns' colours, never between them: a pixel blended across the boundary is no line.
          return nearLeft > Self.faint && nearRight > OutsideTitleBarBandTests.seen
            && nearLeft + nearRight > OutsideTitleBarBandTests.distance(left, right) + 2 * Self.faint
        },
        "\(name): no line at Favourites' edge \(edge), y \(y)")
    }
    try notes.write(to: shots.appendingPathComponent("colours-\(name).txt"), atomically: true, encoding: .utf8)
  }

  /// The title bar's backgrounds, and the 1-point line under it (a sublayer of
  /// `NSTitlebarContainerView`'s layer).
  static func titleBarLayers(of window: NSWindow) -> [CALayer] {
    guard let frameView = window.contentView?.superview else { return [] }
    var layers: [CALayer] = []
    func walk(_ view: NSView) {
      let name = String(describing: type(of: view))
      if name == "NSTitlebarBackgroundView", !view.isHidden, let layer = view.layer {
        layers.append(layer)
      }
      if name == "NSTitlebarContainerView" {
        layers += (view.layer?.sublayers ?? []).filter { $0.delegate === view && $0.bounds.height <= 1 }
      }
      for sub in view.subviews { walk(sub) }
    }
    walk(frameView)
    return layers
  }

  /// A window built as `spawnWindow` builds one, on a macrospace with a microspace, as
  /// The human's is.
  static func makeWindow() throws -> (ScratchDir, NSWindow, MainSplitViewController) {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let scratch = try ScratchDir()
    try scratch.dir("ms/.macrospace")
    try scratch.dir("ms/a/.microspace")
    try scratch.dir("user")
    try Data("format = \"fx-macrospace-config\"\nversion = 2\ncoordinator = \"arch\"\n".utf8)
      .write(to: scratch.url.appendingPathComponent("ms/.macrospace/config.toml"))
    let settings = MacroSpaceSettings(defaults: UserDefaults(suiteName: "favourites-edge-\(UUID())")!)
    let manager = WindowColorLookTests.makeManager(
      user: scratch.url.appendingPathComponent("user"), settings: settings)
    let model = try #require(
      manager.openMacroSpace(at: scratch.url.appendingPathComponent("ms").resolvingSymlinksInPath()))
    let window = NSWindow(
      contentRect: NSRect(origin: NSPoint(x: -3000, y: -3000), size: NSSize(width: 1000, height: 640)),
      styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
      backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.animationBehavior = .none
    window.title = "fx-agents"
    window.toolbarStyle = .unified
    window.appearance = NSAppearance(named: AppAppearance.name)
    let root = MainSplitViewController(model: model, manager: manager)
    window.contentViewController = root
    root.toolbar.install(in: window)
    window.setContentSize(NSSize(width: 1000, height: 640))
    window.orderFront(nil)
    settle(1)
    return (scratch, window, root)
  }

  /// The split view's columns and divider, and every view of the window's frame whose
  /// class names a title bar, toolbar, separator, effect or divider, with frames in the
  /// window's coordinates.
  static func describe(window: NSWindow, root: MainSplitViewController) -> String {
    var lines = ["window \(window.frame), content layout \(window.contentLayoutRect)"]
    lines.append("divider thickness \(root.splitView.dividerThickness), style \(root.splitView.dividerStyle.rawValue)")
    for (index, column) in root.splitView.arrangedSubviews.enumerated() {
      lines.append("column \(index): \(column.convert(column.bounds, to: nil))")
    }
    let names = ["Titlebar", "Toolbar", "Separator", "Effect", "Divider", "Glass", "Split", "Backdrop"]
    func walk(_ view: NSView, depth: Int) {
      let name = String(describing: type(of: view))
      if names.contains(where: name.contains) {
        lines.append(
          String(repeating: "  ", count: depth) + "\(name) \(view.convert(view.bounds, to: nil))"
            + (view.isHidden ? " hidden" : ""))
      }
      for sub in view.subviews { walk(sub, depth: depth + 1) }
    }
    if let frameView = window.contentView?.superview { walk(frameView, depth: 0) }
    return lines.joined(separator: "\n") + "\n"
  }

  /// Runs the main run loop, nested, for `seconds` (as `OutsideTitleBarDragWindowTests` does).
  static func settle(_ seconds: TimeInterval) {
    let end = Date(timeIntervalSinceNow: seconds)
    while case let left = end.timeIntervalSinceNow, left > 0 {
      CFRunLoopRunInMode(.defaultMode, left, false)
    }
  }
}
