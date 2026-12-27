import AppKit

/// Column 1's list scrolls while a drag nears its top or bottom edge (item 134109), as the
/// Finder's list view does. AppKit's own scroll falls short: it runs only for a drag the
/// list may take, and only in the last few points, which sit under the headings at the top.
///
/// - **The bands:** two rows (48 pt) deep at each edge of the list's unobscured part, so the
///   top band starts at the headings' bottom edge, not under them.
/// - **The speed** rises with closeness squared, from 0 at a band's inner edge to `maxSpeed`
///   at the edge and past it; up is negative.
/// - **Who drives it:** `ListOutlineView` on each drag update, and `ListHeaderView` at full
///   speed up while a drag is over the headings; both share the outline's clock.
enum ListDragScroll {
  /// How deep each band is: two rows.
  static let band: CGFloat = 48
  /// Points per second at the edge.
  static let maxSpeed: CGFloat = 1200
  /// The longest time one step covers, so a stalled update never jumps.
  static let maxElapsed: TimeInterval = 0.1

  /// The scroll speed for a pointer at `pointerY`, in points per second: negative for up,
  /// 0 outside the bands. `visible` is the unobscured part of the list, in its flipped
  /// coordinates (`unobscured`); a list too short for two bands splits it in half.
  static func speed(pointerY: CGFloat, visible: NSRect, band: CGFloat = ListDragScroll.band) -> CGFloat {
    let depth = min(band, visible.height / 2)
    guard depth > 0 else { return 0 }
    func closeness(_ distance: CGFloat) -> CGFloat {
      let near = (depth - max(0, distance)) / depth
      return near * near
    }
    let fromTop = pointerY - visible.minY
    if fromTop < depth { return -maxSpeed * closeness(fromTop) }
    let fromBottom = visible.maxY - pointerY
    if fromBottom < depth { return maxSpeed * closeness(fromBottom) }
    return 0
  }

  /// How far to move for `speed` over `elapsed` seconds, `elapsed` capped at `maxElapsed`.
  static func step(speed: CGFloat, elapsed: TimeInterval) -> CGFloat {
    speed * CGFloat(min(max(0, elapsed), maxElapsed))
  }

  /// The clip view's `bounds` less its `insets`: the part of the list no heading covers.
  static func unobscured(bounds: NSRect, insets: NSEdgeInsets) -> NSRect {
    NSRect(
      x: bounds.minX + insets.left, y: bounds.minY + insets.top,
      width: max(0, bounds.width - insets.left - insets.right),
      height: max(0, bounds.height - insets.top - insets.bottom))
  }
}
