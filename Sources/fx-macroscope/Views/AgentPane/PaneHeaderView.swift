import AppKit
import MacroHarness
import MacsShared
import Observation

/// A folder agent's conversation header in AppKit (AppKit 3, item 113357): the twin of
/// SwiftUI's `ConversationColumnHeader`. The agent's icon in the accent colour, its name
/// (bold, its middle cut short), its home when it isn't the default, its progress (the still
/// bar and its words) centred on the header (064013), and at the right the Tool Calls
/// button (design 133730, always shown) and, while the pointer is over the header, its
/// pop-out. 28 pt high (`ColumnHeaderLook.height`).
///
/// The progress keeps 8 pt clear of the name and of the pop-out's slot. The name is cut
/// short first, down to `titleLeast`; then the progress leaves the centre; then its words
/// are cut short. Below `ColumnHeaderLook.progressWordsMinimum` the words hide, and the
/// group's tooltip keeps them.
///
/// As a strip column's only header (044915) it takes the column's chrome: a close at the
/// left, before the icon (044633, as a tab's), shown on hover, and a drag handle over the
/// name.
///
/// It reads what it shows through `read`, under Observation, so a rename or a progress
/// step redraws the header alone. A minute's timer runs only while there is progress, so a
/// bar the agent stopped updating dims on its own.
@MainActor
final class PaneHeaderView: PaneHoverView {
  /// What the header shows.
  struct Content {
    var title: String
    var symbol: String
    var progress: HarnessAgentProgress?
    var popOut: (() -> Void)?
    var home: String?
    /// Whether the agent's Tool Calls tab shows; nil for no Tool Calls button.
    var toolCallsShown: Bool? = nil
    /// The Tool Calls button's press (`AgentPanels.toggleToolCalls`).
    var toggleToolCalls: (() -> Void)? = nil
  }

  private let read: @MainActor () -> Content
  let icon = NSImageView()
  let title = PaneChrome.label()
  private let home = PaneChrome.label()
  private let bar = PaneProgressBar(width: ColumnHeaderLook.progressWidth)
  let words = PaneChrome.label(middle: false)
  /// The bar and its words, centred on the header.
  let progressGroup = NSStackView()
  let popOutSlot = NSView()
  private let close = PaneChromeButton(
    symbol: ColumnHeaderLook.closeSymbol, title: ColumnStripLook.closeTitle)
  /// The strip column's close at the left, while the header has a chrome (044915, 044633).
  private(set) lazy var closeSlot = ColumnHeaderCloseSlot.make(holding: close)
  private var dragHandleView: ColumnDragHandleView?
  /// The strip column's chrome, if this is one's header (044915).
  var chrome: ColumnChrome? {
    didSet { applyChrome() }
  }

  /// The drag handle over the name, while it shows (tests).
  var dragHandle: ColumnDragHandleView? { dragHandleView.flatMap { $0.isHidden ? nil : $0 } }
  /// The name's least width, so a long name never pushes it out of sight.
  private lazy var titleLeast = title.widthAnchor.constraint(
    greaterThanOrEqualToConstant: ColumnHeaderLook.titleLeast)
  /// Below the words' threshold: set in `layout()`, only when the width crosses it.
  private var isNarrow = false
  private let popOut = PaneChromeButton(
    symbol: ColumnHeaderLook.popOutSymbol, title: ColumnHeaderLook.popOutTitle)
  /// Shows or hides the agent's Tool Calls tab.
  let toolCalls = PaneChromeButton(
    symbol: ToolCallsLook.symbol, title: ToolCallsLook.showTitle, pointSize: 11)
  private var progress: HarnessAgentProgress?
  private var popOutAction: (() -> Void)?
  private var toolCallsAction: (() -> Void)?
  private var minute: Timer?
  private var isTornDown = false

  init(read: @escaping @MainActor () -> Content) {
    self.read = read
    super.init(frame: .zero)
    build()
    paneObserve({ [weak self] in self?.isTornDown ?? true }) { [weak self] in self?.apply() }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  override var intrinsicContentSize: NSSize {
    NSSize(width: NSView.noIntrinsicMetric, height: ColumnHeaderLook.height)
  }

  /// Stops the header's observing and its timer: the pane is going.
  func tearDown() {
    isTornDown = true
    minute?.invalidate()
    minute = nil
  }

  private func build() {
    icon.contentTintColor = StandardBlue.nsColor
    icon.symbolConfiguration = .init(textStyle: .callout, scale: .small)
    icon.setAccessibilityElement(false)
    icon.setContentHuggingPriority(.required, for: .horizontal)
    title.font = PaneChrome.boldFont
    home.font = PaneChrome.captionFont
    home.textColor = .secondaryLabelColor
    words.font = PaneChrome.captionFont
    words.textColor = .secondaryLabelColor
    // The name gives way to the centring (700); the words only to the name's least width.
    words.setContentCompressionResistancePriority(.init(755), for: .horizontal)
    titleLeast.priority = .init(760)
    popOut.onPress = { [weak self] in self?.popOutAction?() }
    close.onPress = { [weak self] in self?.chrome?.close() }
    toolCalls.onPress = { [weak self] in self?.toolCallsAction?() }
    popOut.isHidden = true
    popOut.translatesAutoresizingMaskIntoConstraints = false
    popOutSlot.addSubview(popOut)
    popOutSlot.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      popOut.centerXAnchor.constraint(equalTo: popOutSlot.centerXAnchor),
      popOut.centerYAnchor.constraint(equalTo: popOutSlot.centerYAnchor),
      popOutSlot.widthAnchor.constraint(equalToConstant: 16),
      popOutSlot.heightAnchor.constraint(equalToConstant: 16),
    ])
    close.isHidden = true
    closeSlot.isHidden = true

