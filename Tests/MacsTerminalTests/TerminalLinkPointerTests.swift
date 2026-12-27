import AppKit
import Foundation
import SwiftTerm
import Testing

@testable import MacsTerminal

/// The decision behind the pointing hand over a link in a terminal view: which links a
/// click would open, and which cell the pointer is over. The cursor itself is the
/// monitor's, and is a hand check.
@MainActor
struct TerminalLinkPointerTests {
  @Test func theModifierModesNeedCommandAndTheOthersDoNot() {
    typealias Pointer = TerminalLinkPointer
    // SwiftTerm's default: ⌘ and a hovered link, implicit ones included.
    #expect(Pointer.lookup(for: .hoverWithModifier, command: true) == .explicitAndImplicit)
    #expect(Pointer.lookup(for: .hoverWithModifier, command: false) == nil)
    #expect(Pointer.lookup(for: .hover, command: false) == .explicitAndImplicit)
    #expect(Pointer.lookup(for: .hover, command: true) == .explicitAndImplicit)
    // The always modes open an explicit (OSC 8) link only.
    #expect(Pointer.lookup(for: .always, command: false) == .explicitOnly)
    #expect(Pointer.lookup(for: .alwaysWithModifier, command: true) == .explicitOnly)
    #expect(Pointer.lookup(for: .alwaysWithModifier, command: false) == nil)
  }

  @Test func aPointMapsToACellFromTheTopLeft() {
    let size = CGSize(width: 10, height: 20)
    let grid = (cols: 80, rows: 24)
    func cell(_ x: CGFloat, _ y: CGFloat) -> Position? {
      TerminalLinkPointer.cell(
        at: CGPoint(x: x, y: y), cellSize: size, viewHeight: 480, grid: grid)
    }
    // y runs up, so the top row is the highest y.
    #expect(cell(0, 479) == Position(col: 0, row: 0))
    #expect(cell(25, 479) == Position(col: 2, row: 0))
    #expect(cell(25, 439) == Position(col: 2, row: 2))
    #expect(cell(799, 1) == Position(col: 79, row: 23))
  }

