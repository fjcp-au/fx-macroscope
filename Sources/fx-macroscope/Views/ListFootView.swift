import AppKit
import MacsModel
import MacsShared
import MacsSharedCore
import MicroProtocol
import Observation

/// Column 1's foot (fl-macs-4, fx-agents-arch's Finder look design): the path bar, then the
/// status strip, both always shown, on the bar material. Built in AppKit under the list by
/// `ListNavigatorController`, which gives the path bar its names from the list's own build.
///
/// - **The path bar** follows the list's refresh (`showPath`).
/// - **The strip** follows the model's usage on its own, and a minute timer, aligned to the
///   minute, redraws its reset times while the foot is in a window.
@MainActor
final class ListFootView: NSView {
  let pathBar: ListPathBar
  let strip: StatusStripView
  private let model: AppModel
  /// The list's window (macs-19): the path bar's and the strip's clicks act on it.
  private let macroWindow: MacroWindow
  private var minuteTimer: Timer?

  init(model: AppModel, window: MacroWindow? = nil) {
    self.model = model
    let part = window ?? model.macroWindow
    macroWindow = part
    // Each click runs within the list's window (leadarch's condition 1).
    let run: @MainActor (@MainActor (AppModel) -> Void) -> Void = { [weak model] act in
      guard let model else { return }
      model.within(part) { act(model) }
    }
    pathBar = ListPathBar { item in run { $0.choosePathPart(item) } }
    strip = StatusStripView(
      showResuming: { run { $0.goTo(.resuming) } },
      showPacer: { run { $0.goTo(.pacer) } })
    super.init(frame: .zero)
    let background = NSVisualEffectView()
    background.material = .headerView
    background.blendingMode = .withinWindow
    background.state = .followsWindowActiveState
    let parts: [NSView] = [background, Self.separator(), pathBar, Self.separator(), strip]
    for part in parts {
      part.translatesAutoresizingMaskIntoConstraints = false
      addSubview(part)
      part.leadingAnchor.constraint(equalTo: leadingAnchor).isActive = true
      part.trailingAnchor.constraint(equalTo: trailingAnchor).isActive = true
    }
    NSLayoutConstraint.activate([
      background.topAnchor.constraint(equalTo: topAnchor),
      background.bottomAnchor.constraint(equalTo: bottomAnchor),
      parts[1].topAnchor.constraint(equalTo: topAnchor),
      pathBar.topAnchor.constraint(equalTo: parts[1].bottomAnchor),
      parts[3].topAnchor.constraint(equalTo: pathBar.bottomAnchor),
      strip.topAnchor.constraint(equalTo: parts[3].bottomAnchor),
      strip.bottomAnchor.constraint(equalTo: bottomAnchor),
    ])
    trackStrip()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  /// The path bar's names, from the list's refresh.
  func showPath(_ items: [ListPathItem]) {
    if pathBar.items != items { pathBar.items = items }
  }

  /// Draws the strip, and again whenever what it reads changes.
  private func trackStrip() {
    withObservationTracking {
      refreshStrip()
    } onChange: { [weak self] in
      Task { @MainActor in self?.trackStrip() }
    }
  }

  private func refreshStrip() {
    let next = model.within(macroWindow) { model.statusStrip(now: Date()) }
    if strip.strip != next { strip.strip = next }
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if window == nil {
      minuteTimer?.invalidate()
      minuteTimer = nil
    } else if minuteTimer == nil {
      refreshStrip()
      minuteTimer = Self.everyMinute { [weak self] in self?.refreshStrip() }
    }
  }

  /// A timer on the main run loop that fires at the start of each minute, as
  /// `TimelineView(.everyMinute)` did.
  static func everyMinute(_ tick: @escaping @MainActor @Sendable () -> Void) -> Timer {
    let now = Date().timeIntervalSinceReferenceDate
    let next = Date(timeIntervalSinceReferenceDate: (now / 60).rounded(.down) * 60 + 60)
    let timer = Timer(fire: next, interval: 60, repeats: true) { _ in
      MainActor.assumeIsolated { tick() }
    }
    RunLoop.main.add(timer, forMode: .common)
    return timer
  }

  private static func separator() -> NSView {
    let line = NSBox()
    line.boxType = .separator
    return line
  }
}

/// The names from the macrospace to the selected row (`AppModel.listPath`), a chevron
/// between, each with its row's icon, in the secondary label colour at Finder's size: a row
/// of borderless buttons. A click on a name selects its row, or makes a name above the
/// list's rows the root (`AppModel.choosePathPart`). A long path shrinks its middle names to
/// their icons, then every name but the last, as Finder's does (`shrinkSteps`, the first step
/// that fits the width); a last name too long even then is cut short in its middle
/// (`squeezable`), so the bar never asks the column for more width. A right-click on a name
/// (or its badge) opens that name's row menu, filled when it opens by `fillMenu`
/// (`ListNavigatorController.fillPathMenu`), as the list's rows are.
@MainActor
final class ListPathBar: NSView, NSMenuDelegate {
  var items: [ListPathItem] = [] {
    didSet { rebuild() }
  }
  /// Fills a name's right-click menu as it opens.
  var fillMenu: ((ListPathItem, NSMenu) -> Void)?
  private let choose: (ListPathItem) -> Void
  private let row = NSStackView()
  private var buttons: [FootButton] = []
  /// Each shrink step's width, measured when the names change.
  private var stepWidths: [CGFloat] = []
  private var shownStep = -1

