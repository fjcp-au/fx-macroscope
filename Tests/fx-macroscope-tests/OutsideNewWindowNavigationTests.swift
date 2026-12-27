import AppKit
import Foundation
import MacsModel
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// A window opened on an item starts with its navigation panel hidden (fx-agents-arch backlog
/// 082901): the row menu's Open in New Window and Move to ▸ New Window, run as the menu runs
/// them, in real windows built by `WindowManager.spawnWindow`. File › New Window keeps the
/// panel shown, and the window it came from keeps its own.
@MainActor
@Suite(
  .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs real NSWindows; run via swift-test-outside"))
struct OutsideNewWindowNavigationTests {
  let manager: WindowManager
  let model: AppModel
  let one: MacroWindow
  let id: Session.ID

  init() throws {
    _ = NSApplication.shared
    manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.validate = { .success($0) }
    manager.settings = MacroSpaceSettings(
      defaults: UserDefaults(suiteName: "new-window-navigation-\(UUID())")!)
    manager.installRealSpawn()
    manager.makeQuiet()
    model = manager.openAnonymousMacroSpace()
    model.openMicroSpace(at: URL(fileURLWithPath: "/tmp/new-window-navigation-\(UUID())"))
    id = try #require(model.store.selectedSessionID)
    one = model.macroWindow
    // The first window's navigation has a width of its own, as a used window's has.
    one.navigationWidth = 320
  }

  private func settle() async {
    for _ in 0..<4 {
      await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
    }
    try? await Task.sleep(for: .milliseconds(300))
  }

  private func split(of part: MacroWindow) throws -> MainSplitViewController {
    let window = try #require(manager.entries.first { $0.macroWindow === part }?.window)
    return try #require(window.contentViewController as? MainSplitViewController)
  }

  /// The navigation of `part`'s real window is hidden, in the split and in the window's part.
  private func navigationHidden(_ part: MacroWindow) throws -> Bool {
    let collapsed = try #require(try split(of: part).navigationItem).isCollapsed
    #expect(collapsed == part.navigationHidden, "the split and the part agree")
    return collapsed
  }

  /// Runs the row menu's entry for `command` on the agent's row, as the menu does: within
  /// the window whose list drew it.
  private func runRowMenu(_ pick: (RowMenuEntry) -> RowMenuEntry?) throws {
    let row = AppModel.SidebarItem(kind: .session(id), depth: 0, id: "row")
    let plan = model.within(one) { model.rowMenuPlan(for: [.session(id)], row: row) }
    let entry = try #require(plan.joined().lazy.compactMap(pick).first)
    model.within(one) { model.perform(entry) }
  }

  private func closeAll() {
    for entry in manager.entries { entry.window?.close() }
  }

  @Test func openInNewWindowStartsWithTheNavigationHidden() async throws {
    defer { closeAll() }
    await settle()
    let count = model.macroWindows.count
    try runRowMenu { $0.command == .openInNewWindow ? $0 : nil }
    await settle()
    #expect(model.macroWindows.count == count + 1)
    let two = try #require(model.macroWindows.last)
    #expect(try navigationHidden(two), "the new window's navigation is hidden")
    #expect(try !navigationHidden(one), "the first window's is still shown")
    // Shown again, the list takes the width the window was opened with.
    let controller = try split(of: two)
    try #require(controller.navigationItem).isCollapsed = false
    controller.splitView.layoutSubtreeIfNeeded()
    let width = controller.splitView.arrangedSubviews[1].frame.width
    #expect(abs(width - 320) <= 1, "shown at \(width)")
  }

  /// File › New Window: an empty window on the macrospace keeps its navigation shown.
  @Test func fileNewWindowKeepsTheNavigationShown() async throws {
    defer { closeAll() }
    await settle()
    let two = model.addWindow()
    manager.spawnWindow(model: model, part: two, isKey: false)
    await settle()
    #expect(try !navigationHidden(two))
  }
}
