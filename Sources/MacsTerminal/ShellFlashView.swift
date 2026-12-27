import AppKit
import SwiftTerm

/// Briefly lights the lines of a command a transcript row led to: a translucent wash of
/// the accent colour that holds a moment, then fades. It takes no clicks and sits in the
/// terminal's view over the text (as `ShellDimView` does), so the terminal's bytes and
/// its copied text are untouched.
@MainActor
package final class ShellFlashView: NSView {
  /// Seconds the wash holds at full strength, then seconds it takes to fade.
  static let hold = 1.0
  static let fade = 1.0
  /// The wash's strongest alpha.
  static let strength: CGFloat = 0.30

  private let terminalView: TerminalView
  private var fadeTask: Task<Void, Never>?

  /// The flashed lines, as buffer lines of the view's emulator (`yDisp` counts from the
  /// same top); nil when no flash shows.
  package private(set) var rows: Range<Int>?
  /// How much of `strength` shows now, 0 to 1.
  package private(set) var intensity = 0.0

  package override var isFlipped: Bool { true }
  package override func hitTest(_ point: NSPoint) -> NSView? { nil }

  init(terminalView: TerminalView) {
    self.terminalView = terminalView
    super.init(frame: terminalView.bounds)
    autoresizingMask = [.width, .height]
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  /// How strong the wash is `seconds` after it began.
  static func intensity(at seconds: Double) -> Double {
    if seconds <= hold { return 1 }
    return max(0, 1 - (seconds - hold) / fade)
  }

  /// Lights `rows` now, and fades them out. Each flash lifts the wash back over the
  /// terminal's other subviews and fits it to the terminal again, a guard only: none of
  /// SwiftTerm's later subviews is known to cover it.
  func flash(rows: Range<Int>) {
    fadeTask?.cancel()
    if let superview, superview.subviews.last !== self {
      superview.addSubview(self, positioned: .above, relativeTo: nil)
    }
    if let superview, frame != superview.bounds { frame = superview.bounds }
    self.rows = rows
    intensity = 1
    needsDisplay = true
    let start = ContinuousClock.now
    fadeTask = Task { @MainActor [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(for: .milliseconds(40))
        guard let self, !Task.isCancelled else { return }
        let seconds = (ContinuousClock.now - start) / .seconds(1)
        if self.advance(toSeconds: seconds) { return }
      }
    }
  }

  /// Sets the wash as it is `seconds` after it began; true once it is gone. The fade task
  /// calls it by the clock, and a test calls it with chosen seconds, so no test waits on
  /// the main actor's turn.
  @discardableResult
  func advance(toSeconds seconds: Double) -> Bool {
    intensity = Self.intensity(at: seconds)
    needsDisplay = true
    guard intensity <= 0 else { return false }
    fadeTask?.cancel()
    rows = nil
    return true
  }

  package override func draw(_ dirtyRect: NSRect) {
    guard let rows, intensity > 0, let emulator = terminalView.reflectedTerminal else { return }
    let dims = terminalView.terminalDimensions
    guard dims.rows > 0, dims.cols > 0 else { return }
    let cellHeight = terminalView.getOptimalFrameSize().height / CGFloat(dims.rows)
    let top = emulator.buffer.yDisp
    NSColor.controlAccentColor.withAlphaComponent(Self.strength * intensity).setFill()
    let first = max(rows.lowerBound, top)
    let last = min(rows.upperBound, top + dims.rows)
    guard first < last else { return }
    for row in first..<last {
      NSRect(x: 0, y: CGFloat(row - top) * cellHeight, width: bounds.width, height: cellHeight)
        .fill()
    }
  }
}
