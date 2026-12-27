import Foundation

// One row of columns per item (153923, scope A): the conversation, Tool Calls, shells and
// viewers are all columns of the one row an item owns. `ItemLayout`'s older fields (the
// conversation's width, columns 3+, Tool Calls) fold into it (`ItemRow.folded(from:)`).

/// One column of an item's row.
package struct RowColumn: Codable, Equatable, Sendable {
  package enum Content: Codable, Equatable, Hashable, Sendable {
    /// The item's conversation: its transcript and composer.
    case conversation
    /// The agent's Tool Calls.
    case toolCalls
    /// An agent's shell: the agent's microspace and stamp, and the shell's name.
    case shell(microspace: String, stamp: String, name: String)
    /// A viewer of a file (relative to the microspace).
    case viewer(microspace: String, path: String)
    /// Another item shown beside this one, as the strip showed it before the fold: an agent,
    /// an editor, Macromail, a folder. Never a shell or a viewer (`init(placed:)`).
    case item(Placed)

    /// What a strip column showed, as a row column: a shell or a viewer as its own case.
    package init(placed: Placed) {
      switch placed {
      case .item(.shell(let microspace, let stamp, let name)):
        self = .shell(microspace: microspace, stamp: stamp, name: name)
      case .item(.viewer(let microspace, let path)): self = .viewer(microspace: microspace, path: path)
      default: self = .item(placed)
      }
    }
  }

  package var content: Content
  /// Its width in points; nil shares what is left.
  package var width: Double?
  /// No close button.
  package var pinned: Bool

  package init(_ content: Content, width: Double? = nil, pinned: Bool = false) {
    self.content = content
    self.width = width
    self.pinned = pinned
  }
}

