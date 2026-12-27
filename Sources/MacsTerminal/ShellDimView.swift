import AppKit
import ShellMarks
import SwiftTerm

/// Dims the rows of a filtered command the model wasn't sent, over the
/// terminal's text: a translucent wash of the terminal's own background on each such
/// row (`ShellRowKinds.isDimmed`). It takes no clicks, and sits in the terminal's view
/// so it scrolls and resizes with it; it's outside the text, so copying is unaffected.
@MainActor
package final class ShellDimView: NSView {
  /// How much of the background covers a dimmed row.
  static let strength: CGFloat = 0.6

  private let terminalView: TerminalView
  private let kinds: ShellRowKinds
  /// The screen rows the last drawing washed, for tests: what shows until the next draw
  /// (nil before the first).
  package private(set) var washedRows: [Int]?

  package override var isFlipped: Bool { true }
  package override func hitTest(_ point: NSPoint) -> NSView? { nil }

  init(terminalView: TerminalView, kinds: ShellRowKinds) {
    self.terminalView = terminalView
    self.kinds = kinds
    super.init(frame: terminalView.bounds)
    autoresizingMask = [.width, .height]
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  package override func draw(_ dirtyRect: NSRect) {
    washedRows = []
    guard !kinds.onAlternateScreen else { return }
    let dims = terminalView.terminalDimensions
    guard dims.rows > 0, dims.cols > 0 else { return }
    let cellHeight = terminalView.getOptimalFrameSize().height / CGFloat(dims.rows)
    terminalView.nativeBackgroundColor.withAlphaComponent(Self.strength).setFill()
    let rows = (0..<dims.rows).filter { kinds.isDimmed(visibleRow: $0) }
    for index in rows {
      NSRect(x: 0, y: CGFloat(index) * cellHeight, width: bounds.width, height: cellHeight)
        .fill()
    }
    washedRows = rows
  }
}
