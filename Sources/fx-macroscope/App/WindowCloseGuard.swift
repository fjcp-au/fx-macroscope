import AppKit

/// Asks before the window's close button ends every session. It sits in front of any
/// delegate the window already has (the hosting controller's, if it sets one) and
/// forwards everything else. Closing the last window leaves the app running, so close
/// and quit each ask on their own. It also passes on a failed full-screen entry, which
/// AppKit tells only the delegate (macs-23).
@MainActor
final class WindowCloseGuard: NSObject, NSWindowDelegate {
  // Set once at init; read by the nonisolated forwarding overrides, which AppKit calls on the
  // main thread.
  nonisolated(unsafe) private weak var downstream: NSWindowDelegate?
  private let mayClose: () -> Bool
  /// Called when the window fails to enter full screen: no notification says so.
  var failedFullScreen: (() -> Void)?

  private init(downstream: NSWindowDelegate?, mayClose: @escaping () -> Bool) {
    self.downstream = downstream
    self.mayClose = mayClose
  }

  /// Installs a guard on `window` unless one is already there. The window's delegate is
  /// weak, so the guard is kept alive as an associated object of the window. Returns the
  /// window's guard, new or already there.
  @discardableResult
  static func install(on window: NSWindow, mayClose: @escaping () -> Bool) -> WindowCloseGuard {
    if let installed = window.delegate as? WindowCloseGuard { return installed }
    let guardDelegate = WindowCloseGuard(downstream: window.delegate, mayClose: mayClose)
    objc_setAssociatedObject(window, &associationKey, guardDelegate, .OBJC_ASSOCIATION_RETAIN)
    window.delegate = guardDelegate
    return guardDelegate
  }

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    if downstream?.windowShouldClose?(sender) == false { return false }
    return mayClose()
  }

  func windowDidFailToEnterFullScreen(_ window: NSWindow) {
    downstream?.windowDidFailToEnterFullScreen?(window)
    failedFullScreen?()
  }

  override func responds(to selector: Selector!) -> Bool {
    super.responds(to: selector) || downstream?.responds(to: selector) == true
  }

  override func forwardingTarget(for selector: Selector!) -> Any? {
    downstream?.responds(to: selector) == true ? downstream : super.forwardingTarget(for: selector)
  }
}

nonisolated(unsafe) private var associationKey: UInt8 = 0
