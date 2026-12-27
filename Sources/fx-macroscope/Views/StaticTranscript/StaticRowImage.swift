import AppKit

/// A static row's drawing kept as its layer's contents: rendered once into a bitmap the
/// view's own size, scale and appearance, and left alone after that (the human's scroll sample,
/// 21 Nov: rows drew again as they scrolled in, each draw recorded and then rasterised).
///
/// - **How a row uses it:** `wantsUpdateLayer` returns `StaticRowImage.fits(self)`;
///   `updateLayer()` calls `update(self) { draw }`; `viewDidMoveToWindow()` calls
///   `park(self)` when the window is nil and `unpark()` when there is one (AppKit may not
///   ask a re-attached layer to update, and a parked image of a row on screen could be
///   evicted); anything that changes what the row draws at the
///   same size calls `invalidate()` and sets `needsDisplay`. `draw(_:)` stays, for a view too
///   big for one bitmap (`fits`), which AppKit draws as before.
/// - **What renders again:** a new size, backing scale, appearance or colour space, or an
///   `invalidate()`. Anything else AppKit marks (a scroll exposing it, a move, a re-attach,
///   an appearance notification that changes nothing) costs a comparison.
/// - **Memory:** a row out of its window (the controller's `mount` detached it, or its pane
///   left the window) keeps its bitmap, parked, so scrolling back shows it without a render;
///   the parked bitmaps of all rows together are held to `parkedBudget`, the longest parked
///   dropped first (they render once when they come back). A row too big for a bitmap draws
///   through AppKit's own backing store, which none of this counts.
@MainActor
final class StaticRowImage {
  private struct Key: Equatable {
    var size: CGSize
    var scale: CGFloat
    var appearance: NSAppearance.Name
    var colorSpace: CGColorSpace?
  }

  private var key: Key?
  private weak var view: NSView?
  private var bytes = 0
  /// How many times it rendered: for tests (a row renders once, whatever the scrolling).
  private(set) var renders = 0

  /// The largest bitmap side, in pixels, a row renders into; a bigger row draws as before.
  /// Well inside Core Animation's texture limit on every Mac it runs on.
  static let maxPixels: CGFloat = 8192

  /// The most the parked bitmaps of all rows may hold, in bytes.
  static var parkedBudget = 96 << 20
  /// The parked images, longest parked first, and their bytes.
  private static var parked: [StaticRowImage] = []
  private static var parkedBytes = 0
  /// Parked bytes now: for tests.
  static var parkedTotal: Int { parkedBytes }

  /// Whether the view is small enough to render into one bitmap.
  static func fits(_ view: NSView) -> Bool {
    let scale = view.window?.backingScaleFactor ?? 2
    return view.bounds.height * scale <= maxPixels && view.bounds.width * scale <= maxPixels
  }

  /// What it shows is stale: the next `update` renders again.
  func invalidate() { key = nil }

  /// The view's layer shows its drawing: rendered now if anything it depends on changed,
  /// else left as it is. `draw` draws in the view's own coordinates (flipped, if the view
  /// is), as `draw(_:)` would, with the view's appearance current.
  func update(_ view: NSView, draw: () -> Void) {
    // Out of a window it shows nothing, so it keeps what it has: its key would change (no
    // window, no colour space) and cost a render now and another when it is back.
    guard let layer = view.layer, let window = view.window else { return }
    unpark()
    let size = view.bounds.size
    let scale = window.backingScaleFactor
    let colorSpace = window.colorSpace?.cgColorSpace
    let key = Key(
      size: size, scale: scale, appearance: view.effectiveAppearance.name, colorSpace: colorSpace)
    // A layer that lost its contents (AppKit cleared it) renders again too.
    let pixelWidth = Int(ceil(size.width * scale))
    let pixelHeight = Int(ceil(size.height * scale))
    guard key != self.key || (layer.contents == nil && pixelWidth > 0 && pixelHeight > 0)
    else { return }
    self.key = key
    self.view = view
    guard pixelWidth > 0, pixelHeight > 0 else {
      layer.contents = nil
      bytes = 0
      return
    }
    renders += 1
    StaticRowDraws.record(view)
    guard let space = colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB),
      let context = CGContext(
        data: nil, width: pixelWidth, height: pixelHeight, bitsPerComponent: 8, bytesPerRow: 0,
        space: space,
        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
          | CGBitmapInfo.byteOrder32Little.rawValue)
    else {
      layer.contents = nil
      bytes = 0
      return
    }
    // A transparent layer's text is never font-smoothed; AppKit's own backing does the same.
    context.setShouldSmoothFonts(false)
    context.scaleBy(x: scale, y: scale)
    let flipped = view.isFlipped
    if flipped {
      context.translateBy(x: 0, y: size.height)
      context.scaleBy(x: 1, y: -1)
    }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: flipped)
    view.effectiveAppearance.performAsCurrentDrawingAppearance { draw() }
    NSGraphicsContext.restoreGraphicsState()
    layer.contentsScale = scale
    layer.contents = context.makeImage()
    bytes = context.bytesPerRow * pixelHeight
  }

  /// Out of its window: the bitmap is kept, parked, until the parked budget needs its bytes.
  func park(_ view: NSView) {
    guard key != nil, !Self.parked.contains(where: { $0 === self }) else { return }
    self.view = view
    // Rows freed since they parked (a rebuild, a pane closed) hold nothing any more.
    Self.parked.removeAll { image in
      guard image.view == nil else { return false }
      Self.parkedBytes -= image.bytes
      return true
    }
    Self.parked.append(self)
    Self.parkedBytes += bytes
    while Self.parkedBytes > Self.parkedBudget, !Self.parked.isEmpty {
      Self.parked.removeFirst().evict()
    }
  }

  /// Back in a window: no longer counted against the parked budget.
  func unpark() {
    guard let index = Self.parked.firstIndex(where: { $0 === self }) else { return }
    Self.parked.remove(at: index)
    Self.parkedBytes -= bytes
  }

  /// Dropped from the parked budget: the bitmap goes, and the next `update` renders again
  /// (marked for display, so a row that is back renders when it is next shown).
  private func evict() {
    Self.parkedBytes -= bytes
    key = nil
    bytes = 0
    view?.layer?.contents = nil
    view?.needsDisplay = true
  }
}

/// Counts of row renders, by view, for tests (the draw-once outside tests): each render
/// counts for the view that drew and for every view above it, so a container row (an
/// answer row, whose blocks draw) counts its children's draws. The keys are weak, so a view
/// freed and a new one at its address never share a count (032258). Release builds keep no
/// counts.
@MainActor
enum StaticRowDraws {
  #if DEBUG
    private static let counts = NSMapTable<NSView, NSNumber>.weakToStrongObjects()
  #endif

  /// Called on every real render or draw of a row's view.
  static func record(_ view: NSView) {
    #if DEBUG
      var next: NSView? = view
      while let current = next {
        counts.setObject(NSNumber(value: count(of: current) + 1), forKey: current)
        next = current.superview
      }
    #endif
  }

  /// Renders of the view and the views inside it since `reset()`.
  static func count(of view: NSView) -> Int {
    #if DEBUG
      return counts.object(forKey: view)?.intValue ?? 0
    #else
      return 0
    #endif
  }

  static func reset() {
    #if DEBUG
      counts.removeAllObjects()
    #endif
  }
}
