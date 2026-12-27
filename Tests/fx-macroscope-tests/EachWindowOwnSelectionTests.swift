import AppKit
import Foundation
import MacsModel
import MacsTestSupport
import Testing

@testable import fx_macroscope

/// Each window keeps its own selection and its own content (macs-17, 140335): a click in
/// one window never changes another, nor brings it forward. Two windows showing the same
/// agent each draw it, from the one session, so they stay in step on its content only.
@MainActor
struct EachWindowOwnSelectionTests {
  let factory = FakeSessionPaneFactory()
  let model: AppModel
  /// The windows `bringWindowForward` was asked for, in order.
  private let forward = Brought()

  init() {
    model = AppModel(factory: factory, validate: { .success($0) })
    model.bringWindowForward = { [forward] window in forward.windows.append(window) }
    model.revealDelay = 0.05
  }

  private var store: MicroSpaceStore { model.store }

  /// Lets work queued for the main queue's next turn run.
  private func settle() async {
    for _ in 0..<2 {
      await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
    }
  }

  /// Longer than a click's wait for a double-click (`revealDelay`), so any reveal has run.
  private func pastTheDoubleClick() async throws {
    try await Task.sleep(for: .seconds(0.2))
    await settle()
  }

  /// The human's steps: a macrospace with agents `a` and `b`; the first window shows `a`, and
  /// Open in New Window puts `a` alone in a second window; then the first window is key.
  private func rig() async throws -> (one: MacroWindow, two: MacroWindow, a: Session.ID, b: Session.ID) {
    _ = NSApplication.shared
    let root = "/tmp/own-selection-macro"
    model.openTestMacrospace(root, microspaces: [root + "/ws-a"])
    let ms = try #require(store.microspaces.first?.id)
    let a = try #require(store.addSession(to: ms, conversation: "conv-a", selecting: false)).id
    let b = try #require(store.addSession(to: ms, conversation: "conv-b", selecting: false)).id
    // A session added to the store has no pane until the model starts it.
    model.startPendingSessions()
    let one = model.macroWindow
    model.select(a)
    let two = try #require(model.openInNewMacroWindow(.session(a), from: one))
    await settle()
    model.activate(one)
    forward.windows.removeAll()
    return (one, two, a, b)
  }

  /// A click on a list row in `window`, as the list makes it.
  private func click(_ id: Session.ID, in window: MacroWindow) {
    model.within(window) { model.selectByClick { model.setSidebarSelection([AnyHashable(id)]) } }
  }

  @Test func clickingAroundTheFirstWindowLeavesTheSecondAlone() async throws {
    let (one, two, a, b) = try await rig()
    let paneA = try #require(model.pane(for: a))
    #expect(two.selectedSessionID == a, "the second window shows the agent")
    click(b, in: one)
    try await pastTheDoubleClick()
    #expect(one.selectedSessionID == b)
    #expect(two.selectedSessionID == a, "the second window is unchanged")
    click(a, in: one)
    try await pastTheDoubleClick()
    #expect(one.selectedSessionID == a, "the click selects in its own window")
    #expect(two.selectedSessionID == a)
    #expect(forward.windows.isEmpty, "no other window comes forward")
    #expect(model.macroWindow === one, "the clicked window stays the active one")
    // The second window draws the agent (085219); the first shows a placeholder for it.
    #expect(model.within(one) { model.selectionShownElsewhere } === two)
    #expect(model.within(one) { model.deckSelection } == nil)
    #expect(model.within(two) { model.deckSelection } === paneA)
    click(b, in: one)
    try await pastTheDoubleClick()
    #expect(one.selectedSessionID == b)
    #expect(two.selectedSessionID == a, "still unchanged")
    #expect(model.within(two) { model.deckSelection } === paneA, "the second window still draws it")
  }

  @Test func aSelectionInTheSecondWindowLeavesTheFirstAlone() async throws {
    let (one, two, a, b) = try await rig()
    click(b, in: one)
    try await pastTheDoubleClick()
    model.activate(two)
    model.within(two) { model.select(b) }
    #expect(two.selectedSessionID == b)
    #expect(one.selectedSessionID == b)
    model.within(two) { model.select(a) }
    #expect(two.selectedSessionID == a)
    #expect(one.selectedSessionID == b, "the first window is unchanged")
    #expect(forward.windows.isEmpty)
  }

  @Test func macromailAndTheAuditTrailCanShowInBothWindows() async throws {
    let (one, two, _, _) = try await rig()
    model.within(one) { model.selectMacromail() }
    model.within(two) { model.selectMacromail() }
    #expect(one.isMacromailSelected && two.isMacromailSelected)
    model.within(two) { model.selectAudit() }
    model.within(one) { model.selectAudit() }
    #expect(one.isAuditSelected && two.isAuditSelected)
    #expect(forward.windows.isEmpty)
    #expect(model.macroWindow === one)
  }

  @Test func aClickedRowInTheFirstWindowsListStaysSelected() async throws {
    let (one, two, a, b) = try await rig()
    click(b, in: one)
    try await pastTheDoubleClick()
    let list = ListNavigatorController(model: model, manager: manager(), window: one)
    _ = list.view
    list.refresh()
    let outline = list.outline
    let row = try #require((0..<outline.numberOfRows).first {
      (outline.item(atRow: $0) as? ListNode)?.item.id == AnyHashable(a)
    })
    outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
    try await pastTheDoubleClick()
    let shown = Set(outline.selectedRowIndexes.compactMap { (outline.item(atRow: $0) as? ListNode)?.item.id })
    #expect(shown == [AnyHashable(a)], "the clicked row, not the window's old selection")
    #expect(one.selectedSessionID == a)
    #expect(two.selectedSessionID == a)
    #expect(forward.windows.isEmpty)
    #expect(model.macroWindow === one)
  }

  private func manager() -> WindowManager {
    let manager = WindowManager(notifier: nil, factory: factory, hosts: HostStore(fileURL: nil))
    manager.validate = { .success($0) }
    manager.settings = MacroSpaceSettings(defaults: UserDefaults(suiteName: "own-selection-\(UUID())")!)
    return manager
  }
}

/// A reference the model's hook appends to.
@MainActor private final class Brought {
  var windows: [MacroWindow] = []
}
