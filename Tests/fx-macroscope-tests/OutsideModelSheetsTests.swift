import AppKit
import Foundation
import MacsModel
import MacsTestSupport
import SwiftUI
import Testing

@testable import fx_macroscope

/// The AppKit sheets and the detail's container in a real window (macs-7): the model's
/// state puts a sheet up and takes it down; a banner moves the hosted detail down (the
/// banners are the split view controller's since item 044500). The
/// window colour's band is the split view controller's now (`MainWindowColumnsTests`).
/// `ModelSheetsTests` covers the sheets' controls without a window.
@MainActor
@Suite(
  .outsideWindows,
  .enabled(if: outsideTestsEnabled, "needs a real NSWindow; run via swift-test-outside"))
struct OutsideModelSheetsTests {
  let manager: WindowManager
  let model: AppModel

  init() {
    manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.settings = MacroSpaceSettings(
      defaults: UserDefaults(suiteName: "outside-model-sheets-\(UUID())")!)
    model = manager.makeModel()
  }

  static func window(_ style: NSWindow.StyleMask = [.titled]) -> QuietWindow {
    let window = QuietWindow(
      contentRect: NSRect(x: 0, y: 0, width: 700, height: 500), styleMask: style,
      backing: .buffered, defer: false)
    window.orderFront(nil)
    return window
  }

  // MARK: The sheets

  @Test func theModelPutsTheSheetUpAndTakesItDown() async {
    let window = Self.window()
    defer { window.close() }
    let sheets = ModelSheets(model: model, manager: manager)
    sheets.install(in: window)
    #expect(sheets.shown == nil)
    #expect(window.attachedSheet == nil)

    let folder = URL(fileURLWithPath: "/ms/code/app")
    model.microspaceMaking = AppModel.MicrospaceMaking(folder: folder, address: "app")
    await settleMainQueue()
    #expect(sheets.shown?.kind == .makeMicrospace(folder.path))
    #expect(sheets.shown?.content is MakeMicrospaceSheet)
    #expect(window.attachedSheet === sheets.shown?.sheet)

    model.microspaceMaking = nil
    await settleMainQueue()
    #expect(sheets.shown == nil)
    #expect(window.attachedSheet == nil)
  }

  @Test func aChangeWhileUpRefreshesTheSameSheet() async throws {
    let window = Self.window()
    defer { window.close() }
    let sheets = ModelSheets(model: model, manager: manager)
    sheets.install(in: window)
    model.microspaceMaking = AppModel.MicrospaceMaking(
      folder: URL(fileURLWithPath: "/ms/code/app"), address: "app")
    await settleMainQueue()
    let first = try #require(sheets.shown?.content as? MakeMicrospaceSheet)
    model.microspaceMaking?.isMaking = true
    await settleMainQueue()
    #expect(sheets.shown?.content === first, "the same sheet, not a new one")
    #expect(!first.createButton.isEnabled)
    #expect(!first.spinner.isHidden)
    model.microspaceMaking = nil
    await settleMainQueue()
  }

  // MARK: The detail's container

  /// Lays the window out until the banners' inset has gone through.
  static func settle(_ window: NSWindow) async {
    for _ in 0..<2 {
      window.contentView?.layoutSubtreeIfNeeded()
      await settleMainQueue()
    }
  }

  @Test func aBannerMovesTheDetailDown() async throws {
    let box = MainWindowColumnsTests.IdentityBox()
    let watch = MainWindowColumnsTests.updateWatch(box, updated: false)
    let (window, root) = MainWindowColumnsTests.window(model: model, manager: manager, updateWatch: watch)
    window.orderFront(nil)
    defer { window.close() }
    let drag = try #require(root.splitViewItems[2].viewController as? TitleBarDragController)
    let container = try #require(drag.child as? DetailContainerController)
    let banners = root.banners
    #expect(banners.updated.isHidden, "not updated yet")
    await Self.settle(window)

    let titleBar = root.splitView.safeAreaInsets.top
    #expect(titleBar > 0, "a full-size content view sits under the title bar")
    #expect(abs(container.content.view.safeAreaInsets.top - titleBar) < 0.5, "the detail starts below the title bar")

    MainWindowColumnsTests.replace(box, watch)
    await Self.settle(window)
    #expect(!banners.updated.isHidden, "the watch says updated")
    let shown = banners.shownHeight
    #expect(shown > 0)
    #expect(
      abs(container.content.view.safeAreaInsets.top - (titleBar + shown)) < 0.5,
      "the detail moves down by the banners' height")
  }

  // Item 215417's screenshot check (the band painted the whole detail column) is in
  // `OutsideWindowColumnsTests`, since the band is the split view controller's now.
}
