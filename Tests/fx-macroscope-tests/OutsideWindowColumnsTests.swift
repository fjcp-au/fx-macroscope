import AppKit
import Foundation
import MacsModel
import MacsTestSupport
import SwiftUI
import Testing

@testable import fx_macroscope

/// The window colour stays in the Favourites column (item 20261201002827): a real window, a
/// blue window colour, column 0 shown then hidden; column 1 and the detail aren't the colour,
/// by their pixels (item 215417: the old band once painted the detail).
///
/// - **Column 0's pixels aren't read** (item 021800): column 0 is AppKit's glass sidebar,
///   which `cacheDisplay` and Core Animation's `render(in:)` both draw clear (the outside runs
///   of 5 Dec); only a screen capture would see it, and that needs Screen Recording. So column
///   0 is checked to show and to hide; its colour is `FavouritesFillTests`' (inside) and a
///   hand check's.
/// - **Columns 1 and 2 are cached alone,** and each is checked to show in the window (a frame
///   there, nothing hidden).
/// - **Saved to look at:** `tmp/window-columns-shown.png` and `-hidden.png` (the whole
///   root), and columns 1 and 2 alone (`-shown-1.png`, `-shown-detail.png` and so on); the
///   update's banner (item 044500), `tmp/update-banner.png`, and the divider stopping at it
///   (item 092924), `tmp/banner-divider.png`.
/// - `MainWindowColumnsTests` checks the title bar.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideWindowColumnsTests {
  static let output = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("tmp")

  /// Two colours alike, to a few percent in each channel.
  static func alike(_ a: NSColor?, _ b: NSColor?) -> Bool {
    guard let a = a?.usingColorSpace(.sRGB), let b = b?.usingColorSpace(.sRGB) else { return false }
    return abs(a.redComponent - b.redComponent) < 0.04 && abs(a.greenComponent - b.greenComponent) < 0.04
      && abs(a.blueComponent - b.blueComponent) < 0.04
  }

  /// Blue enough to be the blue window colour, in any mode and state.
  static func blue(_ color: NSColor?) -> Bool {
    guard let c = color?.usingColorSpace(.sRGB) else { return false }
    return c.blueComponent > c.redComponent + 0.1
  }

  /// `view` drawn by `cacheDisplay`, and saved as `tmp/<name>.png`.
  static func cached(_ view: NSView, saving name: String) throws -> NSBitmapImageRep {
    view.layoutSubtreeIfNeeded()
    let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: rep)
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    try #require(rep.representation(using: .png, properties: [:])).write(
      to: output.appendingPathComponent(name + ".png"))
    return rep
  }

  /// The pixel of `view`'s cache at `x` (in `view`'s points), three quarters down: the cache
  /// is drawn at the backing scale, its rows from the top, and that point misses the rows and
  /// the bottom bar.
  static func pixel(_ rep: NSBitmapImageRep, of view: NSView, x: CGFloat) -> NSColor? {
    let scale = CGFloat(rep.pixelsWide) / view.bounds.width
    return rep.colorAt(x: Int(x * scale), y: Int(view.bounds.height * 0.75 * scale))
  }

  /// `view` cached alone and saved, and its pixel at its middle, three quarters down.
  static func middle(of view: NSView, saving name: String) throws -> NSColor? {
    pixel(try cached(view, saving: name), of: view, x: view.bounds.midX)
  }

  /// Whether `view` shows in `root`: some of its frame inside `root`'s bounds, and nothing on
  /// its way up hidden or transparent.
  static func shows(_ view: NSView, in root: NSView) -> Bool {
    let frame = root.bounds.intersection(view.convert(view.bounds, to: root))
    guard frame.width >= 1, frame.height >= 1, !view.isHiddenOrHasHiddenAncestor else { return false }
    var next: NSView? = view
    while let each = next, each !== root {
      if each.alphaValue == 0 { return false }
      next = each.superview
    }
    return true
  }

  @Test func theColourStaysInTheFavouritesColumn() async throws {
    let (scratch, macrospace, manager, _) = try WindowColorLookTests.colouredMacrospace()
    defer { _ = scratch }
    let model = try #require(manager.openMacroSpace(at: macrospace))
    let (window, root) = MainWindowColumnsTests.window(model: model, manager: manager)
    window.orderFront(nil)
    defer { window.close() }
    #expect(!window.titlebarAppearsTransparent)
    let favourites = try #require(root.favouritesItem)
    let items = root.splitViewItems
    try #require(items.count == 3)

    for hidden in [false, true] {
      favourites.isCollapsed = hidden
      try await Task.sleep(for: .milliseconds(400))
      let state = hidden ? "hidden" : "shown"
      _ = try Self.cached(root.view, saving: "window-columns-\(state)")

      let list = items[1].viewController.view
      let detailView = items[2].viewController.view
      #expect(Self.shows(list, in: root.view), "column 1 shows")
      #expect(Self.shows(detailView, in: root.view), "the detail shows")
      let column1 = try Self.middle(of: list, saving: "window-columns-\(state)-1")
      let detail = try Self.middle(of: detailView, saving: "window-columns-\(state)-detail")
      #expect(!Self.blue(column1), "column 1 isn't the colour: \(String(describing: column1))")
      #expect(!Self.blue(detail), "the detail isn't the colour: \(String(describing: detail))")

      let column0View = favourites.viewController.view
      if hidden {
        #expect(!Self.shows(column0View, in: root.view), "column 0 is hidden")
      } else {
        #expect(Self.shows(column0View, in: root.view), "column 0 shows")
      }
    }
  }

  /// The update's banner in a shown window spans column 1 onward, under the title bar
  /// (item 044500); the whole window, title bar included, is saved to look at.
  @Test func theUpdateBannerSpansColumn1Onward() async throws {
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.settings = MacroSpaceSettings(
      defaults: UserDefaults(suiteName: "outside-update-banner-\(UUID())")!)
    let model = manager.makeModel()
    let watch = MainWindowColumnsTests.updateWatch(.init(), updated: true)
    let (window, root) = MainWindowColumnsTests.window(model: model, manager: manager, updateWatch: watch)
    window.orderFront(nil)
    defer { window.close() }
    let banners = try #require(MainWindowColumnsTests.banners(in: root.view))
    #expect(!banners.updated.isHidden, "the watch says updated")
    MainWindowColumnsTests.settle(root)
    try await Task.sleep(for: .milliseconds(400))

    let frame = try #require(window.contentView?.superview)
    frame.layoutSubtreeIfNeeded()
    let rep = try #require(frame.bitmapImageRepForCachingDisplay(in: frame.bounds))
    frame.cacheDisplay(in: frame.bounds, to: rep)
    try FileManager.default.createDirectory(at: Self.output, withIntermediateDirectories: true)
    try #require(rep.representation(using: .png, properties: [:])).write(
      to: Self.output.appendingPathComponent("update-banner.png"))

    let strip = banners.updated.convert(banners.updated.bounds, to: nil)
    let column1 = root.splitView.arrangedSubviews[1]
    #expect(abs(strip.minX - column1.convert(column1.bounds, to: nil).minX) < 0.5, "from column 1's edge")
    #expect(abs(strip.maxX - frame.bounds.maxX) < 0.5, "to the window's edge")
  }

  /// The divider between column 1 and the detail stops at the update banner's bottom edge
  /// (item 092924): in the banner's rows its pixels are the banner's, and under the banner
  /// they are the divider's. In dark, as measured: divider 52, banner and column 1 30.
  /// Saved as `tmp/banner-divider.png`.
  @Test func theDividerStopsAtTheBanner() async throws {
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.settings = MacroSpaceSettings(
      defaults: UserDefaults(suiteName: "outside-banner-divider-\(UUID())")!)
    let model = manager.makeModel()
    let watch = MainWindowColumnsTests.updateWatch(.init(), updated: true)
    let (window, root) = MainWindowColumnsTests.window(model: model, manager: manager, updateWatch: watch)
    window.appearance = NSAppearance(named: .darkAqua)
    window.orderFront(nil)
    defer { window.close() }
    let banners = try #require(MainWindowColumnsTests.banners(in: root.view))
    MainWindowColumnsTests.settle(root)
    try await Task.sleep(for: .milliseconds(400))

    let frame = try #require(window.contentView?.superview)
    let rep = try Self.cached(frame, saving: "banner-divider")
    let scale = CGFloat(rep.pixelsWide) / frame.bounds.width
    /// The pixel at `x`, `y` in window points (y up).
    func pixel(_ x: CGFloat, _ y: CGFloat) -> NSColor? {
      rep.colorAt(x: Int(x * scale), y: Int((frame.bounds.height - y) * scale))
    }
    let strip = banners.updated.convert(banners.updated.bounds, to: nil)
    let columns = root.splitView.arrangedSubviews
    let column1 = columns[1].convert(columns[1].bounds, to: nil)
    let detail = try #require(columns.last).convert(try #require(columns.last).bounds, to: nil)
    let divider = (column1.maxX + detail.minX) / 2

    // The list beside the divider has striped rows (30 and 46 on the runner, 52 the divider),
    // so one height can land on a stripe near the divider's grey: look at several.
    let unders = stride(from: strip.minY - 8, through: strip.minY - 80, by: -6)
    #expect(
      unders.contains { !Self.alike(pixel(divider, $0), pixel(divider - 4, $0)) },
      "the divider shows under the banner")
    for y in [strip.maxY - 2, strip.minY + 3] {
      #expect(
        Self.alike(pixel(divider, y), pixel(divider - 4, y)),
        "no divider in the banner at y \(y): \(String(describing: pixel(divider, y)))")
    }
  }
}
