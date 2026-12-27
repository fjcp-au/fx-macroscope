import AppKit

/// FXMacroscope always draws dark (v1.99.0, the human, 13 Nov: "no need to support both
/// light and dark mode"; fx-agents-arch backlog `20261113035620`): a dark background with
/// brighter text, the same whether the Mac is in light or dark mode. The app's appearance
/// is set before any window exists, so the system's colours, materials, controls and
/// alerts all come out dark, in every window. Increase Contrast still applies.
@MainActor
enum AppAppearance {
  /// The one appearance the app wears.
  static let name = NSAppearance.Name.darkAqua

  /// Dresses the whole app in it (at launch, before the first window).
  static func apply(to app: NSApplication) {
    app.appearance = NSAppearance(named: name)
  }

  /// `color` as it draws in the dark appearance, fixed: for colours handed to code that
  /// might resolve them elsewhere (the editor's highlighting theme).
  static func resolved(_ color: NSColor) -> NSColor {
    guard let dark = NSAppearance(named: name) else { return color }
    var fixed = color
    dark.performAsCurrentDrawingAppearance {
      fixed = color.usingColorSpace(.sRGB) ?? color
    }
    return fixed
  }
}
