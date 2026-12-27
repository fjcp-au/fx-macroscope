import AppKit
import MacsModel
import MacsSharedCore
import SwiftUI

/// An agent's own background colour (item 073538): a light tint behind its transcript and
/// composer, and a swatch on its sidebar row, so the human knows who he is writing to before he
/// sends. The window's colour (`WindowColorLook`) is separate and untouched.
///
/// The name comes from scopekit's `AgentColor` (a fixed hash of the start stamp over the
/// core palette names, or the macrospace's pin); this file only draws it.
enum AgentColorLook {
  /// The agent's colour name: its pin (a name, or `none`), else the default (`none`, or
  /// `auto`: the hash of its start stamp). Nil for no colour, and without a stamp (a row that
  /// has no conversation yet): never a guess from the address. The only reader of the pins
  /// and the default (144913).
  ///
  /// Calls scopekit's `AgentColor.name(forID:pins:default:)`, which reads a pin's `none` as
  /// `WindowColor.noneWord`.
  static func name(
    stamp: String?, pins: [String: WindowColor.Name?],
    default colorDefault: MacroSpaceConfig.AgentColorDefault = .auto
  ) -> WindowColor.Name? {
    guard let stamp, !stamp.isEmpty else { return nil }
    let words = pins.mapValues { $0?.rawValue ?? WindowColor.noneWord }
    let fallback = AgentColor.Default(rawValue: colorDefault.rawValue) ?? .auto
    return AgentColor.name(forID: stamp, pins: words, default: fallback)
  }

  /// The pane's plain background: the columns' own (`ColumnsBackground`) in light or dark.
  static func plain(dark: Bool) -> RGBA {
    rgba(in: dark ? .darkAqua : .aqua) { ColumnsBackground.stripe(in: $0) }
  }

  /// The pane's tinted background for `name`; the plain one when the Mac asks for less
  /// transparency or more contrast (`reduced`).
  static func tint(_ name: WindowColor.Name, dark: Bool, reduced: Bool = false) -> RGBA {
    let base = plain(dark: dark)
    if reduced { return base }
    return AgentColor.tint(name, over: base, dark: dark) ?? base
  }

  /// The tint as a colour that follows light and dark mode and the accessibility settings.
  static func background(_ name: WindowColor.Name) -> NSColor {
    NSColor(name: nil) { appearance in
      let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
      let rgb = AgentColorLook.tint(name, dark: dark, reduced: AgentColorLook.reducedTransparency)
      return NSColor(srgbRed: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1)
    }
  }

  /// The row's swatch: the palette's own colour for the name.
  static func swatch(_ name: WindowColor.Name) -> NSColor { name.nsColor }

  /// Reduce Transparency or Increase Contrast: the pane keeps its plain background.
  private static var reducedTransparency: Bool {
    NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
      || NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
  }

  private static func rgba(in name: NSAppearance.Name, _ color: (NSAppearance) -> NSColor) -> RGBA {
    guard let appearance = NSAppearance(named: name) else { return RGBA(red: 1, green: 1, blue: 1) }
    var result = RGBA(red: 1, green: 1, blue: 1)
    appearance.performAsCurrentDrawingAppearance {
      if let srgb = color(appearance).usingColorSpace(.sRGB) {
        result = RGBA(
          red: srgb.redComponent, green: srgb.greenComponent, blue: srgb.blueComponent)
      }
    }
    return result
  }
}
