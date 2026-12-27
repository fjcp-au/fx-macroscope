import AppKit
import MacsShared
import SwiftUI

// The chrome a file's pane shares in AppKit (macs-5, item 113359): the viewer's and the
// editor's column header, the notice that takes a file's place, the busy line, the slot
// that swaps one view for another, and the column they stack in. The agent pane's pieces
// (`PaneChrome`) are the parts: the fonts, the hover, the buttons.

/// A file's column header (design 5), the AppKit twin of SwiftUI's `ColumnHeader`: the
/// close at the left while the pointer is over the header (044633, as a tab's), the format's
/// icon in the accent colour, the file's name (bold, its middle cut short), what the file
/// says beside it, then at the right the owner's `actions` and, on hover, its pop-out. 28 pt
/// high (`ColumnHeaderLook.height`).
///
/// - **In a tab** (D5) the tab names the column: the icon, the name, the detail, the
///   pop-out and the close go, and only the actions stay.
/// - **The hover buttons** go clear, not hidden, so the header's contents don't move and
///   VoiceOver still finds them.
/// - **In a strip column** (044915) it is the column's only header: the column's chrome
///   gives the close, when the owner gives none, and a drag handle over the name.
@MainActor
final class FileColumnHeaderView: PaneHoverView {
  /// The owner's controls, at the right, before the pop-out.
  let actions = NSStackView()
  let icon = NSImageView()
  private let title = PaneChrome.label()
  private let detail = PaneChrome.label(middle: false)
  private let popOut = PaneChromeButton(
    symbol: ColumnHeaderLook.popOutSymbol, title: ColumnHeaderLook.popOutTitle)
  private let close = PaneChromeButton(
    symbol: ColumnHeaderLook.closeSymbol, title: SlotHeader.closeTitle)
  /// The close's room at the left, kept while the close is clear (044633).
  private(set) lazy var closeSlot = ColumnHeaderCloseSlot.make(holding: close)
  private var popOutAction: (() -> Void)?
  private var closeAction: (() -> Void)?
  private var inTab = false
  private var symbol = ""
  /// The strip column's chrome, if it is one's header (044915).
  private var chrome: ColumnChrome?
  /// The name's drag and right-click Close, made for the first chrome.
  private var handle: ColumnDragHandleView?

  /// The drag handle over the name, while it shows (tests).
  var dragHandle: ColumnDragHandleView? { handle.flatMap { $0.isHidden ? nil : $0 } }

  init(symbol: String) {
    super.init(frame: .zero)
    setSymbol(symbol)
    build()
  }

