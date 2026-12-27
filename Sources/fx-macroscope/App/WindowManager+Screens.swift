import AppKit
import ColorSync  // CGDisplayCreateUUIDFromDisplayID
import MacsModel

/// The screens a window is placed on (M1, macs-23): what is attached now, and fitting a
/// window back onto them.
extension WindowManager {
  /// The screens attached now, the main screen first: each one's display UUID and name
  /// (macs-23) and its visible frame.
  static func liveScreens() -> [MacsModel.WindowPlacement.Screen] {
    let screens = NSScreen.screens
    let main = NSScreen.main ?? screens.first
    let ordered = (main.map { [$0] } ?? []) + screens.filter { $0 !== main }
    return ordered.map { screen in
      MacsModel.WindowPlacement.Screen(
        display: displayUUID(of: screen), name: screen.localizedName, visible: screen.visibleFrame)
    }
  }

  /// The UUID of `screen`'s display, which stays the same across launches and
  /// rearrangements (`CGDisplayCreateUUIDFromDisplayID`); nil when it has none.
  static func displayUUID(of screen: NSScreen) -> String? {
    let key = NSDeviceDescriptionKey("NSScreenNumber")
    guard let number = screen.deviceDescription[key] as? NSNumber,
      let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue()
    else { return nil }
    return CFUUIDCreateString(nil, uuid) as String?
  }

  /// The visible frames of the screens attached now, the main screen's first.
  func screenFrames() -> [CGRect] { screens().map(\.visible) }

  /// Moves a window whose saved frame is off every screen now back onto one.
  func fitOnScreen(_ window: NSWindow) {
    guard let fitted = WindowPlacement.fit(window.frame, screens: screenFrames()),
      fitted != window.frame
    else { return }
    window.setFrame(fitted, display: false)
  }

  /// Gives `window` the autosave name `name`, keeping the place it was just given: taking
  /// the name puts back the frame saved under it, unfitted, over a fitted or cascaded one.
  func takeAutosaveName(_ name: String, for window: NSWindow) {
    let placed = window.frame
    window.setFrameAutosaveName(name)
    if window.frame != placed { window.setFrame(placed, display: false) }
  }
}
