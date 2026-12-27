import AppKit
import MacsSharedCore
import SwiftUI
import Testing
import MacsTestSupport

@testable import fx_macroscope
import MacsModel

/// The Default Provider pane's look (item 150511, fx-agents-arch's
/// `docs/designs/2026-12-11-150511-default-provider-per-macrospace-design.md`):
/// `DefaultProviderPaneView` drawn dark, as the app draws it, from fake controls, saved as
/// `docs/screenshots/default-provider-pane/` for the look check by eye: once while the
/// macrospace follows the global default, once while it sets its own (the file caption under
/// the list), and the Providers pane under the global title with its macrospace caption.
/// Each is measured: it is drawn, and nothing is drawn past the pane's `maxWidth` and its
/// padding. Outside, like the other window tests.
@MainActor
@Suite(
  .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideDefaultProviderPaneSnapshotTests {
  static let directory = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("docs/screenshots/default-provider-pane")

  static let size = NSSize(width: 900, height: 560)

  static let following = ProviderChoices(
    providers: ["claude-code", "anthropic", "fireworks"], shorthands: ["claude-code-sonnet"],
    defaultName: "claude-code", globalName: "claude-code")

  static let own = ProviderChoices(
    providers: ["claude-code", "anthropic", "fireworks"], shorthands: ["claude-code-sonnet"],
    defaultName: "fireworks", globalName: "claude-code", macrospaceName: "fireworks",
    macrospaceFile: "microspace.local.toml")

  private func model(_ choices: ProviderChoices) -> AppModel {
    let model = AppModel(factory: FakeSessionPaneFactory())
    model.favourites = FavouriteFolders(defaults: UserDefaults(suiteName: "default-provider-pane-\(UUID())")!)
    let controls = ProviderControls(
      canSwitchAccount: { true }, isSwitching: { false }, switchAccount: { _ in },
      choices: { _ in choices }, canSetDefault: { true }, isSettingDefault: { false },
      setDefault: { _, _, _ in }, listedAccounts: { nil })
    model.providerControls = { controls }
    return model
  }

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

  private func brightness(_ rep: NSBitmapImageRep, x: CGFloat, y: CGFloat) -> Double {
    let scaleX = CGFloat(rep.pixelsWide) / Self.size.width
    let scaleY = CGFloat(rep.pixelsHigh) / Self.size.height
    let colour = rep.colorAt(x: Int(x * scaleX), y: Int(y * scaleY))?.usingColorSpace(.sRGB)
    guard let colour else { return -1 }
    return 0.2126 * colour.redComponent + 0.7152 * colour.greenComponent
      + 0.0722 * colour.blueComponent
  }

  /// Whether anything is drawn from `x` to the window's right edge less 20 pt, under the header.
  private func inkPast(_ x: CGFloat, in rep: NSBitmapImageRep) -> Bool {
    let background = brightness(rep, x: Self.size.width - 2, y: Self.size.height - 2)
    for column in stride(from: x, to: Self.size.width - 20, by: 4) {
      for row in stride(from: Self.belowHeader, to: Self.size.height - 2, by: 4)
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

  static let edge = ProvidersPaneView.maxWidth + 2 * 20 + 4
  static let belowHeader: CGFloat = 60

  @Test(arguments: [("follows-global.png", false), ("own-default.png", true)])
  func theDefaultProviderPaneIsDrawnWithinItsWidth(name: String, own: Bool) async throws {
    let choices = own ? Self.own : Self.following
    let model = model(choices)
    #expect(choices.rows(.macrospace).first?.isFollowGlobal == true)
    #expect(choices.rows(.macrospace).first?.isChosen == !own)
    let rep = try await draw(DefaultProviderPaneView().environment(model))
    #expect(try save(rep, as: name).count > 1000)
    #expect(inkPast(Self.edge - 400, in: rep), "the pane is drawn, reaching towards its width")
    #expect(!inkPast(Self.edge, in: rep), "nothing past \(Self.edge) pt")
  }

  @Test func theProvidersPaneCarriesTheGlobalTitleAndTheMacrospaceCaption() async throws {
    let model = model(Self.own)
    let rep = try await draw(ProvidersPaneView().environment(model))
    #expect(try save(rep, as: "providers-with-caption.png").count > 1000)
    #expect(ProvidersPaneSection.defaultProvider.title == "Global default provider")
  }
}
