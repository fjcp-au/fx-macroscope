import AppKit
import MacsModel
import MacsTestSupport

@testable import fx_macroscope

extension WindowManager {
  /// Makes the windows this manager creates quiet: off-screen, and never activating the app.
  /// Call it on every `WindowManager` a test drives for real (next to `installRealSpawn()`).
  func makeQuiet() {
    windowMaker = { rect, style in
      QuietWindow(contentRect: rect, styleMask: style, backing: .buffered, defer: false)
    }
    activateApp = {}
    // A restored frame is fitted to these screens (M1): one off-screen screen, so a
    // window put back where it was stays off-screen too.
    if !QuietWindow.staysOnScreen {
      screens = { [MacsModel.WindowPlacement.Screen(display: "quiet", visible: Self.quietScreen)] }
    }
  }

  /// The off-screen "screen" quiet windows are fitted to: around `QuietWindow`'s origin.
  static let quietScreen = CGRect(origin: QuietWindow.offscreenOrigin, size: CGSize(width: 4000, height: 3000))
}
