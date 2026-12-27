import AppKit
import SwiftUI

/// Every divider that resizes panels or columns, in every window (item 085332), the way the
/// Finder, Mail and Xcode draw theirs: a thin line you see, and a grab zone a few points
/// either side of it, wider than the line, with the resize pointer anywhere in it.
/// - AppKit's split views (`MainSplitViewController`, `SuitePaneSplit`) widen each
///   divider's effective rect by `grabRect`
/// - SwiftUI's (`FileSessionSplit`, the item's row) draw
///   `PanelDividerGrab` in a gap `width` wide, so nothing else lies under its grab zone: a
///   text view or terminal beside it would put its own pointer there (item 043519)
/// - The detail column starts `grab` right of the list's divider, for the same reason
///   (`DetailView`)
enum PanelDivider {
  /// The visible line's thickness.
  static let line: CGFloat = 1
  /// How far either side of the line a drag still takes the divider.
  static let grab: CGFloat = 4
  /// The gap a SwiftUI divider takes in its layout: its line and its grab zone, with
  /// nothing else under them.
  static let width: CGFloat = line + 2 * grab

  /// Where a drag takes the divider drawn at `drawn`: AppKit's `proposed`, grown to `grab`
  /// either side of the line, across a vertical split's divider (left and right) or along
  /// a horizontal one's (above and below). A divider drawn with no area (hidden) keeps
  /// `proposed`.
  static func grabRect(_ proposed: NSRect, drawn: NSRect, vertical: Bool) -> NSRect {
    guard !drawn.isEmpty else { return proposed }
    let grown = vertical ? drawn.insetBy(dx: -grab, dy: 0) : drawn.insetBy(dx: 0, dy: -grab)
    return proposed.union(grown)
  }

  /// How far a SwiftUI divider laid out `width` wide reaches over each neighbour, so its
  /// grab zone is `grab` either side of its line; nothing when it is wide enough.
  static func overhang(width: CGFloat) -> CGFloat {
    max(0, line / 2 + grab - width / 2)
  }
}

/// A divider between two SwiftUI panels, `width` wide in their layout (item 085332): a
/// `PanelDivider.line` separator line down its middle, and a grab zone `PanelDivider.grab`
/// either side of the line, reaching over the neighbours where `width` is narrower. Raise
/// it over its neighbours (`zIndex`); its caller adds help and a label.
///
/// The zone is AppKit's (`DividerGrabView`, item 043519): it takes the first click, sets
/// the resize pointer, and tells `onDrag` how far the pointer has gone from where the press
/// began (right is positive), then `onEnd` once. A SwiftUI drag gesture there took nothing.
/// With no `onDrag` the divider is only a line: no pointer, no drag. A double-click calls
/// `onDoubleClick` (item 044341), when it is set, and starts no drag.
struct PanelDividerGrab: View {
  let width: CGFloat
  /// Fills the layout's gap with the columns' background, for a gap over something else
  /// (the deck of terminals behind the side columns).
  var fillsGap = false
  /// A line across, between a part above and one below (050702): `width` is its height, and a
  /// drag is reported down-positive.
  var horizontal = false
  var onDrag: (@MainActor (CGFloat) -> Void)?
  var onEnd: @MainActor () -> Void = {}
  var onDoubleClick: (@MainActor () -> Void)?

  var body: some View {
    let overhang = PanelDivider.overhang(width: width)
    // Drawn, not a `Divider`: outside an HStack a `Divider` lies flat.
    ZStack {
      Color.clear
      if fillsGap {
        ColumnsBackground.swiftUI.frame(width: horizontal ? nil : width, height: horizontal ? width : nil)
      }
      Rectangle()
        .fill(Color(nsColor: .separatorColor))
        .frame(width: horizontal ? nil : PanelDivider.line, height: horizontal ? PanelDivider.line : nil)
      if let onDrag {
        DividerGrab(
          horizontal: horizontal, onDrag: onDrag, onEnd: onEnd, onDoubleClick: onDoubleClick)
      }
    }
    .frame(width: horizontal ? nil : width + 2 * overhang, height: horizontal ? width + 2 * overhang : nil)
    .frame(maxWidth: horizontal ? .infinity : nil, maxHeight: horizontal ? nil : .infinity)
    .offset(x: horizontal ? 0 : -overhang, y: horizontal ? -overhang : 0)
  }
}

/// `PanelDividerGrab`'s zone, AppKit's view in SwiftUI.
private struct DividerGrab: NSViewRepresentable {
  let horizontal: Bool
  let onDrag: @MainActor (CGFloat) -> Void
  let onEnd: @MainActor () -> Void
  let onDoubleClick: (@MainActor () -> Void)?

  func makeNSView(context: Context) -> DividerGrabView { DividerGrabView() }

  func updateNSView(_ view: DividerGrabView, context: Context) {
    view.horizontal = horizontal
    view.onDrag = onDrag
    view.onEnd = onEnd
    view.onDoubleClick = onDoubleClick
  }
}

/// A divider's grab zone (item 043519): the hit wherever it lies, so the click is its own
/// and never moves the window; the resize pointer over all of it; a drag reported as the
/// distance from the press, in window points, so it holds however the layout moves the
/// zone meanwhile. A double-click goes to `onDoubleClick` instead, when it is set (item
/// 044341): no drag starts from it. With none set (`FileSessionSplit`), it is a press as
/// any other.
@MainActor
final class DividerGrabView: NSView {
  var onDrag: @MainActor (CGFloat) -> Void = { _ in }
  var onEnd: @MainActor () -> Void = {}
  var onDoubleClick: (@MainActor () -> Void)?
  /// A line across (a drag is vertical, down-positive).
  var horizontal = false {
    didSet { window?.invalidateCursorRects(for: self) }
  }
  private var pressedAt: CGFloat?
  private var area: NSTrackingArea?

  override init(frame: NSRect) {
    super.init(frame: frame)
    setAccessibilityElement(true)
    setAccessibilityRole(.splitter)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  override var mouseDownCanMoveWindow: Bool { false }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  override func resetCursorRects() {
    addCursorRect(bounds, cursor: horizontal ? .resizeUpDown : .resizeLeftRight)
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let area { removeTrackingArea(area) }
    let area = NSTrackingArea(
      rect: .zero, options: [.cursorUpdate, .activeAlways, .inVisibleRect], owner: self,
      userInfo: nil)
    addTrackingArea(area)
    self.area = area
  }

  override func cursorUpdate(with event: NSEvent) {
    (horizontal ? NSCursor.resizeUpDown : NSCursor.resizeLeftRight).set()
  }

  override func mouseDown(with event: NSEvent) {
    if event.clickCount == 2, let onDoubleClick {
      pressedAt = nil
      onDoubleClick()
      return
    }
    pressedAt = along(event)
  }

  /// The pointer's place along the drag, growing with the drag: x, or down the window.
  private func along(_ event: NSEvent) -> CGFloat {
    horizontal ? -event.locationInWindow.y : event.locationInWindow.x
  }

  override func mouseDragged(with event: NSEvent) {
    guard let pressedAt else { return }
    onDrag(along(event) - pressedAt)
  }

  override func mouseUp(with event: NSEvent) {
    guard pressedAt != nil else { return }
    pressedAt = nil
    onEnd()
  }
}
