import AppKit
import MacsModel
import MacsSharedCore
import SwiftUI
import Testing
import MacsTestSupport

@testable import fx_macroscope

/// The Location pane's look (the Location screen design, loc-b): `LocationPaneView` drawn dark,
/// as the app draws it, from a source with a place, a stale place and nothing, saved as
/// `docs/screenshots/location-pane/` for the look check by eye. Each is measured too: nothing
/// is drawn past the pane's `maxWidth` and its padding, however wide the window. Outside, like
/// the other window tests.
@MainActor
@Suite(
  .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideLocationPaneSnapshotTests {
  private typealias Place = MacsSharedCore.Place

  static let directory = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("docs/screenshots/location-pane")

  static let size = NSSize(width: 900, height: 600)
  /// Past the pane's width and its padding on both sides.
  static let edge = PacerPaneContent<EmptyView>.maxWidth + 2 * 20 + 4

  private static let phone = PlaceDevice(id: "A1", name: "iPhone 17 Pro")

  /// Reported two minutes ago, so the age reads as it would live.
  private static func hobart() -> Place {
    let formatter = ISO8601DateFormatter()
    formatter.timeZone = TimeZone(identifier: "Australia/Hobart")
    return Place(
      lat: -42.88214, lon: 147.32719, accuracyM: 12, locality: "Hobart", region: "Tasmania",
      country: "Australia", timeZone: "Australia/Hobart",
      at: formatter.string(from: Date() - 120), sourceName: "iPhone 17 Pro")
  }

  /// A source using the phone, in settings of its own, telling no harness.
  private static func source() throws -> LocationSource {
    let defaults = try #require(UserDefaults(suiteName: "location-pane-snapshot-\(UUID())"))
    let source = LocationSource(settings: MacroSpaceSettings(defaults: defaults))
    source.ask = { _ in true }
    source.tell = { _ in }
    source.use(phone)
    return source
  }

  /// Draws `view` in a window dressed as the app is and returns the bitmap.
  private func draw(_ view: some View) async throws -> NSBitmapImageRep {
    let window = QuietWindow(
      contentRect: NSRect(origin: .zero, size: Self.size), styleMask: [.titled], backing: .buffered,
      defer: false)
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: AppAppearance.name)
    let host = NSHostingView(
      rootView: view.frame(width: Self.size.width, height: Self.size.height)
        .background(Color(nsColor: .windowBackgroundColor)))
    window.contentView = host
    window.orderFront(nil)
    try await Task.sleep(for: .milliseconds(300))
    host.layoutSubtreeIfNeeded()
    let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
    host.cacheDisplay(in: host.bounds, to: rep)
    window.close()
    return rep
  }

  /// The brightness (Rec. 709 luminance, 0 to 1) at a point given in points from the top left.
  private func brightness(_ rep: NSBitmapImageRep, x: CGFloat, y: CGFloat) -> Double {
    let scaleX = CGFloat(rep.pixelsWide) / Self.size.width
    let scaleY = CGFloat(rep.pixelsHigh) / Self.size.height
    let colour = rep.colorAt(x: Int(x * scaleX), y: Int(y * scaleY))?.usingColorSpace(.sRGB)
    guard let colour else { return -1 }
    return 0.2126 * colour.redComponent + 0.7152 * colour.greenComponent
      + 0.0722 * colour.blueComponent
  }

  /// Whether anything is drawn at or past `x`, below the header: a point that differs from
  /// the window's background, sampled every 4 pt.
  private func inkPast(_ x: CGFloat, in rep: NSBitmapImageRep) -> Bool {
    let background = brightness(rep, x: Self.size.width - 2, y: Self.size.height - 2)
    for column in stride(from: x, to: Self.size.width - 2, by: 4) {
      for row in stride(from: CGFloat(60), to: Self.size.height - 2, by: 4)
      where abs(brightness(rep, x: column, y: row) - background) > 0.05 {
        return true
      }
    }
    return false
  }

  private func save(_ rep: NSBitmapImageRep, as name: String) throws -> Data {
    try FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
    let png = try #require(rep.representation(using: .png, properties: [:]))
    try png.write(to: Self.directory.appendingPathComponent(name))
    return png
  }

  @Test func aPlaceIsDrawnForReviewWithinItsWidth() async throws {
    let source = try Self.source()
    source.changed(place: Self.hobart(), why: nil)
    guard case .place = LocationPanePresentation.make(state: source.state, now: Date()).told else {
      Issue.record("expected a place")
      return
    }
    let rep = try await draw(LocationPaneView(source: source))
    #expect(try save(rep, as: "place.png").count > 1000)
    #expect(!inkPast(Self.edge, in: rep), "nothing past \(Self.edge) pt in a \(Self.size.width) pt window")
  }

  @Test func aStalePlaceIsDrawnGreyedForReview() async throws {
    let source = try Self.source()
    source.changed(place: Self.hobart(), why: nil)
    source.changed(place: nil, why: .stale)
    guard case .stale = LocationPanePresentation.make(state: source.state, now: Date()).told else {
      Issue.record("expected a stale place")
      return
    }
    let rep = try await draw(LocationPaneView(source: source))
    #expect(try save(rep, as: "stale.png").count > 1000)
    #expect(!inkPast(Self.edge, in: rep))
  }

  @Test func nothingIsDrawnWithItsReasonForReview() async throws {
    let source = try Self.source()
    source.stopUsing()
    guard case .nothing = LocationPanePresentation.make(state: source.state, now: Date()).told
    else {
      Issue.record("expected nothing")
      return
    }
    let rep = try await draw(LocationPaneView(source: source))
    #expect(try save(rep, as: "nothing.png").count > 1000)
    #expect(!inkPast(Self.edge, in: rep))
  }
}
