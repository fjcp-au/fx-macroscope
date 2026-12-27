import AppKit
import MacsSharedCore
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// A microspace shown Starting before its cell joins a window pulses once it does (074105).
///
/// - AppKit drops a symbol effect added to an image view that isn't in a window yet.
/// - So the microspace's cube sat still while Starting, and pulsed only once a later redraw
///   came (agents appearing).
/// - The cell starts its motion again when it joins a window (`viewDidMoveToWindow`).
/// - AppKit doesn't say which effects an image view runs, so the test reads the cell's own
///   record (`motionInWindow`); the human's look at a launch is the final check.
@MainActor
@Suite(
  .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideListIconMotionTests {
  @Test func aStartingMicrospaceShownBeforeItsWindowPulsesOnceInIt() throws {
    try #require(!ListNameCell.iconsStill)
    let was = ListNameCell.windowShows
    ListNameCell.windowShows = { _ in true }
    defer { ListNameCell.windowShows = was }
    let cell = ListNameCell()
    let starting = ListRowLook(
      name: "c", outline: .symbol(SidebarSymbols.microspace),
      filled: .symbol(SidebarSymbols.microspaceFill), state: NavState.starting, help: "")
    cell.show(starting, isFolder: false)
    #expect(cell.shownMotion == .pulse)
    #expect(!cell.motionInWindow, "shown before the cell is in a window")

    let window = QuietWindow(
      contentRect: NSRect(x: 0, y: 0, width: 240, height: 40), styleMask: [.titled],
      backing: .buffered, defer: false)
    defer { window.close() }
    cell.frame = NSRect(x: 0, y: 0, width: 240, height: 24)
    window.contentView?.addSubview(cell)
    #expect(cell.motionInWindow, "started again once in the window")
    #expect(cell.shownMotion == .pulse)
  }

  /// A pulsing navigation row stills while its window is ordered out, and pulses again once
  /// the window is back (103735).
  @Test func aPulseStopsWhileItsWindowIsOrderedOut() throws {
    try #require(!ListNameCell.iconsStill)
    var shown = true
    let was = ListNameCell.windowShows
    ListNameCell.windowShows = { _ in shown }
    defer { ListNameCell.windowShows = was }
    let cell = ListNameCell()
    let starting = ListRowLook(
      name: "c", outline: .symbol(SidebarSymbols.microspace),
      filled: .symbol(SidebarSymbols.microspaceFill), state: NavState.starting, help: "")
    let window = QuietWindow(
      contentRect: NSRect(x: 0, y: 0, width: 240, height: 40), styleMask: [.titled],
      backing: .buffered, defer: false)
    defer { window.close() }
    cell.frame = NSRect(x: 0, y: 0, width: 240, height: 24)
    window.contentView?.addSubview(cell)
    cell.show(starting, isFolder: false)
    #expect(cell.effectRunning)
    shown = false
    NotificationCenter.default.post(
      name: NSWindow.didChangeOcclusionStateNotification, object: window)
    #expect(!cell.effectRunning, "stilled while the window is out")
    shown = true
    NotificationCenter.default.post(
      name: NSWindow.didChangeOcclusionStateNotification, object: window)
    #expect(cell.effectRunning, "running again once it is back")
  }

  /// The macrospace's fade, too, is started again in the window, so it never sits still.
  @Test func aStartingMacrospaceShownBeforeItsWindowFadesInIt() throws {
    try #require(!ListNameCell.iconsStill)
    let was = ListNameCell.windowShows
    ListNameCell.windowShows = { _ in true }
    defer { ListNameCell.windowShows = was }
    let cell = ListNameCell()
    let starting = ListRowLook(
      name: "Macrospace", outline: .macrospace(.outline), filled: .macrospace(.fill),
      state: NavState.starting, help: "")
    cell.show(starting, isFolder: false)
    let window = QuietWindow(
      contentRect: NSRect(x: 0, y: 0, width: 240, height: 40), styleMask: [.titled],
      backing: .buffered, defer: false)
    defer { window.close() }
    window.contentView?.addSubview(cell)
    #expect(cell.motionInWindow)
    if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
      #expect(cell.imageView?.layer?.animation(forKey: ListNameCell.fadeKey) != nil)
    }
  }
}
