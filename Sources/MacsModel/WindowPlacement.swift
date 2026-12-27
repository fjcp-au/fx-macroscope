import CoreGraphics
import Foundation

/// How a restored window and a restored width fail safe (M1, backlog
/// `20261122225540`): a saved frame goes back where it was only while enough of it is on
/// a screen there now; a saved width only as far as it fits the window it goes back into.
package enum WindowPlacement {
  /// How much of a window's title bar must be on a screen for the window to stay put.
  package static let minimumVisible = CGSize(width: 100, height: 30)

  /// Where a window saved at `frame` goes, with `screens` the visible frames of the
  /// screens attached now (the main screen first):
  /// - its frame, when its title bar is on a screen (at least `minimumVisible` of it),
  ///   shrunk to fit that screen and moved onto it
  /// - otherwise (its display gone, or the arrangement changed), its size, shrunk to fit,
  ///   centred on the main screen
  /// - nil with no screens: the window keeps the place it was made at
  package static func fit(_ frame: CGRect, screens: [CGRect]) -> CGRect? {
    guard let main = screens.first, frame.width > 0, frame.height > 0 else { return nil }
    let titleBar = CGRect(
      x: frame.minX, y: frame.maxY - minimumVisible.height, width: frame.width,
      height: minimumVisible.height)
    let home = screens.first { screen in
      let shown = screen.intersection(titleBar)
      return !shown.isNull && shown.width >= min(minimumVisible.width, frame.width)
        && shown.height >= minimumVisible.height
    }
    guard let screen = home else { return centred(frame.size, on: main) }
    return clamp(frame, into: screen)
  }

  /// A window of `size`, shrunk to fit `screen`, centred on it.
  package static func centred(_ size: CGSize, on screen: CGRect) -> CGRect {
    let fitted = CGSize(width: min(size.width, screen.width), height: min(size.height, screen.height))
    return CGRect(
      x: (screen.midX - fitted.width / 2).rounded(), y: (screen.midY - fitted.height / 2).rounded(),
      width: fitted.width, height: fitted.height)
  }

  // MARK: Each window on its monitor (macs-23)

  /// A screen attached now: its display's UUID, its name, and its visible frame.
  package struct Screen: Equatable, Sendable {
    package var display: String?
    package var name: String?
    package var visible: CGRect

    package init(display: String? = nil, name: String? = nil, visible: CGRect) {
      self.display = display
      self.name = name
      self.visible = visible
    }
  }

  /// `frame` relative to `screen`'s origin: what a window's record keeps, so the window
  /// lands on its monitor wherever the arrangement puts that monitor.
  package static func relative(_ frame: CGRect, to screen: CGRect) -> CGRect {
    frame.offsetBy(dx: -screen.minX, dy: -screen.minY)
  }

  /// The screen a window at `frame` is on: the one holding most of it; nil when it is on
  /// none.
  package static func screen(for frame: CGRect, in screens: [Screen]) -> Screen? {
    let shown = screens.map { screen -> (Screen, CGFloat) in
      let overlap = screen.visible.intersection(frame)
      return (screen, overlap.isNull ? 0 : overlap.width * overlap.height)
    }
    guard let best = shown.max(by: { $0.1 < $1.1 }), best.1 > 0 else { return nil }
    return best.0
  }

  /// Where a saved window goes, with `screens` the screens attached now (the main first):
  /// - its display attached: `relative` on that display's visible frame, shrunk to fit it
  ///   and moved onto it (the same monitor moved in the arrangement, or a smaller one)
  /// - its display gone: its size, shrunk to fit, centred on the main screen
  /// - no display saved (a record from before macs-23): `fit` of the global `frame`
  /// - nil with no screens, or nothing saved
  package static func restore(
    display: String?, relative: CGRect?, frame: CGRect?, screens: [Screen]
  ) -> CGRect? {
    guard let main = screens.first else { return nil }
    if let display, let relative, relative.width > 0, relative.height > 0 {
      guard let screen = screens.first(where: { $0.display == display }) else {
        return centred(relative.size, on: main.visible)
      }
      let visible = screen.visible
      return clamp(relative.offsetBy(dx: visible.minX, dy: visible.minY), into: visible)
    }
    guard let frame else { return nil }
    return fit(frame, screens: screens.map(\.visible))
  }

  /// `frame` shrunk to fit `screen`, then moved the least distance onto it.
  package static func clamp(_ frame: CGRect, into screen: CGRect) -> CGRect {
    let width = min(frame.width, screen.width)
    let height = min(frame.height, screen.height)
    let x = min(max(frame.minX, screen.minX), screen.maxX - width)
    let y = min(max(frame.minY, screen.minY), screen.maxY - height)
    return CGRect(x: x, y: y, width: width, height: height)
  }

  /// A saved sidebar width in a window `windowWidth` wide: as saved while it leaves the
  /// detail at least `detailMinimum`, else as wide as that allows, never under `minimum`;
  /// nil when the window has no room for a sidebar of `minimum` beside its detail
  /// (SwiftUI's own width stands then).
  package static func sidebarWidth(
    saved: CGFloat, windowWidth: CGFloat, minimum: CGFloat, detailMinimum: CGFloat
  ) -> CGFloat? {
    let room = windowWidth - detailMinimum
    guard room >= minimum else { return nil }
    return min(max(saved, minimum), room)
  }
}
