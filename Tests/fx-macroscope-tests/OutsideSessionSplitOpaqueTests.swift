import AppKit
import MacsTestSupport
import SwiftUI
import Testing

@testable import fx_macroscope

/// A file session's pane lies over the deck of terminals, so nothing in it may be clear
/// (the human, 16 Nov: the divider's gap and the tab strip showed the terminal behind).
/// Draws the real `SessionSplitView` with clear sides, as the tab strips are, over a
/// busy red-and-yellow backdrop standing for the terminal, in a real window, and
/// looks at the pixels of the gap and of a strip. Saves `tmp/split-opaque.png` to look
/// at. Host-only: it needs a real window.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideSessionSplitOpaqueTests {
  static let output = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("tmp/split-opaque.png")

  /// A pixel of the backdrop's: strongly red (the window background is grey).
  private func isBackdrop(_ color: NSColor?) -> Bool {
    guard let c = color?.usingColorSpace(.sRGB) else { return true }
    return c.redComponent > c.greenComponent + 0.3 && c.redComponent > c.blueComponent + 0.3
  }

  @Test("the divider's gap and the sides show nothing of what is behind")
  func opaque() async throws {
    let size = NSSize(width: 600, height: 240)
    let split = FileSessionLayout.Split(.viewer)
    let view = ZStack {
      // The terminal behind: red, with lines of text on it.
      Color.red
      VStack(alignment: .leading, spacing: 0) {
        ForEach(0..<14, id: \.self) { n in
          Text(String(repeating: "terminal output \(n) ", count: 10))
            .font(.system(.body, design: .monospaced))
            .foregroundStyle(.yellow)
            .lineLimit(1)
        }
      }
      SessionSplitView(
        split: split, showsBoth: true, keepsLeft: false, help: "", label: ""
      ) {
        // A strip with clear space around its tab, as the shell tab bar is.
        VStack(spacing: 0) {
          HStack { Text("conversation"); Spacer() }
          Divider()
          Spacer()
        }
      } right: {
        VStack(spacing: 0) {
          HStack { Text("1"); Spacer() }
          Divider()
          Spacer()
        }
      }
    }
    .frame(width: size.width, height: size.height)

    let window = QuietWindow(
      contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
      backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: .darkAqua)
    let host = NSHostingView(rootView: view)
    window.contentView = host
    window.orderFront(nil)
    defer { window.close() }
    try await Task.sleep(for: .milliseconds(500))
    host.layoutSubtreeIfNeeded()

    let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
    host.cacheDisplay(in: host.bounds, to: rep)
    let png = try #require(rep.representation(using: .png, properties: [:]))
    try FileManager.default.createDirectory(
      at: Self.output.deletingLastPathComponent(), withIntermediateDirectories: true)
    try png.write(to: Self.output)

    // The window is drawn at its backing scale: pixels, not points.
    let scale = Double(rep.pixelsWide) / Double(size.width)
    func pixel(_ x: Double, _ y: Double) -> NSColor? {
      rep.colorAt(x: Int(x * scale), y: Int(y * scale))
    }
    let leftWidth = FileSessionLayout.viewWidth(
      fraction: FileSessionLayout.shared.fraction(split), in: Double(size.width),
      divider: SessionSplitView<EmptyView, EmptyView>.dividerWidth)
    let gap = stride(from: Double(leftWidth) + 1, through: Double(leftWidth) + 5, by: 1)
    var behind: [String] = []
    for y in stride(from: 2.0, to: Double(size.height) - 2, by: 6) {
      for x in gap where isBackdrop(pixel(x, y)) { behind.append("gap \(x),\(y)") }
    }
    // The strips: along the top row of each side, clear of the labels.
    for (name, from, to) in [
      ("left strip", 100.0, Double(leftWidth) - 10),
      ("right strip", Double(leftWidth) + 100, Double(size.width) - 10),
    ] {
      for y in stride(from: 2.0, to: 20, by: 4) {
        for x in stride(from: from, to: to, by: 20) where isBackdrop(pixel(x, y)) {
          behind.append("\(name) \(x),\(y)")
        }
      }
    }
    #expect(behind.isEmpty, "the backdrop shows at \(behind.prefix(5))")
    // And the picture was taken: the side's body is drawn, not the backdrop.
    #expect(!isBackdrop(pixel(100, 120)), "the left side's body is covered")
  }

  /// The Tabs bar lies over the deck too, above the split: its leftmost tab (in front,
  /// with the chip's see-through fill) showed the agent pane behind (the human, 29 Nov,
  /// backlog `20261129011207`). The real `PanelTabBar` of a file, over the backdrop, in
  /// light and dark: no pixel of the bar, the tab's included, is the backdrop's.
  @Test("the Tabs bar, its leftmost tab too, shows nothing of what is behind", arguments: [
    NSAppearance.Name.aqua, .darkAqua,
  ])
  func tabBarOpaque(appearance: NSAppearance.Name) async throws {
    let scratch = try ScratchDir()
    let root = scratch.url
    let handle = HarnessFileSession(
      harness: WindowHarness(root: root) { _, deliver in
        WindowHarnessTests.FakeConnection(deliver: deliver)
      },
      kind: "viewer", location: root.path, path: "design.md", payload: "{}", attachingTo: nil)
    let viewer = ViewerSession(
      microspaceID: root.path, path: "design.md", rootURL: root, handle: handle)
    let size = NSSize(width: 400, height: ColumnHeaderLook.height)
    let view = ZStack {
      Color.red
      Text(String(repeating: "behind ", count: 12)).foregroundStyle(.yellow).lineLimit(1)
      PanelTabBar(panels: .file(viewer, files: [viewer]))
    }
    .frame(width: size.width, height: size.height)

    let window = QuietWindow(
      contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
      backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: appearance)
    let host = NSHostingView(rootView: view)
    window.contentView = host
    window.orderFront(nil)
    defer { window.close() }
    try await Task.sleep(for: .milliseconds(500))
    host.layoutSubtreeIfNeeded()

    let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
    host.cacheDisplay(in: host.bounds, to: rep)
    let scale = Double(rep.pixelsWide) / Double(size.width)
    var behind: [String] = []
    for y in stride(from: 2.0, to: Double(size.height) - 2, by: 3) {
      for x in stride(from: 2.0, to: Double(size.width) - 2, by: 6)
      where isBackdrop(rep.colorAt(x: Int(x * scale), y: Int(y * scale))) {
        behind.append("\(x),\(y)")
      }
    }
    #expect(behind.isEmpty, "the backdrop shows through the bar at \(behind.prefix(5))")
  }
}
