import AppKit
import MacsShared
import MacsSharedCore

/// The list's agent filter in the title bar (macs-8, fx-agents-arch
/// `docs/2026-12-02-panel-drag-and-filter-design.md`, D1): a segmented control, Selected,
/// Attention, Active, All Agents and All Files (⌘0 to ⌘4; items 034051, 145201). Files list
/// under All Files only, and hidden files there are View › Visible Items › Show Hidden Files.
///
/// - **AppKit's own control** (160821, fx-agents-arch `docs/2026-12-06-title-bar-design.md`):
///   sized by the system, with no width of its own. It replaced a SwiftUI picker held at
///   300 pt.
/// - **Room at each end** (021404): AppKit sizes a bordered item's glass platter to the
///   item's view, with no room of its own, so the control alone ran to the platter's ends.
///   The item's view is a `Holder`, the control with `padding` either side.
/// - **Not a toolbar item group:** a group's segmented control can't be told its chosen
///   part's colour.
/// - **The chosen part** is the standard blue while the window is key (item 040516); the
///   system's grey otherwise.
/// - The toolbar (`MainWindowToolbar`) keeps it in step with the window's filter.
@MainActor
enum ListFilterControl {
  /// The filters, in the segments' order.
  nonisolated static let filters = AgentFilter.allCases

  /// A segment's tooltip: its name and its key.
  static func help(_ filter: AgentFilter) -> String {
    "\(filter.title) (⌘\(filter.number))"
  }

  /// A new control, a segment per filter, sending `action` to `target` when one is chosen.
  static func make(target: AnyObject?, action: Selector?) -> NSSegmentedControl {
    let control = NSSegmentedControl(
      labels: filters.map(\.title), trackingMode: .selectOne, target: target, action: action)
    control.controlSize = .large
    control.segmentStyle = .automatic
    control.setAccessibilityLabel("Agents")
    for (index, filter) in filters.enumerated() {
      control.setToolTip(help(filter), forSegment: index)
    }
    control.selectedSegmentBezelColor = StandardBlue.nsColor
    return control
  }

  /// Shows `filter` chosen in `control`, enabled or not, blue while `key`. Set only on a
  /// change.
  static func show(_ filter: AgentFilter, enabled: Bool, key: Bool, in control: NSSegmentedControl) {
    let index = filters.firstIndex(of: filter) ?? -1
    if control.selectedSegment != index { control.selectedSegment = index }
    if control.isEnabled != enabled { control.isEnabled = enabled }
    let tint: NSColor? = key ? StandardBlue.nsColor : nil
    if control.selectedSegmentBezelColor != tint { control.selectedSegmentBezelColor = tint }
    control.setAccessibilityValueDescription(filter.accessibilityValue)
  }

  /// The room either side of the control, inside the toolbar's platter: the design's least.
  static let padding: CGFloat = 8
  /// Back's and Forward's height: the holder keeps the filter this high (040408).
  static let height: CGFloat = 36

  /// The toolbar item's view: `control`, at its own size, with `padding` either side, so
  /// the platter AppKit sizes to this view has room at each end.
  final class Holder: NSView {
    let control: NSSegmentedControl

    init(_ control: NSSegmentedControl) {
      self.control = control
      super.init(frame: .zero)
      control.translatesAutoresizingMaskIntoConstraints = false
      addSubview(control)
      NSLayoutConstraint.activate([
        control.leadingAnchor.constraint(equalTo: leadingAnchor, constant: ListFilterControl.padding),
        trailingAnchor.constraint(equalTo: control.trailingAnchor, constant: ListFilterControl.padding),
        control.topAnchor.constraint(equalTo: topAnchor),
        control.bottomAnchor.constraint(equalTo: bottomAnchor),
        heightAnchor.constraint(equalToConstant: ListFilterControl.height),
      ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
  }

  /// The filter of `segment`; nil for none.
  static func filter(at segment: Int) -> AgentFilter? {
    filters.indices.contains(segment) ? filters[segment] : nil
  }
}
