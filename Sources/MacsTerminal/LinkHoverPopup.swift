import AppKit

/// What a hover pop-up says (085434): where a link goes, what a click on it does, and
/// optionally a status line (085313's "missing", drawn in red; nothing here sets it).
package struct LinkHoverContent: Equatable {
  /// The URL, or the local path.
  package var target: String
  /// What a click does (`LinkClick.hints(for:opensInApp:)`); nil for none.
  package var hints: String?
  /// A line between the two, in the status colour; nil for none.
  package var status: String?

  package init(target: String, hints: String? = nil, status: String? = nil) {
    self.target = target
    self.hints = hints
    self.status = status
  }
}

/// The small pill at a view's bottom-left that shows a link's target and the click hints,
/// as Safari shows a link's address (085434, D1). One view for every view that has links.
///
/// - **It takes no events:** `hitTest` gives nil, so it never blocks a click
/// - **Look:** the caption font and secondary label colour on a material, with a corner
///   radius; it follows light and dark mode
/// - **A long target** is shortened in the middle (`shortened`), so the start and the file
///   name show (D3)
@MainActor
package final class LinkHoverPopup: NSView {
  /// Inset from the host's edge.
  package static let inset: CGFloat = 8
  /// Padding inside the pill.
  package static let padding = NSSize(width: 8, height: 5)
  package static let cornerRadius: CGFloat = 6
  /// What a label's cell takes from its text's width, both sides together, with some to
  /// spare.
  package static let cellInset: CGFloat = 6
  package static var font: NSFont { NSFont.preferredFont(forTextStyle: .caption1) }

  private let material = NSVisualEffectView()
  private let targetLabel = LinkHoverPopup.label()
  private let statusLabel = LinkHoverPopup.label()
  private let hintsLabel = LinkHoverPopup.label()
  /// The content shown now.
  package private(set) var content: LinkHoverContent?

  package override init(frame: NSRect) {
    super.init(frame: frame)
    material.material = .popover
    material.blendingMode = .withinWindow
    material.state = .active
    material.wantsLayer = true
    material.layer?.cornerRadius = Self.cornerRadius
    material.layer?.masksToBounds = true
    addSubview(material)
    statusLabel.textColor = .systemRed
    for label in [targetLabel, statusLabel, hintsLabel] { addSubview(label) }
  }

  @available(*, unavailable)
  package required init?(coder: NSCoder) { fatalError("not used") }

  private static func label() -> NSTextField {
    let label = NSTextField(labelWithString: "")
    label.font = font
    label.textColor = .secondaryLabelColor
    label.lineBreakMode = .byClipping
    label.isSelectable = false
    return label
  }

  /// A hover pop-up never takes a click.
  package override func hitTest(_ point: NSPoint) -> NSView? { nil }

  package override var isOpaque: Bool { false }

  /// The lines, each with its text, from the content.
  private func lines(of content: LinkHoverContent) -> [(label: NSTextField, text: String)] {
    var lines: [(label: NSTextField, text: String)] = [(targetLabel, content.target)]
    if let status = content.status { lines.append((statusLabel, status)) }
    if let hints = content.hints { lines.append((hintsLabel, hints)) }
    return lines
  }

  /// Shows `content` in a pill at most `maxWidth` wide, and sizes the view to it.
  package func show(_ content: LinkHoverContent, maxWidth: CGFloat) {
    self.content = content
    let room = max(maxWidth - 2 * Self.padding.width, 40)
    let lines = lines(of: content)
    for label in [targetLabel, statusLabel, hintsLabel] { label.isHidden = true }
    var widest: CGFloat = 0
    var y = Self.padding.height
    // Top to bottom: the target, the status, the hints; frames count from the bottom.
    let lineHeight = ceil(Self.font.boundingRectForFont.height)
    for (label, text) in lines.reversed() {
      // A label's cell insets its text a little each side: measure the label itself, and
      // shorten against the room less that inset.
      let shown =
        label === targetLabel
        ? Self.shortened(text, toFit: room - Self.cellInset, font: Self.font) : text
      label.stringValue = shown
      label.isHidden = false
      let fitted = label.sizeThatFits(
        NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude))
      let width = min(ceil(fitted.width), room)
      label.frame = NSRect(x: Self.padding.width, y: y, width: width, height: lineHeight)
      widest = max(widest, width)
      y += lineHeight
    }
    let size = NSSize(width: widest + 2 * Self.padding.width, height: y + Self.padding.height)
    setFrameSize(size)
    material.frame = bounds
  }

  // MARK: Text

  package static func width(of text: String, font: NSFont) -> CGFloat {
    ceil((text as NSString).size(withAttributes: [.font: font]).width)
  }

  /// `text` shortened in the middle with "…" until it fits `width`: the start stays, and
  /// the tail with it, at least the last path component while it can (D3).
  package static func shortened(_ text: String, toFit width: CGFloat, font: NSFont) -> String {
    if self.width(of: text, font: font) <= width { return text }
    let characters = Array(text)
    let nameCount = (text as NSString).lastPathComponent.count
    var head = characters.count / 2
    var tail = characters.count - head
    func joined() -> String {
      String(characters.prefix(head)) + "…" + String(characters.suffix(tail))
    }
    // Take from the start or from the directories before the name, whichever is longer;
    // the name itself goes last.
    while head + tail > 2, self.width(of: joined(), font: font) > width {
      let extra = max(tail - nameCount, 0)
      if head > 1, head >= extra {
        head -= 1
      } else if extra > 0 {
        tail -= 1
      } else if head > 1 {
        head -= 1
      } else {
        tail -= 1
      }
    }
    return joined()
  }

  // MARK: Placement

  /// Whether the pill sits at the host's bottom-right: it moves there while the pointer is
  /// in the bottom-left corner, so it is never under the pointer. It flips right when the
  /// pointer enters the zone of the pill's size plus a margin, and back only when the
  /// pointer leaves a zone `hysteresis` larger (D1: no flip at the edge).
  package static func isOnRight(
    pointer: NSPoint, in bounds: NSRect, size: NSSize, wasOnRight: Bool
  ) -> Bool {
    let margin: CGFloat = 8
    let zone = NSRect(
      x: bounds.minX, y: bounds.minY,
      width: size.width + inset + margin, height: size.height + inset + margin)
    if wasOnRight { return zone.insetBy(dx: -hysteresis, dy: -hysteresis).contains(pointer) }
    return zone.contains(pointer)
  }

  /// How much larger the zone is that keeps the pill on the right.
  package static let hysteresis: CGFloat = 24

  /// The pill's origin in `bounds` for the side it is on.
  package static func origin(in bounds: NSRect, size: NSSize, onRight: Bool) -> NSPoint {
    NSPoint(
      x: onRight ? bounds.maxX - inset - size.width : bounds.minX + inset,
      y: bounds.minY + inset)
  }
}

