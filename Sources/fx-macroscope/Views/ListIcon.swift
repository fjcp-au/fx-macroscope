import AppKit
import MacsShared
import SwiftUI

/// A row's icon where it isn't a file's: an SF symbol, or the macrospace's three stacked
/// cubes, drawn in code (`MacrospaceIcon`, scopekit 11.5.0) since SF Symbols has no such
/// stack (the chunkier icons design, macs-1).
enum ListIcon: Equatable {
  case symbol(String)
  case macrospace(MacrospaceIcon.Style)
  /// The Pacer's filled form (the navigation states design): the gauge has no filled
  /// symbol, so a disc with its dots and needle cut out, as the phone's `PacerGaugeView`.
  case pacerDisc

  /// The icon as an AppKit image, a template so it tints as a symbol does: a symbol at its
  /// own size (SF Symbols', else a named asset), the macrospace's `side` points square.
  func image(side: CGFloat) -> NSImage? {
    switch self {
    case .symbol(let name):
      NSImage(systemSymbolName: name, accessibilityDescription: nil) ?? NSImage(named: name)
    case .macrospace(let style):
      MacrospaceIcon.image(pointSize: side, style: style)
    case .pacerDisc:
      Self.pacerDiscImage()
    }
  }

  /// The Pacer's symbol (`PacerSidebarRow.symbol`, `PacerGaugeView.symbolName`).
  static let pacerSymbol = "gauge.with.dots.needle.33percent"
  /// The disc's diameter, a share of the symbol's shorter side, and the cut's, a share of
  /// the disc: `PacerGaugeView`'s `ringShare` and `cutShare`, which scopekit keeps internal.
  /// The 1.03 is the phone's: the symbol's ring sits a little inside its image's bounds, so a
  /// disc of exactly the image's side looks smaller than the outline (scopekit rendered it
  /// against the pacer reference image); the disc matches the outline as drawn.
  static let pacerDiscShare: CGFloat = 1.03
  static let pacerCutShare: CGFloat = 0.78

  /// The disc at the gauge symbol's own size, a template: filled, with the symbol's dots
  /// and needle cut out inside the cut circle, so the ring itself isn't cut.
  static func pacerDiscImage() -> NSImage? {
    guard let size = NSImage(systemSymbolName: pacerSymbol, accessibilityDescription: nil)?.size
    else { return nil }
    let image = NSImage(size: size, flipped: false) { rect in
      guard let symbol = NSImage(systemSymbolName: pacerSymbol, accessibilityDescription: nil)
      else { return false }
      let side = min(rect.width, rect.height) * pacerDiscShare
      let disc = NSRect(x: rect.midX - side / 2, y: rect.midY - side / 2, width: side, height: side)
      NSColor.black.setFill()
      NSBezierPath(ovalIn: disc).fill()
      let cut = side * pacerCutShare
      NSGraphicsContext.saveGraphicsState()
      NSBezierPath(
        ovalIn: NSRect(x: rect.midX - cut / 2, y: rect.midY - cut / 2, width: cut, height: cut)
      ).addClip()
      symbol.draw(in: rect, from: .zero, operation: .destinationOut, fraction: 1)
      NSGraphicsContext.restoreGraphicsState()
      return true
    }
    image.isTemplate = true
    return image
  }
}

/// A sidebar list's row icon (column 0 and Favourites), tinted by the foreground style. A
/// symbol is left for the label to size at System Settings › Sidebar icon size; the
/// macrospace's is drawn as big as the label draws the `cube` at that size.
struct SidebarIcon: View {
  let icon: ListIcon
  @Environment(\.sidebarRowSize) private var rowSize

  var body: some View {
    switch icon {
    case .symbol(let name):
      Image(systemName: name)
    case .macrospace(let style):
      let side = Self.side(rowSize)
      Image(nsImage: MacrospaceIcon.image(pointSize: side, style: style))
        .renderingMode(.template)
        .frame(width: side, height: side)
    case .pacerDisc:
      if let image = ListIcon.pacerDiscImage() {
        Image(nsImage: image).renderingMode(.template)
      } else {
        Image(systemName: ListIcon.pacerSymbol)
      }
    }
  }

  /// The cubes' side, in points, at each Sidebar icon size, so their ink is the `cube` symbol's
  /// height as a sidebar `List` draws it (16, 18.5 and 21.5 pt).
  ///
  /// - The image keeps a margin: its ink is about 88% of its side.
  ///
  /// - Not `MacrospaceIconView`'s text styles: the sidebar draws its symbols bigger than the
  ///   row's text, and no text style matches the large size (title 2 is 2 pt short, title 4 pt over).
  /// - `OutsideSidebarMacrospaceIconTests` measures the cubes against the `cube` at each size.
  static func side(_ size: SidebarRowSize) -> CGFloat {
    switch size {
    case .small: 18
    case .large: 24
    default: 21
    }
  }
}
