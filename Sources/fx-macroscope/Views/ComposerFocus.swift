import AppKit
import SwiftUI

/// When a transcript's own fields (the composer, the question and approval cards) may take
/// the keyboard of their own accord: only the human's clicks and keys move it (fx-agents-arch
/// backlog `20261121074658-macs-focus-stolen`, 22 Nov). Before, a turn ending put the
/// keyboard in the composer whatever held it (the navigator, another field), and a focus
/// request was answered in whichever window held the pane, key or not.
///
/// - **A focus request** (`MicaTranscript.requestFocus`: a navigator click, a switch back)
///   is answered only in the key window, where the click or the switch was; a pane in a
///   window behind the key one leaves that window's keyboard alone. With no key window at
///   all (FXMacroscope isn't frontmost), only in the frontmost of its windows.
/// - **Everything else** (the prompt coming back, a field appearing, a refused message back in
///   the draft) takes the keyboard only when nothing of the human's holds it: the window itself is
///   the first responder; the view that was has left it (a field removed); the keyboard is
///   already in the same pane (the composer and the gate card that replaces it); or no click
///   or key of his has reached the window yet, so its first responder is AppKit's own pick.
@MainActor enum ComposerFocus {
  /// The windows a click or a key of the human's has reached (`watchUserEvents`).
  private static let touched = NSHashTable<NSWindow>.weakObjects()
  private static var monitor: Any?

  /// Starts noting the windows the human's clicks and keys reach; once, for the app's life.
  static func watchUserEvents() {
    guard monitor == nil else { return }
    monitor = NSEvent.addLocalMonitorForEvents(
      matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown]
    ) { event in
      if let window = event.window { MainActor.assumeIsolated { touched.add(window) } }
      return event
    }
  }

  /// Notes that the human acted in `window` (the monitor's job; tests call it for a focus they set).
  static func noteUserEvent(in window: NSWindow) { touched.add(window) }

  /// Whether a focus request may be answered in `window`, `keyWindow` being the app's and
  /// `front` the frontmost of its windows.
  static func answersRequest(
    in window: NSWindow?, keyWindow: NSWindow?, front: NSWindow?
  ) -> Bool {
    guard let window else { return false }
    return window === (keyWindow ?? front)
  }

  /// Whether nothing of the human's holds the keyboard in `window`, so a field in `scope` (its
  /// pane's view) may take it unasked.
  static func isFree(in window: NSWindow?, scope: NSView? = nil) -> Bool {
    guard let window else { return false }
    guard touched.contains(window) else { return true }
    guard let responder = window.firstResponder, responder !== window else { return true }
    guard let view = responder as? NSView else { return false }
    if view.window !== window { return true }
    if let scope, view.isDescendant(of: scope) { return true }
    return false
  }

  /// The pane a field's anchor sits in: its nearest pane root (an AppKit pane, AppKit 3:
  /// `FolderPaneView`) or hosting view (a SwiftUI pane). The pane's own SwiftUI islands
  /// (`PaneIslandHostingView`) don't count: they are parts of the pane, not panes.
  static func scope(of view: NSView?) -> NSView? {
    var next = view?.superview
    while let candidate = next {
      if candidate is ComposerFocusScope { return candidate }
      if String(describing: type(of: candidate)).hasPrefix("NSHostingView") { return candidate }
      next = candidate.superview
    }
    return nil
  }
}

/// An AppKit pane's root: where `ComposerFocus.scope(of:)` stops.
@MainActor protocol ComposerFocusScope: NSView {}

/// The view a SwiftUI field sits in, for `ComposerFocus` to find its window: set as the
/// field's background (`ComposerFocusAnchor`), read when the field would take the keyboard.
@MainActor final class FocusAnchor {
  fileprivate weak var view: NSView?
  var window: NSWindow? { view?.window }
  /// Whether the field is on view: a deck hides its other panes (`isHidden`) but keeps them
  /// in the window, and a hidden pane's field never takes the keyboard.
  private var onView: Bool { view.map { !$0.isHiddenOrHasHiddenAncestor } ?? false }
  private var free: Bool {
    onView && ComposerFocus.isFree(in: window, scope: ComposerFocus.scope(of: view))
  }

  init() { ComposerFocus.watchUserEvents() }
  /// An unasked take that came before the field was in a window (a new pane's composer
  /// appears as its hosting view is built): run as the anchor reaches one, before the window
  /// can be made key and give its first key view the keyboard.
  fileprivate var pending: (@MainActor () -> Void)?

  /// Runs `take` a turn later (so a field that was just replaced has left the window) if a
  /// focus request may be answered here.
  func onRequest(_ take: @escaping @MainActor () -> Void) {
    DispatchQueue.main.async { [weak self] in
      guard let self, self.onView,
        ComposerFocus.answersRequest(
          in: self.window, keyWindow: NSApp.keyWindow, front: NSApp.orderedWindows.first)
      else { return }
      take()
    }
  }

  /// Runs `take` now if nothing holds the keyboard (a field appearing); not yet in a window,
  /// as soon as it is in one.
  func onAppear(_ take: @escaping @MainActor () -> Void) {
    guard window != nil else {
      pending = take
      return
    }
    if free { take() }
  }

  /// Runs `take` a turn later if nothing holds the keyboard then (a state change: the field
  /// the human answered with goes in the same update).
  func ifFree(_ take: @escaping @MainActor () -> Void) {
    DispatchQueue.main.async { [weak self] in
      guard let self, self.free else { return }
      take()
    }
  }

  /// An AppKit field's anchor is the field itself (AppKit 3): call from its
  /// `viewDidMoveToWindow` too, so a take that came early runs.
  func attach(to view: NSView) {
    self.view = view
    movedToWindow()
  }

  fileprivate func movedToWindow() {
    guard let take = pending, window != nil else { return }
    pending = nil
    if free { take() }
  }
}

/// The anchor's view: it tells the anchor when it reaches a window.
private final class FocusAnchorView: NSView {
  weak var anchor: FocusAnchor?

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    anchor?.movedToWindow()
  }
}

/// A zero-size view that tells its `FocusAnchor` where it is.
struct ComposerFocusAnchor: NSViewRepresentable {
  let anchor: FocusAnchor

  func makeNSView(context: Context) -> NSView {
    let view = FocusAnchorView(frame: .zero)
    view.anchor = anchor
    anchor.view = view
    return view
  }

  func updateNSView(_ view: NSView, context: Context) {
    (view as? FocusAnchorView)?.anchor = anchor
    anchor.view = view
  }
}