  static let fontSize: CGFloat = 11
  static let height: CGFloat = 22
  static let padding: CGFloat = 8

  init(choose: @escaping (ListPathItem) -> Void) {
    self.choose = choose
    super.init(frame: .zero)
    clipsToBounds = true
    row.orientation = .horizontal
    row.spacing = 4
    row.translatesAutoresizingMaskIntoConstraints = false
    addSubview(row)
    // The column's width rules: the row never widens it, so this stays below the split
    // view's holding priority. When even the narrowest step is too wide, its names give way
    // (`squeezable`, below this), the last first; what still won't fit is clipped.
    let trailing = row.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -Self.padding)
    trailing.priority = .defaultLow
    NSLayoutConstraint.activate([
      heightAnchor.constraint(equalToConstant: Self.height),
      row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.padding),
      row.centerYAnchor.constraint(equalTo: centerYAnchor),
      trailing,
    ])
    setAccessibilityElement(true)
    setAccessibilityRole(.group)
    setAccessibilityLabel("Path")
    setAccessibilityIdentifier("list-path-bar")
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  /// The names shown as icons alone at each step, widest first: none; the middle ones;
  /// all but the last (the selected row's, or the root's), which always keeps its name.
  static func shrinkSteps(count: Int) -> [Set<Int>] {
    guard count > 1 else { return [[]] }
    var steps: [Set<Int>] = [[]]
    if count > 2 { steps.append(Set(1..<(count - 1))) }
    steps.append(Set(0..<(count - 1)))
    return steps
  }

  /// The first step whose width fits, else the narrowest.
  static func step(fitting width: CGFloat, widths: [CGFloat]) -> Int {
    widths.firstIndex { $0 <= width } ?? max(widths.count - 1, 0)
  }

  /// The step shown now, for the tests.
  var shrinkStep: Int { shownStep }

  /// The right-click menu of the name at `index`, for the tests.
  func menu(at index: Int) -> NSMenu? {
    buttons.indices.contains(index) ? buttons[index].menu : nil
  }

  /// A name's right-click menu, which knows its name. Its items keep the enabling they are
  /// built with (a greyed Close Shell stays greyed), as the tree's row menu's do.
  final class PartMenu: NSMenu {
    let part: ListPathItem

    init(_ part: ListPathItem) {
      self.part = part
      super.init(title: part.name)
      autoenablesItems = false
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) is not used") }
  }

  func menuNeedsUpdate(_ menu: NSMenu) {
    guard let menu = menu as? PartMenu else { return }
    menu.removeAllItems()
    fillMenu?(menu.part, menu)
  }

  private func partMenu(_ item: ListPathItem) -> NSMenu {
    let menu = PartMenu(item)
    menu.delegate = self
    return menu
  }

  private func rebuild() {
    for view in row.arrangedSubviews { view.removeFromSuperview() }
    buttons = []
    for (index, item) in items.enumerated() {
      if index > 0 { row.addArrangedSubview(Self.chevron()) }
      let button = FootButton()
      button.image = Self.icon(item)
      button.font = .systemFont(ofSize: Self.fontSize)
      button.lineBreakMode = .byTruncatingMiddle
      button.contentTintColor = .secondaryLabelColor
      button.imageHugsTitle = true
      button.toolTip =
        item.needsYou > 0 ? "\(item.name)\n\(FavouritesColumnView.needsYouHelp(item.needsYou))" : item.name
      button.setAccessibilityLabel(item.name)
      button.onPress = { [weak self] in self?.choose(item) }
      button.menu = partMenu(item)
      buttons.append(button)
      row.addArrangedSubview(button)
      if item.needsYou > 0 {
        row.setCustomSpacing(3, after: button)
        let badge = NeedsYouBadge(count: item.needsYou, kind: item.needsYouKind)
        badge.toolTip = button.toolTip
        badge.onPress = button.onPress
        badge.menu = button.menu
        row.addArrangedSubview(badge)
      }
    }
    let steps = Self.shrinkSteps(count: items.count)
    squeezable(false)
    stepWidths = steps.map { shrunk in
      apply(shrunk)
      return row.fittingSize.width
    }
    squeezable(true)
    shownStep = -1
    needsLayout = true
  }

