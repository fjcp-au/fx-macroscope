import AppKit
import MacsModel
import MacsTerminal

/// Where a click on a link opens, by its modifier keys, as Safari reads them (045514;
/// fx-agents-arch's `2026-12-06-macs-shortcuts-and-link-clicks-design.md`). Every link in
/// FXMacroscope reads its click through it: the formatted transcript, the markdown viewer and
/// the Mailer pane.
///
/// - **Plain:** as before, in this window (`here`); ⌥ opens the other kind, viewer or editor
/// - **⌘:** the content panel, and the focus stays where it is (Safari's background tab)
/// - **⇧⌘:** the content panel, focused (Safari's active tab)
/// - **⌥⌘, ⌥⇧⌘:** a new window with the item alone, the usual kind (⌥ wins over ⇧)
/// - **⇧ without ⌘** extends a selection and follows no link (`extendSelectionAtPress`), so it
///   never gets here
/// - **⌃:** a click with it is the right-click menu
enum LinkClick: Equatable {
  /// In this window, as a plain click always did: `otherKind` (⌥) the other of viewer and
  /// editor.
  case here(otherKind: Bool)
  /// In a new window, with the item alone (Open in New Window).
  case newWindow
  /// In a new column of the content panel (Open in Content Panel); `focus` moves the
  /// keyboard focus to it.
  case contentPanel(focus: Bool)

  /// A plain click.
  static let plain = LinkClick.here(otherKind: false)

  init(_ flags: NSEvent.ModifierFlags) {
    let flags = flags.intersection([.command, .option, .shift])
    if flags.contains(.command) {
      if flags.contains(.option) {
        self = .newWindow
      } else {
        self = .contentPanel(focus: flags.contains(.shift))
      }
    } else {
      self = .here(otherKind: flags.contains(.option))
    }
  }

  /// The click being handled now, from the keys held.
  @MainActor static var current: LinkClick { LinkClick(NSEvent.modifierFlags) }

  /// Whether a press with these keys follows a link at once, rather than extend the
  /// selection: ⇧⌘ does, ⇧ alone doesn't.
  static func followsAtPress(_ flags: NSEvent.ModifierFlags) -> Bool {
    flags.contains(.command) && !flags.contains(.control)
  }

  /// Whether a press with these keys extends a selection: ⇧ without ⌘.
  static func extendsSelection(_ flags: NSEvent.ModifierFlags) -> Bool {
    flags.contains(.shift) && !flags.contains(.command)
  }

  /// Whether the app a web link (or a file FXMacroscope can't show) opens in comes to the
  /// front: not for a ⌘-click, which leaves it behind, as Safari's background tab.
  var activatesOtherApp: Bool { self != .contentPanel(focus: false) }

  /// Does what the link policy says (`LinkPolicy`, 205003) for this click: a web address
  /// or a document opens in front, or behind for a ⌘-click; anything else is revealed or
  /// refused, whatever the keys.
  @MainActor func perform(_ action: LinkAction, with opener: LinkOpener) {
    opener.perform(action, activates: activatesOtherApp)
  }

  /// The hint line of a link's hover pop-up (085434): what a click on it does, from the
  /// mapping above. `opensInApp` says the link opens in this app (a file of a window's
  /// microspaces); a web address, or a file only another app shows, opens there instead:
  /// in the front for a click, behind for a ⌘-click (`activatesOtherApp`; ⌥⌘ and ⇧⌘
  /// change nothing for it). Both hints always show for a link of that kind. Nil for a
  /// link with no target.
  static func hints(for url: URL?, opensInApp: Bool) -> String? {
    guard url != nil else { return nil }
    return opensInApp
      ? "⌘-click opens in the content area · ⌥⌘-click opens in a new window"
      : "click opens it in the front · ⌘-click opens it behind"
  }
}

/// A text view whose ⌘ press on a link follows it (045514): the markdown viewer's page and
/// the Mailer pane's lines, so ⇧⌘ opens the link instead of extending the selection. A ⇧
/// press on a link extends the selection and follows nothing, which `NSTextView`'s own press
/// doesn't: it follows the link.
///
/// It also shows the link hover pop-up (085434): `hoverContent` says what a link's pop-up
/// holds (nil: none), and the owner sets it. The pill sits at the bottom of the enclosing
/// scroll view, not of the text, so it stays put as the text scrolls.
class LinkPressTextView: NSTextView {
  /// The pop-up for a link of this text; nil, or a nil result, shows none.
  var hoverContent: ((Any) -> LinkHoverContent?)?
  private var madeHover: LinkHover?
  private var hoverArea: NSTrackingArea?
  /// What hides the pop-up when the text moves under a still pointer: the clip view's
  /// bounds (a scroll, the Mailer log's follow of its end) and the text's own edits (a
  /// page reload).
  private var movedObservers: [NSObjectProtocol] = []

