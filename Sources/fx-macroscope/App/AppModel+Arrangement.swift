import Foundation

// The toolbar's Columns/Tabs button (101616, 153923): a thin toggle over the one arrangement
// path, `setArrangement` (App/AppModel+ItemRow.swift), which the View menu calls too.

extension AppModel {
  /// The toolbar's button: the selected item's other arrangement, through `setArrangement`.
  /// False when the window shows no item with a conversation to tab to (nothing selected, a
  /// row with no layout, a file alone; 103321): the button writes nothing then.
  @discardableResult
  func toggleArrangement() -> Bool {
    guard let panels = selectedPanels, panels.hasConversation else { return false }
    setArrangement((panels.arrangement == .tabs ? PanelArrangement.columns : .tabs).view)
    return true
  }
}
