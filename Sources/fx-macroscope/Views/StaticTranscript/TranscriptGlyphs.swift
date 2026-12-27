import AppKit

/// The transcript's drawn icons and marks, copied from the locked mockup's paths
/// (`fx-agents-arch/docs/designs/mockups/2026-12-22-113518-transcript-mockup.svg`, its `defs`),
/// item 020349: the same pictures in the cells, the panel and the approval card, never an SF
/// Symbol that only looks like them.
///
/// - **Each glyph draws in a 14 × 14 box** (the mockup's unit), scaled to the rect it is given,
///   in a flipped context (y down, as the mockup and the rows are).
/// - **Icons** are outlines in the colour they are given (stroke 1.3, round caps and joins).
/// - **Marks** have their own colours; those the palette has (`yellow`, `tagInk`) come from it,
///   the rest appear only here.
enum TranscriptGlyph: Equatable {
  // Icons (`svg:25-55`).
  case terminal
  case pencil
  case info
  case doc
  case photo
  case commit
  case mail
  // Marks (`svg:63-105`).
  case markOK
  case markFailed
  case markWaiting
  case markDenied
  /// The running mark at one of its eight steps (0 to 7), an eighth of a turn each.
  case spinner(step: Int)
  case badgeUnsandboxed

  /// The icon for a tool, by its normalized name (`ToolFormat.normalized`): the terminal for
  /// `run-shell`, every script tool and any tool the mockup doesn't draw.
  static func icon(forTool name: String) -> TranscriptGlyph {
    switch name {
    case "edit-file", "write-file", "file-edit": .pencil
    case "read-file", "file-view", "fetch-url": .doc
    case "read-binary", "chrome-screenshot": .photo
    case _ where name.hasPrefix("git-"): .commit
    case _ where name.hasPrefix("mail-"): .mail
    default: .terminal
    }
  }

  /// The glyph's own colours (only here: the palette doesn't have them).
  enum Ink {
    static let green = NSColor(srgbRed: 0x30 / 255, green: 0xD1 / 255, blue: 0x58 / 255, alpha: 1)
    static let red = NSColor(srgbRed: 0xC0 / 255, green: 0x00, blue: 0x18 / 255, alpha: 1)
    static let white = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
    static let grey = NSColor(srgbRed: 0xC8 / 255, green: 0xC8 / 255, blue: 0xC8 / 255, alpha: 1)
    static let dark = NSColor(srgbRed: 0x1E / 255, green: 0x1E / 255, blue: 0x1E / 255, alpha: 1)
  }

  /// The mockup's unit box.
  static let side: CGFloat = 14

