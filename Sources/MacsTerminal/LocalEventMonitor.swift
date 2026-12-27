import AppKit

/// A local `NSEvent` monitor that lives as long as its owner: released, it removes
/// itself, so a pane that goes away leaves no monitor behind. The handler runs on the
/// main thread, as every local monitor's does.
@MainActor
package final class LocalEventMonitor {
  private nonisolated(unsafe) let token: Any?

  init(matching mask: NSEvent.EventTypeMask, handler: @escaping (NSEvent) -> NSEvent?) {
    token = NSEvent.addLocalMonitorForEvents(matching: mask, handler: handler)
  }

  deinit {
    if let token { NSEvent.removeMonitor(token) }
  }
}
