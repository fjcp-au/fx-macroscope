import AppKit
import MacsShared

// The chrome the suite's own panes share in AppKit (item 113360): Macromail's and
// the Audit trail's header, their coloured strips, the notice that takes a pane's place,
// the slot that swaps one view for another, the split between a list and what's under it,
// and the column they stack in. The agent pane's pieces (`PaneChrome`) are the parts: the
// fonts, the labels, the separator.

/// A suite pane's column header (design 5), the AppKit twin of SwiftUI's `ColumnHeader`
/// as these panes used it: the pane's icon in the folders' blue, as its row in column 1
/// draws it (tour finding 65), its name (bold), then
/// the owner's `info` (the state, where it runs), and at the right the owner's `actions`.
/// 28 pt high (`ColumnHeaderLook.height`). These panes have no pop-out and no close.
///
/// - **In a tab** (D5) the tab names the column: the icon, the name and the info go, and
///   only the actions stay.
@MainActor
final class SuitePaneHeaderView: NSView {
  /// What the owner shows after the name: labels whose tails or middles cut short.
  let info = NSStackView()
  /// The owner's controls, at the right.
  let actions = NSStackView()
  private let icon = NSImageView()
  private let title = PaneChrome.label()
  /// The icon's colour: the folders' blue, the tree row's (tour finding 65).
  var iconTint: NSColor? { icon.contentTintColor }

  init(symbol: String, title text: String) {
    super.init(frame: .zero)
    icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
    title.stringValue = text
    title.toolTip = text
    build()
    setAccessibilityLabel(text)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  override var intrinsicContentSize: NSSize {
    NSSize(width: NSView.noIntrinsicMetric, height: ColumnHeaderLook.height)
  }

  private func build() {
    icon.contentTintColor = RowIconPalette.folderBlue
    icon.symbolConfiguration = .init(textStyle: .callout, scale: .small)
    icon.setAccessibilityElement(false)
    icon.setContentHuggingPriority(.required, for: .horizontal)
    title.font = PaneChrome.boldFont
    title.setContentCompressionResistancePriority(.init(260), for: .horizontal)
    for stack in [info, actions] {
      stack.orientation = .horizontal
      stack.alignment = .centerY
      stack.spacing = 6
    }
    info.setContentCompressionResistancePriority(.init(200), for: .horizontal)
    info.setClippingResistancePriority(.init(200), for: .horizontal)
    actions.setContentHuggingPriority(.required, for: .horizontal)
    actions.setContentCompressionResistancePriority(.required, for: .horizontal)

    let spacer = NSView()
    spacer.setContentHuggingPriority(.init(1), for: .horizontal)
    spacer.setContentCompressionResistancePriority(.init(1), for: .horizontal)
    let stack = NSStackView(views: [icon, title, info, spacer, actions])
    stack.orientation = .horizontal
    stack.alignment = .centerY
    stack.spacing = 6
    stack.edgeInsets = NSEdgeInsets(top: 0, left: 8, bottom: 0, right: 8)
    suitePanePin(stack, in: self)
    setAccessibilityElement(true)
    setAccessibilityRole(.group)
  }

  /// Whether the column is a tab's (D5): then only the actions show.
  func place(inTab: Bool) {
    icon.isHidden = inTab
    title.isHidden = inTab
    info.isHidden = inTab
  }
}

/// A push button that runs a closure; small for a header or a bar (SwiftUI's
/// `.controlSize(.small)`), or a borderless symbol.
@MainActor
final class SuitePaneButton: NSButton {
  var onPress: (() -> Void)?

  init(_ title: String, help: String? = nil, small: Bool = true, onPress: (() -> Void)? = nil) {
    self.onPress = onPress
    super.init(frame: .zero)
    self.title = title
    bezelStyle = .push
    controlSize = small ? .small : .regular
    font = .systemFont(ofSize: NSFont.systemFontSize(for: controlSize))
    toolTip = help
    target = self
    action = #selector(press)
    setContentHuggingPriority(.required, for: .horizontal)
    setContentCompressionResistancePriority(.required, for: .horizontal)
  }

  /// A borderless symbol button (the filter bar's clock and clear).
  convenience init(symbol: String, help: String, onPress: (() -> Void)? = nil) {
    self.init("", help: help, onPress: onPress)
    image = NSImage(systemSymbolName: symbol, accessibilityDescription: help)
    imagePosition = .imageOnly
    isBordered = false
    setAccessibilityLabel(help)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  @objc private func press() { onPress?() }
}

/// A view filled with one colour, repainted when the appearance changes (the pane's
/// window background, a red or orange strip).
@MainActor
class SuitePaneFill: NSView {
  var fill: NSColor {
    didSet { needsDisplay = true }
  }

