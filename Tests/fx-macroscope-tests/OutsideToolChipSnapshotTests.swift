import AppKit
import MacsShared
import MacsSharedCore
import MacsTestSupport
import MicroProtocol
import Testing

@testable import fx_macroscope

/// A tool call's chip drawn for real (item 101059, `2026-12-11-101059-visual-transcript-tool-chips-design.md`,
/// Tests): each state in light and dark, saved as `docs/screenshots/tool-chips/`, and the cost
/// of 1,000 chip rows against 1,000 plain lines. The unit half is `ToolChipTests`.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideToolChipSnapshotTests {
  static let directory = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("docs/screenshots/tool-chips")

  static let modes: [(name: String, appearance: NSAppearance.Name)] = [
    ("light", .aqua), ("dark", .darkAqua),
  ]

  static let call = TranscriptLine(label: "run-shell", detail: "cargo test --workspace")
  static let failedCall = TranscriptLine(
    label: "run-shell", detail: "cargo test", failure: "failed (exit 1)")

  /// The chip states, each with the line it draws.
  static let states: [(name: String, line: TranscriptLine, state: StaticSharedRows.ChipState)] = [
    ("normal", call, .init(selected: false, hovered: false)),
    ("hovered", call, .init(selected: false, hovered: true)),
    ("selected", call, .init(selected: true, hovered: false)),
    ("selected-hovered", call, .init(selected: true, hovered: true)),
    ("failed", failedCall, .init(selected: false, hovered: false)),
  ]

  private let width: CGFloat = 420

  /// The chip drawn in a window of the given appearance, as a bitmap with its size in points.
  private func draw(
    _ line: TranscriptLine, _ state: StaticSharedRows.ChipState, appearance: NSAppearance.Name
  ) throws -> (rep: NSBitmapImageRep, size: CGSize) {
    let painted = StaticSharedRows.chip(line, state: state)
    let height = painted.layout(forWidth: width)
    let size = CGSize(width: width, height: height)
    painted.frame = CGRect(origin: .zero, size: size)
    let window = NSWindow(
      contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless],
      backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false  // ARC owns it: the default would release it again
    window.appearance = NSAppearance(named: appearance)
    window.contentView = painted
    painted.layoutSubtreeIfNeeded()
    let rep = try #require(painted.bitmapImageRepForCachingDisplay(in: painted.bounds))
    painted.cacheDisplay(in: painted.bounds, to: rep)
    window.close()
    return (rep, size)
  }

  /// The pixel `inset` points in from the chip's left edge, mid-height: 4 is the fill, left of
  /// the symbol; 0.5 is on the selected cell's outline (1.5 wide, drawn inside the edge).
  private func inside(
    _ drawn: (rep: NSBitmapImageRep, size: CGSize), inset: CGFloat = 4
  ) throws -> NSColor {
    let scale = CGFloat(drawn.rep.pixelsWide) / drawn.size.width
    let x = Int(inset * scale)
    let y = Int(drawn.size.height / 2 * scale)
    return try #require(drawn.rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
  }

  /// How many pixels of the result mark's box (14 x 14 at the width less 26, y 12) are red.
  private func redPixels(_ drawn: (rep: NSBitmapImageRep, size: CGSize)) -> Int {
    let scale = CGFloat(drawn.rep.pixelsWide) / drawn.size.width
    var count = 0
    for x in Int((width - 26) * scale)..<Int((width - 12) * scale) {
      for y in Int(12 * scale)..<Int(26 * scale) {
        guard let color = drawn.rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
        if color.redComponent > 0.6 && color.greenComponent < 0.4 && color.blueComponent < 0.4 {
          count += 1
        }
      }
    }
    return count
  }

  private func apart(_ one: NSColor, _ other: NSColor) -> CGFloat {
    max(
      abs(one.redComponent - other.redComponent), abs(one.greenComponent - other.greenComponent),
      abs(one.blueComponent - other.blueComponent), abs(one.alphaComponent - other.alphaComponent))
  }

  @Test func eachChipStateIsDrawnDistinctlyInLightAndDark() throws {
    try FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
    var pixels: [String: NSColor] = [:]
    var edges: [String: NSColor] = [:]
    var reds: [String: Int] = [:]
    for mode in Self.modes {
      for entry in Self.states {
        let drawn = try draw(entry.line, entry.state, appearance: mode.appearance)
        reds["\(entry.name)-\(mode.name)"] = redPixels(drawn)
        let png = try #require(drawn.rep.representation(using: .png, properties: [:]))
        try png.write(
          to: Self.directory.appendingPathComponent("\(entry.name)-\(mode.name).png"))
        pixels["\(entry.name)-\(mode.name)"] = try inside(drawn)
        edges["\(entry.name)-\(mode.name)"] = try inside(drawn, inset: 0.5)
      }
    }
    for mode in Self.modes {
      func pixel(_ name: String) throws -> NSColor {
        try #require(pixels["\(name)-\(mode.name)"])
      }
      let normal = try pixel("normal")
      #expect(apart(normal, try pixel("hovered")) > 0.01, "\(mode.name): hover shows")
      // The selected cell is outlined at its edge (the fill inside it stays the cell's).
      let normalEdge = try #require(edges["normal-\(mode.name)"])
      let selectedEdge = try #require(edges["selected-\(mode.name)"])
      #expect(apart(normalEdge, selectedEdge) > 0.02, "\(mode.name): selection shows")
      // Clicked wins over hovered (`cellLook`): the selected cell looks the same hovered.
      #expect(
        apart(try pixel("selected"), try pixel("selected-hovered")) < 0.01,
        "\(mode.name): clicked wins over hovered")
      // A failed call is a plain cell: the red cross at its end is the only sign.
      let failedReds = try #require(reds["failed-\(mode.name)"])
      let normalReds = try #require(reds["normal-\(mode.name)"])
      #expect(failedReds > 20, "\(mode.name): failed ends in a red cross, \(failedReds) red pixels")
      #expect(normalReds == 0, "\(mode.name): a call that went through has no red, \(normalReds)")
    }
    // A cell is one dark grey in both appearances (`StaticTranscriptStyle.cellFill`).
    #expect(
      apart(try #require(pixels["normal-light"]), try #require(pixels["normal-dark"])) < 0.02,
      "light and dark draw the same cell")
  }

  /// Paints each row once into a bitmap, the work a scrolled-in row costs, and returns the time.
  private func paintTime(_ rows: [StaticPaintedRow]) throws -> Duration {
    try ContinuousClock().measure {
      for painted in rows {
        let height = painted.layout(forWidth: width)
        painted.frame = CGRect(x: 0, y: 0, width: width, height: height)
        let rep = try #require(painted.bitmapImageRepForCachingDisplay(in: painted.bounds))
        painted.cacheDisplay(in: painted.bounds, to: rep)
      }
    }
  }

  /// Today's numbers are the plain lines: a chip row costs the same kind of work, a little
  /// more for its fill, outline and symbol, so 1,000 of them stay within three times.
  @Test func aThousandChipRowsPaintWithinThreeTimesAThousandPlainLines() throws {
    let count = 1000
    let plain = (0..<count).map { _ in StaticSharedRows.line(Self.call) }
    let chips = (0..<count).map { _ in
      StaticSharedRows.chip(Self.call, state: .init(selected: false, hovered: false))
    }
    _ = try paintTime(Array(plain.prefix(50)))  // warm up, the chips too (the first symbol load)
    _ = try paintTime(Array(chips.prefix(50)))
    let plainTime = try paintTime(plain)
    let chipTime = try paintTime(chips)
    print("tool chips: \(count) plain \(plainTime), \(count) chips \(chipTime)")
    #expect(chipTime < plainTime * 3, "chips \(chipTime) vs plain lines \(plainTime)")
  }
}
