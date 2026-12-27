import AppKit
import Foundation
import MacsModel
import Testing

@testable import fx_macroscope

/// A row column's header menu (153923): Close Column, then Close Other Columns, on the
/// selected item's row, as the strip's header had.
@MainActor
struct RowColumnMenuTests {
  /// A model with Macromail selected and Tool Calls in its row: `[conversation, toolCalls]`.
  private func model() -> AppModel {
    let manager = WindowManager(
      notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    let model = manager.makeModel()
    model.selectMacromail()
    model.showInRow(.toolCalls)
    return model
  }

  private func menu(_ index: Int, in model: AppModel) throws -> (RowColumnMenuView, NSMenu) {
    let view = RowColumnMenuView()
    view.index = index
    view.model = model
    view.macroWindow = model.macroWindow
    return (view, try #require(view.closingMenu()))
  }

  @Test func theMenuIsCloseColumnThenCloseOtherColumns() throws {
    let model = model()
    try #require(model.selectedRow?.columns.map(\.content) == [.conversation, .toolCalls])
    let (_, menu) = try menu(1, in: model)
    let titles = Array(menu.items.map(\.title).prefix(2))
    #expect(titles == [AppModel.closeColumnTitle, AppModel.closeOtherColumnsTitle])
    #expect(menu.items.map(\.title).contains("Split Right"), "the split items follow the close items")
    #expect(menu.items[0].isEnabled)
    #expect(!menu.items[1].isEnabled, "the conversation is the only other, and never closes")
  }

  @Test func theConversationsColumnNeverCloses() throws {
    let model = model()
    let (view, menu) = try menu(0, in: model)
    #expect(!menu.items[0].isEnabled)
    #expect(menu.items[1].isEnabled, "Tool Calls can close")
    view.closeColumn()
    #expect(model.selectedRow?.columns.map(\.content) == [.conversation, .toolCalls])
  }

  @Test func closeColumnClosesItsColumn() throws {
    let model = model()
    let (view, _) = try menu(1, in: model)
    view.closeColumn()
    #expect(model.selectedRow?.columns.map(\.content) == [.conversation])
  }

  @Test func closeOtherColumnsKeepsTheConversation() throws {
    let model = model()
    let (view, _) = try menu(0, in: model)
    view.closeOtherColumns()
    #expect(model.selectedRow?.columns.map(\.content) == [.conversation])
  }

  /// Another window, with the audit selected (its row the conversation alone), is the
  /// model's current one: the menu still reads its own window's row (reviewer-3, 103925).
  @Test func theMenuReadsItsOwnWindowsRow() throws {
    let model = model()
    let one = model.macroWindow
    let two = model.addWindow()
    model.within(two) { model.selectAudit() }
    model.activate(two)
    try #require(model.macroWindow === two)
    try #require((model.selectedRow?.columns.count ?? 1) == 1, "window two's row has no column 1")
    let view = RowColumnMenuView()
    view.index = 1
    view.model = model
    view.macroWindow = one
    let menu = try #require(view.closingMenu())
    #expect(menu.items[0].isEnabled, "window one's Tool Calls column can close")
    view.closeColumn()
    #expect(model.within(one) { model.selectedRow?.columns.map(\.content) } == [.conversation])
  }

  @Test func onlyAMenuClickHitsIt() {
    #expect(RowColumnMenuView.isMenuClick(.rightMouseDown, []))
    #expect(RowColumnMenuView.isMenuClick(.leftMouseDown, [.control]))
    #expect(!RowColumnMenuView.isMenuClick(.leftMouseDown, []))
    #expect(!RowColumnMenuView.isMenuClick(.leftMouseDragged, [.control]))
  }

  @Test func noModelNoMenu() {
    #expect(RowColumnMenuView().closingMenu() == nil)
  }
}
