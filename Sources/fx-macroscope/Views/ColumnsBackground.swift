import AppKit
import SwiftUI

/// The background of columns 2 onward: the navigation column's darker row stripe, in light
/// and dark (item 20261129235407; the human: the columns looked disjointed beside the list).
/// It is the stripe's own catalog colour, `NSColor.alternatingContentBackgroundColors`, so
/// it draws exactly as the stripe does, wallpaper tinting included (`textBackgroundColor`
/// isn't tinted, which made the transcript darker than the stripes in dark mode).
///
/// Dark mode is a fixed colour (tour finding 76): the stripe's catalog colour, drawn solid
/// outside the list, still came out #1E1E1E, while the list draws its darker stripe
/// #2A2827 as the human measured it. So dark mode takes that grey itself. It won't follow a new
/// wallpaper's tint, as the list's stripes do.
enum ColumnsBackground {
  /// Dark mode's background: the navigation column's darker stripe as the human measured it.
  static let darkStripe = NSColor(srgbRed: 0x2A / 255, green: 0x28 / 255, blue: 0x27 / 255, alpha: 1)

  /// For AppKit and SwiftUI: resolves to the darker stripe of whatever appearance draws it.
  static let color = NSColor(name: "fx-macroscope.columnsBackground") { appearance in
    stripe(in: appearance)
  }

  /// For SwiftUI's `.background`.
  static var swiftUI: Color { Color(nsColor: color) }

  /// The darker of the stripes in `appearance`, as the stripe colour itself (in dark mode
  /// `darkStripe`).
  static func stripe(in appearance: NSAppearance) -> NSColor {
    if appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua { return darkStripe }
    var darker = NSColor.controlBackgroundColor
    appearance.performAsCurrentDrawingAppearance {
      let stripes = NSColor.alternatingContentBackgroundColors
      darker = stripes.min { lightness($0) < lightness($1) } ?? darker
    }
    return darker
  }

  /// A colour's lightness as drawn over the table's own background (a stripe may be
  /// translucent: dark mode's second is white at 5%), in the current drawing appearance.
  static func lightness(_ color: NSColor) -> CGFloat {
    func rgba(_ c: NSColor) -> (CGFloat, CGFloat, CGFloat, CGFloat) {
      let s = c.usingColorSpace(.sRGB) ?? c
      return (s.redComponent, s.greenComponent, s.blueComponent, s.alphaComponent)
    }
    let (r, g, b, a) = rgba(color)
    let (br, bg, bb, _) = rgba(.controlBackgroundColor)
    let over = { (top: CGFloat, base: CGFloat) in top * a + base * (1 - a) }
    return 0.2126 * over(r, br) + 0.7152 * over(g, bg) + 0.0722 * over(b, bb)
  }
}
