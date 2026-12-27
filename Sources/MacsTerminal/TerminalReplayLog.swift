import Foundation

/// What a shell was fed since its start, for a late view to replay (`FolderShells`): the
/// bytes, in order, with the terminal's sizes between them, so the replay lays out as
/// the first view did. Capped: past `cap` bytes the oldest go, and a replay then begins
/// with a reset (`ESC c`), as the harness's own redraw does.
package struct TerminalReplayLog {
  package enum Entry: Equatable {
    case bytes(Data)
    case size(rows: Int, cols: Int)
  }

  /// 4 MiB: the last few thousand lines of a busy shell, colours included.
  static let defaultCap = 4 << 20
  /// A chunk grows to this before a new one starts, so trimming drops whole chunks.
  package static let chunk = 64 << 10

  let cap: Int
  package private(set) var entries: [Entry] = []
  package private(set) var byteCount = 0
  /// Whether the oldest bytes have gone.
  private(set) var isTrimmed = false

  package init(cap: Int = Self.defaultCap) { self.cap = cap }

  mutating func append(_ data: Data) {
    guard !data.isEmpty else { return }
    if case .bytes(let last) = entries.last, last.count < Self.chunk {
      entries[entries.count - 1] = .bytes(last + data)
    } else {
      entries.append(.bytes(data))
    }
    byteCount += data.count
    trim()
  }

  mutating func sized(rows: Int, cols: Int) {
    if case .size = entries.last { entries.removeLast() }
    entries.append(.size(rows: rows, cols: cols))
  }

  mutating func clear() {
    entries = []
    byteCount = 0
    isTrimmed = false
  }

  /// The replay, from the oldest bytes kept: a reset first when some have gone, and the
  /// size the terminal was at then.
  var replay: [Entry] {
    guard isTrimmed else { return entries }
    return [.bytes(Data("\u{1B}c".utf8))] + entries
  }

  private mutating func trim() {
    var lastSize: Entry?
    while byteCount > cap, !entries.isEmpty {
      let first = entries.removeFirst()
      switch first {
      case .bytes(let data):
        byteCount -= data.count
        isTrimmed = true
      case .size:
        lastSize = first
      }
    }
    // The size the oldest bytes kept were written at still applies to them.
    if let lastSize, entries.first.map({ if case .size = $0 { false } else { true } }) ?? true {
      entries.insert(lastSize, at: 0)
    }
  }
}
