import AppKit
import ShellMarks
import SwiftTerm

/// The margin down the left of a folder session's shell pane (v1.108.0): beside each row,
/// what the row is (`ShellRowKinds.item`): the `sparkles` symbol (the navbar's agent icon)
/// an agent's command, `$` a person's, `›` a prompt, the `exclamationmark.triangle`
/// symbol error output, the `arrow.turn.down.right` symbol a wrapped continuation (of
/// any kind), all in one dull colour. Plain output has no mark. A hairline separates the
/// margin from the text. Blank beside a blank row and a row with no kind. It's drawn here, beside the terminal's view and outside
/// its text, so copying takes the text alone. It scrolls with the terminal, row for row.
///
/// On the alternate screen (a full-screen program) it draws nothing but keeps its width,
/// so the terminal doesn't jump.
@MainActor
package final class ShellMarginView: NSView {
  private let terminalView: TerminalView
  private let kinds: ShellRowKinds?

  package override var isFlipped: Bool { true }

  /// A symbol as a template image, tinted `color`, sized to the marker font.
  package static func symbolImage(_ name: String, font: NSFont, color: NSColor) -> NSImage? {
    let configuration = NSImage.SymbolConfiguration(pointSize: font.pointSize, weight: .regular)
    guard
      let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
        .withSymbolConfiguration(configuration)
    else { return nil }
    return NSImage(size: symbol.size, flipped: false) { rect in
      symbol.draw(in: rect)
      color.set()
      rect.fill(using: .sourceIn)
      return true
    }
  }

  package init(terminalView: TerminalView, kinds: ShellRowKinds?) {
    self.terminalView = terminalView
    self.kinds = kinds
    let font = Self.markerFont(for: terminalView)
    let width = ("2>" as NSString).size(withAttributes: [.font: font]).width
    columnWidth = ceil(width)
    let glyphWidth = ("$" as NSString).size(withAttributes: [.font: font]).width
    textGap = Self.gap + max(0, columnWidth - glyphWidth) / 2
    super.init(frame: .zero)
    frame = NSRect(
      x: 0, y: 0, width: hairlineX + Self.hairlineLayoutWidth + textGap, height: 0)
  }

  /// The base gap: the pane's edge to the glyph column, and the column to the hairline
  /// (margin background). A mark is centred in its column, so a one-character mark sees
  /// half the column's slack on top of this on both sides; the hairline to the terminal's
  /// text gets that slack too (`textGap`), so the three visible gaps look equal.
  package static let gap: CGFloat = 6
  /// The hairline's width as the margin's width counts it (a retina pixel).
  package static let hairlineLayoutWidth: CGFloat = 0.5
  /// The glyph column's width (that of `2>`); every mark is centred in it.
  package let columnWidth: CGFloat
  /// From the hairline's right edge to the terminal's text: the base gap plus half the
  /// column's slack for a typical one-character mark (`$`), the same as the visible gap
  /// on the glyph's other sides. Computed from the marker font, so it holds at every size.
  package let textGap: CGFloat
  /// Where the hairline sits.
  package var hairlineX: CGFloat { Self.gap * 2 + columnWidth }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  package static func markerFont(for view: TerminalView) -> NSFont {
    let size = view.font.pointSize
    return NSFont.monospacedSystemFont(ofSize: max(8, size * 0.85), weight: .regular)
  }

  package override func draw(_ dirtyRect: NSRect) {
    terminalView.nativeBackgroundColor.setFill()
    bounds.fill()
    guard let kinds, !kinds.onAlternateScreen else { return }
    let scale = window?.backingScaleFactor ?? 2
    let hairline = 1 / scale
    NSColor.separatorColor.setFill()
    NSRect(x: hairlineX, y: 0, width: hairline, height: bounds.height).fill()
    kinds.didResize()
    let dims = terminalView.terminalDimensions
    guard dims.rows > 0, dims.cols > 0 else { return }
    let cellHeight = terminalView.getOptimalFrameSize().height / CGFloat(dims.rows)
    let font = Self.markerFont(for: terminalView)
    for index in 0..<dims.rows {
      guard let item = kinds.item(visibleRow: index) else { continue }
      let color = NSColor.tertiaryLabelColor
      let rowTop = CGFloat(index) * cellHeight
      if case .symbol(let name) = item {
        guard let image = Self.symbolImage(name, font: font, color: color) else { continue }
        let size = image.size
        let rect = NSRect(
          x: Self.gap + (columnWidth - size.width) / 2, y: rowTop + (cellHeight - size.height) / 2,
          width: size.width, height: size.height)
        image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        continue
      }
      guard case .glyph(let text) = item else { continue }
      let glyph = text as NSString
      let attributes: [NSAttributedString.Key: Any] = [
        .font: font, .foregroundColor: color,
      ]
      let size = glyph.size(withAttributes: attributes)
      let point = NSPoint(
        x: Self.gap + (columnWidth - size.width) / 2, y: rowTop + (cellHeight - size.height) / 2)
      glyph.draw(at: point, withAttributes: attributes)
    }
  }
}

package extension TerminalView {
  /// The emulator the view owns. SwiftTerm doesn't expose it (only copies of its state
  /// and an asynchronous OSC observer), and the margin must see a mark at the cursor row
  /// it arrives on, so it's found by reflection. SwiftTerm is pinned to one version;
  /// nil, and no margin, if a later one renames it.
  var reflectedTerminal: Terminal? {
    var mirror: Mirror? = Mirror(reflecting: self)
    while let current = mirror {
      for child in current.children where child.label == "terminal" {
        if let terminal = child.value as? Terminal { return terminal }
      }
      mirror = current.superclassMirror
    }
    return nil
  }
}
