import AppKit
import MacsSharedCore
import MicroProtocol
import SwiftUI
import Testing
import MacsTestSupport

@testable import fx_macroscope
import MacsModel

/// The Pacer pane's look (backlog `20261129034101`): `PacerPaneContent` drawn dark, as the
/// app draws it, from fixed panes (live with two windows, one limiting, and two accounts;
/// stopped; empty; live at the column's least width), saved as `docs/screenshots/pacer-pane/`
/// for the look check by eye. Each is measured too: nothing is drawn past the pane's
/// `maxWidth` and its padding, however wide the window, nor past the column's least width
/// when drawn that narrow. The Accounts times at the column's least width are drawn too, in a
/// window tall enough to show them (104322). Outside, like the other window tests.
@MainActor
@Suite(
  .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsidePacerPaneSnapshotTests {
  static let directory = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("docs/screenshots/pacer-pane")

  static let now = Date(timeIntervalSince1970: 1_796_072_400)
  static let size = NSSize(width: 900, height: 760)

  private static func pacing(_ json: String) -> Pacing {
    let object = try? JSONSerialization.jsonObject(with: Data(json.utf8))
    return Pacing(object: object as? [String: Any] ?? [:])
  }

  /// A standing override, so the policy bar draws Back to Policy too.
  static let standingOverride = #""override":{"policy":"maximum","until":1796076000},"#

  /// The 5-hour window limits; the weekly one has room. `overriding` adds a standing override.
  static func pacing(speed: String, overriding: Bool = false) -> Pacing {
    pacing(
      """
      {"policy":"finish",\(overriding ? standingOverride : "")"speed":"\(speed)","slots":4,"in_use":3,"reason":"window",\
      "limiting_window":"five_hour","windows":[\
      {"name":"five_hour","target":0.9,"projected":0.87,"resets_at":1796083200,"slots":4},\
      {"name":"seven_day","target":0.8,"projected":0.55,"resets_at":1796500000,"slots":6}],\
      "observed_at":1796072400}
      """)
  }

  static let limits = MicaUsageLimits(
    source: MicaUsageLimits.claudeSubscription, observedAt: now, limitingWindow: "five_hour",
    windows: [
      .init(name: "five_hour", utilization: 0.62, resetsAt: Date(timeIntervalSince1970: 1_796_083_200)),
      .init(name: "seven_day", utilization: 0.41, resetsAt: Date(timeIntervalSince1970: 1_796_500_000)),
    ])

  static let accounts = MicroProtocol.ClaudeAccounts(accounts: [
    .init(name: "work", active: true, usage: limits),
    .init(
      name: "default",
      usage: MicaUsageLimits(
        source: MicaUsageLimits.claudeSubscription, observedAt: now - 9 * 3600,
        windows: [.init(name: "seven_day", utilization: 0.28, resetsAt: Date(timeIntervalSince1970: 1_796_500_000))])),
  ])

  static func pane(speed: String, overriding: Bool = false) -> PacerPane {
    PacerPane(
      pacing(speed: speed, overriding: overriding), limits: limits, accounts: accounts, held: ["reviewer"], now: now,
      timeZone: TimeZone(identifier: "Australia/Sydney")!)
  }

  /// Draws `view` in a window of `size`, dressed as the app is, and returns the bitmap.
  private func draw(_ view: some View, size: NSSize = Self.size) async throws -> NSBitmapImageRep {
    let window = QuietWindow(
      contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered,
      defer: false)
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: AppAppearance.name)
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

  /// The brightness (Rec. 709 luminance, 0 to 1) at a point given in points from the top left.
  private func brightness(_ rep: NSBitmapImageRep, x: CGFloat, y: CGFloat) -> Double {
    let scaleX = CGFloat(rep.pixelsWide) / rep.size.width
    let scaleY = CGFloat(rep.pixelsHigh) / rep.size.height
    let colour = rep.colorAt(x: Int(x * scaleX), y: Int(y * scaleY))?.usingColorSpace(.sRGB)
    guard let colour else { return -1 }
    return 0.2126 * colour.redComponent + 0.7152 * colour.greenComponent
      + 0.0722 * colour.blueComponent
  }

  /// Whether anything is drawn at or past `x`: a point that differs from the window's
  /// background, sampled every 4 pt.
  private func inkPast(_ x: CGFloat, in rep: NSBitmapImageRep) -> Bool {
    let background = brightness(rep, x: rep.size.width - 2, y: rep.size.height - 2)
    for column in stride(from: x, to: rep.size.width - 2, by: 4) {
      for row in stride(from: CGFloat(2), to: rep.size.height - 2, by: 4)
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

  /// The pane as the app draws it, with the gauge's own lines for the Windows table's bars;
  /// no other usage part, so it draws without an `AppModel`.
  private func content(_ pane: PacerPane) -> some View {
    PacerPaneContent(
      pane: pane, held: [PacerHeldAgent(title: "reviewer") {}],
      gauge: UsageGauge(Self.limits, now: Self.now).lines
    ) {
      EmptyView()
    }
  }

  /// The detail column's least width (`MainSplitViewController.detailMinimum`).
  static let least = MainSplitViewController.detailMinimum

  /// Past the pane's width and its padding on both sides.
  static let edge = PacerPaneContent<EmptyView>.maxWidth + 2 * 20 + 4

  @Test(arguments: [("live.png", "on-course"), ("stopped.png", "stopped")])
  func aLivePaneIsDrawnForReviewWithinItsWidth(name: String, speed: String) async throws {
    let pane = Self.pane(speed: speed)
    #expect(pane.windowRows.contains { $0.isLimiting }, "one window limits")
    #expect(pane.accountRows.count == 2)
    let rep = try await draw(content(pane))
    #expect(try save(rep, as: name).count > 1000)
    #expect(!inkPast(Self.edge, in: rep), "nothing past \(Self.edge) pt in a \(Self.size.width) pt window")
    #expect(inkPast(Self.edge - 200, in: rep), "the boxes reach towards the pane's width")
  }

  /// At the column's least width the pane fits it: under a standing override, the policy bar
  /// puts Override and Back on a line of their own, and nothing is drawn past the column.
  @Test func aLivePaneFitsTheColumnsLeastWidth() async throws {
    let pane = Self.pane(speed: "on-course", overriding: true)
    #expect(pane.menu.back != nil, "Back to Policy draws")
    let narrow = content(pane)
      .frame(width: Self.least, alignment: .leading)
      .frame(maxWidth: .infinity, alignment: .leading)
    let rep = try await draw(narrow)
    #expect(try save(rep, as: "narrow.png").count > 1000)
    #expect(!inkPast(Self.least + 4, in: rep), "nothing past the \(Self.least) pt column")
  }

  /// The Accounts times at the column's least width (104322), in a window tall enough to
  /// show the Accounts section: each time on one line, for the look check by eye
  /// (`accounts-narrow.png`); nothing past the column.
  @Test func theAccountTimesAtTheLeastWidthAreDrawnForReview() async throws {
    let narrow = content(Self.pane(speed: "on-course"))
      .frame(width: Self.least, alignment: .leading)
      .frame(maxWidth: .infinity, alignment: .leading)
    let rep = try await draw(narrow, size: NSSize(width: Self.size.width, height: 1600))
    #expect(try save(rep, as: "accounts-narrow.png").count > 1000)
    #expect(!inkPast(Self.least + 4, in: rep), "nothing past the \(Self.least) pt column")
  }

  @Test func anEmptyPaneIsDrawnForReview() async throws {
    let pane = PacerPane(nil, now: Self.now)
    #expect(pane.emptyText != nil)
    let rep = try await draw(content(pane))
    #expect(try save(rep, as: "empty.png").count > 1000)
    #expect(!inkPast(Self.edge, in: rep))
  }
}
