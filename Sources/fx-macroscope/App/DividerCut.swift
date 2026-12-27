import AppKit

/// Stops the split view's dividers at the banners' bottom edge (item 092924), or the title bar
/// band's (item 160821), so no divider runs up through a banner or the title bar: the one
/// between column 1 and the detail, and Favourites', under the band since it runs the
/// window's whole width (044406).
///
/// - **Why:** linked against SDK 27 (macs-9), AppKit draws each divider as a view of its own,
///   `NSSplitDividerView`, and keeps it above the split view's other subviews, the banners
///   included: it orders them again on every layout. So nothing in the banners can cover it.
/// - **The fix:** a mask on each divider's layer hides the part the banners lie over. It is
///   set again after every layout of the split view (`BannerSplitView`), since AppKit makes
///   its divider views as it lays out, and when the banners move (`placeBanners`). The band
///   and the banners lie one under the other, so the part hidden is the box around both.
/// - **What didn't help:** overriding `drawDivider(in:)` brings back the older, drawn dividers,
///   under the subviews; but it moves the columns a point and changes Favourites' edge.
/// - **AppKit's own views,** found by class name: where they aren't (another macOS), nothing
///   changes. A mask AppKit set itself is left alone.
@MainActor
enum DividerCut {
  /// The name of the masks set here, so only they are replaced or taken off.
  static let maskName = "DividerCut"

  /// Hides each of `splitView`'s dividers where `covers` lie over it (the box around them
  /// all); with none, takes the masks off.
  static func cut(_ splitView: NSSplitView, under covers: [NSView]) {
    for divider in splitView.subviews where isDivider(divider) {
      guard let layer = divider.layer else { continue }
      let covered = covers.map { divider.convert($0.bounds, from: $0).intersection(divider.bounds) }
        .filter { !$0.isEmpty }
        .reduce(NSRect.null) { $0.union($1) }
      apply(covered.isNull ? .zero : covered, to: layer, bounds: divider.bounds)
    }
  }

  /// Whether `view` is one of AppKit's divider views.
  static func isDivider(_ view: NSView) -> Bool {
    String(describing: type(of: view)) == "NSSplitDividerView"
  }

  /// Masks `layer` to all but `covered`; an empty `covered` takes the mask off.
  static func apply(_ covered: NSRect, to layer: CALayer, bounds: NSRect) {
    let ours = layer.mask.map { $0.name == maskName } ?? true
    guard ours else { return }
    guard let path = maskPath(bounds: bounds, covered: covered) else {
      if layer.mask != nil { layer.mask = nil }
      return
    }
    if let shape = layer.mask as? CAShapeLayer, shape.path == path { return }
    let shape = CAShapeLayer()
    shape.name = maskName
    shape.path = path
    shape.fillRule = .evenOdd
    layer.mask = shape
  }

  /// The visible part: far past `bounds` on every side (a divider that grows stays seen),
  /// less `covered`, by the even-odd rule. Nil when nothing is covered.
  static func maskPath(bounds: NSRect, covered: NSRect) -> CGPath? {
    guard !covered.isEmpty else { return nil }
    let path = CGMutablePath()
    path.addRect(bounds.insetBy(dx: -10_000, dy: -10_000))
    path.addRect(covered)
    return path
  }
}

/// The window's split view: AppKit's, telling the controller after each layout, when AppKit
/// may have made or moved its divider views (`DividerCut`). It lays out as the controller's
/// own split view does: vertical, with thin dividers.
///
/// A double-click on a divider goes to `onDividerDoubleClick` with the divider's index
/// (item 044341): when it takes it (true), AppKit's own double-click (collapsing a column)
/// doesn't run.
@MainActor
final class BannerSplitView: NSSplitView {
  var onLayout: (@MainActor () -> Void)?
  var onDividerDoubleClick: (@MainActor (Int) -> Bool)?

  override init(frame: NSRect) {
    super.init(frame: frame)
    isVertical = true
    dividerStyle = .thin
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  override func layout() {
    super.layout()
    onLayout?()
  }

  override func mouseDown(with event: NSEvent) {
    if event.clickCount == 2, let onDividerDoubleClick,
      let index = divider(at: convert(event.locationInWindow, from: nil)),
      onDividerDoubleClick(index)
    {
      return
    }
    super.mouseDown(with: event)
  }

  /// The divider whose grab zone holds `point` (in this view): its line, `PanelDivider.grab`
  /// either side, between two columns shown.
  func divider(at point: NSPoint) -> Int? {
    let shown = arrangedSubviews
    for index in shown.indices.dropLast() {
      let left = shown[index].frame.maxX
      let right = shown[index + 1].frame.minX
      if point.x >= left - PanelDivider.grab, point.x <= right + PanelDivider.grab {
        return index
      }
    }
    return nil
  }
}