  /// The format's icon, changed when the file is (a viewer's file renamed to another kind).
  func setSymbol(_ name: String) {
    guard name != symbol else { return }
    symbol = name
    icon.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  override var intrinsicContentSize: NSSize {
    NSSize(width: NSView.noIntrinsicMetric, height: ColumnHeaderLook.height)
  }

  private func build() {
    icon.contentTintColor = StandardBlue.nsColor
    icon.symbolConfiguration = .init(textStyle: .callout, scale: .small)
    icon.setAccessibilityElement(false)
    icon.setContentHuggingPriority(.required, for: .horizontal)
    title.font = PaneChrome.boldFont
    detail.textColor = .secondaryLabelColor
    detail.setContentCompressionResistancePriority(.init(200), for: .horizontal)
    detail.isHidden = true
    actions.orientation = .horizontal
    actions.alignment = .centerY
    actions.spacing = 6
    actions.setContentHuggingPriority(.required, for: .horizontal)
    for button in [popOut, close] { button.alphaValue = 0 }
    popOut.isHidden = true
    closeSlot.isHidden = true
    popOut.onPress = { [weak self] in self?.popOutAction?() }
    close.onPress = { [weak self] in self?.closeAction?() }

    let spacer = NSView()
    spacer.setContentHuggingPriority(.init(1), for: .horizontal)
    spacer.setContentCompressionResistancePriority(.init(1), for: .horizontal)
    let stack = NSStackView(views: [closeSlot, icon, title, detail, spacer, actions, popOut])
    stack.orientation = .horizontal
    stack.alignment = .centerY
    stack.spacing = 6
    stack.setCustomSpacing(ColumnHeaderLook.closeGap, after: closeSlot)
    stack.edgeInsets = NSEdgeInsets(top: 0, left: 8, bottom: 0, right: 8)
    stack.translatesAutoresizingMaskIntoConstraints = false
    addSubview(stack)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: leadingAnchor),
      stack.trailingAnchor.constraint(equalTo: trailingAnchor),
      stack.topAnchor.constraint(equalTo: topAnchor),
      stack.bottomAnchor.constraint(equalTo: bottomAnchor),
    ])
    setAccessibilityElement(true)
    setAccessibilityRole(.group)
  }

  /// The file's name (`help` on hover: its path) and what it says beside it.
  func show(title text: String, help: String, detail words: String?, digits: Bool = false) {
    if title.stringValue != text { title.stringValue = text }
    title.toolTip = help
    setAccessibilityLabel(text)
    let words = words ?? ""
    if detail.stringValue != words { detail.stringValue = words }
    detail.font = digits ? PaneChrome.font.monospacedDigits : PaneChrome.font
    detail.isHidden = inTab || words.isEmpty
    applyChrome()
  }

  /// Whether the column is in a tab, its pop-out and close, and the strip column's chrome
  /// (044915), whose close is the header's when the owner gives none.
  func place(
    inTab: Bool, popOut popOutAction: (() -> Void)?, close closeAction: (() -> Void)?,
    chrome: ColumnChrome? = nil
  ) {
    self.inTab = inTab
    self.popOutAction = popOutAction
    self.chrome = chrome
    var chromeClose: (() -> Void)?
    if let chrome { chromeClose = { chrome.close() } }
    self.closeAction = closeAction ?? chromeClose
    icon.isHidden = inTab
    title.isHidden = inTab
    detail.isHidden = inTab || detail.stringValue.isEmpty
    popOut.isHidden = inTab || self.popOutAction == nil
    closeSlot.isHidden = inTab || self.closeAction == nil
    // A strip column's close says what a slot's does not.
    let closeTitle = closeAction == nil && chrome != nil ? ColumnStripLook.closeTitle : SlotHeader.closeTitle
    if close.toolTip != closeTitle {
      close.toolTip = closeTitle
      close.setAccessibilityLabel(closeTitle)
    }
    applyChrome()
  }

  /// The drag handle over the name: shown with a chrome, out of a tab.
  private func applyChrome() {
    guard let chrome, !inTab else {
      handle?.isHidden = true
      return
    }
    let handle = handle ?? ColumnDragHandleView.over(title, in: self)
    self.handle = handle
    handle.take(chrome, title: title.stringValue, help: title.toolTip)
    handle.isHidden = false
  }

  override func hoverChanged() {
    popOut.alphaValue = isHovering ? 1 : 0
    close.alphaValue = isHovering ? 1 : 0
  }
}

/// The AppKit headers' close at the left (044633): a slot that keeps the close's room while
/// it is clear or hidden, so a hover never moves the name, and puts the ✕ where a tab's
/// goes (`ColumnHeaderLook.closeX`, `closeSize`) inside the headers' 8 pt inset.
@MainActor
enum ColumnHeaderCloseSlot {
  static func make(holding button: NSView) -> NSView {
    let slot = NSView()
    slot.translatesAutoresizingMaskIntoConstraints = false
    button.translatesAutoresizingMaskIntoConstraints = false
    slot.addSubview(button)
    let size = ColumnHeaderLook.closeSize
    NSLayoutConstraint.activate([
      slot.widthAnchor.constraint(equalToConstant: ColumnHeaderLook.closeLead + size),
      slot.heightAnchor.constraint(equalToConstant: size),
      button.leadingAnchor.constraint(
        equalTo: slot.leadingAnchor, constant: ColumnHeaderLook.closeLead),
      button.centerYAnchor.constraint(equalTo: slot.centerYAnchor),
      button.widthAnchor.constraint(equalToConstant: size),
      button.heightAnchor.constraint(equalToConstant: size),
    ])
    return slot
  }
}

extension NSFont {
  /// This font with its digits all one width (SwiftUI's `.monospacedDigit()`).
  var monospacedDigits: NSFont {
    let bold = fontDescriptor.symbolicTraits.contains(.bold)
    return .monospacedDigitSystemFont(ofSize: pointSize, weight: bold ? .bold : .regular)
  }
}

/// A push button that runs a closure; small for a header or a bar (SwiftUI's
/// `.controlSize(.small)`), or a borderless symbol.
@MainActor
final class FilePaneButton: NSButton {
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

  /// A borderless symbol button (a bar's chevron, a zoom).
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

/// What a pane says in place of its file (SwiftUI's `ContentUnavailableView`): a large
/// symbol, a title, the words, a rule in monospace that can be selected, and a button.
/// Made once for what it says; the pane makes a new one when that changes.
@MainActor
final class FileNoticeView: NSView {
  /// What the notice says, so the pane can tell whether it changed.
  struct Content: Equatable {
    var title: String
    var symbol: String
    var text: String
    var rule: String? = nil
    /// The button's title, if it has one.
    var action: String? = nil
    var actionHelp: String? = nil
    var actionEnabled = true
  }

  let content: Content
  private let run: (() -> Void)?
  /// The button, when it has one: where a menu it opens drops from (the viewer's Open
  /// With ▸, macs-23).
  private(set) var actionButton: NSButton?

