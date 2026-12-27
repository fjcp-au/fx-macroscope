import CoreGraphics
import MacsModel

/// Where the parts of the content panel's tree go (050702): the pure sums, with no views.
///
/// - **A split** lays its parts out along its axis by weight, a divider between each two. A part
///   never gets less than its least, taken from the others' share.
/// - **Too narrow** (D5): the parts that don't fit, from the end, go into tabs of one leaf in the
///   place of the last that does (its host). The saved tree is not changed.
/// - **A leaf with one tab** is its content alone; with more, a tab bar sits above the content.
/// - **Every content keeps a frame,** shown or not, so its view keeps its place.
enum ContentTreeLayout {
  /// One leaf as drawn.
  struct Leaf: Equatable {
    /// Its place in the tree as drawn (a spill puts a leaf of the spilled parts in a host's).
    var path: ContentTree.Path
    var rect: CGRect
    var tabs: [RowColumn.Content]
    /// The tab in front.
    var front: RowColumn.Content
    /// The tab bar, over `rect`; nil with one tab.
    var bar: CGRect?
    /// The content's frame: `rect` below the bar.
    var body: CGRect
    /// Whether the leaf is the host of a spill, and so not the tree's own.
    var spilled: Bool
  }

  /// A divider: the one left of (or above) part `index` of the split at `path`.
  struct Divider: Equatable {
    var path: ContentTree.Path
    var index: Int
    var axis: ContentTree.Axis
    var rect: CGRect
    /// The extent along the axis of the part before it and of the one after, and each one's least.
    var before: CGFloat = 0
    var after: CGFloat = 0
    var beforeLeast: CGFloat = 0
    var afterLeast: CGFloat = 0
    /// How many of the split's own parts the one after stands for: more than one when a spill
    /// joined them into one leaf.
    var afterSpan = 1
  }

  struct Result: Equatable {
    var leaves: [Leaf] = []
    var dividers: [Divider] = []

    /// Where `content` draws, and whether it shows.
    func frame(of content: RowColumn.Content) -> (rect: CGRect, shown: Bool)? {
      for leaf in leaves where leaf.tabs.contains(content) {
        return (leaf.body, leaf.front == content)
      }
      return nil
    }
  }

  /// The tree in a panel of `size`. `least` is a content's least size; `spillFront` the tab in
  /// front of a spill, by the path of the split that spilled.
  static func layout(
    _ tree: ContentTree, size: CGSize, divider: CGFloat, bar: CGFloat,
    least: (RowColumn.Content) -> CGSize,
    spillFront: [ContentTree.Path: RowColumn.Content] = [:]
  ) -> Result {
    var result = Result()
    place(
      tree, path: [], in: CGRect(origin: .zero, size: size), divider: divider, bar: bar, least: least,
      spillFront: spillFront, spilled: false, into: &result)
    return result
  }

