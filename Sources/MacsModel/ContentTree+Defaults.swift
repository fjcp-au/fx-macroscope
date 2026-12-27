import Foundation

// A default tree says which contents an item shows and where (050702, the design's "What a
// default says"). It is written with a stand-in for the item's own file, resolved for the
// item it is shown for; a stored tree always holds the resolved viewer.

extension RowColumn.Content {
  /// The stand-in for "this item's own file", used in the defaults file only (`file(self)`
  /// in the design). It is a viewer of an empty microspace and path: no real viewer has
  /// either empty, so it can't be taken for one, and it adds no case for every switch.
  package static let ownFile = RowColumn.Content.viewer(microspace: "", path: "")
}

extension ContentTree {
  /// The tree with the own-file stand-in resolved: to `file` (the item's own viewer), or
  /// removed when the item has no file of its own (`file` nil); the gap closes.
  package func resolvingOwnFile(as file: RowColumn.Content?) -> ContentTree {
    guard contents.contains(.ownFile) else { return self }
    guard let file else {
      return removing(.ownFile) ?? .leaf(tabs: [], front: nil)
    }
    return replacingContent(.ownFile, with: file)
  }

  /// The same shape with one content swapped for another: tab positions and fronts stay.
  private func replacingContent(
    _ old: RowColumn.Content, with new: RowColumn.Content
  ) -> ContentTree {
    switch self {
    case .leaf(let tabs, let front):
      .leaf(tabs: tabs.map { $0 == old ? new : $0 }, front: front)
    case .split(let axis, let parts):
      .split(
        axis: axis,
        parts: parts.map {
          Part(weight: $0.weight, node: $0.node.replacingContent(old, with: new))
        })
    }
  }
}

extension DefaultTrees {
  /// What `item` can show of a default: its conversation always; Tool Calls only with an
  /// agent (a folder or file agent); and its own file only when it is a file item.
  /// `hasAgent` is the caller's to say: a file item may have no agent attached.
  package static func showable(for item: ItemKey, hasAgent: Bool) -> Set<RowColumn.Content> {
    var set: Set<RowColumn.Content> = [.conversation]
    if hasAgent { set.insert(.toolCalls) }
    if let file = ownFile(of: item) { set.insert(file) }
    return set
  }

  /// `contents` without the own-file stand-in: it must never reach a row or start a viewer.
  package static func withoutStandIn(_ contents: [RowColumn.Content]) -> [RowColumn.Content] {
    contents.filter { $0 != .ownFile }
  }

  /// The item's own file as a content: a file item's viewer, else none.
  package static func ownFile(of item: ItemKey) -> RowColumn.Content? {
    if case .viewer(let microspace, let path) = item { .viewer(microspace: microspace, path: path) } else { nil }
  }

  /// The default for `item`, resolved: the own-file stand-in swapped for its file or dropped.
  package func resolvedTree(for item: ItemKey) -> ContentTree? {
    tree(for: item)?.resolvingOwnFile(as: Self.ownFile(of: item))
  }

  /// How the defaults file spells the stand-in: the string `"ownFile"` as a tab, for
  /// example `{"leaf": {"tabs": [{"conversation": {}}, "ownFile"]}}`. It is read as the
  /// viewer with an empty microspace and path, and never written back: the human writes this
  /// file. Only an element of a `tabs` array is read so; any other string is left alone.
  package static let ownFileSpelling = "ownFile"

  /// The file's contents as defaults: an `"ownFile"` string in a `tabs` array is the stand-in.
  package static func decode(_ data: Data) throws -> DefaultTrees {
    let value = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    let spelled = try JSONSerialization.data(
      withJSONObject: replacingSpelling(in: value), options: [.fragmentsAllowed])
    return try JSONDecoder().decode(DefaultTrees.self, from: spelled)
  }

  private static func replacingSpelling(in value: Any) -> Any {
    switch value {
    case let list as [Any]: list.map { replacingSpelling(in: $0) }
    case let object as [String: Any]:
      object.reduce(into: [String: Any]()) { result, pair in
        if pair.key == "tabs", let tabs = pair.value as? [Any] {
          result[pair.key] = tabs.map { tab -> Any in
            if let text = tab as? String, text == ownFileSpelling {
              return ["viewer": ["microspace": "", "path": ""]]
            }
            return replacingSpelling(in: tab)
          }
        } else {
          result[pair.key] = replacingSpelling(in: pair.value)
        }
      }
    default: value
    }
  }
}
