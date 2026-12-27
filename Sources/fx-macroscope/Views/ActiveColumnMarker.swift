import AppKit
import SwiftUI

/// Marks a column of the content panel, as its background, for Close Column (macs-8,
/// `AppModel+CloseColumn.swift`): a click in it (any button) makes it its window's active
/// column (`activate`); a click in the window's content in no column, the navigation or the
/// side panel, makes none active (`deactivate`).
///
/// - **It never takes a click:** a window-wide monitor (`ActiveColumnClicks`) sees each
///   mouse-down first and passes it on.
/// - **A column not drawn** (a spilled tab behind another, `shown` false) is never hit.
/// - **`focus`** (a ⇧⌘-clicked link, 045514): once drawn, the column's first view that
///   takes typing gets the keyboard focus, then `focused` clears the request.
struct ActiveColumnMarker: NSViewRepresentable {
  var shown = true
  let activate: @MainActor () -> Void
  let deactivate: @MainActor () -> Void
  var focus = false
  var focused: @MainActor () -> Void = {}

  func makeNSView(context: Context) -> ActiveColumnMarkerView {
    let view = ActiveColumnMarkerView()
    apply(to: view)
    return view
  }

  func updateNSView(_ view: ActiveColumnMarkerView, context: Context) {
    apply(to: view)
  }

  /// Hands `view` the marker's settings; a `focus` request starts the view's tries.
  func apply(to view: ActiveColumnMarkerView) {
    view.shown = shown
    view.activate = activate
    view.deactivate = deactivate
    view.focused = focused
    if focus { view.takeFocus() }
  }
}

/// The marker's view: it joins `ActiveColumnClicks` while it is in a window.
final class ActiveColumnMarkerView: NSView {
  var shown = true
  var activate: @MainActor () -> Void = {}
  var deactivate: @MainActor () -> Void = {}
  var focused: @MainActor () -> Void = {}
  /// Tries left to give the column the focus: its view may not be drawn yet.
  private var focusTries = 0
  static let focusTryLimit = 10
  /// Whether it is still trying to give its column the focus (a test's look).
  var takingFocus: Bool { focusTries > 0 }

  /// Gives the column's first view that takes typing the keyboard focus, trying again
  /// while its content is still being drawn; `focused` once done or given up.
  func takeFocus() {
    guard focusTries == 0 else { return }
    focusTries = Self.focusTryLimit
    tryFocus()
  }

  private func tryFocus() {
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
      MainActor.assumeIsolated {
        guard let self, self.focusTries > 0 else { return }
        self.focusTries -= 1
        if let window = self.window, let root = window.contentView,
          let target = Self.focusTarget(in: root, within: root.convert(self.bounds, from: self))
        {
          window.makeFirstResponder(target)
          self.focusTries = 0
        }
        if self.focusTries == 0 {
          self.focused()
        } else {
          self.tryFocus()
        }
      }
    }
  }

  /// The view a column's focus goes to: under `root`, inside `frame` (in `root`'s
  /// coordinates), shown, and taking the focus; a text view first (an editor's, a
  /// viewer's page, an agent's composer), else the first that takes it.
  static func focusTarget(in root: NSView, within frame: NSRect) -> NSView? {
    var first: NSView?
    var stack: [NSView] = [root]
    while !stack.isEmpty {
      let view = stack.removeFirst()
      if view.isHidden { continue }
      if view !== root, view.acceptsFirstResponder {
        let rect = root.convert(view.bounds, from: view)
        if rect.width > 0, rect.height > 0, frame.contains(NSPoint(x: rect.midX, y: rect.midY)) {
          if view is NSTextView { return view }
          if first == nil { first = view }
        }
      }
      stack.append(contentsOf: view.subviews)
    }
    return first
  }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if window == nil {
      ActiveColumnClicks.shared.remove(self)
    } else {
      ActiveColumnClicks.shared.add(self)
    }
  }

  /// Whether a click at `point`, in window coordinates, lands in this column.
  func contains(windowPoint point: NSPoint) -> Bool {
    shown && !isHiddenOrHasHiddenAncestor && bounds.contains(convert(point, from: nil))
  }
}

/// The markers in windows, and the one monitor that tells them of each mouse-down.
@MainActor
final class ActiveColumnClicks {
  static let shared = ActiveColumnClicks()
  private let markers = NSHashTable<ActiveColumnMarkerView>.weakObjects()
  private nonisolated(unsafe) var token: Any?

  func add(_ marker: ActiveColumnMarkerView) {
    markers.add(marker)
    guard token == nil else { return }
    token = NSEvent.addLocalMonitorForEvents(
      matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
    ) { [weak self] event in
      self?.clicked(event)
      return event
    }
  }

  func remove(_ marker: ActiveColumnMarkerView) {
    markers.remove(marker)
  }

  /// A mouse-down in a window's content: its markers decide.
  private func clicked(_ event: NSEvent) {
    guard let window = event.window, window.contentLayoutRect.contains(event.locationInWindow) else { return }
    Self.route(markers.allObjects.filter { $0.window === window }, at: event.locationInWindow)
  }

  /// The marker a click at `point` (window coordinates) lands in becomes active; with none,
  /// the window has no active column. Markers of one window share its `deactivate`.
  static func route(_ markers: [ActiveColumnMarkerView], at point: NSPoint) {
    if let hit = markers.first(where: { $0.contains(windowPoint: point) }) {
      hit.activate()
    } else {
      markers.first?.deactivate()
    }
  }
}
