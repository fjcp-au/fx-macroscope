import AppKit
import MacroHarness
import MacsModel

/// A row's cell in the list's Progress column (item 074815): the agent's progress in words
/// (`HarnessAgentProgress.text`, e.g. "4 of 10 · steps"; a label alone without a total), in
/// the caption font and secondary grey, as Working In's cell draws. The bar itself is the
/// last thing in the Name cell. A long text truncates with "…"; a stale one is fainter, as
/// its bar is, and the help says so.
final class ListProgressCell: NSTableCellView {
  static let identifier = NSUserInterfaceItemIdentifier("cell.progress")
  /// The text's margin on each side.
  static let margin: CGFloat = 4
  static var font: NSFont { NSFont.preferredFont(forTextStyle: .caption1) }

  /// The progress shown; nil leaves the cell blank.
  private(set) var progress: HarnessAgentProgress?
  /// Turns the text stale on its own, each minute, while there is one in a window.
  private let tick = ListMinuteTick()

  override init(frame: NSRect) {
    super.init(frame: frame)
    identifier = Self.identifier
    let label = NSTextField(labelWithString: "")
    label.font = Self.font
    label.textColor = .secondaryLabelColor
    label.lineBreakMode = .byTruncatingTail
    label.cell?.truncatesLastVisibleLine = true
    label.translatesAutoresizingMaskIntoConstraints = false
    addSubview(label)
    NSLayoutConstraint.activate([
      label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.margin),
      label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -Self.margin),
      label.centerYAnchor.constraint(equalTo: centerYAnchor),
    ])
    label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    textField = label
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  /// Shows `progress` as it reads at `now`.
  func show(_ progress: HarnessAgentProgress?, now: Date = Date()) {
    self.progress = progress
    showWords(now: now)
    runTick()
  }

  /// The words, fainter when stale, and the help.
  private func showWords(now: Date) {
    let words = progress?.text ?? ""
    if textField?.stringValue != words { textField?.stringValue = words }
    let stale = progress?.isStale(now: now) ?? false
    textField?.textColor = stale ? .tertiaryLabelColor : .secondaryLabelColor
    toolTip = progress?.help(now: now)
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    runTick()
  }

  private func runTick() {
    tick.run(window != nil && progress != nil) { [weak self] in self?.showWords(now: Date()) }
  }

  /// The width that shows `words` whole, with the cell's margins.
  static func fittingWidth(_ words: String) -> CGFloat {
    (words as NSString).size(withAttributes: [.font: font]).width.rounded(.up) + 2 * margin
  }
}

/// Each minute's tick for a list cell that shows a progress (item 074815): it runs only
/// while the cell is in a window and has one, so a bar and its words turn stale on their
/// own, as the slot's `TimelineView(.everyMinute)` did.
@MainActor
final class ListMinuteTick {
  private var timer: Timer?

  /// Calls `tick` at the start of each minute while `running`; stops it otherwise.
  func run(_ running: Bool, tick: @escaping @MainActor @Sendable () -> Void) {
    guard running else {
      timer?.invalidate()
      timer = nil
      return
    }
    if timer == nil { timer = ListFootView.everyMinute(tick) }
  }

  /// Whether the tick runs.
  var isRunning: Bool { timer != nil }
}