  private static func place(
    _ node: ContentTree, path: ContentTree.Path, in rect: CGRect, divider: CGFloat, bar: CGFloat,
    least: (RowColumn.Content) -> CGSize, spillFront: [ContentTree.Path: RowColumn.Content],
    spilled: Bool, into result: inout Result
  ) {
    switch node {
    case .leaf(let tabs, let front):
      guard !tabs.isEmpty else { return }
      let at = front.flatMap { tabs.indices.contains($0) ? $0 : nil } ?? 0
      let barRect = tabs.count > 1 ? CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: bar) : nil
      let body = barRect.map {
        CGRect(x: rect.minX, y: rect.minY + $0.height, width: rect.width, height: max(rect.height - $0.height, 0))
      } ?? rect
      result.leaves.append(
        Leaf(path: path, rect: rect, tabs: tabs, front: tabs[at], bar: barRect, body: body, spilled: spilled))
    case .split(let axis, var parts):
      let leasts = parts.map { along(axis, of: $0.node, divider: divider, least: least) }
      let room = axis == .row ? rect.width : rect.height
      let fit = fitting(leasts: leasts, room: room, divider: divider)
      var spill = false
      let own = parts.count
      var sizes = leasts
      if fit < parts.count {
        // The spilled parts' contents become tabs of the host's leaf.
        let host = fit - 1
        let group = parts[host...]
        let tabs = group.flatMap { $0.node.contents }
        let wanted = spillFront[path]
        let front = wanted.flatMap { tabs.firstIndex(of: $0) } ?? group.first.flatMap { first in
          first.node.frontContent.flatMap { tabs.firstIndex(of: $0) }
        }
        let joined = ContentTree.Part(
          weight: group.reduce(0) { $0 + $1.weight }, node: .leaf(tabs: tabs, front: front))
        parts = Array(parts[..<host]) + [joined]
        // The joined leaf holds every spilled tab: its least is the largest of the group's.
        sizes = Array(leasts[..<host]) + [leasts[host...].max() ?? leasts[host]]
        spill = true
      }
      let drawn = shared(
        weights: parts.map(\.weight), leasts: sizes, room: room - CGFloat(parts.count - 1) * divider)
      var cursor = axis == .row ? rect.minX : rect.minY
      for (index, part) in parts.enumerated() {
        if index > 0 {
          let line =
            axis == .row
            ? CGRect(x: cursor, y: rect.minY, width: divider, height: rect.height)
            : CGRect(x: rect.minX, y: cursor, width: rect.width, height: divider)
          result.dividers.append(
            Divider(
              path: path, index: index, axis: axis, rect: line, before: drawn[index - 1],
              after: drawn[index], beforeLeast: sizes[index - 1], afterLeast: sizes[index],
              afterSpan: spill && index == parts.count - 1 ? own - index : 1))
          cursor += divider
        }
        let cell =
          axis == .row
          ? CGRect(x: cursor, y: rect.minY, width: drawn[index], height: rect.height)
          : CGRect(x: rect.minX, y: cursor, width: rect.width, height: drawn[index])
        place(
          part.node, path: path + [index], in: cell, divider: divider, bar: bar, least: least,
          spillFront: spillFront, spilled: spill && index == parts.count - 1, into: &result)
        cursor += drawn[index]
      }
    }
  }

  /// The least extent of `node` along `axis`: a leaf's is its widest least among its tabs; a
  /// split along the axis adds its parts' and the dividers; across it, the largest.
  static func along(
    _ axis: ContentTree.Axis, of node: ContentTree, divider: CGFloat,
    least: (RowColumn.Content) -> CGSize
  ) -> CGFloat {
    switch node {
    case .leaf(let tabs, _):
      return tabs.map { axis == .row ? least($0).width : least($0).height }.max() ?? 0
    case .split(let inner, let parts):
      let each = parts.map { along(axis, of: $0.node, divider: divider, least: least) }
      if inner == axis { return each.reduce(0, +) + CGFloat(max(each.count - 1, 0)) * divider }
      return each.max() ?? 0
    }
  }

  /// How many parts, from the start, fit `room` at their least; at least one.
  static func fitting(leasts: [CGFloat], room: CGFloat, divider: CGFloat) -> Int {
    var used: CGFloat = 0
    for (index, least) in leasts.enumerated() {
      used += least + (index > 0 ? divider : 0)
      if used > room { return max(index, 1) }
    }
    return leasts.count
  }

  /// `room` shared by weight, none below its least: a part that would fall short keeps its
  /// least and the rest share what is left, again by weight.
  static func shared(weights: [Double], leasts: [CGFloat], room: CGFloat) -> [CGFloat] {
    var drawn = leasts
    var free = Set(weights.indices)
    var pool = room
    while !free.isEmpty {
      let total = free.reduce(0.0) { $0 + max(weights[$1], 0.0001) }
      let short = free.filter { CGFloat(max(weights[$0], 0.0001) / total) * pool < leasts[$0] }
      if short.isEmpty {
        for index in free { drawn[index] = CGFloat(max(weights[index], 0.0001) / total) * pool }
        break
      }
      for index in short {
        drawn[index] = leasts[index]
        pool -= leasts[index]
        free.remove(index)
      }
    }
    return drawn
  }

  /// Where a header dropped at `point` (from the panel's top left) splits the tree: the leaf
  /// under it, and the edge nearest the pointer when it is within `edge` of the leaf's width
  /// or height of that edge. The left and right edges win over the top and bottom ones. Nil
  /// in the middle of a leaf, and outside every leaf.
  static func dropEdge(
    at point: CGPoint, in leaves: [Leaf], edge: CGFloat = 0.25
  ) -> (anchor: RowColumn.Content, axis: ContentTree.Axis, side: ContentTree.Side)? {
    guard let leaf = leaves.first(where: { $0.rect.contains(point) }), let anchor = leaf.tabs.first,
      leaf.rect.width > 0, leaf.rect.height > 0
    else { return nil }
    let across = (point.x - leaf.rect.minX) / leaf.rect.width
    let down = (point.y - leaf.rect.minY) / leaf.rect.height
    if across < edge { return (anchor, .row, .before) }
    if across > 1 - edge { return (anchor, .row, .after) }
    if down < edge { return (anchor, .column, .before) }
    if down > 1 - edge { return (anchor, .column, .after) }
    return nil
  }
}
