import AppKit
import MacroHarness
import MacsTestSupport
import SwiftUI
import Testing

@testable import fx_macroscope

/// The Tabs bar's Finder look (the Finder tabs design, step 7): the bar drawn dark in a
/// window, with one, three and five tabs, with a tab behind under the pointer, and as a
/// file's View and Edit bar (the spilled columns' bar went with the strip, 153923), saved as
/// `docs/screenshots/finder-tabs/` for the human to check against his screenshot of Finder.
/// Outside, like the other window tests.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideFinderTabsSnapshotTests {
  static let directory = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("docs/screenshots/finder-tabs")

  static let width: CGFloat = 640
  private let owner = UUID()

  /// The conversation's tab, then a slot's per name: the tabs a busy pane shows.
  private func models(_ count: Int, front: Int = 0) -> [PanelTabView.Model] {
    var tabs = [
      PanelTabView.Model(
        title: "macs/engineer-2", symbol: nil, isSelected: front == 0, help: "macs/engineer-2",
        accessibility: "macs/engineer-2", progress: nil, popOut: {}, close: nil, select: {})
    ]
    let slots: [(String, ShellPlace?)] = [
      ("zsh", ShellPlace(owner: owner, name: "zsh")), ("plan.md", nil),
      ("build", ShellPlace(owner: owner, name: "build")), ("notes.md", nil),
    ]
    for (index, slot) in slots.prefix(count - 1).enumerated() {
      tabs.append(
        PanelTabStrip.slotModel(
          title: slot.0, shell: slot.1, isSelected: front == index + 1, popOut: {}, close: {},
          select: {}))
    }
    return tabs
  }

  /// `content` drawn in a dark window `height` high, saved as `name`.
  private func snapshot(
    _ content: NSView, height: CGFloat, as name: String, before: (() -> Void)? = nil
  ) async throws {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let size = NSSize(width: Self.width, height: height)
    let window = QuietWindow(
      contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered,
      defer: false)
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: .darkAqua)
    content.frame = NSRect(origin: .zero, size: size)
    content.autoresizingMask = [.width, .height]
    window.contentView = content
    window.orderFront(nil)
    defer { window.close() }
    try await Task.sleep(for: .milliseconds(300))
    content.layoutSubtreeIfNeeded()
    before?()
    content.needsDisplay = true
    content.layoutSubtreeIfNeeded()
    let rep = try #require(content.bitmapImageRepForCachingDisplay(in: content.bounds))
    content.cacheDisplay(in: content.bounds, to: rep)
    let png = try #require(rep.representation(using: .png, properties: [:]))
    try FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
    try png.write(to: Self.directory.appendingPathComponent(name))
    #expect(png.count > 1000)
  }

  /// A strip of `count` tabs, the first in front.
  private func strip(_ count: Int) -> PanelTabStrip {
    let tabs = models(count)
    return PanelTabStrip(tabs: { tabs })
  }

  @Test(arguments: [(1, "tabs-1.png"), (3, "tabs-3.png"), (5, "tabs-5.png")])
  func theTabsShareTheTrack(count: Int, name: String) async throws {
    let strip = strip(count)
    defer { strip.tearDown() }
    try await snapshot(strip, height: ColumnHeaderLook.height, as: name)
    #expect(strip.tabViews.count == count)
  }

  @Test func aTabBehindUnderThePointerIsFilled() async throws {
    let strip = strip(3)
    defer { strip.tearDown() }
    let enter = try #require(
      NSEvent.enterExitEvent(
        with: .mouseEntered, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
        context: nil, eventNumber: 0, trackingNumber: 0, userData: nil))
    try await snapshot(strip, height: ColumnHeaderLook.height, as: "tabs-hover.png") {
      strip.tabViews[1].mouseEntered(with: enter)
    }
    #expect(strip.geometry.hoverFill != nil, "the middle tab, behind, is under the pointer")
  }

  @Test func aFilesBarHoldsViewAndEdit() async throws {
    let scratch = try ScratchDir()
    let root = scratch.url
    let harness = WindowHarness(root: root) { _, deliver in
      WindowHarnessTests.FakeConnection(deliver: deliver)
    }
    let handles: [HarnessFileSession] = [
      HarnessViewer(harness: harness, location: root.path, path: "plan.md"),
      HarnessEditor(harness: harness, location: root.path, path: "plan.md"),
    ]
    let files = handles.map {
      ViewerSession(microspaceID: root.path, path: "plan.md", rootURL: root, handle: $0)
    }
    let host = NSHostingView(
      rootView: VStack(spacing: 0) {
        FileTabBar(files: files, front: .viewer, select: { _ in })
        Color.clear
      })
    try await snapshot(host, height: ColumnHeaderLook.height + 8, as: "file-bar.png")
  }
}
