import AppKit
import MacsTestSupport
import SwiftUI

/// A colour as a window draws it and `cacheDisplay` reads it back, in sRGB: the reference
/// for a test that samples a drawn view's pixels. The colour's own sRGB value is no
/// reference, since the cached bitmap's colours go through the window's colour space: the
/// standard blue, 0, 0.478, 1, reads back as about 0.25, 0.56, 0.97, in light and dark.
@MainActor
enum DrawnColour {
  /// `colour` filling a small window that wears `appearance`, sampled at its middle.
  static func of(_ colour: NSColor, in appearance: NSAppearance.Name) async throws -> NSColor? {
    let size = NSSize(width: 40, height: 40)
    let window = QuietWindow(
      contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered,
      defer: false)
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: appearance)
    let host = NSHostingView(
      rootView: Rectangle().fill(Color(nsColor: colour)).frame(width: size.width, height: size.height))
    window.contentView = host
    window.orderFront(nil)
    try await Task.sleep(for: .milliseconds(100))
    host.layoutSubtreeIfNeeded()
    guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
    host.cacheDisplay(in: host.bounds, to: rep)
    window.close()
    return rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 2)?.usingColorSpace(.sRGB)
  }
}
