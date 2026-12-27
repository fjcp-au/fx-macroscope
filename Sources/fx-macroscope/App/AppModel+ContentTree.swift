import Foundation
import MacsModel

/// The selected item's content tree (050702): where its row's contents go, when the item has
/// one of its own. The row says which contents exist (`AppModel+ItemRow.swift`); the tree
/// says where each is drawn. An item with no tree keeps today's look, drawn from its row.
extension AppModel {
  /// The selected item's tree, held to exactly its row's contents; nil when the item has none
  /// (its row is drawn as columns or tabs). A content the row has just gained joins the
  /// conversation's leaf as a back tab: whoever opens a column (macs-4) must call `showInTree`
  /// for it, or the user sees nothing happen.
  var selectedTree: ContentTree? {
    guard let item = selectedItemKey, let row = selectedRow,
      let tree = layouts.layout(for: item).tree ?? layouts.defaultTrees.resolvedTree(for: item)
    else { return nil }
    return tree.reconciled(with: row.columns.map(\.content))
  }

  /// Whether the selected item has an agent whose Tool Calls it can show: a folder agent,
  /// or a file with its agent shown beside it (whose key is then the agent's).
  var selectedHasAgent: Bool {
    guard let item = selectedItemKey else { return false }
    return DefaultTrees.hasAgent(item)
  }

  /// Whether the selected item has a tree of its own, which Reset Layout would drop.
  var canResetLayout: Bool {
    guard let item = selectedItemKey else { return false }
    return layouts.layout(for: item).tree != nil
  }

  /// Drops the selected item's own tree: its kind's default shows again (the built-in one is
  /// today's look). Its row keeps its contents.
  func resetLayout() {
    guard canResetLayout else { return }
    setSelectedTree(nil)
  }

  /// Keeps `tree` as the selected item's (nil: the item goes back to its row's look).
  func setSelectedTree(_ tree: ContentTree?) {
    guard let item = selectedItemKey else { return }
    var layout = layouts.layout(for: item)
    var next = tree?.normalized
    // A tree equal to the item's default (made to fit its row) is not stored (the design's
    // "sparse"), so the item stays on the defaults file. A different front tab counts as a
    // difference: the front tab is part of the tree.
    if let candidate = next, let row = selectedRow,
      let standard = layouts.defaultTrees.resolvedTree(for: item)?.reconciled(with: row.columns.map(\.content)),
      candidate == standard
    {
      next = nil
    }
    guard layout.tree != next else { return }
    layout.tree = next
    layouts.set(layout, for: item)
  }

  /// Resizes part `part` of the split at `path` of the selected tree.
  func setTreeWeight(path: ContentTree.Path, part: Int, _ weight: Double) {
    guard let tree = selectedTree, let next = tree.weighting(path, part: part, weight) else { return }
    setSelectedTree(next)
  }

  /// Brings `content`'s tab to the front of its leaf, and makes it the active column.
  func showInTree(_ content: RowColumn.Content) {
    guard let tree = selectedTree, let path = tree.path(of: content),
      let next = tree.placing(content, in: path)
    else { return }
    setSelectedTree(next)
    if let item = selectedItemKey { macroWindow.activeColumn = .row(item, content) }
  }

  /// The tree an edit starts from: the item's own, or today's look as a tree (its row as
  /// columns or tabs), so the first split of an item that has none changes nothing else.
  var editableTree: ContentTree? {
    if let tree = selectedTree { return tree }
    guard selectedItemKey != nil else { return nil }
    let (row, tabs) = selectedRowLayout
    return ContentTree(row: row, view: tabs ? .tabs : .columns)
  }

  /// Splits the leaf holding `anchor`: `content` gets a leaf of its own beside it, on the
  /// `axis` (`.row` puts it to the right or left, `.column` below or above). A content the
  /// row lacks is opened first; one it has moves out of its leaf.
  func splitLeaf(
    holding anchor: RowColumn.Content, along axis: ContentTree.Axis,
    side: ContentTree.Side = .after, showing content: RowColumn.Content
  ) {
    guard selectedItemKey != nil else { return }
    if selectedRow?.index(of: content) == nil { showInRow(content) }
    guard let tree = editableTree, let path = tree.path(of: anchor),
      let next = tree.moving(content, beside: path, along: axis, side: side)
    else { return }
    setSelectedTree(next)
    if let item = selectedItemKey { macroWindow.activeColumn = .row(item, content) }
  }

  /// Whether the leaf holding `content` can close: not the conversation's (D4), and not
  /// while it is the tree's only leaf.
  func canCloseLeaf(holding content: RowColumn.Content) -> Bool {
    guard let tree = selectedTree ?? editableTree, let path = tree.path(of: content),
      case .leaf(let tabs, _)? = tree[path]
    else { return false }
    return !tabs.contains(.conversation) && tree.leafPaths.count > 1
      && tabs.allSatisfy { tab in
        guard let row = selectedRow, let at = row.index(of: tab) else { return true }
        return !row.columns[at].pinned
      }
  }

  /// Closes the leaf holding `content`, and every content in it (as Close Column closes
  /// each; a running shell asks first, and a refusal leaves the rest as they are).
  func closeLeaf(
    holding content: RowColumn.Content,
    confirm: @MainActor (ShellCloseQuestion) -> Bool = { confirmModal($0) }
  ) {
    guard canCloseLeaf(holding: content), let tree = selectedTree ?? editableTree,
      let path = tree.path(of: content), case .leaf(let tabs, _)? = tree[path]
    else { return }
    for tab in tabs {
      guard let index = selectedRow?.index(of: tab) else { continue }
      closeRowColumn(at: index, confirm: confirm)
    }
  }

  /// The content the View menu's Split and Close Leaf act on: the active column's, else the
  /// conversation's (nil with no item selected).
  var activeLeafAnchor: RowColumn.Content? {
    guard let item = selectedItemKey, let row = selectedRow else { return nil }
    if case .row(let active, let content)? = macroWindow.activeColumn, active == item,
      row.index(of: content) != nil
    {
      return content
    }
    return row.index(of: .conversation) != nil ? .conversation : row.columns.first?.content
  }

  /// The contents Split offers for a new leaf: Tool Calls and the agent's shells, when the
  /// row lacks them they open on choosing; ones it has are listed too, to move them.
  var splitChoices: [RowColumn.Content] {
    guard let row = selectedRow else { return [] }
    var choices = row.columns.map(\.content).filter { $0 != .conversation }
    if !choices.contains(.toolCalls) { choices.append(.toolCalls) }
    return choices
  }
}
