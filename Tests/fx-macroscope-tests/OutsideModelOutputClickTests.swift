import AppKit
import MacsTestSupport
import MicroProtocol
import SwiftUI
import Testing

@testable import fx_macroscope

/// A click on the working row, in a real window (094509): it picks Model Output for the
/// detail panel and the row shows its mark. Wired as the app wires it (`AppModel.showModelOutput`).
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideModelOutputClickTests {
  typealias Fixture = OutsideStaticTranscriptTests.Fixture
  typealias Scenes = OutsideTranscriptMockupScenesTests

  /// Where the panel picture goes, for checking by eye (020349).
  static let directory = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("tmp/model-output-click")

  @Test("a click on the working row opens Model Output and marks the row")
  func aClickOnTheWorkingRowPicksModelOutput() async throws {
    let f = Fixture()
    defer { f.close() }
    f.transcript.started()
    f.notes(30)
    f.show()
    try await f.settle()
    try #require(f.expectedRows.last == .working, "the agent is working")
    let pick = f.pane.toolCallsPick
    pick.onScreen = true
    let transcript = f.transcript
    f.pane.showModelOutput = { pick.showModelOutput(watching: transcript) }

    let row = try #require(f.rowViews.last)
    let point = CGPoint(x: row.frame.midX, y: row.frame.midY)
    #expect(f.controller.target(at: point) == .modelOutput)
    #expect(f.controller.click(at: point))

    #expect(pick.modelOutput)
    #expect(pick.entry == nil)
    try await f.wait(for: "the working row is marked") {
      (f.rowViews.last as? StaticWorkingRow)?.isMarked == true
    }
  }

  @Test("Model Output shows in the panel's frame, under its band, with the arrow at the working row")
  func modelOutputIsDrawnInThePanel() async throws {
    let scene = try Scenes.Scene(fixture: "mockup-conversation", panel: true, height: Scenes.height)
    defer { scene.close() }
    let pane = scene.pane
    pane.receive(.output(.message(.title(activity: .working))))
    pane.receive(.output(.message(.thinkingDelta(text: "The crop still looks off by a few pixels. "))))
    pane.receive(.output(.message(.thinkingDelta(text: "Checking it against the mockup at half size.\n"))))
    try await scene.settle()
    try #require(scene.rowIDs.last == .working, "the agent is working")
    let pick = pane.toolCallsPick
    pick.onScreen = true
    let transcript = scene.transcript
    pane.showModelOutput = { pick.showModelOutput(watching: transcript) }

    let controller = try #require(scene.controller)
    let row = try #require(controller.rowsInOrder.last as? StaticWorkingRow, "the working row")
    let point = CGPoint(x: row.frame.midX, y: row.frame.midY)
    #expect(controller.target(at: point) == .modelOutput)
    #expect(controller.click(at: point))
    try await scene.settle()

    #expect(pick.modelOutput)
    #expect(row.isMarked)
    // The arrow points at the working row's middle.
    let contentHeight = scene.content.bounds.height
    let middle = contentHeight - row.convert(row.bounds, to: nil).midY
    let arrowY = try #require(pick.arrowY, "the transcript told the panel where the row is")
    #expect(abs(arrowY - middle) <= 0.5, "arrowY \(arrowY), the row's middle \(middle)")
    #expect(pick.arrowWindow == ObjectIdentifier(scene.window), "the arrow is for this window")
    // The frame's place, as the panel read it, and whether the arrow fits there.
    let frame = reader(in: scene.content)
    #expect(frame != nil, "the panel's frame")
    let place = frame?.reported
    #expect(place?.window == ObjectIdentifier(scene.window), "the frame reported this window: \(String(describing: place))")
    if let frame, let place {
      let local = arrowY - place.top
      #expect(
        ToolCallsPanelShape.showsArrow(at: local, height: frame.bounds.height),
        "the arrow fits: \(local) down a frame \(frame.bounds.height) high")
    }
    try FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
    let picture = try png(scene.content)
    try picture.write(to: Self.directory.appendingPathComponent("panel.png"))

    // The band: the sparkle and the title stand out from the band's own fill.
    let bitmap = try #require(NSBitmapImageRep(data: picture))
    let left = Scenes.transcriptWidth + ToolCallsMetrics.frameInset
    let top = try #require(place?.top, "the frame's top")
    let band = (top + 4)..<(top + ToolCallsMetrics.band - 4)
    let fill = try #require(
      bitmap.colorAt(
        x: Int(Scenes.transcriptWidth + Scenes.panelWidth - ToolCallsMetrics.frameInset - 16),
        y: Int(top + ToolCallsMetrics.band / 2)))
    func inked(_ xs: Range<CGFloat>) -> Int {
      var count = 0
      for x in stride(from: xs.lowerBound, to: xs.upperBound, by: 1) {
        for y in stride(from: band.lowerBound, to: band.upperBound, by: 1) {
          guard let color = bitmap.colorAt(x: Int(x), y: Int(y)) else { continue }
          if differs(color, fill) { count += 1 }
        }
      }
      return count
    }
    let sparkle = left + ToolCallsMetrics.bandIconX
    #expect(inked(sparkle..<(sparkle + StaticTranscriptStyle.glyphSide)) > 10, "the sparkle is drawn")
    let title = left + ToolCallsMetrics.bandNameX
    #expect(inked(title..<(title + 90)) > 30, "the title is drawn")

    // The label and the text, under the band.
    let body = try #require(
      bitmap.colorAt(x: Int(left + ToolCallsMetrics.inset + 400), y: Int(top + ToolCallsMetrics.band + 200)))
    var written = 0
    for x in Int(left + ToolCallsMetrics.inset)..<Int(left + ToolCallsMetrics.inset + 300) {
      for y in Int(top + ToolCallsMetrics.band + 10)..<Int(top + ToolCallsMetrics.band + 110) {
        if let color = bitmap.colorAt(x: x, y: y), differs(color, body) { written += 1 }
      }
    }
    #expect(written > 200, "the label and the text are drawn (\(written))")

    // The arrow: the frame's outline juts out left of the frame at the row's middle.
    func arrowInk(_ bitmap: NSBitmapImageRep) -> Int {
      guard
        let page = bitmap.colorAt(
          x: Int(left - ToolCallsMetrics.frameInset / 2), y: Int(top + ToolCallsMetrics.band + 40))
      else { return 0 }
      var count = 0
      for x in Int(left - ToolCallsMetrics.arrowTip)..<Int(left - 2) {
        for y in Int(arrowY - 12)...Int(arrowY + 12) {
          if let color = bitmap.colorAt(x: x, y: y), differs(color, page) { count += 1 }
        }
      }
      return count
    }
    let first = arrowInk(bitmap)
    #expect(frame?.drawn?.place == place, "the panel holds the frame's place")
    #expect(frame?.drawn?.arrowY != nil, "the panel was given the arrow")
    #expect(first > 10, "the arrow is drawn at the working row (\(first))")
  }

  /// The panel alone, its arrow given: drawn whatever the content (020349: tells a panel that
  /// can't draw the arrow from one never given it).
  @Test("the panel draws its arrow with Model Output's content as with a call's", arguments: ["text", "none", "human"])
  func thePanelDrawsItsArrow(_ content: String) async throws {
    _ = NSApplication.shared
    let styled = NSAttributedString(
      string: "Some thinking", attributes: [.font: StaticTranscriptStyle.body, .foregroundColor: NSColor.labelColor])
    let panel: ToolCallsPanel =
      switch content {
      case "text":
        ToolCallsPanel(band: .modelOutput, parts: [], follow: true, arrowY: 200, scrollBack: {}, text: styled)
      case "none":
        ToolCallsPanel(
          band: .modelOutput, parts: [.none(label: ModelOutputLook.label)], follow: true, arrowY: 200, scrollBack: {})
      default:
        ToolCallsPanel(band: .human, parts: [], follow: false, arrowY: 200, scrollBack: {})
      }
    let size = NSSize(width: 400, height: 500)
    let host = NSHostingView(
      rootView: panel.padding(ToolCallsMetrics.frameInset).padding(.leading, 40)
        .environment(\.controlActiveState, .key))
    host.frame = NSRect(origin: .zero, size: size)
    let window = QuietWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: .darkAqua)
    window.contentView = host
    window.orderFront(nil)
    defer { window.close() }
    let deadline = ContinuousClock.now + .milliseconds(500)
    while ContinuousClock.now < deadline {
      window.layoutIfNeeded()
      window.displayIfNeeded()
      try await Task.sleep(for: .milliseconds(50))
    }
    let picture = try png(host)
    try FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
    try picture.write(to: Self.directory.appendingPathComponent("alone-\(content).png"))
    let bitmap = try #require(NSBitmapImageRep(data: picture))
    let left = 40 + ToolCallsMetrics.frameInset
    let y = ToolCallsMetrics.frameInset + 200
    let page = try #require(bitmap.colorAt(x: 10, y: Int(y)))
    var ink = 0
    for x in Int(left - ToolCallsMetrics.arrowTip)..<Int(left - 2) {
      for dy in -12...12 {
        if let color = bitmap.colorAt(x: x, y: Int(y) + dy), differs(color, page) { ink += 1 }
      }
    }
    #expect(ink > 10, "the arrow is drawn with \(content) (\(ink))")
  }

  /// The panel's frame reader, in the panel's host.
  private func reader(in view: NSView) -> ToolCallsPlaceReader.Reader? {
    if let reader = view as? ToolCallsPlaceReader.Reader { return reader }
    return view.subviews.lazy.compactMap(reader(in:)).first
  }

  /// Whether two colors differ to the eye.
  private func differs(_ a: NSColor, _ b: NSColor) -> Bool {
    guard let a = a.usingColorSpace(.deviceRGB), let b = b.usingColorSpace(.deviceRGB) else { return false }
    let gap = abs(a.redComponent - b.redComponent) + abs(a.greenComponent - b.greenComponent)
      + abs(a.blueComponent - b.blueComponent)
    return gap > 0.15
  }

  /// The view drawn in-process at 1x over the window's background, as PNG (as the mockup
  /// scenes save theirs; no screen capture).
  private func png(_ view: NSView) throws -> Data {
    let size = view.bounds.size
    func bitmap() throws -> NSBitmapImageRep {
      let rep = try #require(
        NSBitmapImageRep(
          bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
          bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
          colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
      rep.size = size
      return rep
    }
    let drawn = try bitmap()
    view.cacheDisplay(in: view.bounds, to: drawn)
    let out = try bitmap()
    let context = try #require(NSGraphicsContext(bitmapImageRep: out))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    (view.window?.effectiveAppearance ?? view.effectiveAppearance).performAsCurrentDrawingAppearance {
      NSColor.windowBackgroundColor.setFill()
      NSRect(origin: .zero, size: size).fill()
    }
    drawn.draw(
      in: NSRect(origin: .zero, size: size), from: .zero, operation: .sourceOver, fraction: 1,
      respectFlipped: false, hints: nil)
    NSGraphicsContext.restoreGraphicsState()
    return try #require(out.representation(using: .png, properties: [:]))
  }
}
