import AppKit

/// A terminal pane's view: the terminal, filling it, except while another watcher
/// controls a harness terminal's size, when the terminal is drawn at that size
/// (`fixedSize`), anchored top-left and clipped if the panel is smaller, with a Take
/// Control button that fits it to this panel again. For a local shell it's only ever
/// a frame around the terminal.
@MainActor
package final class TerminalLetterbox: NSView {
  package private(set) var terminal: NSView
  /// The terminal's frame size while another watcher controls it; nil: fill the panel.
  package var fixedSize: NSSize? {
    didSet {
      controlBar.isHidden = fixedSize == nil
      needsLayout = true
    }
  }
  /// The size the bar names ("120×40").
  package var fixedGrid: (cols: Int, rows: Int)? {
    didSet { updateLabel() }
  }
  /// Who sizes the terminal instead: another client (the phone), or the Mac's other
  /// view of it (a folder shell shown in another window).
  enum SizedBy {
    case anotherWatcher
    case otherWindow
  }
  var sizedBy = SizedBy.anotherWatcher {
    didSet { updateLabel() }
  }

  /// The bar's words.
  package var note: String { label.stringValue }

  private func updateLabel() {
    let who =
      switch sizedBy {
      case .anotherWatcher: "another watcher"
      case .otherWindow: "the other window"
      }
    label.stringValue = fixedGrid.map { "Sized by \(who): \($0.cols)×\($0.rows)" } ?? ""
  }
  /// The Take Control button was pressed.
  package var onTakeControl: (() -> Void)?
  /// The view went into a window (or out of one).
  package var onMovedToWindow: (() -> Void)?

  package override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    onMovedToWindow?()
  }

  private let controlBar = NSStackView()
  private let label = NSTextField(labelWithString: "")
  private let button = NSButton(title: "Take Control", target: nil, action: nil)

  init(terminal: NSView) {
    self.terminal = terminal
    super.init(frame: terminal.frame)
    wantsLayer = true
    layer?.masksToBounds = true
    terminal.translatesAutoresizingMaskIntoConstraints = true
    addSubview(terminal)

    label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
    label.textColor = .secondaryLabelColor
    button.bezelStyle = .rounded
    button.controlSize = .small
    button.toolTip = "Fit the terminal to this window, and size it from here"
    button.target = self
    button.action = #selector(takeControl)
    controlBar.orientation = .horizontal
    controlBar.spacing = 8
    controlBar.edgeInsets = NSEdgeInsets(top: 4, left: 8, bottom: 4, right: 4)
    controlBar.addArrangedSubview(label)
    controlBar.addArrangedSubview(button)
    controlBar.wantsLayer = true
    controlBar.layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.9).cgColor
    controlBar.layer?.cornerRadius = 6
    controlBar.isHidden = true
    addSubview(controlBar)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  @objc private func takeControl() { onTakeControl?() }

  /// Puts `view` where the terminal was (the pane's view kind changed at a start), under
  /// the control bar; it takes the keyboard if the old one had it.
  func replace(terminal view: NSView) {
    let old = terminal
    let hadKeyboard = old.window?.firstResponder === old
    view.translatesAutoresizingMaskIntoConstraints = true
    view.frame = old.frame
    old.removeFromSuperview()
    addSubview(view, positioned: .below, relativeTo: controlBar)
    terminal = view
    needsLayout = true
    if hadKeyboard { window?.makeFirstResponder(view) }
  }

  /// A column left of the terminal, drawn by a shell pane (`ShellMarginView`); nil: none.
  var margin: NSView? {
    didSet {
      oldValue?.removeFromSuperview()
      if let margin { addSubview(margin, positioned: .below, relativeTo: controlBar) }
      needsLayout = true
    }
  }

  package override func layout() {
    super.layout()
    let marginWidth = margin?.frame.width ?? 0
    if let fixedSize {
      terminal.frame = NSRect(
        x: marginWidth, y: bounds.height - fixedSize.height, width: fixedSize.width,
        height: fixedSize.height)
    } else {
      terminal.frame = NSRect(
        x: marginWidth, y: 0, width: max(0, bounds.width - marginWidth), height: bounds.height)
    }
    margin?.frame = NSRect(
      x: 0, y: terminal.frame.minY, width: marginWidth, height: terminal.frame.height)
    let bar = controlBar.fittingSize
    controlBar.frame = NSRect(
      x: bounds.width - bar.width - 8, y: 8, width: bar.width, height: bar.height)
  }

  /// The terminal takes the keyboard, not the frame around it.
  package override var acceptsFirstResponder: Bool { false }
}
