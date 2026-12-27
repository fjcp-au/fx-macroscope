import AppKit

/// The list's scroll view: it tells the controller of each wheel event and scroll key
/// before handling it, which is how a bounds change is known to be the human's own
/// (`TranscriptListGeometry.isUserMovement`).
final class TranscriptScrollView: NSScrollView {
  var onUserEvent: (() -> Void)?
  /// A click that reached the scroll view itself (the static transcript's every click: its
  /// rows take none, `StaticTranscriptDocument.hitTest`).
  var onClick: (() -> Void)?
  /// Before anything else, a press the static transcript's selection may take: true, it
  /// was handled (`onClick` and the default skipped). Only the static transcript sets it.
  var onMouseDown: ((NSEvent) -> Bool)?
  /// The static transcript's context menu for a right-click or a control-click; nil, the
  /// default. Only the static transcript sets it.
  var onMenu: ((NSEvent) -> NSMenu?)?

  override func mouseDown(with event: NSEvent) {
    if event.modifierFlags.contains(.control), let menu = onMenu?(event) {
      NSMenu.popUpContextMenu(menu, with: event, for: self)
      return
    }
    if let onMouseDown, onMouseDown(event) { return }
    onClick?()
    super.mouseDown(with: event)
  }

  override func rightMouseDown(with event: NSEvent) {
    if let menu = onMenu?(event) {
      NSMenu.popUpContextMenu(menu, with: event, for: self)
      return
    }
    super.rightMouseDown(with: event)
  }

  override func scrollWheel(with event: NSEvent) {
    onUserEvent?()
    super.scrollWheel(with: event)
  }

  // The scroll keys: a key event, and the responder-chain actions they become (Page Up
  // and Down, Home and End).

  override func keyDown(with event: NSEvent) {
    onUserEvent?()
    super.keyDown(with: event)
  }

  // NSScrollView doesn't implement these actions itself (calling super raises an
  // unrecognized selector), so each moves the clip view directly, within the range
  // the insets give.

  override func scrollPageUp(_ sender: Any?) {
    let clip = contentView.bounds
    moveClip(to: clip.minY - max(clip.height - verticalPageScroll, 1))
  }

  override func scrollPageDown(_ sender: Any?) {
    let clip = contentView.bounds
    moveClip(to: clip.minY + max(clip.height - verticalPageScroll, 1))
  }

  override func scrollToBeginningOfDocument(_ sender: Any?) {
    moveClip(to: -.infinity)
  }

  override func scrollToEndOfDocument(_ sender: Any?) {
    moveClip(to: .infinity)
  }

  private func moveClip(to y: CGFloat) {
    onUserEvent?()
    let top = -contentInsets.top
    let height = documentView?.frame.height ?? 0
    let end = max(top, height + contentInsets.bottom - contentView.bounds.height)
    let origin = NSPoint(x: contentView.bounds.minX, y: min(max(y, top), end))
    contentView.scroll(to: origin)
    reflectScrolledClipView(contentView)
  }
}
