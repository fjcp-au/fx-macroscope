import AppKit
@testable import MacsEditor
import STPluginNeon
import SwiftUI
import Testing
import MacsTestSupport

@testable import fx_macroscope

/// The app always draws dark (v1.99.0): the editor's highlighting holds its dark colours
/// whatever appearance draws it.
@MainActor
struct AppAppearanceTests {
  private func luminance(_ color: NSColor) -> Double {
    guard let rgb = color.usingColorSpace(.sRGB) else { return -1 }
    return 0.2126 * rgb.redComponent + 0.7152 * rgb.greenComponent + 0.0722 * rgb.blueComponent
  }

  @Test func theEditorsThemeIsAlwaysItsDarkOne() throws {
    EditorAppearance.resolve = AppAppearance.resolved
    let plain = try #require(EditorTextBuilder.theme.color(forToken: "plain"))
    let light = try #require(NSAppearance(named: .aqua))
    var underLight = plain
    light.performAsCurrentDrawingAppearance { underLight = plain.usingColorSpace(.sRGB) ?? plain }
    #expect(luminance(underLight) > 0.6, "plain text is bright even under the light appearance")
    let catalogue = try #require(Theme.default.color(forToken: "plain"))
    #expect(
      AppAppearance.resolved(catalogue) == plain.usingColorSpace(.sRGB),
      "the catalogue's dark variant")
  }

  @Test func resolvingFixesADynamicColour() {
    let fixed = AppAppearance.resolved(.textColor)
    #expect(luminance(fixed) > 0.8, "the dark appearance's text colour is near white")
    #expect(luminance(AppAppearance.resolved(.textBackgroundColor)) < 0.25)
  }
}

/// A window of the app, with nothing of its own set, is dark whatever the system's
/// appearance: the app's appearance (`AppAppearance.apply`, at launch) wins.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideAppAppearanceTests {
  @Test func everyWindowIsDarkWhateverTheSystemsAppearance() async throws {
    _ = NSApplication.shared
    let before = NSApp.appearance
    defer { NSApp.appearance = before }
    // The system's own appearance, as a window would get it without the app's.
    NSApp.appearance = nil
    let system = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua])
    AppAppearance.apply(to: NSApp)
    #expect(NSApp.appearance?.name == .darkAqua)
    let window = QuietWindow(
      contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled],
      backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(
      rootView: Text("Hello").frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor)))
    window.orderFront(nil)
    defer { window.close() }
    try await Task.sleep(for: .milliseconds(200))
    #expect(
      window.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua,
      "dark, with the system \(system?.rawValue ?? "?")")
    let host = try #require(window.contentView)
    host.layoutSubtreeIfNeeded()
    let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
    host.cacheDisplay(in: host.bounds, to: rep)
    let corner = try #require(rep.colorAt(x: 2, y: 2)?.usingColorSpace(.sRGB))
    #expect(corner.redComponent < 0.3 && corner.greenComponent < 0.3, "a dark background")
  }
}
