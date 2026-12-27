import CoreGraphics

/// Where the columns of the selected item's row go (153923): the one row of columns an item
/// owns (`ItemRow`), the conversation one column of it like any other.
///
/// - **Columns:** left to right, a divider between each two. A column with a width keeps
///   it; the ones with none share what is left. With none such, the last takes what is left.
///   Too little room shrinks the kept widths from the right, down to each column's least.
/// - **Too narrow for them all** (D5): the columns that don't fit go into tabs, in the place
///   of the last one that does (its host), under a tab bar; the saved row is not changed.
/// - **Tabs:** one tab bar the whole width, and every column below it; only the front one
///   is shown.
/// - **Every column keeps a frame** in every case, so its view keeps its place in the tree.
enum ItemRowLayout {
  /// One column's frame: where it draws, whether it shows, and where the divider on its
  /// left goes (nil: none).
  struct Column: Equatable {
    var rect: CGRect = .zero
    var shown = false
    var divider: CGFloat?
  }

  /// The row laid out.
  struct Frames: Equatable {
    var columns: [Column]
    /// The tab bar: the whole width in Tabs, over the host when columns spill; nil with
    /// every column drawn as a column.
    var tabBar: CGRect?
    /// The columns that are tabs of `tabBar`, left to right; empty with none.
    var tabs: [Int]
    /// The tab in front among `tabs`; nil with none.
    var front: Int?
  }

  /// Lays out a row of columns `widths` wide (nil: shares what is left), each at least
  /// `least`, in a content panel `total` by `height`. `tabs` is the Tabs arrangement, with
  /// `front` its front column; `spillFront` is the spilled tab in front (nil: the host).
  static func frames(
    widths: [CGFloat?], least: [CGFloat], tabs: Bool, front: Int?, spillFront: Int? = nil,
    total: CGFloat, height: CGFloat, divider: CGFloat, bar: CGFloat
  ) -> Frames {
    let count = widths.count
    guard count > 0 else { return Frames(columns: [], tabBar: nil, tabs: [], front: nil) }
    if tabs {
      let front = front.flatMap { (0..<count).contains($0) ? $0 : nil } ?? 0
      let rect = CGRect(x: 0, y: bar, width: total, height: max(height - bar, 0))
      let columns = (0..<count).map { Column(rect: rect, shown: $0 == front) }
      return Frames(
        columns: columns, tabBar: CGRect(x: 0, y: 0, width: total, height: bar),
        tabs: Array(0..<count), front: front)
    }
    let fit = fitting(least: least, total: total, divider: divider)
    let drawn = sized(
      widths: Array(widths.prefix(fit)), least: Array(least.prefix(fit)),
      in: total - CGFloat(fit - 1) * divider)
    var columns = [Column](repeating: Column(), count: count)
    var x: CGFloat = 0
    for index in 0..<fit {
      if index > 0 {
        columns[index].divider = x
        x += divider
      }
      columns[index].rect = CGRect(x: x, y: 0, width: drawn[index], height: height)
      columns[index].shown = true
      x += drawn[index]
    }
    guard fit < count else { return Frames(columns: columns, tabBar: nil, tabs: [], front: nil) }
    let host = fit - 1
    let spilled = [host] + Array(fit..<count)
    let front = spillFront.flatMap { spilled.contains($0) ? $0 : nil } ?? host
    let place = columns[host].rect
    let rect = CGRect(
      x: place.minX, y: place.minY + bar, width: place.width, height: max(place.height - bar, 0))
    for index in spilled {
      columns[index].rect = rect
      columns[index].shown = index == front
      if index != host { columns[index].divider = nil }
    }
    return Frames(
      columns: columns, tabBar: CGRect(x: place.minX, y: 0, width: place.width, height: bar),
      tabs: spilled, front: front)
  }

  /// How many columns, from the left, fit `total` at their least; at least one.
  static func fitting(least: [CGFloat], total: CGFloat, divider: CGFloat) -> Int {
    var used: CGFloat = 0
    for (index, width) in least.enumerated() {
      used += width + (index > 0 ? divider : 0)
      if used > total { return max(index, 1) }
    }
    return least.count
  }

  /// The drawn widths of columns `widths` wide (nil: shares), `room` between them: the kept
  /// ones shrink from the right to their least while the sharing ones lack theirs; the
  /// sharing ones take what is left, evenly; with none, the last column takes it.
  static func sized(widths: [CGFloat?], least: [CGFloat], in room: CGFloat) -> [CGFloat] {
    var drawn = widths.indices.map { index in
      widths[index].map { max($0, least[index]) } ?? least[index]
    }
    let sharing = widths.indices.filter { widths[$0] == nil }
    var excess = drawn.reduce(0, +) - room
    for index in widths.indices.reversed() where excess > 0 && widths[index] != nil {
      let give = min(excess, drawn[index] - least[index])
      drawn[index] -= give
      excess -= give
    }
    let left = -excess
    guard left > 0 else { return drawn }
    if sharing.isEmpty {
      drawn[drawn.count - 1] += left
    } else {
      let shared = sharing.reduce(CGFloat(0)) { $0 + drawn[$1] } + left
      // Evenly, each at least its least: the ones whose least is above the even share keep it.
      var rest = sharing
      var pool = shared
      while let index = rest.first(where: { least[$0] > pool / CGFloat(rest.count) }) {
        drawn[index] = least[index]
        pool -= least[index]
        rest.removeAll { $0 == index }
      }
      for index in rest { drawn[index] = pool / CGFloat(rest.count) }
    }
    return drawn
  }

  /// The column a drag of the divider left of column `index` resizes, and which way: the
  /// column right of it while that one keeps a width (a drag right narrows it), else the
  /// one left of it (a drag right widens it).
  static func dragged(divider index: Int, widths: [CGFloat?]) -> (column: Int, sign: CGFloat) {
    widths[index] != nil || index == 0 ? (index, -1) : (index - 1, 1)
  }

  /// The widths a double-click on a divider gives: every column of the row, spilled ones
  /// too, drops its kept width, so the columns share the room evenly (item 044341), each
  /// keeping its least.
  static func shared(count: Int, least: [CGFloat], room: CGFloat) -> [CGFloat] {
    sized(widths: [CGFloat?](repeating: nil, count: count), least: least, in: room)
  }
}
