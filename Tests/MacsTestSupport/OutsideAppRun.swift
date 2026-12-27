import AppKit

/// The app's own event loop, run once under the outside window tests, so a stray stop can't
/// end the test run. Swift Testing runs the main actor on one `CFRunLoopRun`, and the process
/// exits when that loop stops. AppKit stops the running loop when an event is posted or a
/// window-server event arrives (a click, a key, the mouse over a test window). With no app
/// loop, that stop lands on Swift Testing's, and the run ends mid-test, status 0, with no
/// results (`docs/hard-won-knowledge.md`). `NSApp.run()` nests inside Swift Testing's loop:
/// the stops land on it, and it carries on, serving the main actor's jobs as it goes. It
/// starts from a run-loop block, never a main-queue one: inside a main-queue block the main
/// queue isn't drained, so no main-actor job would run again. The process still exits when
/// the tests are done.
@MainActor
package enum OutsideAppRun {
  private static var scheduled = false

  /// Starts the app's loop, once, and returns when it runs.
  package static func start() async {
    if !scheduled {
      scheduled = true
      _ = NSApplication.shared
      let main = CFRunLoopGetMain()
      CFRunLoopPerformBlock(main, CFRunLoopMode.commonModes.rawValue) {
        MainActor.assumeIsolated { NSApp.run() }
      }
      CFRunLoopWakeUp(main)
    }
    while !NSApp.isRunning {
      try? await Task.sleep(for: .milliseconds(10))
    }
  }
}
