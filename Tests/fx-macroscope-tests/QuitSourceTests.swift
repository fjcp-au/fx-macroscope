import Foundation
import Testing

@testable import fx_macroscope
import MacsModel

/// A quit another app sends (FXNanovisor restarting the app from the phone) skips the
/// end-sessions question; the human's own quits still ask.
@MainActor
struct QuitSourceTests {
  let own: pid_t = 100

  private func event(
    from pid: pid_t? = 200, bundle: String? = "au.fjcp.fx-nanovisor", reason: Bool = false,
    isQuit: Bool = true
  ) -> QuitSource.Event {
    .init(isQuit: isQuit, senderPID: pid, senderBundleID: bundle, hasQuitReason: reason)
  }

  @Test func aQuitEventFromAnotherAppIsAnotherApps() {
    #expect(QuitSource.classify(event(), ownPID: own) == .anotherApp)
    #expect(QuitSource.classify(event(bundle: nil), ownPID: own) == .anotherApp, "osascript")
  }

  @Test func humansQuitsAreHis() {
    #expect(QuitSource.classify(nil, ownPID: own) == .human, "⌘Q and the Quit menu item")
    #expect(QuitSource.classify(event(bundle: "com.apple.dock"), ownPID: own) == .human)
    #expect(QuitSource.classify(event(bundle: "com.apple.loginwindow"), ownPID: own) == .human)
    #expect(QuitSource.classify(event(reason: true), ownPID: own) == .human, "logout")
    #expect(QuitSource.classify(event(from: own), ownPID: own) == .human)
    #expect(QuitSource.classify(event(from: nil), ownPID: own) == .human)
    #expect(QuitSource.classify(event(isQuit: false), ownPID: own) == .human)
  }

  // What each source's quit asks is in ResumeQuitTests (`quitPlan(source:ask:)`).
}
