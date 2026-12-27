import AppKit
import Foundation
import MacsModel
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// The whole window's title bar, as the human saw it wrong in 1.268.0 (item 160821), drawn light
/// and dark and saved as `docs/screenshots/title-bar-window/`.
///
/// - **R1, one band:** the title bar is one band, of one colour, the window's whole width,
///   over Favourites, the list and the content panel alike (fx-agents-arch
///   `docs/2026-12-06-title-bar-design.md`).
/// - **R2, one surround each:** Back and Forward are the system's buttons in one group, on
///   one platter that holds nothing else; the filter's platter has room at each end.
/// - **R3, a dividing line:** a line runs along the band's bottom, over every column.
/// - What the window's views say of their frames, and the toolbar items' superviews, are saved
///   in `tmp/160821/`, to read when it fails.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideTitleBarBandTests {
  static let root = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
  static let screenshots = root.appendingPathComponent("docs/screenshots/title-bar-window")
  static let diagnostics = root.appendingPathComponent("tmp/160821")

  /// The modes drawn: the app wears dark; light is checked too.
  static let modes: [(name: String, appearance: NSAppearance.Name)] = [
    ("dark", .darkAqua), ("light", .aqua),
  ]

  /// How far two sRGB colours may differ, in any component, and still be one colour.
  static let same: CGFloat = 0.02
  /// How far the line must differ from what lies either side of it.
  static let seen: CGFloat = 0.03

  @Test(arguments: [0, 1])
  func theTitleBarIsOneBandWithALineUnderIt(mode: Int) throws {
    let (name, appearance) = Self.modes[mode]
    let (scratch, window, root) = try OutsideFavouritesEdgeTests.makeWindow()
    defer {
      window.close()
      OutsideFavouritesEdgeTests.settle(0.1)
      _ = scratch
    }
    window.appearance = NSAppearance(named: appearance)
    OutsideFavouritesEdgeTests.settle(0.5)
    let shot = try Self.capture(window)
    try FileManager.default.createDirectory(at: Self.screenshots, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: Self.diagnostics, withIntermediateDirectories: true)
    try #require(shot.representation(using: .png, properties: [:]))
      .write(to: Self.screenshots.appendingPathComponent("\(name).png"))
    try OutsideFavouritesEdgeTests.describe(window: window, root: root)
      .write(
        to: Self.diagnostics.appendingPathComponent("frames-\(name).txt"), atomically: true,
        encoding: .utf8)

    let columns = root.splitView.arrangedSubviews.map { $0.convert($0.bounds, to: nil) }
    let favourites = try #require(columns.first)
    let list = try #require(columns.dropFirst().first)
    let detail = try #require(columns.last)
    let bottom = window.contentLayoutRect.maxY
    let width = window.frame.width
    let sample = { (x: CGFloat, y: CGFloat) in Self.colour(in: shot, window: window, at: NSPoint(x: x, y: y)) }

    // R1: the band's colour over the list, over Favourites, at the content panel's start,
    // and at the window's right edge.
    let band = (y: bottom + 6, xs: [list.minX + 8, favourites.midX, detail.minX + 8, width - 4])
    let colours = band.xs.map { sample($0, band.y) }
    var notes = "\(name): band \(band.xs) at \(band.y): \(colours.map(Self.text))"
    for (x, colour) in zip(band.xs.dropFirst(), colours.dropFirst()) {
      #expect(
        Self.distance(colour, colours[0]) <= Self.same,
        "\(name), R1: the title bar at x \(x) is \(Self.text(colour)), over the list \(Self.text(colours[0]))")
    }

    // R3: a row within a point of the band's bottom differs from the band above and from
    // what lies below, over Favourites, the list and the content panel.
    for x in [favourites.midX, list.minX + 8, detail.minX + 8, width - 4] {
      let above = sample(x, bottom + 6)
      let below = sample(x, bottom - 6)
      let rows = stride(from: bottom - 1.25, through: bottom + 1.25, by: 0.5).map { sample(x, $0) }
      notes += "\n\(name): x \(x): above \(Self.text(above)), below \(Self.text(below)), rows \(rows.map(Self.text))"
      #expect(
        rows.contains { Self.distance($0, above) > Self.seen && Self.distance($0, below) > Self.seen },
        "\(name), R3: no line along the title bar's bottom at x \(x)")
    }
    try notes.write(
      to: Self.diagnostics.appendingPathComponent("colours-\(name).txt"), atomically: true,
      encoding: .utf8)
  }

  /// R1's geometry: the band runs from the window's left edge to its right, with Favourites
  /// shown and hidden.
  @Test func theBandSpansTheWindowWithFavouritesShownOrHidden() throws {
    let (scratch, window, root) = try OutsideFavouritesEdgeTests.makeWindow()
    defer {
      window.close()
      OutsideFavouritesEdgeTests.settle(0.1)
      _ = scratch
    }
    for hidden in [false, true] {
      root.splitViewItems[0].isCollapsed = hidden
      OutsideFavouritesEdgeTests.settle(0.5)
      let band = root.titleBand.convert(root.titleBand.bounds, to: nil)
      let state = hidden ? "hidden" : "shown"
      #expect(band.minX == 0, "Favourites \(state): the band starts at \(band.minX)")
      #expect(band.maxX == window.frame.width, "Favourites \(state): the band ends at \(band.maxX)")
      #expect(band.minY == window.contentLayoutRect.maxY, "Favourites \(state): the band's foot")
    }
  }

  /// R2: Back and Forward are one group: one control, or two buttons whose nearest common
  /// superview, their platter, doesn't hold the title. The filter's platter, its nearest
  /// wider superview that doesn't hold the title, is at least 8 points wider at each end.
  @Test func backAndForwardShareASurroundAndTheFilterHasRoom() throws {
    let (scratch, window, root) = try OutsideFavouritesEdgeTests.makeWindow()
    defer {
      window.close()
      OutsideFavouritesEdgeTests.settle(0.1)
      _ = scratch
    }
    let title = try #require(root.toolbar.titleView)
    let buttons = try #require(Self.historyButtons(in: window), "no Back and Forward")
    var notes = "title: \(Self.superviews(of: title))"
    for view in buttons.views {
      notes += "\n\(type(of: view)) \(view.convert(view.bounds, to: nil)): \(Self.superviews(of: view))"
    }
    if buttons.views.count == 2 {
      let platter = Self.commonSuperview(buttons.views[0], buttons.views[1])
      notes += "\nBack and Forward's platter: \(platter.map { String(describing: type(of: $0)) } ?? "none")"
      #expect(platter.map { !title.isDescendant(of: $0) } ?? false, "R2: Back and Forward share no surround of their own")
    }
    let control = try #require(root.toolbar.filterControl)
    let frame = control.convert(control.bounds, to: nil)
    let platter = Self.superviewsOf(control).first { view in
      view.convert(view.bounds, to: nil).width > frame.width + 1 && !title.isDescendant(of: view)
    }
    let surround = try #require(platter.map { $0.convert($0.bounds, to: nil) }, "R2: the filter has no platter")
    notes += "\nfilter \(frame) in \(platter.map { String(describing: type(of: $0)) } ?? "") \(surround)"
    #expect(frame.minX - surround.minX >= 8, "R2: the filter's platter has \(frame.minX - surround.minX) at its start")
    #expect(surround.maxX - frame.maxX >= 8, "R2: the filter's platter has \(surround.maxX - frame.maxX) at its end")
    try FileManager.default.createDirectory(at: Self.diagnostics, withIntermediateDirectories: true)
    try (notes + "\n").write(
      to: Self.diagnostics.appendingPathComponent("toolbar-items.txt"), atomically: true,
      encoding: .utf8)
  }

  /// Back's and Forward's frames in the window, and the views AppKit drew them with: one
  /// segmented control (a group drawn as one), or a button each; found by their images'
  /// names or their actions, in the title bar only. Nil when they aren't shown.
  ///
  /// - **Not in the content view** (021404): the list's disclosure buttons there show
  ///   `chevron.forward`, which AppKit describes as "Forward", and the first was taken for
  ///   Forward.
  static func historyButtons(in window: NSWindow) -> (back: NSRect, forward: NSRect, views: [NSView])? {
    guard let content = window.contentView, let frameView = content.superview else { return nil }
    var controls: [NSControl] = []
    func walk(_ view: NSView) {
      guard view !== content else { return }
      if let control = view as? NSControl, !view.isHiddenOrHasHiddenAncestor { controls.append(control) }
      view.subviews.forEach(walk)
    }
    walk(frameView)
    let named = { (image: NSImage?, name: String) in image?.accessibilityDescription == name }
    if let pair = controls.compactMap({ $0 as? NSSegmentedControl }).first(where: {
      $0.segmentCount == 2 && named($0.image(forSegment: 0), "Back")
    }) {
      let frame = pair.convert(pair.bounds, to: nil)
      let (back, forward) = frame.divided(atDistance: frame.width / 2, from: .minXEdge)
      return (back, forward, [pair])
    }
    let find = { (button: MainWindowToolbar.HistoryButton) in
      controls.first { named(($0 as? NSButton)?.image, button.label) || $0.action == button.action }
    }
    guard let back = find(MainWindowToolbar.back), let forward = find(MainWindowToolbar.forward) else {
      return nil
    }
    return (back.convert(back.bounds, to: nil), forward.convert(forward.bounds, to: nil), [back, forward])
  }

  /// `view`'s superviews, nearest first.
  static func superviewsOf(_ view: NSView) -> [NSView] {
    var views: [NSView] = []
    var next = view.superview
    while let current = next {
      views.append(current)
      next = current.superview
    }
    return views
  }

  /// The nearest superview `one` and `other` share.
  static func commonSuperview(_ one: NSView, _ other: NSView) -> NSView? {
    superviewsOf(one).first { other.isDescendant(of: $0) }
  }

  /// The class names of `view`'s superviews, nearest first, up to the window's frame view.
  static func superviews(of view: NSView) -> [String] {
    var names: [String] = []
    var next = view.superview
    while let current = next {
      names.append(String(describing: type(of: current)))
      next = current.superview
    }
    return names
  }

  /// The whole window, title bar included: its frame view drawn into a bitmap.
  static func capture(_ window: NSWindow) throws -> NSBitmapImageRep {
    let frameView = try #require(window.contentView?.superview)
    frameView.layoutSubtreeIfNeeded()
    let rep = try #require(frameView.bitmapImageRepForCachingDisplay(in: frameView.bounds))
    frameView.cacheDisplay(in: frameView.bounds, to: rep)
    return rep
  }

  /// The colour drawn at `point`, in the window's coordinates, in sRGB.
  static func colour(in rep: NSBitmapImageRep, window: NSWindow, at point: NSPoint) -> NSColor {
    guard let frameView = window.contentView?.superview else { return .clear }
    let local = frameView.convert(point, from: nil)
    let fromTop = frameView.isFlipped ? local.y : frameView.bounds.height - local.y
    let scale = CGFloat(rep.pixelsWide) / frameView.bounds.width
    let x = min(max(Int(local.x * scale), 0), rep.pixelsWide - 1)
    let y = min(max(Int(fromTop * scale), 0), rep.pixelsHigh - 1)
    return rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) ?? .clear
  }

  /// The most any of the red, green and blue components differ.
  static func distance(_ one: NSColor, _ other: NSColor) -> CGFloat {
    max(
      abs(one.redComponent - other.redComponent), abs(one.greenComponent - other.greenComponent),
      abs(one.blueComponent - other.blueComponent))
  }

  /// `colour` as `#rrggbb`.
  static func text(_ colour: NSColor) -> String {
    let parts = [colour.redComponent, colour.greenComponent, colour.blueComponent]
    return "#" + parts.map { String(format: "%02x", Int(($0 * 255).rounded())) }.joined()
  }
}