  /// Draws it in `rect` of the current (flipped) context; `color` is an icon's ink, which the
  /// marks ignore.
  @MainActor func draw(in rect: CGRect, color: NSColor = StaticTranscriptStyle.tagInk) {
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    let transform = NSAffineTransform()
    transform.translateX(by: rect.minX, yBy: rect.minY)
    transform.scaleX(by: rect.width / Self.side, yBy: rect.height / Self.side)
    transform.concat()
    switch self {
    case .terminal:
      Self.icon(color) {
        [
          NSBezierPath(roundedRect: CGRect(x: 0.75, y: 1.75, width: 12.5, height: 10.5), xRadius: 2, yRadius: 2),
          Self.line([(3.5, 5), (5.8, 7), (3.5, 9)]),
          Self.line([(7.2, 9.4), (10.4, 9.4)]),
        ]
      }
    case .pencil:
      Self.icon(color) {
        [
          Self.line([(2, 12), (2.6, 9.4), (9.6, 2.4), (11.6, 4.4), (4.6, 11.4)], closed: true),
          Self.line([(8.4, 3.6), (10.4, 5.6)]),
        ]
      }
    case .info:
      Self.icon(color) {
        [
          Self.circle(7, 7, 6),
          Self.line([(7, 6.4), (7, 10.2)]),
          Self.circle(7, 4.1, 0.5),
        ]
      }
    case .doc:
      Self.icon(color) {
        [
          Self.line([(3, 1), (8.5, 1), (11.5, 4), (11.5, 13), (3, 13)], closed: true),
          Self.line([(8.5, 1), (8.5, 4), (11.5, 4)]),
        ]
      }
    case .photo:
      Self.icon(color) {
        [
          NSBezierPath(roundedRect: CGRect(x: 0.75, y: 1.75, width: 12.5, height: 10.5), xRadius: 2, yRadius: 2),
          Self.line([(2.5, 10.5), (5.5, 7), (8, 9.5), (9.5, 8), (11.5, 10.5)]),
          Self.circle(9.8, 4.8, 1),
        ]
      }
    case .commit:
      Self.icon(color) {
        [
          Self.circle(7, 7, 2.6),
          Self.line([(0.5, 7), (4.4, 7)]),
          Self.line([(9.6, 7), (13.5, 7)]),
        ]
      }
    case .mail:
      Self.icon(color) {
        [
          NSBezierPath(roundedRect: CGRect(x: 0.75, y: 2.75, width: 12.5, height: 8.5), xRadius: 1.5, yRadius: 1.5),
          Self.line([(1.5, 3.5), (7, 8), (12.5, 3.5)]),
        ]
      }
    case .markOK:
      Ink.green.setFill()
      Self.circle(7, 7, 7).fill()
      Self.stroke(Self.line([(3.9, 7.3), (6, 9.4), (10.1, 4.9)]), StaticTranscriptStyle.tagInk, 1.7)
    case .markFailed:
      let disc = Self.circle(7, 7, 6.4)
      Ink.red.setFill()
      disc.fill()
      Self.stroke(disc, Ink.white, 1.2, round: false)
      Self.stroke(Self.line([(4.7, 4.7), (9.3, 9.3)]), Ink.white, 1.6)
      Self.stroke(Self.line([(9.3, 4.7), (4.7, 9.3)]), Ink.white, 1.6)
    case .markWaiting:
      StaticTranscriptStyle.yellow.setFill()
      Self.circle(7, 7, 7).fill()
      let font = NSFont.systemFont(ofSize: 11, weight: .bold)
      let mark = NSAttributedString(
        string: "?", attributes: [.font: font, .foregroundColor: StaticTranscriptStyle.tagInk])
      let width = mark.size().width
      // Centred on x 7, its baseline at y 11 (`svg:94`).
      mark.draw(at: CGPoint(x: 7 - width / 2, y: 11 - font.ascender))
    case .markDenied:
      Self.stroke(Self.circle(7, 7, 6.2), Ink.grey, 1.6)
      Self.stroke(Self.line([(2.8, 2.8), (11.2, 11.2)]), Ink.grey, 1.6)
    case .spinner(let step):
      Self.drawSpinner(step: step)
    case .badgeUnsandboxed:
      let scale = NSAffineTransform()
      scale.scale(by: 0.9)
      scale.concat()
      let triangle = Self.line([(5, 0.8), (9.6, 9), (0.4, 9)], closed: true)
      // The dark backing, then the yellow triangle and its "!" (`svg:63-67`, `102-105`).
      triangle.lineJoinStyle = .round
      StaticTranscriptStyle.tagInk.setFill()
      triangle.fill()
      Self.stroke(triangle, StaticTranscriptStyle.tagInk, 3, round: false, roundJoin: true)
      StaticTranscriptStyle.yellow.setFill()
      triangle.fill()
      Self.stroke(triangle, StaticTranscriptStyle.yellow, 0.8, round: false, roundJoin: true)
      Self.stroke(Self.line([(5, 3.6), (5, 6)]), Ink.dark, 1.2)
      Ink.dark.setFill()
      Self.circle(5, 7.6, 0.6).fill()
    }
  }

  /// The spinner's spokes (`svg:77-86`), turned by `step` eighths; the first spoke is the
  /// brightest and the opacity falls anticlockwise behind it.
  private static func drawSpinner(step: Int) {
    let opacities: [CGFloat] = [1, 0.85, 0.7, 0.6, 0.5, 0.4, 0.3, 0.25]
    let turn = NSAffineTransform()
    turn.translateX(by: 7, yBy: 7)
    // Flipped: a positive angle turns clockwise on screen.
    turn.rotate(byDegrees: CGFloat(((step % 8) + 8) % 8) * 45)
    turn.translateX(by: -7, yBy: -7)
    turn.concat()
    for (index, opacity) in opacities.enumerated() {
      // Spoke `index` sits `index` eighths anticlockwise of twelve o'clock.
      let angle = -CGFloat(index) * .pi / 4
      let dx = sin(angle)
      let dy = -cos(angle)
      let inner = (7 + 3.2 * dx, 7 + 3.2 * dy)
      let outer = (7 + 6.2 * dx, 7 + 6.2 * dy)
      stroke(line([inner, outer]), Ink.grey.withAlphaComponent(opacity), 1.6)
    }
  }

  // MARK: Path helpers, in the mockup's numbers

  private static func line(_ points: [(CGFloat, CGFloat)], closed: Bool = false) -> NSBezierPath {
    let path = NSBezierPath()
    for (index, point) in points.enumerated() {
      let p = CGPoint(x: point.0, y: point.1)
      if index == 0 { path.move(to: p) } else { path.line(to: p) }
    }
    if closed { path.close() }
    return path
  }

  private static func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> NSBezierPath {
    NSBezierPath(ovalIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
  }

  private static func stroke(
    _ path: NSBezierPath, _ color: NSColor, _ width: CGFloat, round: Bool = true,
    roundJoin: Bool = true
  ) {
    path.lineWidth = width
    if round { path.lineCapStyle = .round }
    if roundJoin { path.lineJoinStyle = .round }
    color.setStroke()
    path.stroke()
  }

  /// An icon's paths, stroked 1.3 in `color` with round caps and joins, no fill (`svg:11`).
  private static func icon(_ color: NSColor, _ paths: () -> [NSBezierPath]) {
    for path in paths() { stroke(path, color, 1.3) }
  }
}
