import CoreGraphics
import Foundation
import Testing

@testable import MacsModel

/// M1 (backlog `20261122225540`): saved windows and widths come back where they were,
/// failing safe when the screens or the window have changed since.
struct WindowPlacementTests {
  let main = CGRect(x: 0, y: 0, width: 1440, height: 900)
  let second = CGRect(x: 1440, y: 0, width: 1920, height: 1080)

  @Test func aFrameOnAScreenStaysWhereItWas() {
    let frame = CGRect(x: 100, y: 120, width: 800, height: 600)
    #expect(WindowPlacement.fit(frame, screens: [main, second]) == frame)
    let there = CGRect(x: 1600, y: 200, width: 900, height: 700)
    #expect(WindowPlacement.fit(there, screens: [main, second]) == there, "on the second screen")
  }

  @Test func aFramePartlyOffItsScreenIsMovedOnto() {
    // Its title bar is on the main screen, its right part off the edge.
    let frame = CGRect(x: 1000, y: 100, width: 800, height: 600)
    #expect(
      WindowPlacement.fit(frame, screens: [main])
        == CGRect(x: 640, y: 100, width: 800, height: 600))
  }

  @Test func aFrameOnAGoneDisplayIsCentredOnTheMainScreen() {
    let frame = CGRect(x: 1600, y: 200, width: 800, height: 600)
    #expect(
      WindowPlacement.fit(frame, screens: [main])
        == CGRect(x: 320, y: 150, width: 800, height: 600))
  }

  @Test func aFrameBiggerThanItsScreenShrinksToFit() {
    let onScreen = CGRect(x: 0, y: -200, width: 2000, height: 1200)
    #expect(WindowPlacement.fit(onScreen, screens: [main]) == main)
    let gone = CGRect(x: 5000, y: 5000, width: 2000, height: 1200)
    #expect(WindowPlacement.fit(gone, screens: [main]) == main)
  }

  @Test func aTitleBarBarelyShowingDoesNotKeepItsPlace() {
    // Only 40 pt of its title bar on the screen: not enough to grab, so it is centred.
    let frame = CGRect(x: 1400, y: 100, width: 800, height: 600)
    #expect(
      WindowPlacement.fit(frame, screens: [main])
        == CGRect(x: 320, y: 150, width: 800, height: 600))
  }

  @Test func noScreensOrNoSizeLeaveTheWindowAlone() {
    #expect(WindowPlacement.fit(CGRect(x: 0, y: 0, width: 800, height: 600), screens: []) == nil)
    #expect(WindowPlacement.fit(CGRect(x: 10, y: 10, width: 0, height: 600), screens: [main]) == nil)
  }

  @Test func aSidebarWidthLeavesTheDetailItsRoom() {
    let fit = { (saved: CGFloat, window: CGFloat) in
      WindowPlacement.sidebarWidth(saved: saved, windowWidth: window, minimum: 150, detailMinimum: 400)
    }
    #expect(fit(260, 1200) == 260, "as saved")
    #expect(fit(900, 1200) == 800, "as wide as leaves the detail 400")
    #expect(fit(90, 1200) == 150, "never under the minimum")
    #expect(fit(260, 500) == nil, "no room: SwiftUI's own width")
  }

  // MARK: Each window on its monitor (macs-23)

  /// A window 800 by 600, 100 in and 50 up on the display "B".
  let onB = CGRect(x: 100, y: 50, width: 800, height: 600)

  func restore(_ display: String?, _ screens: [WindowPlacement.Screen]) -> CGRect? {
    WindowPlacement.restore(display: display, relative: onB, frame: nil, screens: screens)
  }

  @Test func aWindowFollowsItsMonitorMovedInTheArrangement() {
    let mainScreen = WindowPlacement.Screen(display: "A", visible: main)
    let right = WindowPlacement.Screen(display: "B", visible: second)
    #expect(restore("B", [mainScreen, right]) == CGRect(x: 1540, y: 50, width: 800, height: 600))
    let left = WindowPlacement.Screen(
      display: "B", visible: CGRect(x: -1920, y: 0, width: 1920, height: 1080))
    #expect(
      restore("B", [mainScreen, left]) == CGRect(x: -1820, y: 50, width: 800, height: 600),
      "the same place on B, now left of the main screen")
  }

  @Test func aWindowWhoseMonitorIsGoneIsCentredOnTheMainScreen() {
    let mainScreen = WindowPlacement.Screen(display: "A", visible: main)
    #expect(restore("B", [mainScreen]) == CGRect(x: 320, y: 150, width: 800, height: 600))
    let big = CGRect(x: 0, y: 0, width: 1800, height: 1000)
    #expect(
      WindowPlacement.restore(display: "B", relative: big, frame: nil, screens: [mainScreen])
        == main, "shrunk to fit")
  }

  @Test func aWindowOnASmallerMonitorShrinksAndMovesOntoIt() {
    let small = WindowPlacement.Screen(
      display: "B", visible: CGRect(x: 1440, y: 0, width: 1280, height: 720))
    let screens = [WindowPlacement.Screen(display: "A", visible: main), small]
    let far = CGRect(x: 900, y: 300, width: 800, height: 600)
    #expect(
      WindowPlacement.restore(display: "B", relative: far, frame: nil, screens: screens)
        == CGRect(x: 1920, y: 120, width: 800, height: 600), "moved onto it")
    let big = CGRect(x: 0, y: 0, width: 1600, height: 1000)
    #expect(
      WindowPlacement.restore(display: "B", relative: big, frame: nil, screens: screens)
        == small.visible, "shrunk to fit it")
  }

  @Test func aRecordWithNoMonitorIsFittedAsBefore() {
    let screens = [WindowPlacement.Screen(display: "A", visible: main)]
    let frame = CGRect(x: 1600, y: 200, width: 800, height: 600)
    #expect(
      WindowPlacement.restore(display: nil, relative: nil, frame: frame, screens: screens)
        == WindowPlacement.fit(frame, screens: [main]))
    #expect(WindowPlacement.restore(display: nil, relative: nil, frame: nil, screens: screens) == nil)
    #expect(restore("B", []) == nil, "no screens: the window stays where it was made")
  }

  @Test func aWindowIsOnTheScreenHoldingMostOfIt() {
    let screens = [
      WindowPlacement.Screen(display: "A", visible: main),
      WindowPlacement.Screen(display: "B", visible: second),
    ]
    let mostlyOnB = CGRect(x: 1200, y: 100, width: 800, height: 600)
    let screen = WindowPlacement.screen(for: mostlyOnB, in: screens)
    #expect(screen?.display == "B")
    #expect(
      screen.map { WindowPlacement.relative(mostlyOnB, to: $0.visible) }
        == CGRect(x: -240, y: 100, width: 800, height: 600))
    let nowhere = CGRect(x: 9000, y: 9000, width: 800, height: 600)
    #expect(WindowPlacement.screen(for: nowhere, in: screens) == nil)
  }

  @Test func savedWindowsRoundTripAndAnEmptyListForgetsThem() throws {
    let suite = "wp-\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let settings = MacroSpaceSettings(defaults: defaults)
    let windows: [MacroSpaceSettings.SavedWindow] = [
      .init(
        kind: .agent, microspace: "/fx-agents/_common/fx-agents-arch",
        item: "2026-11-20-101500+1100", frame: CGRect(x: 10, y: 20, width: 700, height: 480)),
      .init(
        kind: .viewer, microspace: "/fx-agents/_common/fx-agents-arch",
        item: "docs/plan.md", frame: CGRect(x: 30, y: 40, width: 600, height: 400)),
    ]
    settings.setWindows(windows, for: "key")
    #expect(settings.windows(for: "key") == windows)
    #expect(settings.windows(for: "other").isEmpty)
    settings.setWindows([], for: "key")
    #expect(settings.windows(for: "key").isEmpty)
    #expect(defaults.object(forKey: MacroSpaceSettings.windowsPrefix + "key") == nil)
  }
}