    // The room between the name (or home) and the pop-out's slot, 8 pt from each: the
    // progress sits in it.
    let room = NSView()
    room.setContentHuggingPriority(.init(1), for: .horizontal)
    room.setContentCompressionResistancePriority(.init(1), for: .horizontal)
    let stack = NSStackView(views: [closeSlot, icon, title, home, room, toolCalls, popOutSlot])
    stack.orientation = .horizontal
    stack.alignment = .centerY
    stack.spacing = 6
    stack.setCustomSpacing(ColumnHeaderLook.closeGap, after: closeSlot)
    stack.setCustomSpacing(8, after: title)
    stack.setCustomSpacing(8, after: home)
    stack.setCustomSpacing(8, after: room)
    stack.edgeInsets = NSEdgeInsets(top: 0, left: 8, bottom: 0, right: 8)
    stack.translatesAutoresizingMaskIntoConstraints = false
    addSubview(stack)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: leadingAnchor),
      stack.trailingAnchor.constraint(equalTo: trailingAnchor),
      stack.topAnchor.constraint(equalTo: topAnchor),
      stack.bottomAnchor.constraint(equalTo: bottomAnchor),
    ])
    buildProgress(in: room)
  }

  /// The close and the drag handle: shown with a chrome.
  private func applyChrome() {
    closeSlot.isHidden = chrome == nil
    guard let chrome else {
      dragHandleView?.isHidden = true
      return
    }
    let handle = dragHandleView ?? ColumnDragHandleView.over(title, in: self)
    dragHandleView = handle
    handle.take(chrome, title: title.stringValue)
    handle.isHidden = false
  }

  /// The progress group: centred on the header below required, inside `room` always.
  private func buildProgress(in room: NSView) {
    progressGroup.setViews([bar, words], in: .leading)
    progressGroup.orientation = .horizontal
    progressGroup.alignment = .centerY
    progressGroup.spacing = 6
    progressGroup.setHuggingPriority(.required, for: .horizontal)
    progressGroup.translatesAutoresizingMaskIntoConstraints = false
    addSubview(progressGroup)
    let centred = progressGroup.centerXAnchor.constraint(equalTo: centerXAnchor)
    centred.priority = .init(700)
    NSLayoutConstraint.activate([
      centred,
      titleLeast,
      progressGroup.centerYAnchor.constraint(equalTo: centerYAnchor),
      progressGroup.leadingAnchor.constraint(greaterThanOrEqualTo: room.leadingAnchor),
      progressGroup.trailingAnchor.constraint(lessThanOrEqualTo: room.trailingAnchor),
    ])
  }

  private func apply() {
    let content = read()
    title.stringValue = content.title
    title.toolTip = content.title
    titleLeast.constant = min(ColumnHeaderLook.titleLeast, title.intrinsicContentSize.width)
    setAccessibilityLabel(content.title)
    icon.image = NSImage(systemSymbolName: content.symbol, accessibilityDescription: nil)
    home.stringValue = content.home ?? ""
    home.toolTip = content.home
    home.isHidden = content.home == nil
    popOutAction = content.popOut
    popOutSlot.isHidden = content.popOut == nil
    toolCallsAction = content.toggleToolCalls
    toolCalls.isHidden = content.toolCallsShown == nil
    if let shown = content.toolCallsShown {
      let name = ToolCallsLook.buttonTitle(shown: shown)
      toolCalls.image = PaneChrome.symbol(
        ToolCallsLook.buttonSymbol(shown: shown), title: name, pointSize: 11)
      toolCalls.toolTip = name
      toolCalls.setAccessibilityLabel(name)
    }
    progress = content.progress
    showProgress()
    if let chrome, let dragHandleView { dragHandleView.take(chrome, title: content.title) }
  }

  private func showProgress() {
    bar.show(progress)
    words.stringValue = progress?.text ?? ""
    words.toolTip = progress?.text
    progressGroup.toolTip = progress?.text
    showWords()
    words.setAccessibilityElement(progress?.fraction == nil)
    scheduleMinute()
  }

  /// The words show with progress, at or above the threshold.
  private func showWords() {
    words.isHidden = progress == nil || isNarrow
  }

  /// Hides or shows the words when the width crosses the threshold, and only then, so the
  /// change never loops the layout.
  override func layout() {
    let narrow = !ColumnHeaderLook.showsProgressWords(width: bounds.width)
    if narrow != isNarrow {
      isNarrow = narrow
      showWords()
    }
    super.layout()
  }

  /// The minute's re-read, only while there is progress to dim and a window to show it.
  private func scheduleMinute() {
    let wanted = progress != nil && window != nil && !isTornDown
    if !wanted {
      minute?.invalidate()
      minute = nil
    } else if minute == nil {
      minute = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
        MainActor.assumeIsolated { self?.bar.show(self?.progress) }
      }
    }
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    scheduleMinute()
  }

  override func hoverChanged() {
    popOut.isHidden = !isHovering
    close.isHidden = !isHovering
  }
}
