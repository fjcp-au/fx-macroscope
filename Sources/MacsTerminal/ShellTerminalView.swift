import AppKit
import MacsModel
import os
import ShellMarks
import ShellMarksSwiftTerm
import SwiftTerm

/// One view of a folder session's shell (v1.105.0): a SwiftTerm view in a letterbox, fed
/// the shell's bytes by its `ShellTerminal`, which it registers with while shown. Its
/// keys go to the shell while a command runs; its size sizes the terminal while it's
/// the Mac's view in control, and otherwise it draws the terminal at the size another
/// watcher (or the Mac's other window) chose, with Take Control.
///
/// What its emulator says back of itself (the answer to a status query) goes nowhere
/// (`MirrorTerminalView`): several views may show one shell, and the shell isn't
/// waiting on a front end's answer.
@MainActor
package final class ShellTerminalView {
  package let terminalView: TerminalView
  package let letterbox: TerminalLetterbox
  private let shell: ShellTerminal
  private var clipboardGuard: ClipboardReadGuard?
  /// The pointing hand over a link (see `TerminalLinkPointer`).
  private var linkPointer: TerminalLinkPointer?
  /// The margin's row kinds, and its view; nil if the emulator couldn't be reached.
  private(set) var rowKinds: ShellRowKinds?
  private var margin: ShellMarginView?
  private var dimView: ShellDimView?
  private var flashView: ShellFlashView?

  package var view: NSView { letterbox }

  /// In a window: laid out in its panel, so its size is the panel's.
  var isOnScreen: Bool { letterbox.window != nil }

  package init(shell: ShellTerminal) {
    self.shell = shell
    var options = TerminalOptions.default
    options.scrollback = Scrollback.lines
    terminalView = MirrorTerminalView(
      frame: NSRect(x: 0, y: 0, width: 640, height: 400), options: options)
    letterbox = TerminalLetterbox(terminal: terminalView)
    letterbox.onTakeControl = { [weak self] in
      guard let self else { return }
      self.shell.takeControl(from: self)
    }
    letterbox.onMovedToWindow = { [weak self] in
      guard let self else { return }
      self.shell.viewShown(self)
    }
    terminalView.applyCursorColor()
    let pointer = TerminalLinkPointer(watching: terminalView)
    pointer.workingDirectory = { [weak shell] in shell?.directory() }
    linkPointer = pointer
    let guardian = ClipboardReadGuard(installingOn: terminalView)
    guardian.workingDirectory = { [weak shell] in shell?.directory() }
    guardian.onSend = { [weak self] bytes in self?.shell.keys(bytes) }
    guardian.onScrolled = { [weak self] in
      self?.redrawRows()
      self?.flashView?.needsDisplay = true
      self?.linkPointer?.refresh()
    }
    guardian.onRangeChanged = { [weak self] in self?.linkPointer?.refresh() }
    guardian.onSizeChanged = { [weak self] cols, rows in
      guard let self else { return }
      self.rowKinds?.didResize()
      self.redrawRows()
      self.shell.viewSized(self, rows: rows, cols: cols)
      self.shell.viewResized(self)
    }
    clipboardGuard = guardian
    if let emulator = terminalView.reflectedTerminal {
      let kinds = ShellRowKinds.attach(to: emulator)
      rowKinds = kinds
      let margin = ShellMarginView(terminalView: terminalView, kinds: kinds)
      self.margin = margin
      let dim = ShellDimView(terminalView: terminalView, kinds: kinds)
      terminalView.addSubview(dim)
      dimView = dim
      let flash = ShellFlashView(terminalView: terminalView)
      terminalView.addSubview(flash)
      flashView = flash
      letterbox.margin = margin
      (terminalView as? MirrorTerminalView)?.onWillResize = { [weak kinds] in
        kinds?.willResize()
      }
    }
  }

  /// Starts drawing the shell: what it printed so far, then live.
  package func attach() { shell.register(self) }

  /// Stops: the view is gone from the screen.
  package func detach() { shell.unregister(self) }

  /// The terminal feed's signpost (175721), the app's shared one (`Signposts`).
  private static let signposter = Signposts.responsiveness

  /// Takes the keyboard in its window.
  func focus() { terminalView.window?.makeFirstResponder(terminalView) }

  func feed(_ data: Data) {
    let signpost = Self.signposter.beginInterval("terminal feed")
    defer { Self.signposter.endInterval("terminal feed", signpost) }
    terminalView.feed(byteArray: ArraySlice(data))
    rowKinds?.sync()
    redrawRows()
  }

  /// Marks the margin and the dim view to draw again: what the rows are, or where they
  /// sit, has changed. Each view is marked itself (043352): the margin used to pass its
  /// mark on in a `needsDisplay` `didSet`, but `needsDisplay` reads false there, so the
  /// dim view was never marked and its wash stayed on the old rows.
  private func redrawRows() {
    margin?.needsDisplay = true
    dimView?.needsDisplay = true
  }

  /// The emulator at `rows` by `cols`, as the terminal was then (a replay's sizes).
  func resizeGrid(rows: Int, cols: Int) {
    rowKinds?.willResize()
    terminalView.resize(cols: cols, rows: rows)
    rowKinds?.sync()
    redrawRows()
  }

  /// The view fills its panel: the size it gives the terminal.
  @discardableResult
  func fill() -> (rows: Int, cols: Int) {
    letterbox.fixedSize = nil
    letterbox.fixedGrid = nil
    return fillDimensions()
  }

  /// The terminal's size were it to fill the panel.
  func fillDimensions() -> (rows: Int, cols: Int) {
    let fixed = letterbox.fixedSize
    letterbox.fixedSize = nil
    letterbox.layoutSubtreeIfNeeded()
    let size = terminalView.terminalDimensions
    if let fixed { letterbox.fixedSize = fixed }
    return (size.rows, size.cols)
  }

  /// Draws the terminal at `grid`, whatever the panel's size.
  func follow(grid: (rows: Int, cols: Int), sizedBy: TerminalLetterbox.SizedBy) {
    rowKinds?.willResize()
    terminalView.resize(cols: grid.cols, rows: grid.rows)
    rowKinds?.sync()
    redrawRows()
    letterbox.sizedBy = sizedBy
    letterbox.fixedGrid = (grid.cols, grid.rows)
    letterbox.fixedSize = terminalView.getOptimalFrameSize().size
  }

  /// Scrolls so buffer line `row` (where a command began) is at the top.
  func scroll(toRow row: Int) {
    terminalView.scrollTo(row: max(0, row))
    redrawRows()
  }

  /// Lights buffer lines `rows` for a moment (a command a row led to), fading out.
  func flash(rows: Range<Int>) {
    flashView?.flash(rows: max(0, rows.lowerBound)..<max(1, rows.upperBound))
  }

  /// Sets the flash as it is `seconds` after it began, for tests (the clock otherwise does).
  package func advanceFlash(toSeconds seconds: Double) {
    flashView?.advance(toSeconds: seconds)
  }

  /// The lines now flashed, for tests; nil when none.
  package var flashedRows: Range<Int>? { flashView?.rows }

  /// The view's emulator, whose lines it shows.
  var emulator: Terminal? { terminalView.reflectedTerminal }

  /// The text of buffer line `row` (as `topRow` counts), for tests.
  package func lineText(_ row: Int) -> String? {
    guard let emulator else { return nil }
    return emulator.getScrollInvariantLine(row: emulator.buffer.totalLinesTrimmed + row)?
      .translateToString(trimRight: true)
  }

  /// The screen rows the dim view's last drawing washed, for tests (nil before it drew).
  package var washedRows: [Int]? { dimView?.washedRows }

  /// The dim view's frame in the terminal view, for tests.
  package var dimFrame: NSRect? { dimView?.frame }

  /// The screen rows the tagger dims now, for tests: the dim view's next drawing.
  package var dimmedRows: [Int] {
    guard let rowKinds else { return [] }
    return (0..<terminalView.terminalDimensions.rows).filter {
      rowKinds.isDimmed(visibleRow: $0)
    }
  }

  /// The row the terminal's top line shows, for tests.
  package var topRow: Int { terminalView.reflectedTerminal?.buffer.yDisp ?? 0 }

  /// The whole buffer as text, for tests.
  package func screenText() -> String {
    String(decoding: terminalView.getBufferAsData(), as: UTF8.self)
  }
}