  init(_ content: Content, run: (() -> Void)? = nil) {
    self.content = content
    self.run = run
    super.init(frame: .zero)
    build()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  private func build() {
    let image = NSImageView()
    image.image = NSImage(systemSymbolName: content.symbol, accessibilityDescription: nil)
    image.symbolConfiguration = .init(pointSize: 36, weight: .regular)
    image.contentTintColor = .secondaryLabelColor
    image.setAccessibilityElement(false)
    let title = NSTextField(wrappingLabelWithString: content.title)
    title.font = .boldSystemFont(ofSize: NSFont.preferredFont(forTextStyle: .title2).pointSize)
    title.alignment = .center
    title.isSelectable = false
    var views: [NSView] = [image, title]
    if !content.text.isEmpty {
      let text = NSTextField(wrappingLabelWithString: content.text)
      text.font = PaneChrome.font
      text.textColor = .secondaryLabelColor
      text.alignment = .center
      text.isSelectable = false
      views.append(text)
    }
    if let rule = content.rule, !rule.isEmpty {
      let line = NSTextField(wrappingLabelWithString: rule)
      line.font = .monospacedSystemFont(ofSize: PaneChrome.font.pointSize, weight: .regular)
      line.textColor = .secondaryLabelColor
      line.alignment = .center
      line.isSelectable = true
      views.append(line)
    }
    var button: NSButton?
    if let action = content.action {
      let made = FilePaneButton(action, help: content.actionHelp, small: false) {
        [weak self] in self?.run?()
      }
      made.isEnabled = content.actionEnabled
      button = made
    }
    actionButton = button
    let stack = NSStackView(views: views)
    stack.orientation = .vertical
    stack.alignment = .centerX
    stack.spacing = 6
    stack.setCustomSpacing(10, after: image)
    if let button {
      stack.addArrangedSubview(button)
      if let last = views.last { stack.setCustomSpacing(14, after: last) }
    }
    stack.translatesAutoresizingMaskIntoConstraints = false
    addSubview(stack)
    NSLayoutConstraint.activate([
      stack.centerXAnchor.constraint(equalTo: centerXAnchor),
      stack.centerYAnchor.constraint(equalTo: centerYAnchor),
      stack.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -40),
      stack.widthAnchor.constraint(lessThanOrEqualToConstant: 420),
    ])
  }
}

/// "Opening…" or "Loading…" while a file comes: the app's `BusyLabel`, in an island.
@MainActor
final class FileBusyView: NSView {
  let text: String
  private var live: Bool
  private let island: PaneIslandHostingView<BusyLabel>

  init(_ text: String, live: Bool) {
    self.text = text
    self.live = live
    island = PaneIslandHostingView(rootView: BusyLabel(text, live: live))
    super.init(frame: .zero)
    island.translatesAutoresizingMaskIntoConstraints = false
    addSubview(island)
    NSLayoutConstraint.activate([
      island.centerXAnchor.constraint(equalTo: centerXAnchor),
      island.centerYAnchor.constraint(equalTo: centerYAnchor),
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  /// Whether its spinner turns: only while the pane is the one showing.
  func setLive(_ live: Bool) {
    guard live != self.live else { return }
    self.live = live
    island.rootView = BusyLabel(text, live: live)
  }
}

/// A place in a pane that shows one view at a time, filling it: the file, or a notice,
/// or the busy line. Showing the view it holds does nothing. A format's view that is one
/// view or a notice subclasses it.
@MainActor
class FileContentSlot: NSView {
  private(set) var shown: NSView?

  override var isFlipped: Bool { true }

  func show(_ view: NSView) {
    guard view !== shown else { return }
    shown?.removeFromSuperview()
    shown = view
    view.translatesAutoresizingMaskIntoConstraints = true
    view.autoresizingMask = [.width, .height]
    view.frame = bounds
    addSubview(view)
  }

  override func layout() {
    super.layout()
    shown?.frame = bounds
  }
}

/// A file pane's parts top down (a header, separators, bars, the content), each at its
/// own height but `fill`, which takes the rest; a hidden part takes no room.
@MainActor
func filePaneColumn(_ views: [NSView], fill: NSView) -> NSStackView {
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
func filePanePin(_ view: NSView, in container: NSView) {
  view.translatesAutoresizingMaskIntoConstraints = false
  container.addSubview(view)
  NSLayoutConstraint.activate([
    view.leadingAnchor.constraint(equalTo: container.leadingAnchor),
    view.trailingAnchor.constraint(equalTo: container.trailingAnchor),
    view.topAnchor.constraint(equalTo: container.topAnchor),
    view.bottomAnchor.constraint(equalTo: container.bottomAnchor),
  ])
}
