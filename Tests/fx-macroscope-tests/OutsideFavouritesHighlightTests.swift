import AppKit
import Foundation
import MacsModel
import MacsTestSupport
import SwiftUI
import Testing

@testable import fx_macroscope

/// The selected favourite's highlight is a neutral grey, never the accent blue, so Favourites'
/// blue icons stay readable on it (macs-3, item 005451): as Finder's sidebar shows a
/// selection while the sidebar hasn't the keyboard.
///
/// - **How:** a real click selects the other favourite in a key window, and the list takes
///   the keyboard, as a click gives it in the app. A test app is never active, so its click
///   leaves the keyboard with the window; the test hands it to the list. Then the column is
///   drawn with `cacheDisplay`, and the colour most of the row's middle line is drawn in is
///   read back.
/// - **What it sees:** with the keyboard the list's rows are emphasized, and AppKit fills the
///   selected one in the accent colour (a selection `NSVisualEffectView` over a blue layer);
///   `cacheDisplay` reads it back as about 0, 0.57, 1. Unemphasized, the selection reads
///   back black in dark mode (the material isn't drawn), which is neutral.
/// - The drawn columns are saved in `tmp/005451/`, to look at when it fails.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideFavouritesHighlightTests {
  static let directory = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("tmp/005451")

  /// After a click, with the list holding the keyboard.
  @Test func theSelectedFavouriteIsNeutralGrey() throws {
    let page = try OutsideFavouriteClickTests()
    defer { page.finish() }
    try Self.select(page)
    try Self.expectGrey(page, save: "selected")
  }

  /// Still grey after the list loses the keyboard and takes it back, and after the window
  /// stops and starts being the key window.
  @Test func theHighlightStaysGreyAsTheKeyboardMoves() throws {
    let page = try OutsideFavouriteClickTests()
    defer { page.finish() }
    try Self.select(page)
    let table = try #require(page.table)
    page.window.makeFirstResponder(nil)
    page.window.makeFirstResponder(table)
    settle(0.3)
    try Self.expectGrey(page, save: "refocused")
    NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: page.window)
    NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: page.window)
    settle(0.3)
    try Self.expectGrey(page, save: "rekeyed")
  }

  /// Clicks the second favourite, and gives the list the keyboard, as the click does in the
  /// app.
  static func select(_ page: OutsideFavouriteClickTests) throws {
    try page.click(at: page.point(in: page.row(page.second), onWords: false))
    try #require(page.model.store.selectedSessionID == page.second, "the click selected the favourite")
    let table = try #require(page.table, "the column's list is drawn")
    try #require(page.window.makeFirstResponder(table), "the list takes the keyboard")
    settle(0.3)
  }

  static func expectGrey(_ page: OutsideFavouriteClickTests, save: String) throws {
    let selected = try rowColour(page, row: page.row(page.second), save: save)
    let plain = try rowColour(page, row: page.row(page.first), save: nil)
    #expect(difference(selected, plain) > 0.03, "\(save): the selected row is highlighted: \(selected) on \(plain)")
    #expect(chroma(selected) < 0.05, "\(save): the highlight is neutral grey, not \(selected)")
  }

  /// The colour most of `row`'s middle line is drawn in, in sRGB, as `cacheDisplay` reads
  /// the column back; the drawing is saved as `<save>.png` when `save` names it.
  static func rowColour(_ page: OutsideFavouriteClickTests, row: Int, save: String?) throws -> NSColor {
    let host = page.host
    host.layoutSubtreeIfNeeded()
    let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
    host.cacheDisplay(in: host.bounds, to: rep)
    if let save, let png = rep.representation(using: .png, properties: [:]) {
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      try png.write(to: directory.appendingPathComponent(save + ".png"))
    }
    let table = try #require(page.table)
    let rect = table.convert(table.rect(ofRow: row), to: host)
    let scale = CGFloat(rep.pixelsWide) / host.bounds.width
    let y = host.isFlipped ? rect.midY : host.bounds.height - rect.midY
    var counts: [String: (count: Int, colour: NSColor)] = [:]
    for x in stride(from: rect.minX + 4, to: rect.maxX - 4, by: 1) {
      guard let colour = rep.colorAt(x: Int(x * scale), y: Int(y * scale))?.usingColorSpace(.sRGB)
      else { continue }
      let key = String(
        format: "%.2f %.2f %.2f", colour.redComponent, colour.greenComponent, colour.blueComponent)
      counts[key, default: (0, colour)].count += 1
    }
    return try #require(counts.values.max { $0.count < $1.count }?.colour, "the row was drawn")
  }

  /// How far a colour is from grey: its largest component less its smallest.
  static func chroma(_ colour: NSColor) -> CGFloat {
    let parts = [colour.redComponent, colour.greenComponent, colour.blueComponent]
    return parts.max()! - parts.min()!
  }

  /// The largest difference between two colours' components.
  static func difference(_ a: NSColor, _ b: NSColor) -> CGFloat {
    max(
      abs(a.redComponent - b.redComponent), abs(a.greenComponent - b.greenComponent),
      abs(a.blueComponent - b.blueComponent))
  }
}
