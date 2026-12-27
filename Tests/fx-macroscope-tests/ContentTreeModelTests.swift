import Foundation
import MacroHarness
import MacsModel
import MacsTerminal
import Testing

@testable import fx_macroscope

/// The selected item's content tree on the model (050702, piece 3b).
@MainActor
struct ContentTreeModelTests {
  private func model() -> AppModel {
    let manager = WindowManager(notifier: nil, factory: FakeSessionPaneFactory(), hosts: HostStore(fileURL: nil))
    manager.validate = { .success($0) }
    return manager.makeModel()
  }

  @Test func anItemWithNoStoredTreeHasNone() {
    let model = model()
    model.selectMacromail()
    model.showInRow(.toolCalls)
    #expect(model.selectedTree == nil)
  }

  @Test func aStoredTreeIsHeldToTheRowsContents() {
    let model = model()
    model.selectMacromail()
    model.setSelectedTree(.single(.conversation))
    model.showInRow(.toolCalls)
    let tree = model.selectedTree
    #expect(tree?.contents.count == 2)
    #expect(tree?.path(of: .toolCalls) != nil)
    #expect(tree?.path(of: .toolCalls) == tree?.path(of: .conversation), "a new content joins the conversation's leaf")
  }

  @Test func showInTreeFrontsTheTabAndMakesItActive() {
    let model = model()
    model.selectMacromail()
    model.showInRow(.toolCalls)
    model.setSelectedTree(.single(.conversation))
    model.showInTree(.toolCalls)
    #expect(model.selectedTree?.frontContent == .toolCalls)
    #expect(model.macroWindow.activeColumn == .row(.macromail, .toolCalls))
  }

  @Test func anotherItemKeepsItsOwnTree() {
    let model = model()
    model.selectMacromail()
    model.setSelectedTree(.single(.conversation))
    model.selectAudit()
    #expect(model.selectedTree == nil)
    model.selectMacromail()
    #expect(model.selectedTree != nil)
  }

  @Test func splittingMakesAnItemsFirstTreeAndSeatsTheContentBesideTheConversation() {
    let model = model()
    model.selectMacromail()
    model.splitLeaf(holding: .conversation, along: .row, showing: .toolCalls)
    let tree = model.selectedTree
    #expect(tree?.leafPaths.count == 2)
    #expect(tree?.path(of: .toolCalls) != tree?.path(of: .conversation))
    #expect(model.macroWindow.activeColumn == .row(.macromail, .toolCalls))
  }

  @Test func theConversationsLeafCannotClose() {
    let model = model()
    model.selectMacromail()
    model.splitLeaf(holding: .conversation, along: .column, showing: .toolCalls)
    #expect(!model.canCloseLeaf(holding: .conversation))
    #expect(model.canCloseLeaf(holding: .toolCalls))
  }

  @Test func closingALeafClosesItsContentsInTheRow() {
    let model = model()
    model.selectMacromail()
    model.splitLeaf(holding: .conversation, along: .row, showing: .toolCalls)
    model.closeLeaf(holding: .toolCalls, confirm: { _ in true })
    #expect(model.selectedRow?.index(of: .toolCalls) == nil)
    #expect(model.selectedTree?.leafPaths.count == 1)
  }
}
