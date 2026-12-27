import AppKit
import Observation

// The small AppKit pieces the editor's bars share (macs-5, item 113359): the find bar
// (`EditorFindBarView`), ⌘J's bar (`EditorJumpBarView`) and the heading path
// (`HeadingPathBarView`). The app's panes use them too, so they are `package`.

/// Runs `apply` now and again whenever what it read changes (Observation), on the main
/// queue, until `isTornDown` says stop: how the bars redraw, as the app's panes do
/// (`paneObserve`).
@MainActor
package func editorObserve(
  _ isTornDown: @escaping @MainActor @Sendable () -> Bool,
  _ apply: @escaping @MainActor @Sendable () -> Void
) {
  guard !isTornDown() else { return }
  withObservationTracking {
    apply()
  } onChange: {
    DispatchQueue.main.async {
      MainActor.assumeIsolated {
        editorObserve(isTornDown, apply)
      }
    }
  }
}

/// A key equivalent: a character and exactly these modifiers (of ⌘, ⇧, ⌥ and ⌃).
package enum EditorKeyEquivalent {
  package static func matches(
    _ event: NSEvent, key: Character, modifiers: NSEvent.ModifierFlags
  ) -> Bool {
    guard event.type == .keyDown else { return false }
    let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
    guard flags == modifiers else { return false }
    // Shift's capital (⇧⌘G reads "G") and the key as typed both count.
    return event.charactersIgnoringModifiers?.lowercased() == String(key).lowercased()
  }
}

/// A small borderless button that runs a closure: a word in the accent colour, or a
/// symbol.
@MainActor
package final class EditorBarButton: NSButton {
  package var onPress: (() -> Void)?

  package init(title: String, help: String? = nil, onPress: (() -> Void)? = nil) {
    super.init(frame: .zero)
    self.title = title
    configure(help: help, onPress: onPress)
    contentTintColor = .controlAccentColor
  }

  package init(symbol: String, help: String, onPress: (() -> Void)? = nil) {
    super.init(frame: .zero)
    image = NSImage(systemSymbolName: symbol, accessibilityDescription: help)
    imagePosition = .imageOnly
    configure(help: help, onPress: onPress)
    setAccessibilityLabel(help)
    contentTintColor = .controlAccentColor
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  private func configure(help: String?, onPress: (() -> Void)?) {
    self.onPress = onPress
    isBordered = false
    bezelStyle = .regularSquare
    controlSize = .small
    font = .systemFont(ofSize: NSFont.systemFontSize(for: .small))
    toolTip = help
    target = self
    action = #selector(press)
    setContentHuggingPriority(.required, for: .horizontal)
    setContentCompressionResistancePriority(.required, for: .horizontal)
  }

  @objc private func press() { onPress?() }
}

/// A bar's text field: monospaced, small, red with a red edge while what's in it is
/// wrong; Return submits it and Esc cancels.
@MainActor
package final class EditorBarField: NSTextField, NSTextFieldDelegate {
  package var onChange: ((String) -> Void)?
  package var onSubmit: (() -> Void)?
  package var onCancel: (() -> Void)?

  package init(placeholder: String) {
    super.init(frame: .zero)
    placeholderString = placeholder
    setAccessibilityLabel(placeholder)
    isEditable = true
    isSelectable = true
    isBezeled = true
    bezelStyle = .roundedBezel
    controlSize = .small
    font = .monospacedSystemFont(ofSize: NSFont.systemFontSize(for: .small), weight: .regular)
    usesSingleLineMode = true
    lineBreakMode = .byClipping
    cell?.isScrollable = true
    cell?.wraps = false
    isAutomaticTextCompletionEnabled = false
    wantsLayer = true
    layer?.cornerRadius = 5
    delegate = self
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  /// Shows `text` (left alone while it already reads so, so the caret stays), red while
  /// `invalid`.
  package func show(text: String, invalid: Bool) {
    if stringValue != text { stringValue = text }
    textColor = invalid ? .systemRed : .labelColor
    layer?.borderColor = NSColor.systemRed.cgColor
    layer?.borderWidth = invalid ? 1.5 : 0
  }

  package func controlTextDidChange(_ notification: Notification) { onChange?(stringValue) }

  package func control(
    _ control: NSControl, textView: NSTextView, doCommandBy selector: Selector
  ) -> Bool {
    switch selector {
    case #selector(NSResponder.insertNewline(_:)):
      onSubmit?()
      return true
    case #selector(NSResponder.cancelOperation(_:)):
      onCancel?()
      return true
    default:
      return false
    }
  }

  /// Takes the keyboard, on the next turn (the bar may only now be unhidden).
  package func focusSoon() {
    DispatchQueue.main.async { [weak self] in
      MainActor.assumeIsolated {
        guard let self, let window = self.window, !self.isHiddenOrHasHiddenAncestor else { return }
        window.makeFirstResponder(self)
      }
    }
  }
}

/// A bar's words: callout, secondary, on one line.
@MainActor
package func editorBarLabel(_ text: String = "", monospacedDigits: Bool = false) -> NSTextField {
  let label = NSTextField(labelWithString: text)
  let callout = NSFont.preferredFont(forTextStyle: .callout)
  label.font =
    monospacedDigits ? .monospacedDigitSystemFont(ofSize: callout.pointSize, weight: .regular) : callout
  label.textColor = .secondaryLabelColor
  label.lineBreakMode = .byTruncatingTail
  label.maximumNumberOfLines = 1
  label.setContentHuggingPriority(.required, for: .horizontal)
  return label
}

/// A one-point line in the separator colour.
@MainActor
package final class EditorBarLine: NSView {
  override package var intrinsicContentSize: NSSize {
    NSSize(width: NSView.noIntrinsicMetric, height: 1)
  }

  override package func draw(_ dirtyRect: NSRect) {
    NSColor.separatorColor.setFill()
    bounds.fill()
  }
}

/// A horizontal row for a bar: spacing 6, centred, 12 points in from each side.
@MainActor
package func editorBarRow(_ views: [NSView]) -> NSStackView {
  let row = NSStackView(views: views)
  row.orientation = .horizontal
  row.alignment = .centerY
  row.spacing = 6
  return row
}

/// Pins `content` inside `view`, `horizontal` and `vertical` points in.
@MainActor
package func editorBarPin(
  _ content: NSView, in view: NSView, horizontal: CGFloat = 12, vertical: CGFloat = 5
) {
  content.translatesAutoresizingMaskIntoConstraints = false
  view.addSubview(content)
  NSLayoutConstraint.activate([
    content.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: horizontal),
    content.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -horizontal),
    content.topAnchor.constraint(equalTo: view.topAnchor, constant: vertical),
    content.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -vertical),
  ])
}

/// A flexible gap in a row.
@MainActor
package func editorBarSpacer() -> NSView {
  let spacer = NSView()
  spacer.setContentHuggingPriority(.init(1), for: .horizontal)
  spacer.setContentCompressionResistancePriority(.init(1), for: .horizontal)
  return spacer
}
