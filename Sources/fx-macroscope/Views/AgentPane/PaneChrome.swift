import AppKit
import FXLog
import MacroHarness
import MacsSharedSwiftUI
import Observation

/// The small AppKit pieces the agent pane's chrome shares (AppKit 3, item 113357): the
/// header (`PaneHeaderView`), the tab strip (`PanelTabStrip`) and the pane itself
/// (`FolderPaneView`). Nothing here tracks the pointer's moves: hover is enter and exit
/// only, so a pointer over the pane costs no more than one at rest.
enum PaneChrome {
  /// The chrome's text: callout, as the SwiftUI headers had.
  static var font: NSFont { NSFont.preferredFont(forTextStyle: .callout) }
  static var boldFont: NSFont { NSFont.boldSystemFont(ofSize: font.pointSize) }
  static var captionFont: NSFont { NSFont.preferredFont(forTextStyle: .caption1) }

  /// A one-line label, its middle cut short (a name), or its tail (words).
  @MainActor static func label(_ text: String = "", middle: Bool = true) -> NSTextField {
    let label = NSTextField(labelWithString: text)
    label.lineBreakMode = middle ? .byTruncatingMiddle : .byTruncatingTail
    label.maximumNumberOfLines = 1
    label.font = font
    label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    label.setContentHuggingPriority(.defaultHigh, for: .horizontal)
    return label
  }

  /// A symbol at the size a small borderless button wears (`.caption2.weight(.semibold)`).
  static func symbol(_ name: String, title: String, pointSize: CGFloat = 9) -> NSImage? {
    NSImage(systemSymbolName: name, accessibilityDescription: title)?
      .withSymbolConfiguration(.init(pointSize: pointSize, weight: .semibold))
  }
}

/// A borderless symbol button that runs a closure.
@MainActor
final class PaneChromeButton: NSButton {
  var onPress: (() -> Void)?

  init(symbol: String, title: String, pointSize: CGFloat = 9) {
    super.init(frame: .zero)
    image = PaneChrome.symbol(symbol, title: title, pointSize: pointSize)
    imagePosition = .imageOnly
    isBordered = false
    bezelStyle = .regularSquare
    contentTintColor = .secondaryLabelColor
    toolTip = title
    setAccessibilityLabel(title)
    target = self
    action = #selector(press)
    setContentHuggingPriority(.required, for: .horizontal)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  @objc private func press() { onPress?() }
}

/// A view that knows when the pointer is over it: enter and exit only, never its moves.
@MainActor
class PaneHoverView: NSView {
  private(set) var isHovering = false
  private var area: NSTrackingArea?

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let area { removeTrackingArea(area) }
    let area = NSTrackingArea(
      rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
      owner: self, userInfo: nil)
    addTrackingArea(area)
    self.area = area
  }

  override func mouseEntered(with event: NSEvent) { setHovering(true) }
  override func mouseExited(with event: NSEvent) { setHovering(false) }

  private func setHovering(_ hovering: Bool) {
    guard hovering != isHovering else { return }
    isHovering = hovering
    hoverChanged()
  }

  /// Override to show or hide what only shows on hover.
  func hoverChanged() {}
}

/// An agent's progress (`set-progress`) as a still bar, the AppKit twin of scopekit's
/// `AgentProgressBar`: a track and a fill in the accent colour, or dimmed when `stale`.
/// Hidden without a fraction.
@MainActor
final class PaneProgressBar: NSView {
  let barWidth: CGFloat
  private var fraction: Double?
  private var stale = false

  init(width: CGFloat) {
    barWidth = width
    super.init(frame: .zero)
    isHidden = true
    setAccessibilityElement(true)
    setAccessibilityRole(.progressIndicator)
    setAccessibilityLabel("Progress")
    setContentHuggingPriority(.required, for: .horizontal)
    setContentCompressionResistancePriority(.required, for: .horizontal)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  override var intrinsicContentSize: NSSize { NSSize(width: barWidth, height: 4) }

  /// Shows `progress` as it reads at `now`.
  func show(_ progress: HarnessAgentProgress?, now: Date = Date()) {
    let fraction = progress?.fraction
    let stale = progress?.isStale(now: now) ?? false
    isHidden = fraction == nil
    toolTip = progress?.help(now: now)
    setAccessibilityValue(progress?.spokenWithStaleness(now: now))
    guard fraction != self.fraction || stale != self.stale else { return }
    self.fraction = fraction
    self.stale = stale
    needsDisplay = true
  }

  override func draw(_ dirtyRect: NSRect) {
    guard let fraction else { return }
    let track = NSRect(x: 0, y: (bounds.height - 4) / 2, width: barWidth, height: 4)
    NSColor.secondaryLabelColor.withAlphaComponent(stale ? 0.125 : 0.25).setFill()
    NSBezierPath(roundedRect: track, xRadius: 2, yRadius: 2).fill()
    var fill = track
    fill.size.width = AgentProgressBar.fillWidth(fraction: fraction, width: barWidth)
    guard fill.width > 0 else { return }
    // Blue, fresh or stale, as scopekit's `AgentProgressBar` (134426); stale at half strength.
    StandardBlue.nsColor.withAlphaComponent(stale ? 0.5 : 1).setFill()
    NSBezierPath(roundedRect: fill, xRadius: 2, yRadius: 2).fill()
  }
}

/// A plain one-point line between the pane's parts (SwiftUI's `Divider`), in `color`: the
/// system's separator unless its pane sets one (the transcript's bar: `backgroundRule`).
@MainActor
final class PaneSeparator: NSView {
  var color = NSColor.separatorColor { didSet { needsDisplay = true } }

  override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 1) }

  override func draw(_ dirtyRect: NSRect) {
    color.setFill()
    bounds.fill(using: .sourceOver)
  }
}

private let paneObserveLog = FXLog.Logger(category: "pane")

/// Runs `apply` now and again whenever what it read changes (Observation), on the main
/// queue, until `isTornDown` says stop. The pane's AppKit views redraw this way, as the
/// transcript's do.
/// A viewer panel passes its file as `label`, and its end is logged at info (070947).
@MainActor
func paneObserve(
  _ isTornDown: @escaping @MainActor @Sendable () -> Bool,
  label: String? = nil,
  _ apply: @escaping @MainActor @Sendable () -> Void
) {
  guard !isTornDown() else {
    if let label { paneObserveLog.info("pane observation ended: torn down: \(label)") }
    return
  }
  withObservationTracking {
    apply()
  } onChange: {
    DispatchQueue.main.async {
      MainActor.assumeIsolated {
        paneObserve(isTornDown, label: label, apply)
      }
    }
  }
}
