import AppKit
import Foundation
import MacsModel
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// 103108: the bubble that says why a drag was refused, shown for real beside a row in a
/// window. It must have a size and hold its words; the picture goes to
/// `docs/screenshots/drag-refusal/` for a look by eye. Outside, as it needs a window.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideDragRefusalPopoverTests {
  static let directory = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("docs/screenshots/drag-refusal")

  static let text =
    "\u{201C}notes.md\u{201D} is open in a viewer or editor, which would lose it. Close it first."

  @Test func theBubbleShowsItsWordsWithASize() async throws {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let root = "/tmp/drag-refusal-ms"
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.validate = { .success($0) }
    let model = manager.makeModel()
    model.openTestMacrospace(root, microspaces: [root + "/a"], collapsedWrites: CollapsedWrites())
    let space = MicroSpace(url: URL(fileURLWithPath: root + "/a")).id
    let agent = try #require(model.newSession(in: space))
    // A conversation: since 153921 a row is a package's or a node's, and the fake tree places
    // an agent by its package, so an agent with none has no row (023118).
    let stamp = "2026-12-07-020000+0800"
    model.store.recordConversation(agent, conversation: "\(stamp)-agent", stamp: stamp)
    model.setExpanded(model.treeKeys(down: space), true)
    let controller = ListNavigatorController(
      model: model, manager: manager, columnsName: "drag-refusal-\(UUID())")
    let window = NSWindow(
      contentRect: NSRect(origin: QuietWindow.offscreenOrigin, size: NSSize(width: 640, height: 480)),
      styleMask: [.titled, .closable], backing: .buffered, defer: false)
    // ARC owns it: a closed window that also releases itself is freed twice (045619).
    window.isReleasedWhenClosed = false
    let content = NSView(frame: NSRect(x: 0, y: 0, width: 640, height: 480))
    controller.view.frame = NSRect(x: 0, y: 0, width: 320, height: 480)
    content.addSubview(controller.view)
    window.contentView = content
    window.makeKeyAndOrderFront(nil)
    controller.refresh()
    try await Task.sleep(for: .milliseconds(300))
    defer {
      window.close()
    }
    let outline = controller.outline
    let node = try #require(
      (0..<outline.numberOfRows).compactMap { outline.item(atRow: $0) as? ListNode }
        .first { $0.item.id == AnyHashable(agent) })

    controller.showDragRefusal(Self.text, by: node)
    try await Task.sleep(for: .milliseconds(300))

    let popover = try #require(controller.dragRefusal)
    #expect(popover.isShown)
    let view = try #require(popover.contentViewController?.view)
    view.layoutSubtreeIfNeeded()
    #expect(popover.contentSize.width > 24, "the bubble has a width")
    #expect(popover.contentSize.height > 20, "the bubble has a height")
    let label = try #require(view.subviews.first as? NSTextField)
    #expect(label.stringValue == Self.text)
    #expect(label.frame.width > 0 && label.frame.height > 0, "the words have room: \(label.frame)")
    #expect(view.bounds.contains(label.frame), "the words sit inside the bubble: \(label.frame) in \(view.bounds)")

    // The whole bubble with its arrow when the popover's window gives it, else the content.
    let shot = view.window?.contentView?.superview ?? view
    let rep = try #require(shot.bitmapImageRepForCachingDisplay(in: shot.bounds))
    shot.cacheDisplay(in: shot.bounds, to: rep)
    let png = try #require(rep.representation(using: .png, properties: [:]))
    try FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
    try png.write(to: Self.directory.appendingPathComponent("refusal.png"))
    popover.close()
  }
}