/// An item's columns, left to right, and the one in front in Tabs.
package struct ItemRow: Codable, Equatable, Sendable {
  package var columns: [RowColumn]
  /// In Tabs, the front column: an index into `columns`; nil is the first.
  package var front: Int?

  package init(columns: [RowColumn], front: Int? = nil) {
    self.columns = columns
    self.front = front
  }

  /// The row of an item that has only its conversation.
  package static let conversationOnly = ItemRow(columns: [RowColumn(.conversation)])

  /// The index of the column showing `content`, if it is in the row.
  package func index(of content: RowColumn.Content) -> Int? {
    columns.firstIndex { $0.content == content }
  }

  // MARK: Edits (pure; the API the views and the model build against)

  /// The row without the columns `drop` names, its front kept on its column (none when that
  /// one went).
  package func removing(where drop: (RowColumn.Content) -> Bool) -> ItemRow {
    let frontContent = front.flatMap { columns.indices.contains($0) ? columns[$0].content : nil }
    let kept = columns.filter { !drop($0.content) }
    return ItemRow(columns: kept, front: frontContent.flatMap { content in kept.firstIndex { $0.content == content } })
      .normalized
  }

  /// The row with `old`'s column showing `new` in its place, its width and front kept; when
  /// the row has `new` already, `old`'s column just leaves.
  package func replacing(_ old: RowColumn.Content, with new: RowColumn.Content) -> ItemRow {
    guard let at = index(of: old) else { return self }
    guard index(of: new) == nil else { return removing { $0 == old } }
    var next = self
    next.columns[at].content = new
    return next.normalized
  }

  /// The front column's index: with none set (or one out of range), the conversation's, as
  /// the older fields' front nil meant; the first when there is no conversation.
  package var frontIndex: Int {
    guard let front, columns.indices.contains(front) else { return index(of: .conversation) ?? 0 }
    return front
  }

  /// Where Tool Calls' column opens: just right of the conversation's (124023), else at the
  /// end.
  package var toolCallsIndex: Int {
    index(of: .conversation).map { $0 + 1 } ?? columns.count
  }

  /// Adds `content` at `index` (the end by default; for Tool Calls, just right of the conversation), or
  /// brings it to the front when the row has it. The conversation can't be added twice.
  package mutating func show(_ content: RowColumn.Content, at index: Int? = nil, width: Double? = nil) {
    if let at = self.index(of: content) {
      front = at
      return
    }
    let fallback = content == .toolCalls ? toolCallsIndex : columns.count
    let at = min(max(index ?? fallback, 0), columns.count)
    columns.insert(RowColumn(content, width: width), at: at)
    front = at
  }

  /// Moves the column at `from` to `to` (an index in the row after the move); the front
  /// follows the column it was on.
  package mutating func move(from: Int, to: Int) {
    guard columns.indices.contains(from), columns.indices.contains(to), from != to else { return }
    let frontContent = columns[frontIndex].content
    columns.insert(columns.remove(at: from), at: to)
    front = index(of: frontContent)
  }

  /// Closes the column at `index`: never the conversation, a pinned one or the last. The
  /// front moves to its left neighbor when it was the one closed; a front that lands on
  /// the conversation is front nil, as `normalized` keeps it.
  @discardableResult
  package mutating func close(at index: Int) -> Bool {
    guard columns.indices.contains(index), columns[index].content != .conversation,
      !columns[index].pinned, columns.count > 1
    else { return false }
    let wasFront = frontIndex
    columns.remove(at: index)
    if wasFront == index { front = max(index - 1, 0) } else if wasFront > index { front = wasFront - 1 }
    if let front, columns.indices.contains(front), columns[front].content == .conversation {
      self.front = nil
    }
    return true
  }

  /// Sets column `index`'s width; nil shares what is left.
  package mutating func setWidth(_ width: Double?, at index: Int) {
    guard columns.indices.contains(index) else { return }
    columns[index].width = width
  }

  /// The row as the views may rely on it: exactly one conversation column (the first kept,
  /// else one added at the start), no column twice, and a front inside the row; the
  /// conversation in front is front nil, one way only.
  package var normalized: ItemRow {
    let frontContent = front.flatMap { columns.indices.contains($0) ? columns[$0].content : nil }
    var seen: Set<RowColumn.Content> = []
    var kept = columns.filter { seen.insert($0.content).inserted }
    if !seen.contains(.conversation) { kept.insert(RowColumn(.conversation), at: 0) }
    let front = frontContent.flatMap { content in
      content == .conversation ? nil : kept.firstIndex { $0.content == content }
    }
    return ItemRow(columns: kept, front: front)
  }

  /// A layout's older fields as a row: the conversation first, then Tool Calls when it
  /// shows, then columns 3+ in order. The front column follows the old front tab.
  package static func folded(from layout: ItemLayout) -> ItemRow {
    var columns = [RowColumn(.conversation, width: layout.conversationWidth)]
    var front: Int?
    if layout.toolCalls == true {
      if layout.toolCallsFront == true { front = columns.count }
      columns.append(RowColumn(.toolCalls, width: layout.toolCallsWidth))
    }
    let offset = columns.count
    for column in layout.columns {
      columns.append(RowColumn(RowColumn.Content(column.content), width: column.width, pinned: column.pinned))
    }
    if front == nil, let old = layout.front, layout.columns.indices.contains(old) {
      front = offset + old
    }
    return ItemRow(columns: columns, front: front)
  }

}

extension RowColumn.Content {
  /// An older layout column as a row column.
  package init(_ old: LayoutColumn.Content) {
    switch old {
    case .shell(let microspace, let stamp, let name):
      self = .shell(microspace: microspace, stamp: stamp, name: name)
    case .viewer(let microspace, let path): self = .viewer(microspace: microspace, path: path)
    }
  }
}

extension ItemLayout {
  /// The item's row: the one kept, else the older fields folded.
  package var resolvedRow: ItemRow { (row ?? ItemRow.folded(from: self)).normalized }

  /// This layout with its row and its older fields in step, `previous` being what was kept
  /// before (153923): while both are written, an older build reads the same columns, and the
  /// side slots, which read the older fields, follow the row.
  ///
  /// - **The row changed:** the older fields are written from it (`unfolding`).
  /// - **Only the older fields changed, and there is a row:** the row takes their columns,
  ///   keeping its own order for those it has, adding the new ones at the end, dropping the
  ///   gone ones; widths, pins and the front come from the fields.
  /// - **No row:** nothing to keep in step; `resolvedRow` folds the fields.
  package func syncing(previous: ItemLayout) -> ItemLayout {
    guard let row else { return self }
    if row != previous.row { return unfolding(row.normalized) }
    let wanted = ItemRow.folded(from: self)
    // A column of another item has no older field: the row keeps it as it is.
    var columns: [RowColumn] = row.columns.compactMap { old in
      if case .item = old.content { return old }
      return wanted.columns.first { $0.content == old.content }
    }
    for column in wanted.columns where !columns.contains(where: { $0.content == column.content }) {
      columns.append(column)
    }
    var frontContent = wanted.front.map { wanted.columns[$0].content }
    if frontContent == nil, let front = row.front, row.columns.indices.contains(front),
      case .item = row.columns[front].content
    {
      frontContent = row.columns[front].content
    }
    var next = self
    next.row = ItemRow(
      columns: columns, front: frontContent.flatMap { content in columns.firstIndex { $0.content == content } }
    ).normalized
    return next
  }

