import AppKit
import Foundation
import MacsModel
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// The menu bar's menus with their symbols (062014), drawn as a menu lays them out (an icon
/// column, then the titles) and saved as `docs/screenshots/menu-item-icons/<menu>.png` for
/// the check by eye. An open `NSMenu` can't be drawn into a bitmap, so each menu is drawn as
/// a stack of rows from its items. `MenuSymbolsTests` checks the tables inside the sandbox.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideMenuSymbolsSnapshotTests {
  static let directory = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("docs/screenshots/menu-item-icons")

  static let width: CGFloat = 300
  static let rowHeight: CGFloat = 22

  /// The menu's items as rows: the image (the system's or ours), then the title; a line for
  /// a separator.
  private func rows(_ menu: NSMenu) -> NSStackView {
    let stack = NSStackView()
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 0
    stack.edgeInsets = NSEdgeInsets(top: 6, left: 0, bottom: 6, right: 0)
    for item in menu.items where !item.isHidden {
      if item.isSeparatorItem {
        let line = NSBox()
        line.boxType = .separator
        line.widthAnchor.constraint(equalToConstant: Self.width).isActive = true
        stack.addArrangedSubview(line)
        continue
      }
      let icon = NSImageView(image: item.image ?? NSImage())
      icon.symbolConfiguration = .init(pointSize: 13, weight: .regular)
      icon.widthAnchor.constraint(equalToConstant: 28).isActive = true
      let title = NSTextField(labelWithString: item.title + (item.submenu == nil ? "" : "  ▸"))
      title.font = .menuFont(ofSize: 0)
      let row = NSStackView(views: [icon, title])
      row.spacing = 4
      row.heightAnchor.constraint(equalToConstant: Self.rowHeight).isActive = true
      stack.addArrangedSubview(row)
    }
    return stack
  }

  @Test func theMenusAreDrawnWithTheirSymbols() async throws {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    let bar = MenuSymbolsTests.bar(manager)
    try FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)

    for top in bar.items.dropFirst() {
      let menu = try #require(top.submenu)
      let stack = rows(menu)
      let size = NSSize(width: Self.width, height: stack.fittingSize.height)
      let window = QuietWindow(
        contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
        backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      window.appearance = NSAppearance(named: AppAppearance.name)
      let content = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
      content.material = .menu
      content.state = .active
      stack.frame = content.bounds
      content.addSubview(stack)
      window.contentView = content
      window.orderFront(nil)
      try await Task.sleep(for: .milliseconds(200))
      content.layoutSubtreeIfNeeded()
      let rep = try #require(content.bitmapImageRepForCachingDisplay(in: content.bounds))
      content.cacheDisplay(in: content.bounds, to: rep)
      window.close()
      let png = try #require(rep.representation(using: .png, properties: [:]))
      try png.write(to: Self.directory.appendingPathComponent("\(menu.title).png"))
      #expect(rep.pixelsHigh > 0, "\(menu.title) drew nothing")
    }
  }
}
