import AppKit
import MacsTestSupport
import SwiftUI
import Testing

@testable import fx_macroscope

/// The composer's buttons against its field (backlog `20261116052348`; the human, 16 Nov:
/// the icons were off-centre): the real `ComposerRow` and field look, drawn in a real
/// window. A one-line field and its icons share a centre; a taller one keeps them
/// level with its last line (as in Messages). Saves the pictures in
/// `tmp/composer-row-<name>.png` to look at. Host-only: it needs real windows.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideComposerRowTests {
  final class Frames {
    var field = CGRect.zero
    var icon = CGRect.zero
  }

  static let directory = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("tmp")

  /// Draws the row with `text` in the field and `symbol` beside it; returns where the
  /// field's card and the icon landed (in the row's own space).
  private func draw(_ text: String, symbol: String, name: String) async throws -> Frames {
    let frames = Frames()
    let row = ComposerRow {
      // The composer's own text view (since M1, 23 Nov), so the row is checked as drawn.
      ComposerTextView(
        text: .constant(text), focused: .constant(false), focusRequest: 0,
        placeholder: "Message"
      ) {}
        .composerCard(focused: false)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("row")) } action: {
          frames.field = $0
        }
    } trailing: {
      Image(systemName: symbol)
        .imageScale(.large)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("row")) } action: {
          frames.icon = $0
        }
    }
    .labelStyle(.iconOnly)
    .coordinateSpace(name: "row")
    .padding(10)
    .frame(width: 320, alignment: .topLeading)
    .fixedSize(horizontal: false, vertical: true)
    .background(Color(nsColor: .windowBackgroundColor))

    let window = QuietWindow(
      contentRect: NSRect(x: 0, y: 0, width: 320, height: 200),
      styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let host = NSHostingView(rootView: row)
    window.contentView = host
    window.orderFront(nil)
    try await Task.sleep(for: .milliseconds(400))
    host.layoutSubtreeIfNeeded()

    window.setContentSize(host.fittingSize)
    try await Task.sleep(for: .milliseconds(200))
    host.layoutSubtreeIfNeeded()
    let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
    host.cacheDisplay(in: host.bounds, to: rep)
    let png = try #require(rep.representation(using: .png, properties: [:]))
    try FileManager.default.createDirectory(
      at: Self.directory, withIntermediateDirectories: true)
    try png.write(to: Self.directory.appendingPathComponent("composer-row-\(name).png"))
    window.close()
    return frames
  }

  @Test("one line: each icon's centre is the field's centre")
  func oneLine() async throws {
    for (symbol, name) in [
      ("arrow.up.circle.fill", "send"), ("stop.circle.fill", "interrupt"),
      ("mic.fill", "mic"),
    ] {
      let frames = try await draw("Hello", symbol: symbol, name: "single-\(name)")
      #expect(frames.field.height > 0 && frames.icon.height > 0, "\(name) was laid out")
      #expect(abs(frames.icon.midY - frames.field.midY) < 0.5, "\(name): \(frames.icon) vs \(frames.field)")
    }
  }

  @Test("several lines: the icons stay level with the last line")
  func severalLines() async throws {
    let one = try await draw("Hello", symbol: "arrow.up.circle.fill", name: "single")
    let many = try await draw(
      "one\ntwo\nthree\nfour", symbol: "arrow.up.circle.fill", name: "multi")
    #expect(many.field.height > one.field.height + 20, "the field grew")
    // The last line's box is as tall as a one-line field, at the bottom.
    let lastLineMid = many.field.maxY - one.field.height / 2
    #expect(abs(many.icon.midY - lastLineMid) < 0.5, "\(many.icon) vs \(many.field)")
  }
}
