import AppKit

/// The main window's columns, each in a container that lets the title bar move the window
/// (110138, arch's 2026-11-29 design): the content runs under the title bar
/// (`.fullSizeContentView`), and a SwiftUI host there takes the click and never moves the
/// window. In the title-bar strip the container takes the click itself: a drag moves the
/// window, a double-click does what System Settings says. Below the strip, and in full
/// screen, everything hits as before. The toolbar's items sit in the title bar's own view,
/// above the content, so they still take their clicks; the column dividers are the split
/// view's, outside every container.
final class TitleBarDragController: NSViewController {
  let child: NSViewController

  init(_ child: NSViewController) {
    self.child = child
    super.init(nibName: nil, bundle: nil)
    addChild(child)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  override func loadView() {
    let container = TitleBarDragView(frame: child.view.frame)
    let content = child.view
    content.translatesAutoresizingMaskIntoConstraints = false
    container.addSubview(content)
    // Pinned, so the column's own sizes (its minimum width) still reach the split view.
    NSLayoutConstraint.activate([
      content.leadingAnchor.constraint(equalTo: container.leadingAnchor),
      content.trailingAnchor.constraint(equalTo: container.trailingAnchor),
      content.topAnchor.constraint(equalTo: container.topAnchor),
      content.bottomAnchor.constraint(equalTo: container.bottomAnchor),
    ])
    view = container
  }
}

/// The container's view: in the title-bar strip it is the hit, and its `mouseDown` moves
/// the window. Below the strip it is the hit only where no view of the column takes the
/// click (an empty area SwiftUI doesn't hit-test), and there a click does nothing: only the
/// title bar moves the window (043535).
final class TitleBarDragView: NSView {
  /// The strip's geometry, in window coordinates: the top of the window's content layout
  /// rect (the strip lies above it), and whether the window is in full screen. Nil: no
  /// window, no strip. Tests set it, with a root view standing in for the window.
  var strip: @MainActor (NSView) -> (contentTop: CGFloat, fullScreen: Bool)? = { view in
    guard let window = view.window else { return nil }
    return (window.contentLayoutRect.maxY, window.styleMask.contains(.fullScreen))
  }

  /// Reads the double-click action at each double-click, as the system does.
  var doubleClickAction: @MainActor () -> TitleBarDoubleClick = { TitleBarDoubleClick.current() }

  /// Moves the window by a mouse-down in the strip; a test's seam.
  lazy var moveWindow: @MainActor (NSEvent) -> Void = { [weak self] event in
    self?.window?.performDrag(with: event)
  }

  /// AppKit never moves the window from the container's background (043535).
  override var mouseDownCanMoveWindow: Bool { false }

  /// A point (in window coordinates) is in the strip: at or above the content layout
  /// rect's top, and not in full screen, where the title bar slides in over the content.
  static func inStrip(_ pointInWindow: NSPoint, contentTop: CGFloat, fullScreen: Bool) -> Bool {
    !fullScreen && pointInWindow.y >= contentTop
  }

  /// `point` is in the superview's coordinates, `contentLayoutRect` in the window's: the
  /// point is converted first.
  private func isInStrip(superviewPoint point: NSPoint) -> Bool {
    guard let superview else { return false }
    return isInStrip(windowPoint: superview.convert(point, to: nil))
  }

  private func isInStrip(windowPoint point: NSPoint) -> Bool {
    guard let strip = strip(self) else { return false }
    return Self.inStrip(point, contentTop: strip.contentTop, fullScreen: strip.fullScreen)
  }

  override func hitTest(_ point: NSPoint) -> NSView? {
    guard let hit = super.hitTest(point) else { return nil }
    return isInStrip(superviewPoint: point) ? self : hit
  }

  override func mouseDown(with event: NSEvent) {
    // Below the strip: an empty area of the column, which never moves the window.
    guard isInStrip(windowPoint: event.locationInWindow) else { return }
    if event.clickCount == 2 {
      if let window { doubleClickAction().perform(on: window) }
    } else if event.clickCount == 1 {
      moveWindow(event)
    }
  }
}

/// The window's title over column 1 (item 20261130022816): since tour finding 55 a label in
/// a toolbar item of its own, which sits in the title bar's own view, above the columns'
/// drag containers. A label there takes the click and never moves the window, though the
/// strip's edges around it do. A local monitor catches a mouse-down on the title label, or
/// on the view holding it, before AppKit does: a drag moves the window, a double-click does
/// what System Settings says. A click inside one of the toolbar's controls (`controls`) is
/// never the title's: under SDK 27 the title bar's hit test can answer with the glass
/// container that holds every item, the title among them, and the monitor then took Back
/// and Forward's clicks as drags (160821). Since Back and Forward are AppKit's own buttons,
/// with no view of ours, a click on any shown control in that container is never the title's
/// either (`holdsControl`).
@MainActor
final class TitleBarTitleDrag {
  /// Reads the double-click action at each double-click, as the system does.
  var doubleClickAction: @MainActor () -> TitleBarDoubleClick = { TitleBarDoubleClick.current() }
  /// The toolbar's controls of our own (the filter): their clicks are their own.
  var controls: @MainActor () -> [NSView] = { [] }
  private weak var window: NSWindow?
  private nonisolated(unsafe) var token: Any?

