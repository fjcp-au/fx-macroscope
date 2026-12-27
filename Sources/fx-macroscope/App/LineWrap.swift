import Foundation
import Observation

// Line wrap on or off (backlog 20261123002746, the human, 23 Nov; item 125257 for the rendered
// transcript, 30 Nov): View › Wrap Lines, for the panel of the agent on screen that has the
// choice. Per panel, not per agent: the transcript's rendered view, its Text view and the
// file agent's editor each keep their own, since a long shell line and a long source line
// want different things, and a per-panel flag is no dearer than a per-agent one (each panel
// already has its owner: the agent's pane, the editor's session). The Text view and the
// editor start off (horizontal scrolling); the rendered transcript starts on, as it always
// drew. The viewers have none: a PDF, an image, a web page and rendered Markdown lay
// themselves out, and Quick Look's preview gives no say.

/// A panel with a wrap choice.
enum LineWrapPanel: String, Hashable, Sendable {
  /// The transcript's rendered view (`StaticTranscriptController`).
  case transcriptRendered = "rendered"
  /// The transcript's Text view (`PlainTranscriptController`).
  case transcriptText = "text"
  /// The file agent's editor (`EditorTextComponent`).
  case editor

  /// Whether the panel wraps until it is told otherwise: the rendered transcript does, the
  /// Text view and the editor scroll sideways.
  var wrapsByDefault: Bool { self == .transcriptRendered }

  /// The panel View › Wrap Lines acts on, of those on screen with the choice: the one
  /// shown when one is; with both (a file agent in Columns, its transcript beside its
  /// editor), the transcript while it has the keyboard, else the editor, the file agent's
  /// own panel; nil for neither (the item is then disabled). `rendered` says which of the
  /// transcript's views is shown.
  static func choose(
    transcriptShown: Bool, editorShown: Bool, transcriptFocused: Bool, rendered: Bool = false
  ) -> LineWrapPanel? {
    let transcript: LineWrapPanel = rendered ? .transcriptRendered : .transcriptText
    switch (transcriptShown, editorShown) {
    case (true, true): return transcriptFocused ? transcript : .editor
    case (true, false): return transcript
    case (false, true): return .editor
    case (false, false): return nil
    }
  }
}

/// The panel View › Wrap Lines acts on, with its owner.
@MainActor
enum LineWrapTarget {
  case transcript(ProtocolPane)
  case rendered(ProtocolPane)
  case editor(ViewerSession)

  var wraps: Bool {
    switch self {
    case .transcript(let pane): pane.transcriptWraps
    case .rendered(let pane): pane.renderedWraps
    case .editor(let file): file.wrapsLines
    }
  }

  func setWraps(_ wraps: Bool) {
    switch self {
    case .transcript(let pane): pane.transcriptWraps = wraps
    case .rendered(let pane): pane.renderedWraps = wraps
    case .editor(let file): file.wrapsLines = wraps
    }
  }
}

/// The panels' wrap choices, in this Mac's settings for every window: kept by the agent's
/// `AgentLayoutKey` and the panel, as the old `panels.tabsAgents` kept the arrangement. A key
/// is kept only for a choice that differs from the panel's default (`wrapsByDefault`): on for
/// the Text view and the editor, off for the Rendered transcript. Each has when it was set, and
/// the most recent `limit` of them survive a save. The settings' key keeps its old name
/// (`panels.lineWrapOn`), so the choices kept before the rendered transcript had one still read.
@MainActor
@Observable
final class LineWrapStore {
  static let shared = LineWrapStore()

  /// The settings' key: a `[String: Double]` of `rawKey` to when it was set (seconds since
  /// 1970).
  static let defaultsKey = "panels.lineWrapOn"
  /// How many choices are kept.
  static let defaultLimit = 500

  /// The choices that differ from their panel's default.
  private var changed: [String: Double]
  @ObservationIgnored private let defaults: UserDefaults
  @ObservationIgnored private let limit: Int
  @ObservationIgnored private let now: () -> Date

  init(
    defaults: UserDefaults = .standard, limit: Int = LineWrapStore.defaultLimit,
    now: @escaping () -> Date = Date.init
  ) {
    self.defaults = defaults
    self.limit = limit
    self.now = now
    changed = defaults.dictionary(forKey: Self.defaultsKey)?.compactMapValues { $0 as? Double } ?? [:]
  }

  /// What a panel is kept by: the agent's key, then the panel.
  static func rawKey(_ panel: LineWrapPanel, _ key: AgentLayoutKey) -> String {
    key.rawValue + "\n" + panel.rawValue
  }

  /// Whether the agent's panel wraps: its default unless it was changed.
  func wraps(_ panel: LineWrapPanel, for key: AgentLayoutKey) -> Bool {
    (changed[Self.rawKey(panel, key)] != nil) != panel.wrapsByDefault
  }

  /// Remembers the agent's panel's choice.
  func set(_ wraps: Bool, _ panel: LineWrapPanel, for key: AgentLayoutKey) {
    let raw = Self.rawKey(panel, key)
    if wraps != panel.wrapsByDefault {
      changed[raw] = now().timeIntervalSince1970
      if changed.count > limit {
        let newest = changed.sorted { $0.value > $1.value }.prefix(limit)
        changed = Dictionary(uniqueKeysWithValues: newest.map { ($0.key, $0.value) })
      }
    } else {
      guard changed.removeValue(forKey: raw) != nil else { return }
    }
    defaults.set(changed, forKey: Self.defaultsKey)
  }
}

/// One panel's wrap choice: in the store, by its agent's key, once the agent's
/// conversation is known; in memory before (a new agent's first moments, a file with no
/// agent), and a choice made then lasts until the key arrives.
@MainActor
@Observable
final class LineWrapChoice {
  let panel: LineWrapPanel
  private var local: Bool
  @ObservationIgnored let store: LineWrapStore

  init(_ panel: LineWrapPanel, store: LineWrapStore = .shared) {
    self.panel = panel
    self.store = store
    local = panel.wrapsByDefault
  }

  func wraps(key: AgentLayoutKey?) -> Bool {
    guard let key else { return local }
    return store.wraps(panel, for: key)
  }

  func set(_ wraps: Bool, key: AgentLayoutKey?) {
    if local != wraps { local = wraps }
    if let key { store.set(wraps, panel, for: key) }
  }
}