  /// The pop-up, made when first wanted, in `hoverHost` as it is then. The tests reach it.
  var hover: LinkHover {
    if let madeHover { return madeHover }
    let made = LinkHover(host: hoverHost)
    madeHover = made
    return made
  }

  isolated deinit {
    movedObservers.forEach(NotificationCenter.default.removeObserver)
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    movedObservers.forEach(NotificationCenter.default.removeObserver)
    movedObservers = []
    // A new window may mean a new host for the pill: made again when wanted.
    madeHover?.hide()
    madeHover = nil
    guard window != nil else { return }
    let hide: @Sendable (Notification) -> Void = { [weak self] _ in
      MainActor.assumeIsolated { self?.madeHover?.hide() }
    }
    let center = NotificationCenter.default
    if let clip = enclosingScrollView?.contentView {
      clip.postsBoundsChangedNotifications = true
      movedObservers.append(
        center.addObserver(
          forName: NSView.boundsDidChangeNotification, object: clip, queue: .main, using: hide))
    }
    if let storage = textStorage {
      movedObservers.append(
        center.addObserver(
          forName: NSTextStorage.didProcessEditingNotification, object: storage, queue: .main,
          using: hide))
    }
  }

  override func mouseDown(with event: NSEvent) {
    madeHover?.hide()
    if followLinkAtPress(event) || extendSelectionAtPress(event) { return }
    super.mouseDown(with: event)
  }

  /// The view the pill sits in: the scroll view round the text, or the text itself.
  var hoverHost: NSView { enclosingScrollView ?? self }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let hoverArea { removeTrackingArea(hoverArea) }
    let area = NSTrackingArea(
      rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
      owner: self, userInfo: nil)
    addTrackingArea(area)
    hoverArea = area
  }

  override func mouseMoved(with event: NSEvent) {
    super.mouseMoved(with: event)
    guard let hoverContent else { return }
    let content = link(under: event).flatMap { hoverContent($0.link) }
    pointer(over: content, atWindowPoint: event.locationInWindow)
  }

  /// The pointer is over `content` (nil: no link) at a point in the window's coordinates.
  func pointer(over content: LinkHoverContent?, atWindowPoint point: NSPoint) {
    hover.pointer(over: content, at: hoverHost.convert(point, from: nil))
  }

  override func mouseExited(with event: NSEvent) {
    super.mouseExited(with: event)
    madeHover?.hide()
  }
}

extension NSTextView {
  /// The link under a mouse event, and its character's index; nil off every link. Read
  /// through `firstRect(forCharacterRange:)`, which works the same under TextKit 1 and 2.
  func link(under event: NSEvent) -> (link: Any, index: Int)? {
    guard let storage = textStorage, storage.length > 0, let window else { return nil }
    let point = convert(event.locationInWindow, from: nil)
    let onScreen = window.convertPoint(toScreen: event.locationInWindow)
    let near = characterIndexForInsertion(at: point)
    for index in [near, near - 1] where index >= 0 && index < storage.length {
      guard let link = storage.attribute(.link, at: index, effectiveRange: nil) else { continue }
      let rect = firstRect(forCharacterRange: NSRange(location: index, length: 1), actualRange: nil)
      if rect.insetBy(dx: -1, dy: -1).contains(onScreen) { return (link, index) }
    }
    return nil
  }

  /// A press with ⌘ held on a link follows it at once (045514), so ⇧⌘ opens the link
  /// instead of extending the selection; true when it did. The text view's `mouseDown`
  /// asks first, and skips `super` on true.
  func followLinkAtPress(_ event: NSEvent) -> Bool {
    guard LinkClick.followsAtPress(event.modifierFlags), let hit = link(under: event) else { return false }
    return delegate?.textView?(self, clickedOnLink: hit.link, at: hit.index) ?? false
  }

  /// A press with ⇧ alone on a link extends the selection to where it landed, and follows
  /// nothing (045514); true when it did. Off a link, `super`'s own ⇧-press extends it.
  func extendSelectionAtPress(_ event: NSEvent) -> Bool {
    guard isSelectable, LinkClick.extendsSelection(event.modifierFlags), link(under: event) != nil else {
      return false
    }
    let target = characterIndexForInsertion(at: convert(event.locationInWindow, from: nil))
    let selected = selectedRange()
    let start = min(selected.location, target)
    let end = max(NSMaxRange(selected), target)
    setSelectedRange(NSRange(location: start, length: end - start))
    return true
  }
}
