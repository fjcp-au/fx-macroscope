import AppKit
import SwiftTerm

/// The pointing hand over a link the terminal would open on a click, in a SwiftTerm view.
///
/// `LinkPointer` (the SwiftUI side) can't reach these views, and SwiftTerm 1.99 offers no
/// hover callback: its `mouseMoved`, `cursorUpdate` and `resetCursorRects` are `public`,
/// not `open`, so a subclass can't override them, and the link under the pointer
/// (`linkHighlightRange`) is internal. What is public is `Terminal.link(at:mode:)`, the
/// view's `linkHighlightMode`, and the view's size, so this does the hit test itself:
///
/// - a local event monitor for pointer moves and modifier changes; each move looks up the
///   link under the pointer for the hover pop-up (085434), so a move costs a lookup under
///   the terminal's lock. Nothing runs while the pointer is still and the modifiers don't
///   change, except `refresh()`: output or a scroll can move a link under a still pointer
/// - the pointer's cell, from the view's own cell size (`getOptimalFrameSize`)
/// - a lookup of the link there, in the mode a click would use
/// - the hover pop-up over a link, with or without ⌘ (`hoverContent`)
/// - `NSCursor.pointingHand` while there is one; the iBeam (the view's own cursor) when
///   the hand has to go, because the pointer moved off the link or ⌘ was let go
///
/// A click opens a link by the view's `linkHighlightMode` (the default,
/// `.hoverWithModifier`, wants ⌘ held), so the hand follows the same rule: see `lookup`.
/// Each terminal view gets one; the owner keeps it, and releasing it removes the monitor.
@MainActor
package final class TerminalLinkPointer {
  private weak var view: TerminalView?
  private var monitor: LocalEventMonitor?
  /// The hover pop-up (085434): the target and what a click does, over a link whatever
  /// the modifiers (the hint says when ⌘ is wanted).
  private(set) var hover: LinkHover?
  /// The directory a relative path resolves against (nil: a remote session).
  package var workingDirectory: () -> String? = { nil }
  /// The hand is showing (set by this, over a link).
  private(set) var isPointing = false

  /// Every terminal view being watched, held weakly: what `isOverTerminal` asks.
  private static let watched = NSHashTable<NSView>.weakObjects()

  /// Whether this mouse event is over a terminal that is on screen, by the views' frames
  /// (no hit test). The app's mouse-move rate cap (a round 7 variant, `MouseMoveCap`)
  /// leaves such an event alone.
  package static func isOverTerminal(_ event: NSEvent) -> Bool {
    guard let window = event.window else { return false }
    return watched.allObjects.contains { view in
      view.window === window && !view.isHiddenOrHasHiddenAncestor
        && view.convert(view.bounds, to: nil).contains(event.locationInWindow)
    }
  }

  package init(watching view: TerminalView) {
    self.view = view
    Self.watched.add(view)
    hover = LinkHover(host: view)
    // SwiftTerm tells its delegate of changed rows only with this on (it is off by
    // default): `refresh()` needs them, for a clear or a full-screen redraw.
    view.notifyUpdateChanges = true
    monitor = LocalEventMonitor(matching: [.mouseMoved, .flagsChanged]) { [weak self] event in
      MainActor.assumeIsolated { self?.update() }
      return event
    }
  }

  /// Output or a scroll may have moved a link under a still pointer: look again, once the
  /// current screen update is done (SwiftTerm calls its delegate in the middle of one, so
  /// not under its lock) and once for a burst. The pop-up stays when the same link is still
  /// there, so a busy terminal doesn't flicker; it goes when none is.
  ///
  /// Nothing happens unless there is a pop-up, one waiting, or the hand showing: output
  /// never brings a pop-up up under a still pointer, only a move does, and a busy terminal
  /// then costs no lookup.
  package func refresh() {
    guard hover?.shown != nil || hover?.pending != nil || isPointing else { return }
    guard !refreshQueued else { return }
    refreshQueued = true
    DispatchQueue.main.async { [weak self] in
      MainActor.assumeIsolated {
        self?.refreshQueued = false
        self?.update()
      }
    }
  }

  /// A `refresh()` waits to run.
  private(set) var refreshQueued = false

  /// Re-decides the cursor for where the pointer is now and which modifiers are down.
  private func update() {
    guard let view else { return }
    updateHover(in: view)
    let command = NSEvent.modifierFlags.contains(.command)
    // The hand: nothing to look up without ⌘ in the default mode, so the cursor part of a
    // plain move costs nothing unless the hand has to be taken back. (The pop-up above
    // has looked up already.)
    if !isPointing, Self.lookup(for: view.linkHighlightMode, command: command) == nil { return }
    guard let point = pointerPoint(in: view) else {
      isPointing = false
      return
    }
    let onLink = Self.link(at: point, in: view, command: command) != nil
    guard onLink != isPointing else { return }
    isPointing = onLink
    (onLink ? NSCursor.pointingHand : NSCursor.iBeam).set()
  }

  /// Tells the pop-up which link the pointer is over, with ⌘ or not.
  private func updateHover(in view: TerminalView) {
    guard let hover else { return }
    guard let point = pointerPoint(in: view), let content = Self.hoverContent(
      at: point, in: view, workingDirectory: workingDirectory())
    else {
      return hover.pointer(over: nil, at: .zero)
    }
    hover.pointer(over: content, at: point)
  }

  /// What the pop-up says for the link at `point`, nil over none or over one a click
  /// ignores. Looks up as the view's mode would with ⌘ down, not by ⌘, because the pop-up
  /// shows without it: an implicit (detected) link in the `hover` modes, an explicit (OSC 8)
  /// one only in the `always` modes.
  static func hoverContent(
    at point: CGPoint, in view: TerminalView, workingDirectory: String?
  ) -> LinkHoverContent? {
    guard let mode = lookup(for: view.linkHighlightMode, command: true),
      let terminal = view.reflectedTerminal,
      let cell = cell(at: point, in: view, grid: (terminal.cols, terminal.rows))
    else { return nil }
    let link = terminal.terminalLock.withLock {
      terminal.link(at: .screen(cell), mode: mode)
    }
    guard let link else { return nil }
    return TerminalLink.hover(
      for: link, workingDirectory: workingDirectory,
      needsCommand: needsCommand(view.linkHighlightMode))
  }

  /// Whether `mode` opens a link only with ⌘ down.
  static func needsCommand(_ mode: LinkHighlightMode) -> Bool {
    switch mode {
    case .alwaysWithModifier, .hoverWithModifier: true
    case .always, .hover: false
    }
  }

  /// The pointer in the view's coordinates, if it is over the view itself (not over its
  /// scroller, an overlay on it, or another window).
  private func pointerPoint(in view: TerminalView) -> CGPoint? {
    guard let window = view.window, window.isVisible, !view.isHiddenOrHasHiddenAncestor,
      let superview = view.superview
    else { return nil }
    let inWindow = window.mouseLocationOutsideOfEventStream
    guard view.hitTest(superview.convert(inWindow, from: nil)) === view else { return nil }
    return view.convert(inWindow, from: nil)
  }

  // MARK: The decision

  /// How a click would look for a link under `mode` with ⌘ down or not; nil when it
  /// would open none. Mirrors SwiftTerm's `linkVisibleForClick`: the `…WithModifier`
  /// modes need ⌘; the `always` modes open only an explicit (OSC 8) link, the `hover`
  /// modes an implicit (detected) one as well.
  static func lookup(
    for mode: LinkHighlightMode, command: Bool
  ) -> Terminal.LinkLookupMode? {
    switch mode {
    case .always: .explicitOnly
    case .alwaysWithModifier: command ? .explicitOnly : nil
    case .hover: .explicitAndImplicit
    case .hoverWithModifier: command ? .explicitAndImplicit : nil
    }
  }

  /// The link a click at `point` (in the view's coordinates) would open, if any.
  static func link(at point: CGPoint, in view: TerminalView, command: Bool) -> String? {
    guard let mode = lookup(for: view.linkHighlightMode, command: command),
      let terminal = view.reflectedTerminal,
      let cell = cell(at: point, in: view, grid: (terminal.cols, terminal.rows))
    else { return nil }
    // SwiftTerm's own lookups hold the terminal's lock: output arrives on another thread.
    return terminal.terminalLock.withLock {
      terminal.link(at: .screen(cell), mode: mode)
    }
  }

  /// The screen cell under `point` (in the view's coordinates; row 0 at the top), as
  /// SwiftTerm maps a click: the cell size is the view's size for the grid less the
  /// room its scroller takes. Nil outside the grid.
  static func cell(
    at point: CGPoint, in view: TerminalView, grid: (cols: Int, rows: Int)
  ) -> Position? {
    guard grid.cols > 0, grid.rows > 0 else { return nil }
    let optimal = view.getOptimalFrameSize()
    let scroller = view.subviews.compactMap { $0 as? NSScroller }.first
    let reserved = (scroller?.isHidden == false && view.scrollerStyle == .legacy)
      ? scroller?.frame.width ?? 0 : 0
    let width = (optimal.width - reserved) / CGFloat(grid.cols)
    let height = optimal.height / CGFloat(grid.rows)
    return cell(at: point, cellSize: CGSize(width: width, height: height),
      viewHeight: view.bounds.height, grid: grid)
  }

  /// The pure part of `cell(at:in:grid:)`.
  static func cell(
    at point: CGPoint, cellSize: CGSize, viewHeight: CGFloat, grid: (cols: Int, rows: Int)
  ) -> Position? {
    guard cellSize.width > 0, cellSize.height > 0 else { return nil }
    let x = point.x
    let y = viewHeight - point.y
    guard x >= 0, y >= 0 else { return nil }
    let col = Int(x / cellSize.width)
    let row = Int(y / cellSize.height)
    guard col < grid.cols, row < grid.rows else { return nil }
    return Position(col: col, row: row)
  }
}
