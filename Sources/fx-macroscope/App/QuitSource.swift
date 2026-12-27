import AppKit

/// Who is quitting the app: the human (⌘Q, the Quit menu item, the Dock's Quit, logging out)
/// or another app sending a `quit` Apple Event (FXNanovisor restarting the app from the
/// phone, with nobody at the Mac to answer a question). Only the latter skips the
/// end-sessions question.
enum QuitSource: Equatable {
  case human
  case anotherApp

  /// What a quit Apple Event says about itself; nil fields are absent attributes.
  struct Event: Equatable {
    var isQuit: Bool
    /// The sending process (`keySenderPIDAttr`).
    var senderPID: pid_t?
    /// The sender's bundle id, when it has one.
    var senderBundleID: String?
    /// `kAEQuitReason`: set by loginwindow for a logout, restart or shut down.
    var hasQuitReason: Bool
  }

  /// Senders whose quits are the human's own: the Dock's Quit, and loginwindow (logout,
  /// restart, shut down; these carry a quit reason too).
  static let humansSenders: Set<String> = ["com.apple.dock", "com.apple.loginwindow"]

  /// ⌘Q and the Quit menu item call `terminate` directly: no Apple Event. A quit event
  /// from this process itself, from the Dock or loginwindow, or with a quit reason is
  /// The human's too. Anything else is another app.
  static func classify(_ event: Event?, ownPID: pid_t) -> QuitSource {
    guard let event, event.isQuit, !event.hasQuitReason,
      let sender = event.senderPID, sender != ownPID
    else { return .human }
    if let bundle = event.senderBundleID, humansSenders.contains(bundle) { return .human }
    return .anotherApp
  }

  /// The quit under way, from the Apple Event being handled (if any). Only meaningful
  /// inside `applicationShouldTerminate`, which AppKit calls from the quit event's handler.
  static func current() -> QuitSource {
    classify(
      currentEvent(NSAppleEventManager.shared().currentAppleEvent),
      ownPID: ProcessInfo.processInfo.processIdentifier)
  }

  /// Whether the quit event carries a system reason (loginwindow's logout, restart or shut
  /// down, `kAEQuitReason`): macOS puts up a "not responding" prompt for an app that holds
  /// such a quit, so nothing waits for it (item 133819).
  static func isSystemQuit(_ event: Event?) -> Bool {
    guard let event else { return false }
    return event.isQuit && event.hasQuitReason
  }

  /// `isSystemQuit` for the quit under way (see `current()`).
  static func currentIsSystemQuit() -> Bool {
    isSystemQuit(currentEvent(NSAppleEventManager.shared().currentAppleEvent))
  }

  private static func currentEvent(_ descriptor: NSAppleEventDescriptor?) -> Event? {
    guard let descriptor else { return nil }
    let pid = descriptor.attributeDescriptor(forKeyword: AEKeyword(keySenderPIDAttr))
      .map { pid_t($0.int32Value) }
    return Event(
      isQuit: descriptor.eventClass == AEEventClass(kCoreEventClass)
        && descriptor.eventID == AEEventID(kAEQuitApplication),
      senderPID: pid,
      senderBundleID: pid.flatMap { NSRunningApplication(processIdentifier: $0)?.bundleIdentifier },
      hasQuitReason: descriptor.attributeDescriptor(forKeyword: AEKeyword(kAEQuitReason)) != nil)
  }
}
