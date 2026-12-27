import AppKit
import Foundation
import Testing

@testable import MacsTerminal
@testable import fx_macroscope

/// The link hover pop-up (085434): its hint lines, its timing, its text and its place. The
/// transcript's own driver is tested in `OutsideStaticTranscriptClicksTests`.
@MainActor
struct LinkHoverPopupTests {
  private let page = LinkHoverContent(target: "https://example.com/page", hints: "h", status: nil)
  private let other = LinkHoverContent(target: "https://example.com/other", hints: "h", status: nil)

  /// A host, the hover on it and the delays it scheduled, to fire by hand.
  @MainActor
  private final class Rig {
    let host = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
    let hover: LinkHover
    var timers: [@MainActor () -> Void] = []
    var cancelled = 0

    init() {
      hover = LinkHover(host: host)
      hover.schedule = { [weak self] _, action in
        self?.timers.append(action)
        return { [weak self] in
          self?.cancelled += 1
          self?.timers.removeAll()
        }
      }
      hover.buttonIsDown = { false }
    }

    /// Fires the waiting delay, once.
    func fire() {
      guard !timers.isEmpty else { return }
      timers.removeFirst()()
    }
  }

  // MARK: The hint lines

  @Test func aFileOfTheAppHasTheContentAreaAndNewWindowHints() {
    let url = URL(fileURLWithPath: "/tmp/a.md")
    #expect(
      LinkClick.hints(for: url, opensInApp: true)
        == "⌘-click opens in the content area · ⌥⌘-click opens in a new window")
  }

  @Test func aWebLinkOrAnOtherAppsFileHasTheFrontAndBehindHints() {
    let hint = "click opens it in the front · ⌘-click opens it behind"
    #expect(LinkClick.hints(for: URL(string: "https://example.com")!, opensInApp: false) == hint)
    #expect(LinkClick.hints(for: URL(fileURLWithPath: "/tmp/a.zip"), opensInApp: false) == hint)
  }

  @Test func aLinkWithNoTargetHasNoHints() {
    #expect(LinkClick.hints(for: nil, opensInApp: true) == nil)
  }

  // MARK: Timing

  @Test func thePopupShowsAfterTheDelayAndNotBefore() {
    let rig = Rig()
    rig.hover.pointer(over: page, at: NSPoint(x: 200, y: 150))
    #expect(rig.hover.shown == nil)
    #expect(rig.hover.popup.superview == nil)
    rig.fire()
    #expect(rig.hover.shown == page)
    #expect(rig.hover.popup.superview === rig.host)
    #expect(rig.hover.popup.content == page)
  }

  @Test func theDelayIsOneConstantOfThreeTenthsOfASecond() {
    #expect(LinkHover.delay == 0.3)
  }

  @Test func aMoveOnAndOffBeforeTheDelayShowsNothing() {
    let rig = Rig()
    rig.hover.pointer(over: page, at: NSPoint(x: 200, y: 150))
    rig.hover.pointer(over: nil, at: NSPoint(x: 220, y: 150))
    #expect(rig.cancelled == 1)
    #expect(rig.timers.isEmpty)
    #expect(rig.hover.shown == nil)
    #expect(rig.hover.popup.superview == nil)
  }

  @Test func movingWithinTheSameLinkDoesNotRestartTheDelay() {
    let rig = Rig()
    rig.hover.pointer(over: page, at: NSPoint(x: 200, y: 150))
    rig.hover.pointer(over: page, at: NSPoint(x: 210, y: 150))
    #expect(rig.timers.count == 1)
    #expect(rig.cancelled == 0)
  }

  // MARK: Going

  @Test func hidingTakesItAwayAndItsWaitingTimer() {
    let rig = Rig()
    rig.hover.pointer(over: page, at: NSPoint(x: 200, y: 150))
    rig.fire()
    rig.hover.hide()
    #expect(rig.hover.popup.superview == nil)
    #expect(rig.hover.shown == nil)
    rig.hover.pointer(over: page, at: NSPoint(x: 200, y: 150))
    rig.hover.hide()
    #expect(rig.timers.isEmpty, "a key or a scroll cancels the wait")
  }

  @Test func noPopupShowsWhileAMouseButtonIsDown() {
    let rig = Rig()
    rig.hover.buttonIsDown = { true }
    rig.hover.pointer(over: page, at: NSPoint(x: 200, y: 150))
    #expect(rig.timers.isEmpty)
    #expect(rig.hover.pending == nil)
  }

  @Test func theButtonGoingDownHidesAShownPopup() {
    let rig = Rig()
    rig.hover.pointer(over: page, at: NSPoint(x: 200, y: 150))
    rig.fire()
    rig.hover.buttonIsDown = { true }
    rig.hover.pointer(over: page, at: NSPoint(x: 205, y: 150))
    #expect(rig.hover.shown == nil)
  }

  @Test func movingFromOneLinkToAnotherChangesTheTextWithoutAHide() {
    let rig = Rig()
    rig.hover.pointer(over: page, at: NSPoint(x: 200, y: 150))
    rig.fire()
    rig.hover.pointer(over: other, at: NSPoint(x: 260, y: 150))
    #expect(rig.hover.shown == other)
    #expect(rig.hover.popup.superview === rig.host, "never removed")
    #expect(rig.hover.popup.content == other)
    #expect(rig.timers.isEmpty, "no new wait")
  }

  @Test func thePopupTakesNoClicks() {
    let popup = LinkHoverPopup()
    popup.show(page, maxWidth: 300)
    #expect(popup.hitTest(NSPoint(x: 2, y: 2)) == nil)
  }

  // MARK: Text

  @Test func aLongPathIsShortenedInTheMiddleAndTheFileNameShows() {
    let path = "/Users/me/Development/fx-agents/fx-macroscope/docs/designs/navigation-column.md"
    let font = LinkHoverPopup.font
    let width = LinkHoverPopup.width(of: path, font: font) / 2
    let shortened = LinkHoverPopup.shortened(path, toFit: width, font: font)
    #expect(shortened.contains("…"))
    #expect(shortened.hasPrefix("/Users"), "the start shows")
    #expect(shortened.hasSuffix("navigation-column.md"), "the file name shows")
    #expect(LinkHoverPopup.width(of: shortened, font: font) <= width)
  }

  @Test func aShortTargetIsLeftAlone() {
    #expect(LinkHoverPopup.shortened("/tmp/a.md", toFit: 500, font: LinkHoverPopup.font) == "/tmp/a.md")
  }

  @Test func aNarrowPaneCapsThePillsWidth() {
    let popup = LinkHoverPopup()
    let path = String(repeating: "dir/", count: 40) + "file.md"
    popup.show(LinkHoverContent(target: path, hints: nil, status: nil), maxWidth: 200)
    #expect(popup.frame.width <= 200)
  }

  @Test func theStatusLineIsAnOptionalSecondLine() {
    let plain = LinkHoverPopup()
    plain.show(LinkHoverContent(target: "a", hints: "h", status: nil), maxWidth: 300)
    let withStatus = LinkHoverPopup()
    withStatus.show(LinkHoverContent(target: "a", hints: "h", status: "missing"), maxWidth: 300)
    #expect(withStatus.frame.height > plain.frame.height)
  }

  // MARK: Place

  @Test func theBottomLeftIsTheHomeAndTheCornerPointerMovesItRight() {
    let bounds = NSRect(x: 0, y: 0, width: 400, height: 300)
    let size = NSSize(width: 120, height: 36)
    let home = LinkHoverPopup.origin(in: bounds, size: size, onRight: false)
    #expect(home == NSPoint(x: LinkHoverPopup.inset, y: LinkHoverPopup.inset))
    #expect(LinkHoverPopup.origin(in: bounds, size: size, onRight: true).x == 400 - LinkHoverPopup.inset - 120)
    #expect(
      LinkHoverPopup.isOnRight(pointer: NSPoint(x: 20, y: 10), in: bounds, size: size, wasOnRight: false))
    #expect(
      !LinkHoverPopup.isOnRight(pointer: NSPoint(x: 300, y: 150), in: bounds, size: size, wasOnRight: false))
  }

  @Test func itFlipsBackOnlyWhenThePointerLeavesAZoneLarger() {
    let bounds = NSRect(x: 0, y: 0, width: 400, height: 300)
    let size = NSSize(width: 120, height: 36)
    // Just outside the entry zone, inside the larger one: stays on the right.
    let edge = NSPoint(x: 120 + LinkHoverPopup.inset + 8 + 10, y: 10)
    #expect(!LinkHoverPopup.isOnRight(pointer: edge, in: bounds, size: size, wasOnRight: false))
    #expect(LinkHoverPopup.isOnRight(pointer: edge, in: bounds, size: size, wasOnRight: true))
    let far = NSPoint(x: 300, y: 10)
    #expect(!LinkHoverPopup.isOnRight(pointer: far, in: bounds, size: size, wasOnRight: true))
  }
}
