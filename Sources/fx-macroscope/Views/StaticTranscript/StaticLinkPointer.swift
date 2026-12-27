import AppKit
import MacsTerminal

/// The pointing hand over every entry of the static transcript (items 082213, 020349).
///
/// The transcript's document takes no events and has no tracking areas or cursor rects
/// (`StaticTranscriptDocument`), so this follows the pointer itself:
///
/// - one tracking area on the scroll view, owned by this, for pointer moves over it; the
///   windows don't take pointer moves, so without it no move would ever arrive
/// - a move over the transcript's visible part asks whether an entry is there (`isEntry`,
///   the controller's `pointsHand(at:)`: the entry's cell grown by half the gap above and
///   below and across the column, so no gap between two entries is left out)
/// - it sets the cursor at every move over the transcript, the hand over an entry and the
///   arrow elsewhere, so no cursor from a view beside it (the panel's I-beam) stays (020349);
///   the arrow too when the pointer leaves the transcript while the hand shows, the
///   transcript scrolled it away, or it left its window
/// - the hover pop-up (085434) over a link that has a target: where it goes and what a
///   click does, after a short delay; it goes with the hand, and when the view scrolls
@MainActor
final class StaticLinkPointer: NSResponder {
  private weak var scrollView: NSScrollView?
  private weak var document: NSView?
  /// Whether the hand shows at this point of the document: an entry is there.
  private let isEntry: (CGPoint) -> Bool
  /// What the hover pop-up says for a click at this point of the document; nil, nothing.
  private let hoverContent: (CGPoint) -> LinkHoverContent?
  /// Where the pointer is in the document, nil when it is out of the transcript (a tool
  /// call's chip under it deepens its tint, item 101059).
  private let onPointer: (CGPoint?) -> Void
  /// The pop-up's logic, hosted by the scroll view.
  let hover: LinkHover
  /// The scroll view's tracking area that brings this the pointer's moves.
  private(set) var trackingArea: NSTrackingArea?
  /// The hand is showing (set by this, over an entry).
  private(set) var isPointing = false
  /// Sets the pointer; a test records it instead.
  var setCursor: (NSCursor) -> Void = { $0.set() }

  init(
    scrollView: NSScrollView, document: NSView, isEntry: @escaping (CGPoint) -> Bool,
    hoverContent: @escaping (CGPoint) -> LinkHoverContent? = { _ in nil },
    onPointer: @escaping (CGPoint?) -> Void = { _ in }
  ) {
    self.onPointer = onPointer
    self.scrollView = scrollView
    self.document = document
    self.isEntry = isEntry
    self.hoverContent = hoverContent
    hover = LinkHover(host: scrollView)
    super.init()
    let area = NSTrackingArea(
      rect: .zero,
      options: [.mouseMoved, .mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
      owner: self, userInfo: nil)
    scrollView.addTrackingArea(area)
    trackingArea = area
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("not used") }

  /// The area's owner is not retained, so it goes with this.
  isolated deinit {
    if let trackingArea { scrollView?.removeTrackingArea(trackingArea) }
  }

  override func mouseMoved(with event: NSEvent) { moved(event) }

  /// Out of the transcript: the hand goes (a view the pointer moves onto sets its own).
  override func mouseExited(with event: NSEvent) { reset() }

  /// A pointer move in some window: re-decided when it is this transcript's.
  func moved(_ event: NSEvent) {
    moved(at: event.locationInWindow, in: event.window)
  }

  /// A pointer move to `location`, in `window`'s coordinates.
  func moved(at location: NSPoint, in window: NSWindow?) {
    guard let window, document?.window === window else { return }
    update(at: location)
  }

  /// The transcript moved under a still pointer: the hand goes if the link went with it.
  /// Nothing to do unless it shows, so a scroll costs nothing.
  func scrolled() {
    // The pop-up goes with the scroll; a link still under the pointer brings it back
    // after its delay.
    hover.hide()
    guard isPointing, let window = document?.window else { return }
    update(at: window.mouseLocationOutsideOfEventStream)
  }

  /// The pointer left, or the transcript is leaving its window: the hand goes.
  func reset() {
    hover.hide()
    onPointer(nil)
    guard isPointing else { return }
    isPointing = false
    setCursor(.arrow)
  }

  private func update(at location: NSPoint) {
    guard let scrollView, let document, !scrollView.isHiddenOrHasHiddenAncestor else {
      return reset()
    }
    let clip = scrollView.contentView
    let inside = clip.bounds.contains(clip.convert(location, from: nil))
    let onEntry = inside && isEntry(document.convert(location, from: nil))
    onPointer(inside ? document.convert(location, from: nil) : nil)
    hover.pointer(
      over: inside ? hoverContent(document.convert(location, from: nil)) : nil,
      at: scrollView.convert(location, from: nil))
    if onEntry {
      setCursor(.pointingHand)
    } else if inside || isPointing {
      // Over the transcript the arrow is set every time, never left to a view beside it.
      setCursor(.arrow)
    }
    isPointing = onEntry
  }
}