  /// Whether the names may be cut short: below the fitting size's compression, so the bar's
  /// fitting width never counts them, and the last name lowest, so it gives way first. Off
  /// while each step's full width is measured.
  private func squeezable(_ on: Bool) {
    let low = NSLayoutConstraint.Priority.fittingSizeCompression.rawValue
    for (index, button) in buttons.enumerated() {
      let priority: NSLayoutConstraint.Priority =
        !on ? .required : .init(index == buttons.count - 1 ? low - 2 : low - 1)
      button.setContentCompressionResistancePriority(priority, for: .horizontal)
    }
  }

  private func apply(_ shrunk: Set<Int>) {
    for (index, button) in buttons.enumerated() {
      let short = shrunk.contains(index)
      button.title = short ? "" : items[index].name
      button.imagePosition = short ? .imageOnly : .imageLeading
    }
  }

  override func layout() {
    super.layout()
    guard !items.isEmpty else { return }
    let step = Self.step(fitting: bounds.width - 2 * Self.padding, widths: stepWidths)
    guard step != shownStep else { return }
    shownStep = step
    apply(Self.shrinkSteps(count: items.count)[step])
    needsLayout = true
  }

  /// A name's icon, the row's own (`ListNameCell.icon`), at the bar's size: a symbol at
  /// the font's size; the macrospace's drawn at `iconSize`; any other image (a file's or
  /// folder's icon, or a named asset that takes no symbol configuration) a copy scaled to
  /// match.
  static func icon(_ item: ListPathItem) -> NSImage? {
    let look = item.look
    guard let image = ListNameCell.icon(look, isFolder: item.isFolder, side: iconSize) else {
      return nil
    }
    if look.iconURL == nil, case .macrospace = look.icon { return image }
    if image.isTemplate,
       let symbol = image.withSymbolConfiguration(.init(pointSize: fontSize, weight: .regular)) {
      return symbol
    }
    let scaled = (image.copy() as? NSImage) ?? image
    scaled.size = NSSize(width: iconSize, height: iconSize)
    return scaled
  }

  static let iconSize: CGFloat = 14

  private static func chevron() -> NSImageView {
    let view = NSImageView()
    view.image = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil)?
      .withSymbolConfiguration(.init(pointSize: fontSize - 3, weight: .semibold))
    view.contentTintColor = .tertiaryLabelColor
    view.setAccessibilityElement(false)
    return view
  }
}

/// The count of agents outside the root that need the human, with the most urgent state's dot,
/// as on the macrospace's favourite: a capsule of faint orange; a click chooses its name.
@MainActor
final class NeedsYouBadge: NSView {
  let count: Int
  let kind: SessionStatusKind?
  var onPress: (() -> Void)?

  static let dot: CGFloat = 6
  static let spacing: CGFloat = 3
  static let padding: CGFloat = 4

  init(count: Int, kind: SessionStatusKind?) {
    self.count = count
    self.kind = kind
    super.init(frame: .zero)
    setContentHuggingPriority(.required, for: .horizontal)
    setContentCompressionResistancePriority(.required, for: .horizontal)
    setAccessibilityElement(true)
    setAccessibilityRole(.staticText)
    setAccessibilityLabel("\(count)")
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  private var text: NSAttributedString {
    NSAttributedString(
      string: "\(count)",
      attributes: [
        .font: NSFont.monospacedDigitSystemFont(ofSize: ListPathBar.fontSize, weight: .regular),
        .foregroundColor: NSColor.secondaryLabelColor,
      ])
  }

  override var intrinsicContentSize: NSSize {
    let size = text.size()
    let dot = kind == nil ? 0 : Self.dot + Self.spacing
    return NSSize(width: ceil(2 * Self.padding + dot + size.width), height: ceil(size.height))
  }

  override func draw(_ dirtyRect: NSRect) {
    NSColor.systemOrange.withAlphaComponent(0.25).setFill()
    NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2).fill()
    var x = Self.padding
    if let kind {
      kind.tone.nsColor.setFill()
      NSBezierPath(ovalIn: NSRect(x: x, y: bounds.midY - Self.dot / 2, width: Self.dot, height: Self.dot)).fill()
      x += Self.dot + Self.spacing
    }
    let label = self.text
    label.draw(at: NSPoint(x: x, y: bounds.midY - label.size().height / 2))
  }

