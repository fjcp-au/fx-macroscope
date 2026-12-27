import AppKit
import MacsModel
import SwiftUI

// What's left of the strip's look (macs-25). The strip that drew another item's columns
// right of the side panel is gone (153923): the item's row draws them (`RowColumnView`), and
// the strip is only its store (`AppModel+ColumnStrip.swift`). A drop lands, and the widths
// scale, by the row's own layout (`AppModel.selectedRowFrames`); how a column names, marks
// and heads its content is `RowColumnLook`'s (`RowColumnLook+Content.swift`).

/// What's left of the strip's look.
enum ColumnStripLook {
  /// The side panel's placeholder's symbol, for an item shown in a column.
  static let symbol = "rectangle.split.3x1"
  /// The ✕'s help.
  static let closeTitle = "Close Column"
}
