import CoreGraphics
import Foundation
import MacsModel

/// A side slot's viewer (backlog `20261121041238`, the fourth column; macs-9's slots): a
/// file shown beside whatever the main column shows, to read while an agent works. A bare
/// harness viewer in a `ViewerSession` that is never in `AppModel.viewers`, so it has no
/// row and no file agent; runtime only (a relaunch starts without it).
@MainActor
final class SideViewer {
  /// The file, by its microspace and path, as the column was asked to show it.
  let place: FilePlace
  /// The viewer's session: its document, and the handle that ends it.
  let session: ViewerSession

  init(place: FilePlace, session: ViewerSession) {
    self.place = place
    self.session = session
  }

  var handle: HarnessFileSession { session.handle }
}

/// The side slots' widths: the human's drag, kept per slot in this Mac's settings for every
/// window, within what the window leaves them. The main column (the deck, or a file
/// session's two sides) keeps room for both of a file session's sides; the slots give way
/// first, down to their own minimum, and when even that doesn't fit, slot 2 hides, then
/// slot 1 (L3); what they hold is kept, and shows again when there is room.
@MainActor
enum SideColumnLayout {
  static let defaultWidth: CGFloat = 380
  static let minimumWidth: CGFloat = 220
  /// A slot's divider: its line and its grab zone, with nothing under them (043519).
  static let divider: CGFloat = PanelDivider.width
  /// The main column's least: a file session's two sides at their least, and its divider
  /// (as wide as this one).
  static var mainMinimum: CGFloat { 2 * FileSessionLayout.minimumWidth + divider }
  /// Where slot 1's width is kept (`UserDefaults`): the old right column's key.
  static let widthKey = "sideColumn.width"

  /// Where slot `index`'s width is kept.
  static func widthKey(slot index: Int) -> String {
    index == 0 ? widthKey : "\(widthKey).\(index + 1)"
  }

  /// The widths of the slots that hold something (`occupied`), in a detail column `total`
  /// wide, from their kept widths (`stored`); nil for a slot empty or hidden. Too narrow
  /// a window hides slot 2 first, then slot 1; the slots shown give way from the right,
  /// down to their least.
  static func widths(stored: [CGFloat], occupied: [Bool], in total: CGFloat) -> [CGFloat?] {
    var shown = occupied.indices.filter { occupied[$0] }
    var most: CGFloat = 0
    while !shown.isEmpty {
      most = total - mainMinimum - CGFloat(shown.count) * divider
      if most >= CGFloat(shown.count) * minimumWidth { break }
      shown.removeLast()
    }
    var widths = [CGFloat?](repeating: nil, count: occupied.count)
    for index in shown {
      let kept = index < stored.count ? stored[index] : defaultWidth
      widths[index] = max(kept, minimumWidth)
    }
    var excess = shown.compactMap { widths[$0] }.reduce(0, +) - most
    for index in shown.reversed() where excess > 0 {
      guard let width = widths[index] else { continue }
      let give = min(excess, width - minimumWidth)
      widths[index] = width - give
      excess -= give
    }
    return widths
  }

  /// The column's width in a detail column `total` wide, from the kept `stored` width;
  /// nil when the window is too narrow for the column at its least.
  static func width(stored: CGFloat, in total: CGFloat) -> CGFloat? {
    let most = total - divider - mainMinimum
    guard most >= minimumWidth else { return nil }
    return min(max(stored, minimumWidth), most)
  }

  /// The width a drag of the divider to `x` (from the detail column's left edge) asks
  /// for, within the same bounds; the window's own width when it is too narrow.
  static func width(dragTo x: CGFloat, in total: CGFloat) -> CGFloat {
    let asked = total - x - divider / 2
    return width(stored: asked, in: total) ?? minimumWidth
  }

  /// The kept width, or the default.
  static func storedWidth(_ defaults: UserDefaults = .standard) -> CGFloat {
    (defaults.object(forKey: widthKey) as? Double).map { CGFloat($0) } ?? defaultWidth
  }

  static func store(_ width: CGFloat, in defaults: UserDefaults = .standard) {
    defaults.set(Double(width), forKey: widthKey)
  }
}
