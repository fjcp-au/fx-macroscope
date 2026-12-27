import AppKit

/// The test window: never on a screen, never takes focus.
///
/// Every test that needs a real `NSWindow` makes it with `QuietWindow` (or `quietWindow(...)`)
/// instead of `NSWindow`, so a test run is invisible to whoever is using the Mac. It is a real,
/// ordered-in window (layout, snapshots, key-window and first-responder routing all work), but
/// its frame sits far outside every `NSScreen`, and AppKit is told not to pull it back.
///
/// Rules for tests (see the technical design's testing section):
/// - Make windows with `QuietWindow`, never `NSWindow`.
/// - Never call `NSApp.activate(...)`; `makeKey()` on the window is enough.
///
/// It is not `final` only so `KeyQuietWindow` can subclass it here; `package` access keeps
/// other modules from subclassing it.
package class QuietWindow: NSWindow {
  /// Far enough left and below that no arrangement of displays reaches it.
  package static let offscreenOrigin = NSPoint(x: -30_000, y: -30_000)

  /// The opt-in run (`FX_MACROSCOPE_FRONT_TESTS=1`, at release): windows stay where they are
  /// made, on screen, for the few tests that cannot work off-screen (`needsFrontWindow`).
  package nonisolated static let staysOnScreen = ProcessInfo.processInfo.environment["FX_MACROSCOPE_FRONT_TESTS"] == "1"

  package override init(
    contentRect: NSRect, styleMask style: NSWindow.StyleMask,
    backing backingStoreType: NSWindow.BackingStoreType, defer flag: Bool
  ) {
    super.init(
      contentRect: contentRect, styleMask: style, backing: backingStoreType, defer: flag)
    isReleasedWhenClosed = false
    // No order-in/out animation: AppKit runs it as a blocking `NSAnimation` on a GCD worker, and
    // off-screen ones never finish, so a long run fills the 64-thread pool and starves every
    // other dispatch queue (a shell pane's PTY writer among them).
    animationBehavior = .none
    if !Self.staysOnScreen { setFrameOrigin(Self.offscreenOrigin) }
  }

  /// AppKit keeps titled windows on a screen by moving them back; leave this one alone.
  package override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
    frameRect
  }

  package override var canBecomeKey: Bool { true }
  package override var canBecomeMain: Bool { true }

  /// Every way of showing the window lands off-screen first.
  package override func orderFront(_ sender: Any?) {
    park()
    super.orderFront(sender)
  }

  package override func makeKeyAndOrderFront(_ sender: Any?) {
    park()
    super.makeKeyAndOrderFront(sender)
  }

  package override func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
    park()
    super.order(place, relativeTo: otherWin)
  }

  package override func center() {
    if Self.staysOnScreen { super.center() } else { park() }
  }

  private func park() {
    if !Self.staysOnScreen, frame.origin.x > -10_000 { setFrameOrigin(Self.offscreenOrigin) }
  }
}

/// A `QuietWindow` that can read as the key window even though the test app is never active
/// (and never activated), for a test of what AppKit draws only in the key window, such as a
/// focused list's emphasised selection.
///
/// - AppKit's views ask the window's key appearance through Objective-C methods the SDK doesn't
///   declare, so those answer too.
/// - Kept apart from `QuietWindow`, so every other test keeps AppKit's own key answers.
package final class KeyQuietWindow: QuietWindow {
  package var actsAsKey = false

  package override var isKeyWindow: Bool { actsAsKey || super.isKeyWindow }

  @objc(hasKeyAppearance) package func actsHasKeyAppearance() -> Bool {
    actsAsKey || super.isKeyWindow
  }

  @objc(_hasKeyAppearance) package func actsPrivateHasKeyAppearance() -> Bool {
    actsAsKey || super.isKeyWindow
  }

  @objc(_isKeyWindow) package func actsPrivateIsKeyWindow() -> Bool {
    actsAsKey || super.isKeyWindow
  }

  @objc(_hasActiveAppearance) package func actsHasActiveAppearance() -> Bool {
    actsAsKey || super.isKeyWindow
  }
}

/// A `QuietWindow` with the usual test options.
@MainActor package func quietWindow(
  size: NSSize, styleMask: NSWindow.StyleMask = [.titled]
) -> QuietWindow {
  QuietWindow(
    contentRect: NSRect(origin: .zero, size: size), styleMask: styleMask,
    backing: .buffered, defer: false)
}