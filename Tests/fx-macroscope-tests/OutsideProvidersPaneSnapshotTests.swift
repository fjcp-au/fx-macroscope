import AppKit
import MacsSharedCore
import MicroProtocol
import SwiftUI
import Testing
import MacsTestSupport

@testable import fx_macroscope
import MacsModel

/// The Providers pane's look (macs-51, fx-agents-arch's
/// `docs/2026-11-30-macroscope-providers-screen-design.md`, step macs-f): `ProvidersPaneView`
/// drawn dark, as the app draws it, from a model with fixed figures and fake controls (three
/// accounts: the work one active and limiting, the default one weekly only, a spare one with
/// no figures yet; three providers and a shorthand, the default chosen), saved as
/// `docs/screenshots/providers-pane/` for the look check by eye. Once as the harness that can
/// switch and set, once as an older one that can't (the rows greyed, the captions saying
/// why). Each is measured too: the pane is drawn, reaching towards its width, and nothing is
/// drawn past the pane's `maxWidth` and its padding, however wide the window. Outside, like
/// the other window tests.
@MainActor
@Suite(
  .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideProvidersPaneSnapshotTests {
  static let directory = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("docs/screenshots/providers-pane")

  static let size = NSSize(width: 900, height: 760)

  /// The pane redraws on the clock (`TimelineView`), so the figures are dated from now:
  /// the ages and the relative figures read the same at every run. The resets don't: the
  /// pane prints them as clock times, so the PNGs are for the eye, not a pixel baseline.
  static let now = Date()

  static let workLimits = MicaUsageLimits(
    source: MicaUsageLimits.claudeSubscription, observedAt: now - 120, limitingWindow: "five_hour",
    windows: [
      .init(name: "five_hour", utilization: 0.97, resetsAt: now + 2 * 3600),
      .init(name: "seven_day", utilization: 0.41, resetsAt: now + 4 * 86400),
    ])

  static let figures = MicroProtocol.ClaudeAccounts(accounts: [
    .init(name: "work", active: true, usage: workLimits),
    .init(
      name: "default",
      usage: MicaUsageLimits(
        source: MicaUsageLimits.claudeSubscription, observedAt: now - 9 * 3600,
        windows: [.init(name: "seven_day", utilization: 0.28, resetsAt: now + 5 * 86400)])),
  ])

  /// The harness's listing: the emails, and an account with no figures yet.
  static let listed = MacsModel.ClaudeAccounts(
    active: "work",
    accounts: [
      .init(name: "work", email: "user@work.example", isActive: true),
      .init(name: "default", email: "user@home.example"),
      .init(name: "spare", email: "spare@home.example"),
    ])

  static let choices = ProviderChoices(
    providers: ["claude-code", "anthropic", "fireworks"], shorthands: ["claude-code-sonnet"],
    defaultName: "claude-code", globalName: "claude-code")

  /// A model with the figures, and controls that can (or, as an older harness, can't)
  /// switch and set; nothing runs.
  private func model(canAct: Bool) -> AppModel {
    let model = AppModel(factory: FakeSessionPaneFactory())
    model.favourites = FavouriteFolders(defaults: UserDefaults(suiteName: "providers-pane-\(UUID())")!)
    model.usage.claudeAccounts = Self.figures
    let controls = ProviderControls(
      canSwitchAccount: { canAct }, isSwitching: { false }, switchAccount: { _ in },
      choices: { _ in Self.choices }, canSetDefault: { canAct }, isSettingDefault: { false },
      setDefault: { _, _, _ in }, listedAccounts: { Self.listed })
    model.providerControls = { controls }
    return model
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

  /// Whether anything is drawn from `x` up to `right` under the header: a point that differs
  /// from the window's background, sampled every 4 pt. `right` stops short of the window's
  /// last 20 pt by default, where a legacy (always-on) scroll bar sits.
  private func inkPast(
    _ x: CGFloat, to right: CGFloat = OutsideProvidersPaneSnapshotTests.size.width - 20, below top: CGFloat,
    in rep: NSBitmapImageRep
  ) -> Bool {
    let background = brightness(rep, x: Self.size.width - 2, y: Self.size.height - 2)
    for column in stride(from: x, to: right, by: 4) {
      for row in stride(from: top, to: Self.size.height - 2, by: 4)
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

  /// Past the pane's width and its padding on both sides.
  static let edge = ProvidersPaneView.maxWidth + 2 * 20 + 4
  /// Under the column header and its divider, which span the window.
  static let belowHeader: CGFloat = 60

  @Test(arguments: [("providers.png", true), ("older-harness.png", false)])
  func thePaneIsDrawnForReviewWithinItsWidth(name: String, canAct: Bool) async throws {
    let model = model(canAct: canAct)
    #expect(model.providerAccounts(now: Self.now, listed: Self.listed).count == 3)
    #expect(model.providerChoices().rows(.global).count == 4)
    let rep = try await draw(ProvidersPaneView().environment(model))
    #expect(try save(rep, as: name).count > 1000)
    #expect(
      inkPast(Self.edge - 400, to: Self.edge, below: Self.belowHeader, in: rep),
      "the pane is drawn, reaching towards its width")
    #expect(
      !inkPast(Self.edge, below: Self.belowHeader, in: rep),
      "nothing past \(Self.edge) pt in a \(Self.size.width) pt window")
  }
}
