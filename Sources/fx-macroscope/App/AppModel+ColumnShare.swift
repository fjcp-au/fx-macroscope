import Foundation
import MacsModel
import SwiftUI

/// The selected item's row against the content panel's width (item 044341; on the row since
/// 153923, which deleted the strip and the side slots' columns):
///
/// - **The row as drawn:** `selectedRowFrames(width:)` lays it out as `ItemRowView` does. A
///   drop reads it (`dropSpot`), and so does the scaling below.
/// - **A double-click inside the row** is the row view's own: every column drops its kept
///   width, and they share the room (`ItemRowLayout.shared`).
/// - **A double-click on the navigation divider** resizes the content panel: the row's kept
///   widths are scaled first (`scaleContentColumns`), so they keep their share.
extension AppModel {
  /// The selected row laid out in a content panel `width` wide, as `ItemRowView` draws it
  /// (with no height and no tab bar), with each column's least; the conversation alone with
  /// no row.
  func selectedRowFrames(width: CGFloat)
    -> (row: ItemRow, least: [CGFloat], frames: ItemRowLayout.Frames)
  {
    let (row, tabs) = selectedRowLayout
    let least = row.columns.map { ItemRowView<EmptyView>.least(of: $0.content) }
    let frames = ItemRowLayout.frames(
      widths: row.columns.map { $0.width.map { CGFloat($0) } }, least: least, tabs: tabs,
      front: row.frontIndex, total: width, height: 0, divider: SideColumnLayout.divider, bar: 0)
    return (row, least, frames)
  }

  /// The content panel about to go from `old` wide to `new` (the navigation divider
  /// double-clicked): each column of the selected row that keeps a width keeps its share of
  /// the panel.
  ///
  /// - **From the width it is drawn at,** with its divider (`ColumnShare.scaled`), and never
  ///   below its least.
  /// - **The columns with no kept width** share what is left, so they follow by themselves.
  /// - **A spilled tab behind its host** is not drawn on its own: it keeps its width. The
  ///   host's is scaled.
  /// - **In Tabs, or with no row,** nothing changes.
  func scaleContentColumns(from old: CGFloat, to new: CGFloat) {
    guard old > 0, new > 0, old != new, selectedItemKey != nil, !selectedRowLayout.tabs else { return }
    let factor = new / old
    let (row, least, frames) = selectedRowFrames(width: old)
    let behind = Set(frames.tabs.dropFirst())
    for index in row.columns.indices where row.columns[index].width != nil && !behind.contains(index) {
      let drawn = frames.columns[index].rect.width
      setRowColumnWidth(Double(ColumnShare.scaled(drawn, by: factor, least: least[index])), at: index)
    }
  }
}
