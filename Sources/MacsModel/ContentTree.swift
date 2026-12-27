import Foundation

// The content area as a tree of splits (050702, design "Split the content area freely"): a
// split lays its parts out in a row or a column, a leaf shows one thing or several as tabs.
// Pure value rules, no views: the views and the model build against these. A leaf's content
// is a `RowColumn.Content`, so the viewer and shell lifecycles don't change.

/// A node of the content area: a split of parts, or a leaf of tabs.
package indirect enum ContentTree: Equatable, Sendable {
  package enum Axis: String, Codable, Sendable {
    /// Parts side by side, left to right.
    case row
    /// Parts one above the other, top to bottom.
    case column
  }

  /// Where a new leaf goes beside the one it splits.
  package enum Side: Sendable {
    case before, after
  }

  /// One part of a split, with its share of the space (a weight, not points).
  package struct Part: Equatable, Sendable {
    package var weight: Double
    package var node: ContentTree

    package init(weight: Double = 1, node: ContentTree) {
      self.weight = weight
      self.node = node
    }
  }

  /// A leaf: at least one content as a tab, and the front tab's index (nil is the first).
  case leaf(tabs: [RowColumn.Content], front: Int?)
  /// A split: at least two parts.
  case split(axis: Axis, parts: [Part])

  /// A path to a node: the part index at each split, from the root.
  package typealias Path = [Int]

  // MARK: Building

  /// A leaf of one content.
  package static func single(_ content: RowColumn.Content) -> ContentTree {
    .leaf(tabs: [content], front: nil)
  }

  /// A split of one leaf per content, equal shares.
  package static func spread(_ axis: Axis, _ contents: [RowColumn.Content]) -> ContentTree {
    ContentTree.split(axis: axis, parts: contents.map { Part(node: .single($0)) }).normalized
  }

  // MARK: Reading

  /// Every content in the tree, in reading order (top to bottom, left to right).
  package var contents: [RowColumn.Content] {
    switch self {
    case .leaf(let tabs, _): tabs
    case .split(_, let parts): parts.flatMap { $0.node.contents }
    }
  }

  /// The paths of the leaves, in reading order.
  package var leafPaths: [Path] {
    switch self {
    case .leaf: [[]]
    case .split(_, let parts):
      parts.enumerated().flatMap { index, part in part.node.leafPaths.map { [index] + $0 } }
    }
  }

  /// The leaf's front content; nil for a split.
  package var frontContent: RowColumn.Content? {
    guard case .leaf(let tabs, let front) = self, !tabs.isEmpty else { return nil }
    return tabs[front.flatMap { tabs.indices.contains($0) ? $0 : nil } ?? 0]
  }

  package subscript(path: Path) -> ContentTree? {
    guard let index = path.first else { return self }
    guard case .split(_, let parts) = self, parts.indices.contains(index) else { return nil }
    return parts[index].node[Array(path.dropFirst())]
  }

  /// The path of the leaf holding `content` (as any tab), if it is in the tree.
  package func path(of content: RowColumn.Content) -> Path? {
    leafPaths.first { self[$0]?.contents.contains(content) == true }
  }

  // MARK: Edits (each returns the tree changed, or nil when it can't be done)

  /// The tree with the node at `path` replaced.
  package func replacing(at path: Path, with node: ContentTree) -> ContentTree? {
    guard let index = path.first else { return node }
    guard case .split(let axis, var parts) = self, parts.indices.contains(index),
      let inner = parts[index].node.replacing(at: Array(path.dropFirst()), with: node)
    else { return nil }
    parts[index].node = inner
    return .split(axis: axis, parts: parts)
  }

  /// The leaf at `path` split along `axis`: it keeps its place, and a new leaf of `content`
  /// goes on `side`, each half the space. A content already in the tree is not added twice:
  /// its leaf comes to the front instead (one place per content).
  package func splitting(
    _ path: Path, along axis: Axis, side: Side = .after, with content: RowColumn.Content
  ) -> ContentTree? {
    if let held = self.path(of: content) { return revealing(content, at: held) }
    guard let leaf = self[path], case .leaf = leaf else { return nil }
    let fresh = Part(node: .single(content))
    let old = Part(node: leaf)
    let parts = side == .after ? [old, fresh] : [fresh, old]
    return replacing(at: path, with: .split(axis: axis, parts: parts))?.normalized
  }

  /// `content` moved to a leaf of its own beside the leaf at `path` (macs-4): taken out of
  /// the leaf that holds it now (which closes when it was the only tab), and the leaf at
  /// `path` split along `axis` with the new leaf on `side`. Nil when `path` isn't a leaf, or
  /// when `content` is the only tab of that very leaf (nothing to split off).
  package func moving(
    _ content: RowColumn.Content, beside path: Path, along axis: Axis, side: Side = .after
  ) -> ContentTree? {
    guard case .leaf? = self[path] else { return nil }
    var tree = self
    if let held = self.path(of: content), case .leaf(let tabs, _)? = self[held] {
      if held == path && tabs.count == 1 { return nil }
      let kept = tabs.filter { $0 != content }
      let front = frontOf(held).flatMap { kept.firstIndex(of: $0) }
      // The emptied leaf stays until `normalized`, so `path` still points at the same leaf.
      guard let next = replacing(at: held, with: .leaf(tabs: kept, front: front == 0 ? nil : front))
      else { return nil }
      tree = next
    }
    guard let leaf = tree[path] else { return nil }
    let old = Part(node: leaf)
    let fresh = Part(node: .single(content))
    return tree.replacing(
      at: path, with: .split(axis: axis, parts: side == .after ? [old, fresh] : [fresh, old])
    )?.normalized
  }

  /// Tab View (D5): every content in one leaf, in reading order, the conversation in front.
  package var gatheredAsTabs: ContentTree {
    let all = contents
    let front = all.firstIndex(of: .conversation)
    return ContentTree.leaf(tabs: all, front: front == 0 ? nil : front).normalized
  }

  /// Column View (D5): one leaf per content, side by side in reading order, equal shares.
  package var spreadAsColumns: ContentTree {
    ContentTree.spread(.row, contents)
  }

  private func frontOf(_ path: Path) -> RowColumn.Content? { self[path]?.frontContent }

  /// The leaf at `path` closed: its sibling takes the space, and a split left with one
  /// part is replaced by it. Nil when `keeping` holds a content only this leaf has (the
  /// conversation's last leaf, D4), or when it is the only leaf.
  package func closing(_ path: Path, keeping protected: RowColumn.Content? = nil) -> ContentTree? {
    guard let leaf = self[path], case .leaf(let tabs, _) = leaf, let last = path.last else { return nil }
    if let protected, tabs.contains(protected) { return nil }
    let parentPath = Array(path.dropLast())
    guard case .split(let axis, var parts)? = self[parentPath] else { return nil }
    parts.remove(at: last)
    return replacing(at: parentPath, with: .split(axis: axis, parts: parts))?.normalized
  }

  /// `content` placed in the leaf at `path`: as a new front tab, or, when the tree has it
  /// already, its leaf comes to the front (one place per content).
  package func placing(_ content: RowColumn.Content, in path: Path) -> ContentTree? {
    if let held = self.path(of: content) { return revealing(content, at: held) }
    guard case .leaf(var tabs, _)? = self[path] else { return nil }
    tabs.append(content)
    return replacing(at: path, with: .leaf(tabs: tabs, front: tabs.count - 1))
  }

  /// `content` removed from wherever it is; a leaf left with no tab closes.
  package func removing(_ content: RowColumn.Content) -> ContentTree? {
    switch self {
    case .leaf(let tabs, _):
      let kept = tabs.filter { $0 != content }
      guard !kept.isEmpty else { return nil }
      let next = frontContent.flatMap { kept.firstIndex(of: $0) }
      return .leaf(tabs: kept, front: next == 0 ? nil : next)
    case .split(let axis, let parts):
      let kept = parts.compactMap { part in
        part.node.removing(content).map { Part(weight: part.weight, node: $0) }
      }
      guard !kept.isEmpty else { return nil }
      return ContentTree.split(axis: axis, parts: kept).normalized
    }
  }

  /// The tree made to hold exactly `contents` (the row's): what the row no longer has is
  /// removed; what it has and the tree doesn't joins the conversation's leaf (else the first)
  /// as a tab, behind the front one. The row owns which contents exist; the tree, where.
  ///
  /// With `keeping`, a content the row lacks stays when the item can show it (a default's
  /// Tool Calls, its own file): only what the item can't show is dropped (050702, "What a
  /// default says").
  package func reconciled(
    with contents: [RowColumn.Content], keeping showable: Set<RowColumn.Content> = []
  ) -> ContentTree {
    var tree: ContentTree? = self
    for content in self.contents where !contents.contains(content) && !showable.contains(content) {
      tree = tree?.removing(content)
    }
    guard var kept = tree else {
      return contents.isEmpty ? .leaf(tabs: [], front: nil) : .leaf(tabs: contents, front: nil)
    }
    for content in contents where kept.path(of: content) == nil {
      let host = kept.path(of: .conversation) ?? kept.leafPaths.first ?? []
      guard case .leaf(let tabs, let front)? = kept[host],
        let next = kept.replacing(at: host, with: .leaf(tabs: tabs + [content], front: front))
      else { continue }
      kept = next
    }
    return kept.normalized
  }

  /// The leaf at `path` with `content`'s tab in front.
  private func revealing(_ content: RowColumn.Content, at path: Path) -> ContentTree? {
    guard case .leaf(let tabs, _)? = self[path], let index = tabs.firstIndex(of: content) else {
      return nil
    }
    return replacing(at: path, with: .leaf(tabs: tabs, front: index == 0 ? nil : index))
  }

  /// Resizes: part `index` of the split at `path` takes `weight`.
  package func weighting(_ path: Path, part index: Int, _ weight: Double) -> ContentTree? {
    guard case .split(let axis, var parts)? = self[path], parts.indices.contains(index), weight > 0
    else { return nil }
    parts[index].weight = weight
    return replacing(at: path, with: .split(axis: axis, parts: parts))
  }

  // MARK: Normal form

  /// The tree as the views may rely on it:
  /// - a leaf has a tab or more, no tab twice, and a front inside it (the first is nil);
  /// - a split of one part is that part; a split of none is an empty leaf (at the root; a parent drops it, as it drops any empty leaf);
  /// - a split inside a split of the same axis joins it, its weights scaled to its share;
  /// - a part with no weight above zero takes 1.
  package var normalized: ContentTree {
    switch self {
    case .leaf(let tabs, let front):
      var seen: Set<RowColumn.Content> = []
      let frontContent = front.flatMap { tabs.indices.contains($0) ? tabs[$0] : nil }
      let kept = tabs.filter { seen.insert($0).inserted }
      let index = frontContent.flatMap { kept.firstIndex(of: $0) }
      return .leaf(tabs: kept, front: index == 0 ? nil : index)
    case .split(let axis, let parts):
      var flat: [Part] = []
      for part in parts {
        let weight = part.weight > 0 ? part.weight : 1
        let node = part.node.normalized
        if case .split(let inner, let innerParts) = node, inner == axis {
          let total = innerParts.reduce(0) { $0 + $1.weight }
          for sub in innerParts {
            flat.append(Part(weight: weight * sub.weight / total, node: sub.node))
          }
        } else if case .leaf(let tabs, _) = node, tabs.isEmpty {
          continue
        } else if case .split(_, let innerParts) = node, innerParts.isEmpty {
          continue
        } else {
          flat.append(Part(weight: weight, node: node))
        }
      }
      if flat.isEmpty { return .leaf(tabs: [], front: nil) }
      if flat.count == 1 { return flat[0].node }
      return .split(axis: axis, parts: flat)
    }
  }

  // MARK: From today's row

  /// An item's row as a tree: Columns are a row split with a leaf per column, widths kept as
  /// weights; Tabs are one leaf with the columns as tabs, the front column in front.
  package init(row: ItemRow, view: ItemLayout.View) {
    let row = row.normalized
    switch view {
    case .tabs:
      self = .leaf(tabs: row.columns.map(\.content), front: row.front)
    case .columns:
      let widths = row.columns.compactMap(\.width)
      let share = widths.isEmpty ? 1 : widths.reduce(0, +) / Double(widths.count)
      self = ContentTree.split(
        axis: .row,
        parts: row.columns.map { Part(weight: $0.width ?? share, node: .single($0.content)) }
      ).normalized
    }
  }
}