/// Shows and hides a `LinkHoverPopup` for a view that has links (085434): the driver
/// says which link the pointer is over, and this shows the pop-up after `delay` (D2).
///
/// - **One link to another:** the text changes at once, with no hide and show
/// - **Gone at once:** the pointer leaves the links, the view scrolls (the driver calls
///   `hide()`), or a key, a click or a scroll wheel event comes (a local monitor, held
///   only while there is something to hide)
/// - **No pop-up while a mouse button is down:** a selection or a drag
@MainActor
package final class LinkHover {
  /// The delay before the pop-up shows: one constant, changed here only (D2).
  package static let delay: TimeInterval = 0.3

  package let popup = LinkHoverPopup()
  private weak var host: NSView?
  /// The content waiting for the delay.
  package private(set) var pending: LinkHoverContent?
  /// The content on show.
  package private(set) var shown: LinkHoverContent?
  private var onRight = false
  private var lastPointer = NSPoint.zero
  private var cancelTimer: (() -> Void)?
  private var monitor: Any?

  /// Runs `action` after `seconds`, and returns what cancels it. A test replaces it.
  package var schedule: (TimeInterval, @escaping @MainActor @Sendable () -> Void) -> () -> Void = { seconds, action in
    let timer = Timer(timeInterval: seconds, repeats: false) { _ in
      MainActor.assumeIsolated { action() }
    }
    RunLoop.main.add(timer, forMode: .common)
    return { timer.invalidate() }
  }

  /// Whether a mouse button is down. A test replaces it.
  package var buttonIsDown: () -> Bool = { NSEvent.pressedMouseButtons != 0 }

  package init(host: NSView) {
    self.host = host
  }

  /// The monitor goes with this.
  isolated deinit {
    if let monitor { NSEvent.removeMonitor(monitor) }
    cancelTimer?()
    popup.removeFromSuperview()
  }

  /// The pointer is over `content` (nil: over no link) at `point`, in the host's coordinates.
  package func pointer(over content: LinkHoverContent?, at point: NSPoint) {
    lastPointer = point
    guard let content, !buttonIsDown() else { return hide() }
    if shown != nil {
      // Moving on within or between links: change the text in place.
      if shown != content { present(content) } else { place() }
      return
    }
    if pending == content { return }
    cancelTimer?()
    pending = content
    watchForHideEvents()
    cancelTimer = schedule(Self.delay) { [weak self] in
      guard let self, let pending = self.pending else { return }
      self.cancelTimer = nil
      self.present(pending)
    }
  }

  /// The pop-up goes, and anything waiting.
  package func hide() {
    cancelTimer?()
    cancelTimer = nil
    pending = nil
    shown = nil
    onRight = false
    popup.removeFromSuperview()
    if let monitor { NSEvent.removeMonitor(monitor) }
    monitor = nil
  }

  private func present(_ content: LinkHoverContent) {
    guard let host else { return hide() }
    shown = content
    pending = content
    popup.show(content, maxWidth: host.bounds.width - 2 * LinkHoverPopup.inset)
    if popup.superview !== host { host.addSubview(popup) }
    place()
  }

  private func place() {
    guard let host else { return }
    onRight = LinkHoverPopup.isOnRight(
      pointer: lastPointer, in: host.bounds, size: popup.frame.size, wasOnRight: onRight)
    popup.setFrameOrigin(
      LinkHoverPopup.origin(in: host.bounds, size: popup.frame.size, onRight: onRight))
  }

  private func watchForHideEvents() {
    guard monitor == nil else { return }
    monitor = NSEvent.addLocalMonitorForEvents(
      matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]
    ) { [weak self] event in
      MainActor.assumeIsolated { self?.hide() }
      return event
    }
  }
}
