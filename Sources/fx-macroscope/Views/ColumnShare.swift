import CoreGraphics

/// The content panel's room shared out by a double-click on a divider (item 044341; the
/// content columns design, "Equal shares"). Pure: `AppModel+ColumnShare` reads the window
/// and keeps the widths.
/// - **A divider inside the content panel:** the row's columns share the room evenly
///   (`ItemRowLayout.shared`, the row view's double-click).
/// - **The navigation | content divider:** the list and the detail get the same width, and
///   the row's kept widths keep their proportions (`scaled`).
enum ColumnShare {
  /// A divider's gap, the row's.
  static let divider = PanelDivider.width

  /// A column `width` wide, with its divider, scaled by `factor`: the row's columns keep
  /// their share of a content panel resized by `factor` (dividers and all), at least
  /// `least`, the column's own (`ItemRowLayout.least(of:)`).
  static func scaled(_ width: CGFloat, by factor: CGFloat, least: CGFloat) -> CGFloat {
    max(least, (width + divider) * factor - divider)
  }

  /// The navigation list's width when it and the detail share `both` (their widths, the
  /// divider left out) equally: within the list's `minimum` and `maximum`, and leaving the
  /// detail its `detailMinimum`.
  static func equalList(
    both: CGFloat, minimum: CGFloat, maximum: CGFloat, detailMinimum: CGFloat
  ) -> CGFloat {
    let half = (both / 2).rounded(.down)
    return max(minimum, min(half, maximum, both - detailMinimum))
  }
}
