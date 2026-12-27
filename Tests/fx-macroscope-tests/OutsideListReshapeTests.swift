import AppKit
import SwiftUI
import Testing
import MacsTestSupport

@testable import fx_macroscope
import MacsModel

/// Column 1's outline keeps in step with the model's rows (`ListNavigatorController.reshape`):
/// after a folder opens or closes, or the root changes, the outline shows exactly
/// `AppModel.listItems`, in order; the foot under it holds the path bar and the strip, and
/// the Pacer's pane the gauge. Outside: it needs a real window for the outline.
@MainActor
@Suite(
  .serialized, .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideListReshapeTests {
  let root = "/tmp/list-reshape-ms"

  private func navigator() async throws -> (AppModel, ListNavigatorController, NSWindow) {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.validate = { .success($0) }
    let model = manager.makeModel()
    model.openTestMacrospace(
      root, microspaces: [root + "/group/a", root + "/group/b", root + "/c"],
      collapsedWrites: CollapsedWrites())
    let controller = ListNavigatorController(model: model, manager: manager)
    let window = QuietWindow(
      contentRect: NSRect(x: 100, y: 100, width: 320, height: 480),
      styleMask: [.titled, .closable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentViewController = controller
    window.orderFront(nil)
    try await Task.sleep(for: .milliseconds(300))
    return (model, controller, window)
  }

  /// The outline's rows, by id, top to bottom.
  private func shown(_ controller: ListNavigatorController) -> [String] {
    let outline = controller.outline
    return (0..<outline.numberOfRows).compactMap {
      (outline.item(atRow: $0) as? ListNode).map { "\($0.item.id)" }
    }
  }

  private func expected(_ model: AppModel) -> [String] {
    model.listItems.map { "\($0.id)" }
  }

  @Test func theOutlineFollowsOpeningClosingAndTheRoot() async throws {
    let (model, controller, window) = try await navigator()
    defer { window.close() }
    controller.refresh()
    #expect(shown(controller) == expected(model))

    model.setExpanded("group", true)
    controller.refresh()
    #expect(shown(controller) == expected(model))

    model.setExpanded("group", false)
    controller.refresh()
    #expect(shown(controller) == expected(model))

    model.setListRoot("group")
    controller.refresh()
    #expect(shown(controller) == expected(model))

    model.setExpanded("group", true)
    model.setListRoot(MacroSpaceTree.rootKey)
    controller.refresh()
    #expect(shown(controller) == expected(model))
  }

  /// The view under `view` with this accessibility identifier, depth first.
  private func find(_ id: String, in view: NSView) -> NSView? {
    if view.accessibilityIdentifier() == id { return view }
    for child in view.subviews {
      if let found = find(id, in: child) { return found }
    }
    return nil
  }

  /// `view` drawn in a 640 by 480 window, as the bitmap's bytes. SwiftUI builds no
  /// accessibility tree in a test process (no assistive app asks), so a view is found by
  /// what it draws.
  private func drawn(_ view: some View, model: AppModel, manager: WindowManager) async throws -> [UInt8] {
    let host = NSHostingView(rootView: WindowColumn(model: model, manager: manager) { view })
    let window = QuietWindow(
      contentRect: NSRect(x: 100, y: 100, width: 640, height: 480),
      styleMask: [.titled, .closable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.orderFront(nil)
    defer { window.close() }
    try await Task.sleep(for: .milliseconds(300))
    host.layoutSubtreeIfNeeded()
    let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
    host.cacheDisplay(in: host.bounds, to: rep)
    let data = try #require(rep.bitmapData)
    return Array(UnsafeBufferPointer(start: data, count: rep.bytesPerPlane * rep.numberOfPlanes))
  }

  /// The foot (fl-macs-4) is AppKit under the list: the path bar, with the model's names,
  /// and the status strip, both laid out at the foot's heights.
  @Test func theListHoldsThePathBarAndTheStrip() async throws {
    let (model, controller, window) = try await navigator()
    defer { window.close() }
    model.setListRoot("group")
    controller.refresh()
    window.contentView?.layoutSubtreeIfNeeded()
    let bar = try #require(find("list-path-bar", in: controller.view) as? ListPathBar)
    let strip = try #require(find("list-status-strip", in: controller.view) as? StatusStripView)
    #expect(bar.items == model.listPath)
    #expect(bar.items.map(\.key) == [MacroSpaceTree.rootKey, "group"])
    #expect(bar.frame.height == ListPathBar.height)
    #expect(strip.frame.height == StatusStripView.height)
    #expect(strip.strip == model.statusStrip())
    #expect(controller.foot.frame.maxY <= controller.view.bounds.maxY)
  }

  /// The usage gauge moved to the Pacer's pane: it shows there. The pane draws otherwise
  /// than its layout with an empty Usage box (the gauge's placeholder, with no figures yet);
  /// that empty layout drawn twice is the same, so the difference is the gauge's.
  @Test func thePacerPaneShowsTheGauge() async throws {
    let (model, _, window) = try await navigator()
    defer { window.close() }
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    let pane = model.pacerPane(now: Date())
    let bare = PacerPaneContent(pane: pane) { EmptyView() }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(Color(nsColor: .windowBackgroundColor))
    let without = try await drawn(bare, model: model, manager: manager)
    #expect(try await drawn(bare, model: model, manager: manager) == without, "drawing is repeatable")
    #expect(try await drawn(PacerPaneView(), model: model, manager: manager) != without)
  }
}