  init(fill: NSColor) {
    self.fill = fill
    super.init(frame: .zero)
    wantsLayer = true
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  override var wantsUpdateLayer: Bool { true }

  /// Runs with the view's appearance current, so a dynamic colour resolves for it.
  override func updateLayer() {
    layer?.backgroundColor = fill.cgColor
  }
}

/// A label that wraps to its width: its preferred width follows its frame, so a stack
/// gives it the height its lines need (SwiftUI's `.fixedSize(horizontal: false,
/// vertical: true)`).
@MainActor
final class SuitePaneWrappingLabel: NSTextField {
  init(_ text: String = "", selectable: Bool = false) {
    super.init(frame: .zero)
    stringValue = text
    isEditable = false
    isSelectable = selectable
    isBezeled = false
    drawsBackground = false
    usesSingleLineMode = false
    lineBreakMode = .byWordWrapping
    cell?.wraps = true
    cell?.isScrollable = false
    maximumNumberOfLines = 0
    font = PaneChrome.font
    setContentCompressionResistancePriority(.init(1), for: .horizontal)
    setContentHuggingPriority(.init(1), for: .horizontal)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  override func layout() {
    super.layout()
    if preferredMaxLayoutWidth != bounds.width {
      preferredMaxLayoutWidth = bounds.width
      invalidateIntrinsicContentSize()
    }
  }
}

/// A strip across the pane (the red banner, the orange note): lines top down on a colour,
/// each as wide as the strip, so a narrow pane wraps them rather than clipping any.
@MainActor
final class SuitePaneStrip: SuitePaneFill {
  private let lines = NSStackView()

  init(fill: NSColor, inset: NSEdgeInsets) {
    super.init(fill: fill)
    lines.orientation = .vertical
    lines.alignment = .leading
    lines.spacing = 4
    lines.edgeInsets = inset
    suitePanePin(lines, in: self)
    isHidden = true
  }

  /// The strip's lines, replacing what it showed; with none it hides. A button keeps
  /// its own width; every other line is as wide as the strip.
  func show(_ views: [NSView]) {
    for view in lines.arrangedSubviews { view.removeFromSuperview() }
    let inset = lines.edgeInsets.left + lines.edgeInsets.right
    for view in views {
      lines.addArrangedSubview(view)
      if !(view is NSButton) {
        view.widthAnchor.constraint(equalTo: lines.widthAnchor, constant: -inset).isActive = true
      }
    }
    isHidden = views.isEmpty
  }

  /// A wrapping line for the strip, its colours and fonts in `text`.
  static func line(_ text: NSAttributedString, selectable: Bool = true) -> NSTextField {
    let label = SuitePaneWrappingLabel("", selectable: selectable)
    label.attributedStringValue = text
    return label
  }
}

extension NSAttributedString {
  /// `text` in `color` and `font`, after an SF Symbol in `color` when given: a label's
  /// icon, as SwiftUI's `Label` draws it.
  @MainActor
  static func suiteLine(
    _ text: String, symbol: String? = nil, color: NSColor, font: NSFont = PaneChrome.font,
    bold: Bool = false
  ) -> NSMutableAttributedString {
    let face = bold ? NSFont.boldSystemFont(ofSize: font.pointSize) : font
    let line = NSMutableAttributedString()
    if let symbol {
      line.append(suiteSymbol(symbol, color: color, font: face))
      line.append(NSAttributedString(string: " ", attributes: [.font: face]))
    }
    line.append(
      NSAttributedString(string: text, attributes: [.font: face, .foregroundColor: color]))
    return line
  }