  override func mouseDown(with event: NSEvent) {}

  override func mouseUp(with event: NSEvent) {
    if bounds.contains(convert(event.locationInWindow, from: nil)) { onPress?() }
  }
}

/// The status strip: the words that stay in view at the left (Emergency in red, quota again
/// in green, Resuming), then a slim bar per usage window with its label, % and reset time;
/// when column 1 is too narrow, every window keeps its bar without its label. "No figures
/// yet" when there are none. The tooltip gives each window's figures.
@MainActor
final class StatusStripView: NSView {
  var strip = StatusStrip() {
    didSet { rebuild() }
  }
  private let showResuming: () -> Void
  private let showPacer: () -> Void
  private let row = NSStackView()
  /// Every window's bars in full, and every window's without labels, one shown by the width.
  private var wide: NSView?
  private var narrow: NSView?
  private var wideWidth: CGFloat = 0

  static let height: CGFloat = 22
  static let barWidth: CGFloat = 36

  init(showResuming: @escaping () -> Void, showPacer: @escaping () -> Void) {
    self.showResuming = showResuming
    self.showPacer = showPacer
    super.init(frame: .zero)
    clipsToBounds = true
    row.orientation = .horizontal
    row.spacing = 8
    row.translatesAutoresizingMaskIntoConstraints = false
    addSubview(row)
    let trailing = row.trailingAnchor.constraint(
      lessThanOrEqualTo: trailingAnchor, constant: -ListPathBar.padding)
    trailing.priority = .defaultLow
    NSLayoutConstraint.activate([
      heightAnchor.constraint(equalToConstant: Self.height),
      row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: ListPathBar.padding),
      row.centerYAnchor.constraint(equalTo: centerYAnchor),
      trailing,
    ])
    setAccessibilityElement(true)
    setAccessibilityRole(.group)
    setAccessibilityIdentifier("list-status-strip")
    rebuild()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  /// Whether the narrow bars are shown, for the tests.
  var showsNarrow: Bool { narrow.map { !$0.isHidden } ?? false }

  private func rebuild() {
    for view in row.arrangedSubviews { view.removeFromSuperview() }
    wide = nil
    narrow = nil
    for word in strip.words { row.addArrangedSubview(wordButton(word)) }
    if let placeholder = strip.placeholder {
      let label = Self.label(placeholder, color: .tertiaryLabelColor)
      label.toolTip = strip.help
      row.addArrangedSubview(label)
    } else {
      let wide = barsRow(strip.bars(narrow: false))
      let narrow = barsRow(strip.bars(narrow: true))
      row.addArrangedSubview(wide)
      row.addArrangedSubview(narrow)
      narrow.isHidden = true
      wideWidth = row.fittingSize.width
      self.wide = wide
      self.narrow = narrow
    }
    needsLayout = true
  }

  override func layout() {
    super.layout()
    guard let wide, let narrow else { return }
    let fits = wideWidth <= bounds.width - 2 * ListPathBar.padding
    guard wide.isHidden == fits else { return }
    wide.isHidden = !fits
    narrow.isHidden = fits
    needsLayout = true
  }

  private func barsRow(_ bars: [StatusStrip.Bar]) -> NSView {
    let stack = NSStackView(views: bars.map(barView))
    stack.orientation = .horizontal
    stack.spacing = 10
    stack.toolTip = strip.help
    return stack
  }

  private func barView(_ bar: StatusStrip.Bar) -> NSView {
    let color = bar.level == .normal ? NSColor.secondaryLabelColor : UsageBarView.colour(bar.level)
    let gauge = UsageBarView(
      share: Double(bar.percent ?? 0) / 100, fill: UsageBarView.fill(bar.level), timeGone: bar.timeGone)
    gauge.widthAnchor.constraint(equalToConstant: Self.barWidth).isActive = true
    var views: [NSView] = bar.label.isEmpty ? [] : [Self.label(bar.label, color: color)]
    views += [gauge, Self.label(bar.percent.map { "\($0)%" } ?? "–", color: color, digits: true)]
    if !bar.time.isEmpty { views.append(Self.label(bar.time, color: color, digits: true)) }
    let stack = NSStackView(views: views)
    stack.orientation = .horizontal
    stack.spacing = 4
    stack.identifier = NSUserInterfaceItemIdentifier("strip-bar-\(bar.id)")
    return stack
  }

