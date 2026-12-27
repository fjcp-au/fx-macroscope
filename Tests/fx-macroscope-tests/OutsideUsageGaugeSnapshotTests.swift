import AppKit
import MacsShared
import MicroProtocol
import SwiftUI
import Testing
import MacsTestSupport

@testable import fx_macroscope
import MacsModel

/// The sidebar's usage gauge drawn as the app draws it, dark (v1.99.0: the app always
/// draws dark), saved as `docs/screenshots/usage-gauge/dark.png`, and its bar measured:
/// the used part must stand out from the track, brighter (as the iPhone draws it). Until
/// v1.92.1 the Mac's `ProgressView` drew it the other way round. Since item 040516 the used
/// part is the standard blue at normal: each level is drawn in light and dark as
/// `levels-light.png` and `levels-dark.png`. Host-only, like the other window tests.
@MainActor
@Suite(
  .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideUsageGaugeSnapshotTests {
  static let directory = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("docs/screenshots/usage-gauge")

  /// The modes the levels are drawn in: the app wears dark, and the item asks for light too.
  static let modes: [(name: String, appearance: NSAppearance.Name)] = [
    ("light", .aqua), ("dark", .darkAqua),
  ]

  /// Draws `view` in a window dressed as the app is (or wearing `appearance`) and returns
  /// the bitmap.
  private func draw(
    _ view: some View, size: NSSize, appearance: NSAppearance.Name = AppAppearance.name
  ) async throws -> NSBitmapImageRep {
    let window = QuietWindow(
      contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered,
      defer: false)
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: appearance)
    let host = NSHostingView(
      rootView: view.frame(width: size.width, height: size.height)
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

  /// The colour at a point given in points from the top left, in sRGB.
  private func colour(_ rep: NSBitmapImageRep, x: CGFloat, y: CGFloat, size: NSSize) -> NSColor? {
    let scaleX = CGFloat(rep.pixelsWide) / size.width
    let scaleY = CGFloat(rep.pixelsHigh) / size.height
    return rep.colorAt(x: Int(x * scaleX), y: Int(y * scaleY))?.usingColorSpace(.sRGB)
  }

  /// The brightness (Rec. 709 luminance, 0 to 1) at a point given in points from the top left.
  private func brightness(_ rep: NSBitmapImageRep, x: CGFloat, y: CGFloat, size: NSSize) -> Double {
    guard let colour = colour(rep, x: x, y: y, size: size) else { return -1 }
    return 0.2126 * colour.redComponent + 0.7152 * colour.greenComponent
      + 0.0722 * colour.blueComponent
  }

  /// The largest gap between two colours' sRGB components.
  private func apart(_ one: NSColor, _ other: NSColor) -> CGFloat {
    max(
      abs(one.redComponent - other.redComponent),
      abs(one.greenComponent - other.greenComponent),
      abs(one.blueComponent - other.blueComponent))
  }

  @Test func theUsedPartStandsOutFromTheTrack() async throws {
    let size = NSSize(width: 200, height: 20)
    let bar = UsageBar(share: 0.5, fill: UsageGaugeView.fill(.normal))
    let rep = try await draw(bar, size: size)
    let used = brightness(rep, x: 50, y: 10, size: size)
    let track = brightness(rep, x: 150, y: 10, size: size)
    let background = brightness(rep, x: 100, y: 2, size: size)
    #expect(used >= 0 && track >= 0)
    // The track shows against the window, and the used part against the track, clearly.
    #expect(abs(track - background) > 0.03, "track \(track) vs background \(background)")
    #expect(abs(used - track) > 0.15, "used \(used) vs track \(track)")
    #expect(used > track, "the used part is brighter than the track")
  }

  @Test func theTimeGoneLineStandsOutAndNilDrawsNone() async throws {
    let size = NSSize(width: 200, height: 20)
    let marked = try await draw(
      UsageBar(share: 0.5, fill: UsageGaugeView.fill(.error), timeGone: 0.75), size: size)
    let plain = try await draw(UsageBar(share: 0.5, fill: UsageGaugeView.fill(.error)), size: size)
    let on = brightness(marked, x: 150, y: 10, size: size)
    let off = brightness(plain, x: 150, y: 10, size: size)
    #expect(on > off + 0.2, "the line at 75% reads against the track: \(on) vs \(off)")
    let usedOn = brightness(marked, x: 100, y: 10, size: size)
    let usedOff = brightness(plain, x: 100, y: 10, size: size)
    #expect(abs(usedOn - usedOff) < 0.02, "nothing else moves")
  }

  /// Item 040516: at normal the used part is the standard blue, warning and error keep their
  /// orange and red, and the white time-gone mark reads on the blue, in light and dark.
  @Test func eachLevelsFillAndTheMarkInBothModes() async throws {
    let levels: [(level: UsageGauge.Level, colour: NSColor)] = [
      (.normal, StandardBlue.nsColor), (.warning, .systemOrange), (.error, .systemRed),
    ]
    let size = NSSize(width: 200, height: 20)
    try FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
    for mode in Self.modes {
      let blue = try #require(try await DrawnColour.of(StandardBlue.nsColor, in: mode.appearance))
      for (level, expected) in levels {
        // Share 0.8 and the mark at a quarter: the fill sampled at the middle, the mark at 50.
        let rep = try await draw(
          UsageBar(share: 0.8, fill: UsageGaugeView.fill(level), timeGone: 0.25), size: size,
          appearance: mode.appearance)
        let fill = try #require(colour(rep, x: 100, y: 10, size: size))
        let own = try #require(try await DrawnColour.of(expected, in: mode.appearance))
        if level == .normal {
          #expect(apart(fill, blue) < 0.08, "\(mode.name): normal \(fill) vs blue \(blue)")
          let mark = brightness(rep, x: 50, y: 10, size: size)
          let used = brightness(rep, x: 100, y: 10, size: size)
          #expect(mark > used + 0.2, "\(mode.name): the mark \(mark) on the blue \(used)")
        } else {
          #expect(
            apart(fill, own) < apart(fill, blue), "\(mode.name): \(level) \(fill) vs \(own)")
        }
      }
      let shot = try await draw(
        VStack(spacing: 12) {
          ForEach(levels.indices, id: \.self) { index in
            UsageBar(
              share: 0.8, fill: UsageGaugeView.fill(levels[index].level), timeGone: 0.25)
          }
        }
        .padding(10), size: NSSize(width: 200, height: 56), appearance: mode.appearance)
      let png = try #require(shot.representation(using: .png, properties: [:]))
      try png.write(to: Self.directory.appendingPathComponent("levels-\(mode.name).png"))
    }
  }

  @Test func theGaugeIsDrawnForReview() async throws {
    let now = Date()
    let usage = UsageState()
    // The 5-hour window quiet, the weekly one nearing its cap, the Opus one at it.
    usage.board.keep(
      MicaUsageLimits(
        source: MicaUsageLimits.claudeSubscription, observedAt: now,
        windows: [
          .init(name: "five_hour", utilization: 0.42, resetsAt: now + 3600),
          .init(name: "seven_day", utilization: 0.85, resetsAt: now + 86400 * 3),
          .init(name: "seven_day_opus", utilization: 1.0, resetsAt: now + 86400 * 2, status: "rejected"),
        ]))
    try FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
    let size = NSSize(width: 260, height: 64)
    let rep = try await draw(UsageGaugeView(usage: usage).padding(8), size: size)
    let png = try #require(rep.representation(using: .png, properties: [:]))
    try png.write(to: Self.directory.appendingPathComponent("dark.png"))
    #expect(png.count > 1000)
  }
}
