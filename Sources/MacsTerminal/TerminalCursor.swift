import AppKit
import SwiftTerm

extension NSColor {
  /// The human's input blue (v1.114.0): the accent at 30% over the transcript's background,
  /// as one opaque colour per appearance. The typed-record cards, the focused composer
  /// field and the navbar's sharing chip all use it (as `Color.humanInput`, in MacsShared
  /// since scopekit 6.5.0), and so does the terminal's cursor, so they stay the same blue.
  package static let humanInput = NSColor(name: nil) { appearance in
    var result = NSColor.controlAccentColor
    appearance.performAsCurrentDrawingAppearance {
      let back = NSColor.textBackgroundColor.usingColorSpace(.sRGB) ?? .white
      let accent = NSColor.controlAccentColor.usingColorSpace(.sRGB) ?? .systemBlue
      result = NSColor(
        srgbRed: accent.redComponent * 0.3 + back.redComponent * 0.7,
        green: accent.greenComponent * 0.3 + back.greenComponent * 0.7,
        blue: accent.blueComponent * 0.3 + back.blueComponent * 0.7, alpha: 1)
    }
    return result
  }
}

extension TerminalView {
  /// The cursor is the input blue (`humanInput`), as the focused composer field: blue means
  /// "active" throughout the app. Resolved for the view's appearance (the windows are always
  /// dark), since the caret takes one fixed colour.
  package func applyCursorColor() {
    var resolved = NSColor.controlAccentColor
    effectiveAppearance.performAsCurrentDrawingAppearance {
      resolved = NSColor.humanInput.usingColorSpace(.sRGB) ?? .controlAccentColor
    }
    caretColor = resolved
  }
}