  init(window: NSWindow) {
    self.window = window
    token = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
      guard let self else { return event }
      return self.handle(event) ? nil : event
    }
  }

  deinit {
    if let token { NSEvent.removeMonitor(token) }
  }

  /// Takes a mouse-down on the window's title: true, it's handled and goes no further.
  func handle(_ event: NSEvent) -> Bool {
    guard let window, event.window === window,
      Self.isOnTitle(event.locationInWindow, in: window, controls: controls())
    else { return false }
    if event.clickCount == 2 {
      doubleClickAction().perform(on: window)
    } else if event.clickCount == 1 {
      window.performDrag(with: event)
    }
    return true
  }

  /// A point (window coordinates) in the strip hits the title bar's own view (not the
  /// columns), on the title or on a view holding it, and lies in none of `controls`.
  static func isOnTitle(_ point: NSPoint, in window: NSWindow, controls: [NSView] = []) -> Bool {
    guard !window.title.isEmpty, let content = window.contentView, let frame = content.superview,
      TitleBarDragView.inStrip(
        point, contentTop: window.contentLayoutRect.maxY,
        fullScreen: window.styleMask.contains(.fullScreen)),
      // The frame view has no superview: its hit test takes window coordinates.
      let hit = frame.hitTest(point), !hit.isDescendant(of: content)
    else { return false }
    return isTitle(hit, at: point, title: window.title, controls: controls)
  }

  /// `hit`, what the title bar's hit test gave at `point` (window coordinates), is the
  /// title's: it is or holds a label showing `title`, and `point` lies in none of the
  /// shown `controls`, nor in a control `hit` holds, whatever view the hit test answered with.
  static func isTitle(_ hit: NSView, at point: NSPoint, title: String, controls: [NSView]) -> Bool {
    holdsTitle(hit, title: title) && !controls.contains { inside($0, point, beside: hit) }
      && !holdsControl(hit, at: point)
  }

  /// A shown control within `view` lies under `point` (window coordinates): AppKit's own
  /// toolbar buttons, Back and Forward among them (160821). A label is not a control.
  static func holdsControl(_ view: NSView, at point: NSPoint) -> Bool {
    view.subviews.contains { sub in
      guard !sub.isHidden else { return false }
      let label = (sub as? NSTextField).map { !$0.isEditable } ?? false
      if sub is NSControl, !label, sub.convert(sub.bounds, to: nil).contains(point) { return true }
      return holdsControl(sub, at: point)
    }
  }

  /// `point` (window coordinates) lies in `control`, shown in the same view tree as `hit`.
  /// A control in another tree (the toolbar's overflow menu, another window) takes no room:
  /// its coordinates are that window's.
  static func inside(_ control: NSView, _ point: NSPoint, beside hit: NSView) -> Bool {
    control.superview != nil && !control.isHiddenOrHasHiddenAncestor
      && root(of: control) === root(of: hit)
      && control.convert(control.bounds, to: nil).contains(point)
  }

  /// The top of `view`'s tree: a window's frame view, once it is in one.
  static func root(of view: NSView) -> NSView {
    var top = view
    while let up = top.superview { top = up }
    return top
  }

  /// `view` is, or holds, a label showing `title`.
  static func holdsTitle(_ view: NSView, title: String) -> Bool {
    if let field = view as? NSTextField, !field.isEditable, field.stringValue == title { return true }
    return view.subviews.contains { holdsTitle($0, title: title) }
  }
}

/// What a double-click on the title bar does, from System Settings' "Double-click a
/// window's title bar to" (Desktop & Dock), read from the global defaults.
enum TitleBarDoubleClick: Equatable {
  case zoom
  case fill
  case minimize
  case nothing

  /// With neither key set (no choice ever made in System Settings): zoom, macOS's
  /// long-standing default. Not confirmed on macOS 27 (`docs/hard-won-knowledge.md`).
  static let systemDefault = TitleBarDoubleClick.zoom

  /// `AppleActionOnDoubleClick` (`Maximize`, `Fill` from macOS 15, `Minimize`, `None`);
  /// absent, the legacy `AppleMiniaturizeOnDoubleClick`; absent too, the default.
  static func action(actionOnDoubleClick: String?, miniaturizeOnDoubleClick: Bool?) -> TitleBarDoubleClick {
    switch actionOnDoubleClick {
    case "Maximize": return .zoom
    case "Fill": return .fill
    case "Minimize": return .minimize
    case "None": return .nothing
    default: return miniaturizeOnDoubleClick == true ? .minimize : systemDefault
    }
  }

  /// The action the global defaults name now.
  static func current(_ defaults: UserDefaults = .standard) -> TitleBarDoubleClick {
    let global = defaults.persistentDomain(forName: UserDefaults.globalDomain) ?? [:]
    return action(
      actionOnDoubleClick: global["AppleActionOnDoubleClick"] as? String,
      miniaturizeOnDoubleClick: global["AppleMiniaturizeOnDoubleClick"] as? Bool)
  }

  @MainActor
  func perform(on window: NSWindow) {
    switch self {
    case .zoom: window.performZoom(nil)
    case .fill:
      guard let screen = window.screen else { return }
      window.setFrame(screen.visibleFrame, display: true, animate: true)
    case .minimize: window.performMiniaturize(nil)
    case .nothing: break
    }
  }
}
