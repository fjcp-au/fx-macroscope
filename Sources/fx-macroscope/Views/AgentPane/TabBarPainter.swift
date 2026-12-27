import AppKit

/// Draws a tab bar's track and what lies on it, from its `TabBarGeometry` (the Finder tabs
/// design, step 3): the track, a hovered tab's fill, the hairlines, and the front lozenge
/// with its shadow, all inside the track. The bar's opaque fill and the tabs' names and
/// buttons are its owner's. The colours are semantic, so they follow the appearance
/// current while drawing.
@MainActor
enum TabBarPainter {
  static func paint(_ geometry: TabBarGeometry) {
    let track = geometry.track
    guard track.width > 0, track.height > 0 else { return }
    let look = TabBarLook.self
    let trackShape = capsule(track)
    NSColor.labelColor.withAlphaComponent(look.trackOpacity).setFill()
    trackShape.fill()
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    // Nothing past the track: the tabs beyond its end are cut there.
    trackShape.addClip()
    if let hover = geometry.hoverFill {
      NSColor.labelColor.withAlphaComponent(look.hoverOpacity).setFill()
      capsule(hover).fill()
    }
    NSColor.separatorColor.setFill()
    // `.sourceOver`: a plain `fill()` copies, wiping the track under a see-through colour.
    for line in geometry.hairlines { line.fill(using: .sourceOver) }
    if let front = geometry.frontLozenge { paintFront(front) }
  }

  /// The front lozenge: its shadow outside it only, so the see-through fill isn't darkened
  /// by the shadow beneath it.
  private static func paintFront(_ front: CGRect) {
    let look = TabBarLook.self
    let shape = capsule(front)
    NSGraphicsContext.saveGraphicsState()
    let reach = look.shadowBlur * 2 + look.shadowOffset
    let outside = NSBezierPath(rect: front.insetBy(dx: -reach, dy: -reach))
    outside.append(shape)
    outside.windingRule = .evenOdd
    outside.addClip()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(look.shadowOpacity)
    shadow.shadowBlurRadius = look.shadowBlur
    // A shadow's offset ignores a flipped view: a negative height is always down.
    shadow.shadowOffset = NSSize(width: 0, height: -look.shadowOffset)
    shadow.set()
    NSColor.black.setFill()
    shape.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSColor.labelColor.withAlphaComponent(look.frontOpacity).setFill()
    shape.fill()
  }

  /// `rect` as a capsule (`TabBarLook.capsuleRadius`).
  static func capsule(_ rect: CGRect) -> NSBezierPath {
    let radius = TabBarLook.capsuleRadius(rect)
    return NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
  }
}
