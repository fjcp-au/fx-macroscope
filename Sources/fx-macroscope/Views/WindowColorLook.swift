import AppKit
import FXLog
import MacsModel
import MacsSharedCore
import SwiftUI

/// How a macrospace's window colour (`[macroscope] color`, `WindowColor`) is drawn:
///
/// - **The Favourites column's background** (item 20261201002827), the one place the colour
///   fills: the band colour (`band`), its rows in the light or dark scheme that reads on it
///   (`favourites`).
/// - **The Dock menu's dot** before each recent agent.
///
/// Nowhere else: the title bar is the system's again (the title-bar band went on 1 Dec, as
/// it caused problems), and the list, transcript, composer and panes keep their own colours.
@MainActor
enum WindowColorLook {
  nonisolated static let log = FXLog.Logger(category: "window-color")

  /// The colour itself: a palette name is its own swatch colour, a system
  /// name the system colour, which follows light and dark mode; an RGB one is used as
  /// given, alpha and all.
  static func nsColor(_ color: WindowColor) -> NSColor {
    switch color {
    case .named(let name): name.nsColor
    case .rgb(let c):
      NSColor(srgbRed: c.red, green: c.green, blue: c.blue, alpha: c.alpha)
    }
  }

  /// The band colour, the Favourites column's background: a palette name's own band for the
  /// mode (`WindowColor.paletteBand`, 60% of the way to it from the window background while
  /// inactive); otherwise `color` over the window background at `WindowColor.bandStrength`;
  /// both resolved in light or dark mode.
  static func band(_ color: WindowColor, dark: Bool, active: Bool) -> Color {
    swiftUIColor(bandRGBA(color, dark: dark, active: active))
  }

  /// How the Favourites column looks with a window colour; nil with none (the system's
  /// sidebar, as before).
  struct FavouritesLook: Equatable {
    /// The column's background, the band colour.
    let fill: Color
    /// The scheme its rows take, so their words and symbols read on the fill.
    let scheme: ColorScheme
  }

  /// The Favourites column's look for `color` in this mode and window state.
  static func favourites(_ color: WindowColor?, dark: Bool, active: Bool) -> FavouritesLook? {
    guard let color else { return nil }
    let fill = bandRGBA(color, dark: dark, active: active)
    return FavouritesLook(fill: swiftUIColor(fill), scheme: textScheme(over: fill))
  }

  /// The scheme whose text reads best on `fill`: light (dark text) on a light fill, dark
  /// (light text) on a dark one, by WCAG contrast against black and white. Some band colours
  /// are light in dark mode (yellow's) or dark in light mode (ink's), so the window's own
  /// mode won't do.
  static func textScheme(over fill: RGBA) -> ColorScheme {
    let l = luminance(fill)
    return contrast(l, 0) >= contrast(l, 1) ? .light : .dark
  }

  /// WCAG's relative luminance of an sRGB colour (alpha ignored).
  static func luminance(_ c: RGBA) -> Double {
    func linear(_ v: Double) -> Double {
      v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
    }
    return 0.2126 * linear(c.red) + 0.7152 * linear(c.green) + 0.0722 * linear(c.blue)
  }

  /// WCAG's contrast ratio between two relative luminances, 1 to 21.
  static func contrast(_ a: Double, _ b: Double) -> Double {
    (max(a, b) + 0.05) / (min(a, b) + 0.05)
  }

  private static func swiftUIColor(_ c: RGBA) -> Color {
    Color(.sRGB, red: c.red, green: c.green, blue: c.blue, opacity: c.alpha)
  }

  /// The band colour's components, for `band` and `favourites` (and the tests).
  static func bandRGBA(_ color: WindowColor, dark: Bool, active: Bool) -> RGBA {
    let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    var top = RGBA(red: 0, green: 0, blue: 0)
    var base = RGBA(red: 1, green: 1, blue: 1)
    appearance?.performAsCurrentDrawingAppearance {
      top = rgba(nsColor(color)) ?? top
      base = rgba(.windowBackgroundColor) ?? base
    }
    var palette: RGBA?
    if case .named(let name) = color {
      palette = WindowColor.paletteBand(name, over: base, dark: dark, active: active)
    }
    return palette
      ?? WindowColor.mix(
        top, over: base, strength: WindowColor.bandStrength(dark: dark, active: active))
  }

  /// A colour's sRGB components in the current drawing appearance.
  private static func rgba(_ color: NSColor) -> RGBA? {
    guard let srgb = color.usingColorSpace(.sRGB) else { return nil }
    return RGBA(
      red: srgb.redComponent, green: srgb.greenComponent, blue: srgb.blueComponent,
      alpha: srgb.alphaComponent)
  }

  /// The Dock menu's swatch: a coloured-circle emoji before the item's title, the nearest
  /// of the ones Unicode has. The Dock draws its menu itself and ignores an item's image
  /// (v1.195.0's image swatch never showed, item 20261124124407), but it draws the title.
  static func dockDot(_ color: WindowColor) -> String {
    switch color {
    case .named(let name):
      switch name {
      case .navy, .steel: "🔵"
      case .ink: "⚫"
      case .violet: "🟣"
      case .vermilion: "🟠"
      case .yellow, .cream: "🟡"
      case .stone: "⚪"
      case .magenta: "🔴"
      case .red, .pink: "🔴"
      case .orange: "🟠"
      case .green, .mint: "🟢"
      case .teal, .cyan, .blue: "🔵"
      case .indigo, .purple: "🟣"
      case .brown: "🟤"
      }
    case .rgb(let c):
      dockDot(red: c.red, green: c.green, blue: c.blue)
    }
  }

  /// An RGB colour's nearest dot, by hue; a grey one is white or black by brightness.
  /// Alpha is ignored: a faint `#0000FF10` still gets a full 🔵, though its band barely tints.
  static func dockDot(red: Double, green: Double, blue: Double) -> String {
    let high = max(red, green, blue)
    let low = min(red, green, blue)
    guard high - low > 0.15 else { return high > 0.5 ? "⚪" : "⚫" }
    let hue = NSColor(srgbRed: red, green: green, blue: blue, alpha: 1).hueComponent * 360
    // A dark orange is brown.
    if (15..<45).contains(hue), high < 0.6 { return "🟤" }
    switch hue {
    case ..<15, 330...: return "🔴"
    case ..<45: return "🟠"
    case ..<70: return "🟡"
    case ..<170: return "🟢"
    case ..<255: return "🔵"
    default: return "🟣"
    }
  }

  /// A Dock menu item's title: the dot, then the title; the title alone with no colour.
  static func dockTitle(_ title: String, color: WindowColor?) -> String {
    guard let color else { return title }
    return "\(dockDot(color)) \(title)"
  }

}

extension WindowColor.Name {
  /// The name's colour: a palette name's own swatch, a system name's system colour.
  var nsColor: NSColor {
    if let c = swatch {
      return NSColor(srgbRed: c.red, green: c.green, blue: c.blue, alpha: c.alpha)
    }
    return systemColor
  }

  /// A system name's system colour (a palette name, never asked, gets gray).
  private var systemColor: NSColor {
    switch self {
    case .navy, .steel, .violet, .vermilion, .yellow, .stone, .ink, .magenta, .cream: .systemGray
    case .red: .systemRed
    case .orange: .systemOrange
    case .green: .systemGreen
    case .mint: .systemMint
    case .teal: .systemTeal
    case .cyan: .systemCyan
    case .blue: .systemBlue
    case .indigo: .systemIndigo
    case .purple: .systemPurple
    case .pink: .systemPink
    case .brown: .systemBrown
    }
  }
}