// MARK: Stored form

extension ContentTree: Codable {
  private enum CodingKeys: String, CodingKey { case leaf, split }
  private enum LeafKeys: String, CodingKey { case tabs, front }
  private enum SplitKeys: String, CodingKey { case axis, parts }

  /// An array that drops the elements it can't read (a content kind this build doesn't know).
  private struct Lossy<Element: Decodable>: Decodable {
    var elements: [Element]
    init(from decoder: Decoder) throws {
      var container = try decoder.unkeyedContainer()
      var out: [Element] = []
      while !container.isAtEnd {
        if let element = try? container.decode(Element.self) {
          out.append(element)
        } else {
          _ = try? container.decode(Skip.self)
        }
      }
      elements = out
    }
    private struct Skip: Decodable {
      init(from decoder: Decoder) throws {}
    }
  }

  package init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    if container.contains(.leaf) {
      let leaf = try container.nestedContainer(keyedBy: LeafKeys.self, forKey: .leaf)
      let tabs = try leaf.decode(Lossy<RowColumn.Content>.self, forKey: .tabs).elements
      self = ContentTree.leaf(tabs: tabs, front: try leaf.decodeIfPresent(Int.self, forKey: .front))
        .normalized
    } else if container.contains(.split) {
      let split = try container.nestedContainer(keyedBy: SplitKeys.self, forKey: .split)
      let axis = try split.decode(Axis.self, forKey: .axis)
      let parts = try split.decode(Lossy<Part>.self, forKey: .parts).elements
      self = ContentTree.split(axis: axis, parts: parts).normalized
    } else {
      throw DecodingError.dataCorrupted(
        .init(codingPath: decoder.codingPath, debugDescription: "not a leaf or a split"))
    }
  }

  package func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    switch self {
    case .leaf(let tabs, let front):
      var leaf = container.nestedContainer(keyedBy: LeafKeys.self, forKey: .leaf)
      try leaf.encode(tabs, forKey: .tabs)
      try leaf.encodeIfPresent(front, forKey: .front)
    case .split(let axis, let parts):
      var split = container.nestedContainer(keyedBy: SplitKeys.self, forKey: .split)
      try split.encode(axis, forKey: .axis)
      try split.encode(parts, forKey: .parts)
    }
  }
}

extension ContentTree.Part: Codable {}
