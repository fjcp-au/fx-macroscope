import CoreGraphics
import MacsSharedCore

/// The pure layout of the static transcript (`StaticTranscriptController`): where each row
/// sits in the document, from the rows' heights alone. No views here, so every rule is a
/// unit test.
///
/// - **The stack's space is the mockup's (020349):** `columnPadding` above the first row and
///   below the last, `entryGap` between rows; each row at `indent` from the sides
/// - **A row of height 0 draws nothing:** it gets no gap, as SwiftUI gives an empty view none
/// - **Two lines stand closer:** a row ending with a `label: detail` line and the next drawn
///   row starting with one are `lineGap` apart, not `gap` (`Edges`)
/// - **Offsets are the document's flipped coordinates:** 0 is the top
enum StaticTranscriptStack {
  /// One row's place: its top in the document and its height.
  struct Placement: Equatable, Sendable {
    var top: CGFloat
    var height: CGFloat

    var bottom: CGFloat { top + height }
  }

  /// Whether a row starts and ends with a line (`StaticEntryRow`); none given, neither.
  struct Edges: Equatable, Sendable {
    var leadsWithLine = false
    var endsWithLine = false

    static let plain = Edges()
  }

  /// The space between a drawn row and the drawn row above it.
  private static func space(
    below above: Int?, at index: Int, edges: [Edges], gap: CGFloat, lineGap: CGFloat
  ) -> CGFloat {
    guard let above, above < edges.count, index < edges.count else { return gap }
    return edges[above].endsWithLine && edges[index].leadsWithLine ? lineGap : gap
  }

  /// The rows' places and the document's height. An empty stack, or one of rows that all
  /// draw nothing, is the two paddings alone.
  /// The defaults are the transcript's own (020349): `entryGap` between every two rows,
  /// lines included, and `columnPadding` above and below.
  static func place(
    heights: [CGFloat], edges: [Edges] = [], gap: CGFloat = StaticTranscriptStyle.entryGap,
    lineGap: CGFloat = StaticTranscriptStyle.entryGap,
    padding: CGFloat = StaticTranscriptStyle.columnPadding
  ) -> (placements: [Placement], height: CGFloat) {
    var placements: [Placement] = []
    placements.reserveCapacity(heights.count)
    var y = padding
    var lastDrawn: Int?
    for (index, raw) in heights.enumerated() {
      let height = max(0, raw)
      guard height > 0 else {
        placements.append(Placement(top: y, height: 0))
        continue
      }
      if lastDrawn != nil {
        y += space(below: lastDrawn, at: index, edges: edges, gap: gap, lineGap: lineGap)
      }
      placements.append(Placement(top: y, height: height))
      y += height
      lastDrawn = index
    }
    // Rows of height 0 after the last drawn row sit at its bottom, not a gap below it.
    return (placements, y + padding)
  }

  /// The places again from `index` down, when the rows above it are the same rows at the
  /// same heights as before (rows appended, removed or changed from `index` on): the rows
  /// above keep their places. The same answer as `place` over the new heights.
  static func replace(
    _ placements: [Placement], heights: [CGFloat], from index: Int, edges: [Edges] = [],
    gap: CGFloat = StaticTranscriptStyle.entryGap, lineGap: CGFloat = StaticTranscriptStyle.entryGap,
    padding: CGFloat = StaticTranscriptStyle.columnPadding
  ) -> (placements: [Placement], height: CGFloat) {
    guard index > 0, index <= placements.count, index <= heights.count else {
      return place(heights: heights, edges: edges, gap: gap, lineGap: lineGap, padding: padding)
    }
    var result = Array(placements.prefix(index))
    result.reserveCapacity(heights.count)
    // Where the rows above end, and which of them drew last.
    var lastDrawn = result.lastIndex(where: { $0.height > 0 })
    var y = lastDrawn.map { result[$0].bottom } ?? padding
    for (offset, raw) in heights[index...].enumerated() {
      let row = index + offset
      let height = max(0, raw)
      guard height > 0 else {
        result.append(Placement(top: y, height: 0))
        continue
      }
      if lastDrawn != nil {
        y += space(below: lastDrawn, at: row, edges: edges, gap: gap, lineGap: lineGap)
      }
      result.append(Placement(top: y, height: height))
      y += height
      lastDrawn = row
    }
    return (result, y + padding)
  }

  /// The width a row is given in a pane this wide: the pane less an indent each side (by
  /// default the column's padding).
  static func rowWidth(
    paneWidth: CGFloat, indent: CGFloat = StaticTranscriptStyle.columnPadding
  ) -> CGFloat {
    max(0, paneWidth - 2 * indent)
  }

  /// The first row that draws something and reaches below `viewportTop` (its bottom past
  /// it): the row an anchor is taken from. Nil when none does (an empty stack, or the
  /// viewport below every row). A binary search: the tops never decrease.
  static func firstVisible(_ placements: [Placement], viewportTop: CGFloat) -> Int? {
    var low = 0
    var high = placements.count
    while low < high {
      let middle = (low + high) / 2
      if placements[middle].bottom <= viewportTop { low = middle + 1 } else { high = middle }
    }
    var index = low
    while index < placements.count, placements[index].height <= 0 { index += 1 }
    return index < placements.count ? index : nil
  }

  /// The rows that reach into `top..<bottom` (a viewport and its margin): from the first
  /// whose bottom is past `top` to the last whose top is above `bottom`. Empty rows inside
  /// the range are in it. Empty when no row reaches in. A span with no height (`top ==
  /// bottom`) finds the row it lies strictly inside, if any; on a row's edge or in a gap,
  /// none. Callers pass `top <= bottom`.
  static func rows(_ placements: [Placement], from top: CGFloat, to bottom: CGFloat) -> Range<Int> {
    var low = 0
    var high = placements.count
    while low < high {
      let middle = (low + high) / 2
      if placements[middle].bottom <= top { low = middle + 1 } else { high = middle }
    }
    var end = low
    while end < placements.count, placements[end].top < bottom { end += 1 }
    return low..<end
  }
}
