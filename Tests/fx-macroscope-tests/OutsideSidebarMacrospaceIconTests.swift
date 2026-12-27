import AppKit
import MacsShared
import MacsTestSupport
import SwiftUI
import Testing

@testable import fx_macroscope

/// Column 0's macrospace icon is as big as the microspace `cube` beside it, at every Sidebar
/// icon size (chunk-macs-1, reviewer's size check).
///
/// - `SidebarIcon` draws the cubes at a fixed side per row size (`SidebarIcon.side`).
/// - A sidebar `List` sizes its `Label` symbols itself, bigger than the row's text.
/// - So each icon is drawn alone in a sidebar `List`, at each row size, and its ink measured.
/// - It failed when the cubes took `MacrospaceIconView`'s text styles: 2.5 to 3.5 pt short.
/// - It also saves `tmp/sidebar-macrospace-icon.png`, both rows at each size, for a person to judge.
/// - Needs a real window, like the other window tests.
@MainActor
@Suite(
  .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideSidebarMacrospaceIconTests {
  static let output = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("tmp/sidebar-macrospace-icon.png")

  static let sizes: [SidebarRowSize] = [.small, .medium, .large]
  static let rowSize = NSSize(width: 200, height: 44)

  /// One sidebar `List` row with a `Label`, at `size`.
  private func row(_ icon: ListIcon, name: String, size: SidebarRowSize) -> some View {
    List {
      Label {
        Text(name)
      } icon: {
        SidebarIcon(icon: icon).foregroundStyle(.tint)
      }
    }
    .listStyle(.sidebar)
    .scrollDisabled(true)
    .environment(\.sidebarRowSize, size)
  }

  /// Draws `view` in a window dressed as the app is and returns the bitmap.
  private func draw(_ view: some View, size: NSSize) async throws -> NSBitmapImageRep {
    let window = QuietWindow(
      contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered,
      defer: false)
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: AppAppearance.name)
    let host = NSHostingView(
      rootView: view.frame(width: size.width, height: size.height)
        .background(Color(nsColor: .windowBackgroundColor)))
    window.contentView = host
    window.orderFront(nil)
    try await Task.sleep(for: .milliseconds(300))
    host.layoutSubtreeIfNeeded()
    let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
    host.cacheDisplay(in: host.bounds, to: rep)
    window.close()
    return rep
  }

  /// The height, in points, of what is drawn over the background (the top-left pixel's
  /// colour): the rows of pixels holding any ink.
  private func inkHeight(_ rep: NSBitmapImageRep, pointHeight: CGFloat) -> CGFloat {
    let background = rep.colorAt(x: 0, y: 0)?.usingColorSpace(.sRGB)
    var rows: [Int] = []
    for y in 0..<rep.pixelsHigh {
      for x in 0..<rep.pixelsWide {
        guard let colour = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), let background
        else { continue }
        let difference = max(
          abs(colour.redComponent - background.redComponent),
          abs(colour.greenComponent - background.greenComponent),
          abs(colour.blueComponent - background.blueComponent))
        if difference > 0.2 {
          rows.append(y)
          break
        }
      }
    }
    guard let top = rows.min(), let bottom = rows.max() else { return 0 }
    return CGFloat(bottom - top + 1) * pointHeight / CGFloat(rep.pixelsHigh)
  }

  @Test func theMacrospaceIconIsTheCubesSizeAtEveryRowSize() async throws {
    for size in Self.sizes {
      let macrospace = inkHeight(
        try await draw(row(.macrospace(.outline), name: "", size: size), size: Self.rowSize),
        pointHeight: Self.rowSize.height)
      let cube = inkHeight(
        try await draw(row(.symbol(SidebarSymbols.microspace), name: "", size: size), size: Self.rowSize),
        pointHeight: Self.rowSize.height)
      #expect(cube > 6, "\(size): the cube is drawn, \(cube) pt")
      #expect(
        abs(macrospace - cube) <= 1.5,
        "\(size): macrospace icon \(macrospace) pt, cube \(cube) pt")
    }
  }

  @Test func theRowsAreDrawnForReview() async throws {
    let pairs = Self.sizes.map { size in
      VStack(spacing: 0) {
        row(.macrospace(.outline), name: "fx-agents (\(size))", size: size)
        row(.symbol(SidebarSymbols.microspace), name: "fx-macroscope", size: size)
      }
      .frame(width: Self.rowSize.width, height: Self.rowSize.height * 2)
    }
    let canvas = HStack(spacing: 8) {
      pairs[0]
      pairs[1]
      pairs[2]
    }
    let size = NSSize(width: Self.rowSize.width * 3 + 16, height: Self.rowSize.height * 2)
    let rep = try await draw(canvas, size: size)
    let png = try #require(rep.representation(using: .png, properties: [:]))
    try FileManager.default.createDirectory(
      at: Self.output.deletingLastPathComponent(), withIntermediateDirectories: true)
    try png.write(to: Self.output)
    #expect(png.count > 1000)
  }
}
