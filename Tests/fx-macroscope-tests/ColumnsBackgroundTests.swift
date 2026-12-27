import AppKit
import Foundation
import MacsModel
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// Columns 2 onward take the colour of the navigation column's darker row stripe, in light
/// and dark (item 20261129235407). Compared as drawn, in a window that is never shown: the
/// stripes and the window's background are tinted by the wallpaper, `textBackgroundColor`
/// isn't, so the colours' values alone would hide the difference the human saw. The transcript
/// itself draws the mockup's flat `columnFill` since 020349 (design row S1.3).
@MainActor
struct ColumnsBackgroundTests {
  /// The appearances whose background is the stripe's own colour: light only, since 30 Nov.
  nonisolated static let appearances: [NSAppearance.Name] = [.aqua]

  /// `view` drawn as the content of a window in `appearance`.
  static func drawn(_ view: NSView, size: NSSize, in appearance: NSAppearance.Name) -> NSBitmapImageRep {
    let window = QuietWindow(
      contentRect: NSRect(origin: .zero, size: size),
      styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: appearance)
    view.frame = NSRect(origin: .zero, size: size)
    window.contentView = view
    view.layoutSubtreeIfNeeded()
    let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
    view.cacheDisplay(in: view.bounds, to: rep)
    window.close()
    return rep
  }

  static func rgb(_ rep: NSBitmapImageRep, x: Int, y: Int) -> [Int] {
    let c = rep.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!
    return [c.redComponent, c.greenComponent, c.blueComponent].map { Int(($0 * 255).rounded()) }
  }

  /// The transcript's background and a swatch of `columnFill`, drawn the same way in
  /// `appearance`.
  static func transcriptAndColumnFill(in appearance: NSAppearance.Name) -> (transcript: [Int], fill: [Int]) {
    let size = NSSize(width: 400, height: 400)
    let body = AgentPaneBodyView(pane: ProtocolPane(activityInterval: 3600))
    let rep = drawn(body, size: size, in: appearance)
    let swatchRep = drawn(Swatch(StaticTranscriptStyle.columnFill), size: size, in: appearance)
    return (
      rgb(rep, x: rep.pixelsWide / 2, y: rep.pixelsHigh / 3),
      rgb(swatchRep, x: swatchRep.pixelsWide / 2, y: swatchRep.pixelsHigh / 3)
    )
  }

  /// 020349 (design row S1.3): the transcript draws the mockup's flat `columnFill`, not the
  /// list's stripe (the human, 2026-12-24).
  @Test(arguments: [NSAppearance.Name.aqua, .darkAqua])
  func theTranscriptsBackgroundIsColumnFill(_ appearance: NSAppearance.Name) {
    let (transcript, fill) = Self.transcriptAndColumnFill(in: appearance)
    #expect(
      zip(transcript, fill).allSatisfy { abs($0 - $1) <= 1 },
      "\(appearance.rawValue): the transcript draws \(transcript), columnFill draws \(fill)")
  }

  @Test(arguments: appearances)
  func theColourIsTheDarkerOfTheStripes(_ appearance: NSAppearance.Name) {
    NSAppearance(named: appearance)!.performAsCurrentDrawingAppearance {
      let stripes = NSColor.alternatingContentBackgroundColors
      let picked = ColumnsBackground.stripe(in: NSAppearance(named: appearance)!)
      #expect(stripes.contains(picked))
      let others = stripes.filter { $0 != picked }
      for other in others {
        #expect(ColumnsBackground.lightness(picked) <= ColumnsBackground.lightness(other))
      }
    }
  }
}

extension ColumnsBackgroundTests {
  /// 020349 (design row S1.3): in dark mode the transcript is the mockup's #1E1E1E, no longer
  /// finding 76's #2A2827. Compared with a swatch of #1E1E1E drawn the same way, since an
  /// off-screen window's colour pipeline shifts a dark grey's values.
  @Test func inDarkModeTheTranscriptIsTheMockupsGrey() {
    let size = NSSize(width: 400, height: 400)
    let body = AgentPaneBodyView(pane: ProtocolPane(activityInterval: 3600))
    let rep = Self.drawn(body, size: size, in: .darkAqua)
    let background = Self.rgb(rep, x: rep.pixelsWide / 2, y: rep.pixelsHigh / 3)
    let grey = NSColor(srgbRed: 0x1E / 255, green: 0x1E / 255, blue: 0x1E / 255, alpha: 1)
    let swatchRep = Self.drawn(Swatch(grey), size: size, in: .darkAqua)
    let swatch = Self.rgb(swatchRep, x: swatchRep.pixelsWide / 2, y: swatchRep.pixelsHigh / 3)
    #expect(
      zip(background, swatch).allSatisfy { abs($0 - $1) <= 1 },
      "the transcript draws \(background), #1E1E1E draws \(swatch)")
  }
}

/// A view that fills itself with one colour.
private final class Swatch: NSView {
  let color: NSColor
  init(_ color: NSColor) {
    self.color = color
    super.init(frame: .zero)
  }
  required init?(coder: NSCoder) { fatalError("unused") }
  override func draw(_ dirtyRect: NSRect) {
    color.setFill()
    bounds.fill()
  }
}
