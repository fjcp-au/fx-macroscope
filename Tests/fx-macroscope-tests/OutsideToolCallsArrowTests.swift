import AppKit
import MacsTestSupport
import MicroProtocol
import SwiftUI
import Testing

@testable import fx_macroscope

/// The Details panel's arrow in a real window (item 020349, F1): a click on a call's cell
/// marks it, and the arrow's tip on the panel's left edge sits at the cell's middle, measured
/// in one frame (the window content view's, top down) as the transcript measures it.
/// Outside: it needs a real window, a click and a layout.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideToolCallsArrowTests {
  typealias Scenes = OutsideTranscriptMockupScenesTests

  /// The panel's frame reader, in the panel's host.
  private func reader(in view: NSView) -> ToolCallsPlaceReader.Reader? {
    if let reader = view as? ToolCallsPlaceReader.Reader { return reader }
    return view.subviews.lazy.compactMap(reader(in:)).first
  }

  @Test("the arrow's tip is at the clicked cell's middle")
  func theTipIsAtTheCellsMiddle() async throws {
    let scene = try Scenes.Scene(fixture: "mockup-conversation", panel: true, height: Scenes.height)
    defer { scene.close() }
    try await scene.settle()
    let entry = try #require(scene.entry(for: .call(containing: "--scale 1.5")))
    try scene.click(entry: entry)
    try await scene.settle()

    let pick = scene.pane.toolCallsPick
    #expect(pick.entry == entry, "the click picked the call")
    let cellMiddle = try #require(pick.arrowY, "the transcript told the panel where the cell is")
    #expect(pick.arrowWindow == ObjectIdentifier(scene.window))

    // The cell's middle, measured here as `updateArrow` does.
    let row = try #require(scene.row(ofEntry: entry))
    let contentHeight = try #require(scene.window.contentView).bounds.height
    let measured = contentHeight - row.convert(row.bounds, to: nil).midY
    #expect(abs(measured - cellMiddle) <= 0.5, "arrowY \(cellMiddle), the cell's middle \(measured)")

    // The frame's top, as the panel read it, and the tip it draws.
    let frame = try #require(reader(in: scene.content), "the panel's frame")
    let frameTop = contentHeight - frame.convert(frame.bounds, to: nil).maxY
    let place = try #require(frame.reported, "the frame reported its place")
    #expect(place.window == ObjectIdentifier(scene.window))
    #expect(abs(place.top - frameTop) <= 0.5, "the reported top \(place.top), the frame's \(frameTop)")
    // As the panel computes it: the cell's middle, down from the frame's top.
    let local = cellMiddle - place.top
    #expect(ToolCallsPanelShape.showsArrow(at: local, height: frame.bounds.height))
    let path = ToolCallsPanelShape(arrowY: local).path(in: CGRect(origin: .zero, size: frame.bounds.size))
    let tip = CGPoint(x: -ToolCallsMetrics.arrowTip, y: local)
    #expect(path.boundingRect.minX == tip.x, "the outline reaches the tip")
    let tipInWindow = frameTop + tip.y
    #expect(abs(tipInWindow - measured) <= 0.5, "the tip at \(tipInWindow), the cell's middle at \(measured)")
  }
}