  @Test func aPointOutsideTheGridHasNoCell() {
    let size = CGSize(width: 10, height: 20)
    let grid = (cols: 80, rows: 24)
    func cell(_ x: CGFloat, _ y: CGFloat) -> Position? {
      TerminalLinkPointer.cell(
        at: CGPoint(x: x, y: y), cellSize: size, viewHeight: 500, grid: grid)
    }
    #expect(cell(-1, 400) == nil)
    #expect(cell(800, 400) == nil)
    // The view is taller than the grid: the strip below the last row is no cell.
    #expect(cell(5, 10) == nil)
    #expect(cell(5, 501) == nil)
    #expect(TerminalLinkPointer.cell(
      at: .zero, cellSize: .zero, viewHeight: 480, grid: grid) == nil)
  }

  /// A real view with a URL printed in it: the link is found over its cells, with ⌘
  /// down, and not elsewhere, nor without ⌘.
  @Test func aUrlInTheViewIsALinkOverItsCellsWithCommandDown() throws {
    let view = MirrorTerminalView(
      frame: NSRect(x: 0, y: 0, width: 800, height: 600), options: .default)
    view.feed(text: "see https://example.com/page now")
    let terminal = try #require(view.reflectedTerminal)
    let optimal = view.getOptimalFrameSize()
    let width = optimal.width / CGFloat(terminal.cols)
    let height = optimal.height / CGFloat(terminal.rows)
    func point(col: Int, row: Int) -> CGPoint {
      CGPoint(
        x: (CGFloat(col) + 0.5) * width, y: view.bounds.height - (CGFloat(row) + 0.5) * height)
    }
    func link(col: Int, row: Int, command: Bool = true) -> String? {
      TerminalLinkPointer.link(at: point(col: col, row: row), in: view, command: command)
    }
    #expect(link(col: 10, row: 0) == "https://example.com/page")
    #expect(link(col: 10, row: 0, command: false) == nil)
    #expect(link(col: 1, row: 0) == nil)
    #expect(link(col: 30, row: 0) == nil)
    #expect(link(col: 10, row: 5) == nil)
  }

  /// The pop-up's text needs no ⌘: a URL under the pointer says where it goes, and that a
  /// ⌘-click is what opens it (the default mode); off the link, none.
  @Test func aUrlInTheViewHasAHoverWithoutCommandDown() throws {
    let view = MirrorTerminalView(
      frame: NSRect(x: 0, y: 0, width: 800, height: 600), options: .default)
    view.feed(text: "see https://example.com/page now")
    let terminal = try #require(view.reflectedTerminal)
    let optimal = view.getOptimalFrameSize()
    let width = optimal.width / CGFloat(terminal.cols)
    let height = optimal.height / CGFloat(terminal.rows)
    func hover(col: Int, row: Int) -> LinkHoverContent? {
      let point = CGPoint(
        x: (CGFloat(col) + 0.5) * width, y: view.bounds.height - (CGFloat(row) + 0.5) * height)
      return TerminalLinkPointer.hoverContent(at: point, in: view, workingDirectory: nil)
    }
    let content = try #require(hover(col: 10, row: 0))
    #expect(content.target == "https://example.com/page")
    #expect(content.hints == "⌘-click opens it in its app")
    #expect(hover(col: 1, row: 0) == nil)
    #expect(hover(col: 10, row: 5) == nil)
    view.linkHighlightMode = .hover
    #expect(try #require(hover(col: 10, row: 0)).hints == "click opens it in its app")
  }

  // MARK: Output and scrolls under a still pointer (085434)

  /// A burst of screen changes queues one look, which runs after the update and clears.
  @Test func aBurstOfRefreshesQueuesOneLookThatThenClears() async throws {
    let view = MirrorTerminalView(
      frame: NSRect(x: 0, y: 0, width: 800, height: 600), options: .default)
    let pointer = TerminalLinkPointer(watching: view)
    let hover = try #require(pointer.hover)
    hover.schedule = { _, action in
      action()
      return {}
    }
    hover.buttonIsDown = { false }
    hover.pointer(over: LinkHoverContent(target: "https://example.com"), at: .zero)
    #expect(hover.shown != nil)
    #expect(!pointer.refreshQueued)
    pointer.refresh()
    pointer.refresh()
    #expect(pointer.refreshQueued)
    for _ in 0..<100 where pointer.refreshQueued {
      try? await Task.sleep(for: .milliseconds(10))
    }
    #expect(!pointer.refreshQueued)
    #expect(hover.shown == nil, "no link under the pointer now (the view has no window)")
  }

  /// With no pop-up, none waiting and no hand, output costs no look; and the view reports
  /// its changed rows only because the pointer turned that on.
  @Test func refreshesCostNothingWithoutAPopUpAndTheViewReportsChangedRows() {
    let view = MirrorTerminalView(
      frame: NSRect(x: 0, y: 0, width: 800, height: 600), options: .default)
    #expect(!view.notifyUpdateChanges)
    let pointer = TerminalLinkPointer(watching: view)
    #expect(view.notifyUpdateChanges)
    pointer.refresh()
    #expect(!pointer.refreshQueued)
  }

  /// The guard tells the view of a scroll and of changed rows, which is what sends the
  /// shell view's pointer to look again.
  @Test func theGuardReportsAScrollAndChangedRows() throws {
    let view = TerminalView(frame: .zero)
    let guardian = ClipboardReadGuard(installingOn: view)
    var scrolls = 0
    var changes = 0
    guardian.onScrolled = { scrolls += 1 }
    guardian.onRangeChanged = { changes += 1 }
    let delegate = try #require(view.terminalDelegate)
    delegate.scrolled(source: view, position: 0.5)
    delegate.rangeChanged(source: view, startY: 0, endY: 3)
    #expect(scrolls == 1)
    #expect(changes == 1)
  }
}