  /// An SF Symbol as text, in `color`, sized for `font`; empty when the symbol is unknown.
  /// `label` is what VoiceOver says for it.
  @MainActor
  static func suiteSymbol(
    _ name: String, color: NSColor, font: NSFont, label: String? = nil
  ) -> NSAttributedString {
    let config = NSImage.SymbolConfiguration(pointSize: font.pointSize, weight: .regular)
      .applying(.init(paletteColors: [color]))
    guard
      let image = NSImage(systemSymbolName: name, accessibilityDescription: label)?
        .withSymbolConfiguration(config)
    else { return NSAttributedString() }
    let attachment = NSTextAttachment()
    attachment.image = image
    let symbol = NSMutableAttributedString(attachment: attachment)
    symbol.addAttribute(.font, value: font, range: NSRange(location: 0, length: symbol.length))
    return symbol
  }
}

/// What a pane says in place of its content (SwiftUI's `ContentUnavailableView`): a
/// large symbol, a title and the words, centred.
@MainActor
final class SuitePaneNotice: NSView {
  init(title text: String, symbol: String, text words: String = "") {
    super.init(frame: .zero)
    let image = NSImageView()
    image.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
    image.symbolConfiguration = .init(pointSize: 36, weight: .regular)
    image.contentTintColor = .secondaryLabelColor
    image.setAccessibilityElement(false)
    let title = NSTextField(wrappingLabelWithString: text)
    title.font = .boldSystemFont(ofSize: NSFont.preferredFont(forTextStyle: .title2).pointSize)
    title.alignment = .center
    title.isSelectable = false
    var views: [NSView] = [image, title]
    if !words.isEmpty {
      let label = NSTextField(wrappingLabelWithString: words)
      label.font = PaneChrome.font
      label.textColor = .secondaryLabelColor
      label.alignment = .center
      label.isSelectable = false
      views.append(label)
    }
    let stack = NSStackView(views: views)
    stack.orientation = .vertical
    stack.alignment = .centerX
    stack.spacing = 6
    stack.setCustomSpacing(10, after: image)
    stack.translatesAutoresizingMaskIntoConstraints = false
    addSubview(stack)
    NSLayoutConstraint.activate([
      stack.centerXAnchor.constraint(equalTo: centerXAnchor),
      stack.centerYAnchor.constraint(equalTo: centerYAnchor),
      stack.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -40),
      stack.widthAnchor.constraint(lessThanOrEqualToConstant: 420),
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}

/// A place in a pane that shows one view at a time, filling it. Showing the view it holds
/// does nothing.
@MainActor
final class SuitePaneSlot: NSView {
  private(set) var shown: NSView?

  func show(_ view: NSView) {
    guard view !== shown else { return }
    shown?.removeFromSuperview()
    shown = view
    suitePanePin(view, in: self)
  }
}

/// A list over what goes with it (SwiftUI's `VSplitView`): a thin divider, neither part
/// under `minimum` high, the top at `idealTop` when it first has room.
@MainActor
final class SuitePaneSplit: NSSplitView, NSSplitViewDelegate {
  private let minimum: CGFloat
  private let idealTop: CGFloat
  private var placed = false

  init(top: NSView, bottom: NSView, minimum: CGFloat = 120, idealTop: CGFloat) {
    self.minimum = minimum
    self.idealTop = idealTop
    super.init(frame: .zero)
    isVertical = false
    dividerStyle = .thin
    delegate = self
    addArrangedSubview(top)
    addArrangedSubview(bottom)
    setHoldingPriority(.init(260), forSubviewAt: 0)
    setHoldingPriority(.init(250), forSubviewAt: 1)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  override func layout() {
    super.layout()
    guard !placed, bounds.height > 2 * minimum else { return }
    placed = true
    setPosition(min(idealTop, bounds.height - minimum - dividerThickness), ofDividerAt: 0)
  }

  func splitView(
    _ splitView: NSSplitView, constrainMinCoordinate proposedMinimumPosition: CGFloat,
    ofSubviewAt dividerIndex: Int
  ) -> CGFloat {
    max(proposedMinimumPosition, minimum)
  }

  func splitView(
    _ splitView: NSSplitView, constrainMaxCoordinate proposedMaximumPosition: CGFloat,
    ofSubviewAt dividerIndex: Int
  ) -> CGFloat {
    min(proposedMaximumPosition, bounds.height - minimum - dividerThickness)
  }

  /// The thin divider takes a drag, and shows the resize pointer, a few points above and
  /// below its line (item 085332, `PanelDivider`).
  func splitView(
    _ splitView: NSSplitView, effectiveRect proposedEffectiveRect: NSRect,
    forDrawnRect drawnRect: NSRect, ofDividerAt dividerIndex: Int
  ) -> NSRect {
    PanelDivider.grabRect(proposedEffectiveRect, drawn: drawnRect, vertical: isVertical)
  }
}

/// A suite pane's parts top down (a header, separators, strips, bars, the content), each
/// at its own height but `fill`, which takes the rest; a hidden part takes no room.
@MainActor
func suitePaneColumn(_ views: [NSView], fill: NSView) -> NSStackView {
  let column = NSStackView()
  column.orientation = .vertical
  column.alignment = .leading
  column.distribution = .fill
  column.spacing = 0
  for view in views {
    column.addArrangedSubview(view)
    view.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
    if view === fill {
      view.setContentHuggingPriority(.init(1), for: .vertical)
      view.setContentCompressionResistancePriority(.init(1), for: .vertical)
    } else {
      view.setContentHuggingPriority(.required, for: .vertical)
    }
  }
  return column
}

/// Pins `view` to every edge of `container`.
@MainActor
func suitePanePin(_ view: NSView, in container: NSView) {
  view.translatesAutoresizingMaskIntoConstraints = false
  container.addSubview(view)
  NSLayoutConstraint.activate([
    view.leadingAnchor.constraint(equalTo: container.leadingAnchor),
    view.trailingAnchor.constraint(equalTo: container.trailingAnchor),
    view.topAnchor.constraint(equalTo: container.topAnchor),
    view.bottomAnchor.constraint(equalTo: container.bottomAnchor),
  ])
}

/// A one-line label in the chrome's font and `color`, cut short at its tail, its middle
/// or its head.
@MainActor
func suitePaneLabel(
  _ text: String = "", color: NSColor = .labelColor,
  cut: NSLineBreakMode = .byTruncatingTail
) -> NSTextField {
  let label = PaneChrome.label(text)
  label.lineBreakMode = cut
  label.textColor = color
  return label
}