  private func wordButton(_ word: StatusStrip.Word) -> NSView {
    let button = FootButton()
    var text = word.text
    var color = StandardBlue.nsColor
    var weight = NSFont.Weight.regular
    switch word {
    case .emergency:
      color = .systemRed
      weight = .semibold
      button.onPress = showPacer
      button.setAccessibilityIdentifier("strip-emergency")
    case .quotaAgain:
      color = .systemGreen
      button.onPress = showPacer
      button.setAccessibilityIdentifier("strip-quota-again")
    case .resuming(let badge):
      if let badge { text += " \(badge)" }
      button.onPress = showResuming
      button.setAccessibilityIdentifier("strip-resuming")
    }
    button.attributedTitle = NSAttributedString(
      string: text,
      attributes: [
        .font: NSFont.monospacedDigitSystemFont(ofSize: ListPathBar.fontSize, weight: weight),
        .foregroundColor: color,
      ])
    button.toolTip = word.help
    button.setAccessibilityLabel(word.text)
    return button
  }

  private static func label(_ text: String, color: NSColor, digits: Bool = false) -> NSTextField {
    let label = NSTextField(labelWithString: text)
    label.font =
      digits
      ? .monospacedDigitSystemFont(ofSize: ListPathBar.fontSize, weight: .regular)
      : .systemFont(ofSize: ListPathBar.fontSize)
    label.textColor = color
    label.lineBreakMode = .byClipping
    label.setContentCompressionResistancePriority(.required, for: .horizontal)
    return label
  }
}

/// One window's share as a thin bar, as the Pacer's `UsageBar` draws it: a faint track of
/// the text colour, the used part in `fill`, and a thin white line at the time gone.
@MainActor
final class UsageBarView: NSView {
  let share: Double
  let fill: NSColor
  let timeGone: Double?

  init(share: Double, fill: NSColor, timeGone: Double?) {
    self.share = share
    self.fill = fill
    self.timeGone = timeGone
    super.init(frame: .zero)
    setAccessibilityElement(false)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  override var intrinsicContentSize: NSSize {
    NSSize(width: NSView.noIntrinsicMetric, height: UsageBar.height)
  }

  /// The used part: the standard blue (item 040516), or the level's colour.
  static func fill(_ level: UsageGauge.Level) -> NSColor {
    level == .normal ? StandardBlue.nsColor : colour(level)
  }

  static func colour(_ level: UsageGauge.Level) -> NSColor {
    switch level {
    case .normal: .secondaryLabelColor
    case .warning: .systemOrange
    case .error: .systemRed
    }
  }

  override func draw(_ dirtyRect: NSRect) {
    let bar = NSRect(x: 0, y: bounds.midY - UsageBar.height / 2, width: bounds.width, height: UsageBar.height)
    let radius = bar.height / 2
    NSColor.labelColor.withAlphaComponent(UsageBar.trackOpacity).setFill()
    NSBezierPath(roundedRect: bar, xRadius: radius, yRadius: radius).fill()
    var used = bar
    used.size.width = bar.width * min(max(share, 0), 1)
    fill.setFill()
    NSBezierPath(roundedRect: used, xRadius: radius, yRadius: radius).fill()
    if let gone = timeGone {
      let width = UsageBar.markWidth
      let x = min(max(bar.width * gone - width / 2, 0), bar.width - width)
      NSColor.white.withAlphaComponent(UsageBar.markOpacity).setFill()
      NSRect(x: x, y: bar.minY, width: width, height: bar.height).fill()
    }
  }
}

/// A borderless button at the foot's size that runs a closure.
@MainActor
final class FootButton: NSButton {
  var onPress: (() -> Void)?

  init() {
    super.init(frame: .zero)
    isBordered = false
    bezelStyle = .regularSquare
    target = self
    action = #selector(press)
    setContentHuggingPriority(.required, for: .horizontal)
    setContentCompressionResistancePriority(.required, for: .horizontal)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  @objc private func press() { onPress?() }
}

extension StatusTone {
  /// The tone's colour in AppKit: the row icons' own, from MacsShared's palette, so the two
  /// never drift (since scopekit 12.3.0 Asleep, Ended and Inactive are the opaque idle blue).
  var nsColor: NSColor {
    NSColor(cgColor: RowIconPalette.current().color(self)) ?? .labelColor
  }
}