  /// This layout with its older fields written from `row`, and `row` kept.
  package func unfolding(_ row: ItemRow) -> ItemLayout {
    var next = self
    next.row = row
    next.conversationWidth = row.columns.first { $0.content == .conversation }?.width
    let toolCalls = row.columns.first { $0.content == .toolCalls }
    next.toolCalls = toolCalls == nil ? nil : true
    next.toolCallsWidth = toolCalls?.width
    var columns: [LayoutColumn] = []
    var front: Int?
    var toolCallsFront: Bool?
    for (index, column) in row.columns.enumerated() {
      let isFront = row.front == index
      switch column.content {
      case .conversation, .item: break
      case .toolCalls: if isFront { toolCallsFront = true }
      case .shell(let microspace, let stamp, let name):
        if isFront { front = columns.count }
        columns.append(LayoutColumn(.shell(microspace: microspace, stamp: stamp, name: name), width: column.width, pinned: column.pinned))
      case .viewer(let microspace, let path):
        if isFront { front = columns.count }
        columns.append(LayoutColumn(.viewer(microspace: microspace, path: path), width: column.width, pinned: column.pinned))
      }
    }
    next.columns = columns
    next.front = front
    next.toolCallsFront = toolCallsFront
    return next
  }
}

// MARK: The strip folded into the rows (153923's migration)

extension LayoutFile {
  /// The file with each window's strip columns moved into the row of the item that window
  /// had selected (`itemOf` its saved selection), after the row's own columns, each once; a
  /// column that was the strip's front tab becomes the row's front. The selected item's own
  /// column (an agent the old strip showed while selected) is the row's conversation, so it
  /// adds none. A window whose selection names no item with a layout (none, Location,
  /// Resuming) keeps its strip columns. Returns how many columns moved: none, and the file
  /// is unchanged.
  package func foldingStrips(
    now: Date, itemOf: (MacroSpaceSettings.Selection) -> ItemKey?
  ) -> (file: LayoutFile, moved: Int) {
    var next = self
    var moved = 0
    for index in next.windows.indices {
      let record = next.windows[index]
      guard !record.columns.isEmpty, let selection = record.selection, let item = itemOf(selection)
      else { continue }
      let layout = next.layout(for: item)
      var row = layout.resolvedRow
      for column in record.columns {
        if column.item == .item(item) {
          if column.front == true { row.front = nil }
          continue
        }
        let content = RowColumn.Content(placed: column.item)
        if row.index(of: content) == nil { row.columns.append(RowColumn(content)) }
        if column.front == true { row.front = row.index(of: content) }
      }
      next.set(layout.unfolding(row.normalized), for: item, now: now)
      next.windows[index].columns = []
      moved += record.columns.count
    }
    return (next, moved)
  }
}

extension LayoutFileStore {
  /// Where `backUp` keeps the file as it was before a migration named `name`.
  package func backupURL(_ name: String) -> URL { url.appendingPathExtension("before-\(name)") }

  /// Keeps `file` beside the layout file, as it was before the migration `name`; an
  /// earlier backup of the same migration is kept, not overwritten.
  package func backUp(_ file: LayoutFile, before name: String) throws {
    let directory = try NoFollow.openDirectory(
      url.deletingLastPathComponent(), root: root, create: true)
    let backup = backupURL(name).lastPathComponent
    if (try? NoFollow.readFile(named: backup, in: directory)) != nil { return }
    try NoFollow.replaceFile(named: backup, in: directory, contents: LayoutFile.encoder().encode(file))
  }
}
