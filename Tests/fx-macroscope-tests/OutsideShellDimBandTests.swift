import AppKit
import Foundation
import MacroHarness
import MicroProtocol
import Testing
import MacsTestSupport

@testable import fx_macroscope
@testable import MacsTerminal

/// The band (backlog 043352, tests B and C), in a real window: the wash the dim view drew
/// last (what shows until it draws again) against the rows the tagger dims now, and a
/// fresh drawing's pixels against both, row for row. B streams a filtered command; C
/// scrolls and resizes with no new bytes. Test A, the tagger alone, is `ShellDimBandTests`.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideShellDimBandTests {
  private static func mark(_ fields: String) -> String { "\u{1B}]7717;\(fields)\u{07}" }
  private static let sent = mark("sent")
  /// Full cells of ink at the start of every line, where the pixels are read.
  private static let ink = String(repeating: "\u{2588}", count: 6)
  /// The pixel checks' drawings, numbered, under the checkout's `tmp/band-pngs/`.
  private static var shot = 0

  @MainActor private struct Rig {
    let shell: ShellTerminal
    let view: ShellTerminalView
    let window: NSWindow

    func output(_ text: String) {
      shell.receive(.output(shell: shell.name, data: Data(text.utf8)))
    }

    func close() {
      view.detach()
      window.close()
    }
  }

  private func rig(size: NSSize = NSSize(width: 640, height: 420)) async throws -> Rig {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let shell = ShellTerminal(name: "1") { _ in }
    shell.receive(.size(shell: "1", rows: 24, cols: 80, control: true))
    let view = ShellTerminalView(shell: shell)
    // White ink on black: a bright row reads near 1, a washed one near 0.4.
    view.terminalView.nativeForegroundColor = .white
    view.terminalView.nativeBackgroundColor = .black
    view.attach()
    let window = QuietWindow(
      contentRect: NSRect(origin: NSPoint(x: 120, y: 120), size: size),
      styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = view.view
    window.orderFront(nil)
    let rig = Rig(shell: shell, view: view, window: window)
    await settle(rig)
    return rig
  }

  /// What the app's run loop does between frames: the main queue's turns, then a frame's
  /// drawing of every view marked for display (a test's main thread doesn't turn the run
  /// loop itself, and an accessory test window may not be sent frames).
  private func settle(_ rig: Rig) async {
    Self.turnTheRunLoop()
    rig.window.displayIfNeeded()
    Self.turnTheRunLoop()
  }

  private static func turnTheRunLoop() { CFRunLoopRunInMode(.defaultMode, 0.25, false) }

  /// A filtered command's start, its prompt's row inked too.
  private func startFilteredCommand(_ rig: Rig) {
    rig.output(Self.mark("kind=prompt") + Self.ink + " $ ")
    rig.output(Self.mark("kind=command;origin=agent;filter=1") + "grep x\r\n")
    rig.output(Self.mark("kind=stdout"))
  }

  private func lines(_ range: ClosedRange<Int>, sent: (Int) -> Bool) -> String {
    range.map { "\(Self.ink) line \($0)" + (sent($0) ? Self.sent : "") + "\r\n" }.joined()
  }

  /// Per screen row, what should show: `D` washed, `.` clear.
  private func expected(_ rig: Rig) -> String {
    let dimmed = Set(rig.view.dimmedRows)
    let rows = rig.view.terminalView.terminalDimensions.rows
    return String((0..<rows).map { dimmed.contains($0) ? "D" : "." })
  }

  /// Per screen row, from a fresh drawing of the terminal and its wash, laid on white:
  /// `D` washed, `.` clear, `~` part of each (the wash's edge crosses the row), ` ` dark
  /// with no wash. `cacheDisplay` leaves out SwiftTerm's own text and background, so the
  /// drawing holds the wash alone.
  private func pixelRows(_ rig: Rig) throws -> String {
    let terminalView = rig.view.terminalView
    let dims = terminalView.terminalDimensions
    let optimal = terminalView.getOptimalFrameSize()
    let cellHeight = optimal.height / CGFloat(dims.rows)
    let cellWidth = optimal.width / CGFloat(dims.cols)
    let rep = try #require(terminalView.bitmapImageRepForCachingDisplay(in: terminalView.bounds))
    terminalView.cacheDisplay(in: terminalView.bounds, to: rep)
    if let png = rep.representation(using: .png, properties: [:]) {
      let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("../../tmp/band-pngs").standardized
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      Self.shot += 1
      try png.write(to: dir.appendingPathComponent("band-\(Self.shot).png"))
    }
    let scale = CGFloat(rep.pixelsHigh) / terminalView.bounds.height
    let x = Int(cellWidth * 2.5 * scale)
    return String(
      (0..<dims.rows).map { row -> Character in
        let top = Int((CGFloat(row) * cellHeight * scale).rounded(.up)) + 1
        let bottom = max(top, Int((CGFloat(row + 1) * cellHeight * scale).rounded(.down)) - 2)
        var washed = 0
        var bright = 0
        for y in top...bottom where y < rep.pixelsHigh {
          guard let colour = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
          let ink = (colour.redComponent + colour.greenComponent + colour.blueComponent) / 3
          let level = ink * colour.alphaComponent + (1 - colour.alphaComponent)
          if level > 0.75 { bright += 1 } else if level > 0.2, level < 0.6 { washed += 1 }
        }
        if washed > 0, bright > 0 { return "~" }
        return washed > 0 ? "D" : bright > 0 ? "." : " "
      })
  }

  /// What differs at `step`: the last drawing, after a frame, against the tagger (a stale
  /// wash: the dim view wasn't marked to draw again; `needsDisplay` reads false on these
  /// views even just after it's set, so the mark can't be read directly), and the pixels
  /// against what should show (a misplaced wash).
  private func check(_ rig: Rig, _ step: String) throws -> [String] {
    var found: [String] = []
    let now = rig.view.dimmedRows
    if rig.view.washedRows != now {
      found.append(
        "\(step): stale: drew \(rig.view.washedRows.map { "\($0)" } ?? "nothing"), dims \(now)")
    }
    let want = expected(rig)
    let got = try pixelRows(rig)
    if got != want { found.append("\(step): pixels\n  want [\(want)]\n  got  [\(got)]") }
    let bounds = rig.view.terminalView.bounds
    if let frame = rig.view.dimFrame, abs(frame.width - bounds.width) >= 1 || abs(frame.height - bounds.height) >= 1
      || frame.minX != bounds.minX || frame.minY != bounds.minY
    {
      found.append(
        "\(step): dim frame \(String(describing: rig.view.dimFrame)) is not the terminal's \(rig.view.terminalView.bounds)"
      )
    }
    return found
  }

  // MARK: B: streaming

  @Test func theWashMatchesTheDimmedRowsWhileAFilteredCommandStreamsAndAfter() async throws {
    let rig = try await rig()
    defer { rig.close() }
    startFilteredCommand(rig)
    var found: [String] = []
    for chunk in 0..<6 {
      let first = chunk * 10 + 1
      rig.output(lines(first...(first + 9)) { $0 % 3 == 0 })
      await settle(rig)
      found += try check(rig, "after line \(first + 9)")
    }
    #expect(expected(rig).contains("D"), "some rows are dimmed")
    #expect(expected(rig).contains("."), "and some bright")
    rig.output(Self.mark("kind=prompt") + Self.ink + " $ ")
    await settle(rig)
    found += try check(rig, "after the prompt")
    #expect(found.isEmpty, "\(found.joined(separator: "\n"))")
  }

  @Test func aFilteredCommandWithEveryLineSentWashesNoRow() async throws {
    let rig = try await rig()
    defer { rig.close() }
    startFilteredCommand(rig)
    var found: [String] = []
    for chunk in 0..<4 {
      let first = chunk * 10 + 1
      rig.output(lines(first...(first + 9)) { _ in true })
      await settle(rig)
      found += try check(rig, "after line \(first + 9)")
      let pixels = try pixelRows(rig)
      if pixels.contains("D") || pixels.contains("~") {
        found.append("after line \(first + 9): a washed row [\(pixels)]")
      }
    }
    #expect(found.isEmpty, "\(found.joined(separator: "\n"))")
  }

  // MARK: C: scrolled and resized, no new bytes

  @Test func theWashFollowsAScrollAndAResizeWithNoNewBytes() async throws {
    let rig = try await rig()
    defer { rig.close() }
    startFilteredCommand(rig)
    rig.output(lines(1...60) { $0 % 3 == 0 })
    rig.output(Self.mark("kind=prompt") + Self.ink + " $ ")
    await settle(rig)
    var found = try check(rig, "at the end")
    // Scrolls by amounts that aren't multiples of three, so a stale wash is off its rows.
    for row in [5, 20, 31, 1000] {
      rig.view.scroll(toRow: row)
      await settle(rig)
      found += try check(rig, "scrolled to \(rig.view.topRow)")
    }
    rig.view.scroll(toRow: 10)
    await settle(rig)
    for size in [NSSize(width: 640, height: 300), NSSize(width: 480, height: 470)] {
      rig.window.setContentSize(size)
      await settle(rig)
      found += try check(rig, "resized to \(Int(size.width))×\(Int(size.height))")
    }
    #expect(found.isEmpty, "\(found.joined(separator: "\n"))")
  }
}
