import Foundation
import MacsModel

/// What a window's detail column shows, by keys that outlive the things showing it: a
/// conversation by its id, a file by its path, never a `ViewerSession`'s UUID (backlog
/// 20261121081842). A microspace or folder row, the sidebar's tab, a multi-selection and
/// scroll positions are not places: the detail column doesn't change for them. The list's
/// root goes with each place in a `Stop` (macs-3): ⌘[ and ⌘] go back across roots as
/// Finder does.
enum Place: Hashable, Sendable, HistoryEntry {
  /// A folder conversation's row, by its conversation id.
  case agent(microspace: MicroSpace.ID, conversation: String)
  /// A row with no conversation id yet (a new agent before MICA names it); it becomes
  /// `.agent` once it has one (`PlaceHistory.visit(_:replacingCurrent:)`).
  case newAgent(Session.ID)
  /// A file session, viewer or editor, with the tab in front (View or Edit).
  case file(FilePlace, front: ViewerSession.Kind?)
  case orphan(FileOrphan)
  case macromail
  /// The Audit trail (the selected entry is not kept: the entries are the harness's).
  case audit
  /// The Resumer's view, while the harness's resume queue lists anything.
  case resuming
  /// The Pacer pane (macs-5).
  case pacer
  /// The Providers pane (item 092509).
  case providers
  /// The MCP Servers pane (item 091120): the servers that sign in with OAuth.
  case mcpServers
  /// The Locator's pane: the iPhone place the agents see (tour finding 14).
  case location
  /// The macrospace's Default Provider pane (item 150511).
  case defaultProvider

  /// The same place with no regard to a file's front tab: a tab flip is not a journey.
  func isSame(as other: Place) -> Bool {
    if case .file(let a, _) = self, case .file(let b, _) = other { return a == b }
    return self == other
  }
}

/// What a history holds: two entries that are the same need no step between them.
protocol HistoryEntry: Equatable {
  func isSame(as other: Self) -> Bool
}

/// One step of a window's history (arch/reviewer's macs-3 review): the place the detail
/// column showed, if any, and the list's root (a `MacroSpaceTree` key) at the time. Back and
/// forward restore both, so a detail place's row is in the list shown.
struct Stop: Hashable, Sendable, HistoryEntry {
  var place: Place?
  var root: String

  init(_ place: Place?, root: String) {
    self.place = place
    self.root = root
  }

  func isSame(as other: Stop) -> Bool {
    guard root == other.root else { return false }
    guard let place, let otherPlace = other.place else { return place == other.place }
    return place.isSame(as: otherPlace)
  }
}

/// The back and forward lists of places alone (the pure tests' history).
typealias PlaceHistory = NavHistory<Place>

/// A window's back and forward lists, as a browser keeps them: `visit` records where the
/// window went on its own, `goBack` and `goForward` move along the lists. Pure: the model
/// (`AppModel+Places.swift`) records `Stop`s into it and shows what it returns.
struct NavHistory<Entry: HistoryEntry>: Equatable {
  /// The entries before the current one, the most recent last.
  private(set) var back: [Entry] = []
  private(set) var current: Entry?
  /// The entries after the current one, the next first.
  private(set) var forward: [Entry] = []
  /// The longest `back` gets: the oldest entries drop past it.
  static var limit: Int { 100 }

  /// A place the window went to on its own: pushed, and the forward list goes, as in a
  /// browser. The current place again records nothing; the current file with only its
  /// front tab changed (View or Edit) replaces the current entry, since a tab flip is not a
  /// journey. `replacingCurrent` replaces it too: a new agent's row that has just got its
  /// conversation id (the caller resolves that the two are one row).
  mutating func visit(_ place: Entry, replacingCurrent: Bool = false) {
    if let current, current.isSame(as: place) || replacingCurrent {
      self.current = place
      return
    }
    if let current { back.append(current) }
    if back.count > Self.limit { back.removeFirst(back.count - Self.limit) }
    current = place
    forward = []
  }

  /// Moves one step back and returns the place to show; nil at the start.
  mutating func goBack() -> Entry? {
    guard let place = back.popLast() else { return nil }
    if let current { forward.insert(current, at: 0) }
    current = place
    return place
  }

  /// Moves one step forward and returns the place to show; nil at the end.
  mutating func goForward() -> Entry? {
    guard !forward.isEmpty else { return nil }
    let place = forward.removeFirst()
    if let current { back.append(current) }
    current = place
    return place
  }

  /// Every stop changed by `change`, wherever it is, its place in the history kept: a
  /// folder renamed under the stops' roots (the folder-root design).
  mutating func rewrite(_ change: (Entry) -> Entry) {
    back = back.map(change)
    current = current.map(change)
    forward = forward.map(change)
  }

  /// A place that can't be shown any more: removed wherever it is (a file whatever its
  /// tab), and neighbours that become the same collapse into one. The current place gone,
  /// the one before it (else after it) takes its turn.
  mutating func drop(_ place: Entry) {
    var all = back
    let at = all.count
    if let current { all.append(current) }
    all += forward
    var kept: [Entry] = []
    var newAt: Int?
    for (index, entry) in all.enumerated() {
      if index == at, current != nil { newAt = kept.count }
      if entry.isSame(as: place) { continue }
      if let last = kept.last, last.isSame(as: entry) {
        if index == at { newAt = kept.count - 1 }
        continue
      }
      kept.append(entry)
    }
    guard current != nil, var index = newAt else {
      back = kept
      return
    }
    // The current entry was dropped: the one before it stands in (`newAt` points past it).
    if current?.isSame(as: place) == true { index = max(index - 1, 0) }
    guard index < kept.count else {
      back = []
      current = nil
      forward = []
      return
    }
    back = Array(kept[..<index])
    current = kept[index]
    forward = Array(kept[(index + 1)...])
  }

  var canGoBack: Bool { !back.isEmpty }
  var canGoForward: Bool { !forward.isEmpty }
}
