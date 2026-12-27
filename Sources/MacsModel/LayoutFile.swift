import CryptoKit
import Foundation
import MacsSharedCore

// Per-item layouts (UX wave 4, macs-4 part 1; backlog 20261123222005; design 5, "The layout
// data model"): what each navigation item shows beside its conversation, and whether as
// columns or tabs, saved per macrospace in a JSON file of this Mac's state (D2).

/// A navigation item, by what outlives a relaunch.
package enum ItemKey: Codable, Hashable, Sendable {
  case macrospace
  case macromail
  case audit
  /// The Pacer row (macs-5).
  case pacer
  /// The Providers row (item 092509).
  case providers
  /// A microspace, by its id (`MicroSpace.ID`: its path, or `ssh://<host>/<path>`).
  case microspace(id: String)
  /// A folder or file agent: its microspace's id and its conversation's stamp.
  case agent(microspace: String, stamp: String)
  /// A new agent whose stamp isn't known yet, by its session's id: a placement's key for its
  /// first moments, re-keyed to `agent` when the stamp arrives (`Placements.rekey`). Never a
  /// layout's key.
  case newAgent(session: String)
  /// A shell: its agent's microspace and stamp, and its name (`1`, `2`, `!`).
  case shell(microspace: String, stamp: String, name: String)
  /// A file viewer, by its file (relative to the microspace).
  case viewer(microspace: String, path: String)
  /// A new agent saved before its stamp was known (macs-33): its microspace and the folder
  /// it was started in, relative to the microspace's root (`""` for the root). Restored as
  /// a placeholder whose Start starts an agent there; launch starts none. Never a layout's
  /// key, and not one-place: two may wait in one folder.
  case freshAgent(microspace: String, folder: String)
  // The rows below had no key before 050702 (053951): each owns an empty content area of its
  // own, so a selection never shows the last item's.
  /// The Location row.
  case location
  /// The MCP Servers row.
  case mcpServers
  /// The Resuming row.
  case resuming
  /// An orphaned file conversation (its file is gone), by its microspace's id and its
  /// conversation's directory name: stable across launches.
  case orphan(microspace: String, conversation: String)
  /// A folder in a microspace's tree, by the microspace's id and its path. A favourite folder
  /// that is one of the tree's takes this key.
  case folder(microspace: String, path: String)
  /// A reminder, by its agent's microspace and stamp, and its id (unique only within the
  /// agent).
  case reminder(microspace: String, stamp: String, id: String)
  /// A Services group.
  case servicesGroup(scope: ServicesScope)
  /// A declared process, by its microspace's location as the harness names it, and its name.
  case process(microspace: String, name: String)
  /// The row that says Macromail has not moved.
  case mailNotMoved
  /// A favourite, by its tree key.
  case favourite(key: String)
  /// The Favourites heading.
  case favouritesHeading
}

/// Which Services group (`ServicesGroupID.Scope`, by name).
package enum ServicesScope: String, Codable, Hashable, Sendable {
  /// At the top of every list root, beside the macrospace.
  case top
  /// Under the macrospace's row.
  case macrospace
}

/// What one item shows: Columns or Tabs, and the columns after its conversation.
package struct ItemLayout: Codable, Equatable, Sendable {
  package enum View: String, Codable, Sendable { case columns, tabs }

  /// Columns or Tabs (today's `PanelArrangement`).
  package var view: View
  /// Columns 3+, left to right; column 2 is implied (the item's conversation).
  package var columns: [LayoutColumn]
  /// Column 2's width in points; nil fills.
  package var conversationWidth: Double?
  /// In Tabs, which tab is in front: an index into `columns`; nil is the conversation.
  package var front: Int?
  /// The agent's Tool Calls tab shows (design 133730): true, else nil; never a column of
  /// the window's own, so an older FXMacroscope ignores it and shows no tab.
  package var toolCalls: Bool?
  /// The Tool Calls side's width in Columns, in points; nil is the default.
  package var toolCallsWidth: Double?
  /// In Tabs, Tool Calls is in front (over `front`): true, else nil.
  package var toolCallsFront: Bool?
  /// The item's one row of columns (153923): nil until the item has been saved by a build
  /// that keeps it; then it holds everything above (`resolvedRow`). An older build ignores
  /// it and keeps reading the fields above.
  package var row: ItemRow?
  /// The item's content area as a tree of splits (050702): nil until the item has been saved by
  /// a build that keeps it. An older build ignores it.
  package var tree: ContentTree?

  package init(
    view: View = .columns, columns: [LayoutColumn] = [], conversationWidth: Double? = nil,
    front: Int? = nil, toolCalls: Bool? = nil, toolCallsWidth: Double? = nil,
    toolCallsFront: Bool? = nil, row: ItemRow? = nil, tree: ContentTree? = nil
  ) {
    self.row = row
    self.tree = tree
    self.view = view
    self.columns = columns
    self.conversationWidth = conversationWidth
    self.front = front
    self.toolCalls = toolCalls
    self.toolCallsWidth = toolCallsWidth
    self.toolCallsFront = toolCallsFront
  }

  /// Every item's default, computed and never stored: Columns, nothing beside the
  /// conversation. (A file agent's file is its own column 3 already, outside the layout,
  /// until part 3 makes it a pinned column.)
  package static func defaultLayout(for item: ItemKey) -> ItemLayout { ItemLayout() }
}

/// One column 3+.
package struct LayoutColumn: Codable, Equatable, Sendable {
  package enum Content: Codable, Equatable, Hashable, Sendable {
    /// An agent's shell: the agent's microspace and stamp, and the shell's name.
    case shell(microspace: String, stamp: String, name: String)
    /// A viewer of a file (relative to the microspace).
    case viewer(microspace: String, path: String)
  }

  package var content: Content
  /// Its width in points; nil shares what is left.
  package var width: Double?
  /// No close button (a file agent's file, from part 3).
  package var pinned: Bool

  package init(_ content: Content, width: Double? = nil, pinned: Bool = false) {
    self.content = content
    self.width = width
    self.pinned = pinned
  }
}

/// An item shown in an agent window of its own, with the window's frame.
package struct AgentWindowRecord: Codable, Equatable, Sendable {
  package var item: ItemKey
  /// `NSStringFromRect`, as AppKit writes a frame.
  package var frame: String

  package init(item: ItemKey, frame: String) {
    self.item = item
    self.frame = frame
  }

  package init(item: ItemKey, rect: CGRect) {
    self.init(item: item, frame: NSStringFromRect(rect))
  }

  package var rect: CGRect { NSRectFromString(frame) }

  /// An old settings window's record: an agent's or a viewer's item.
  package init(_ window: MacroSpaceSettings.SavedWindow) {
    let item: ItemKey =
      switch window.kind {
      case .agent: .agent(microspace: window.microspace, stamp: window.item)
      case .viewer: .viewer(microspace: window.microspace, path: window.item)
      }
    self.init(item: item, rect: window.frame)
  }

  /// The record as a session window to restore: nil for an item no window shows yet (a
  /// shell, a microspace).
  package var savedWindow: MacroSpaceSettings.SavedWindow? {
    switch item {
    case .agent(let microspace, let stamp):
      .init(kind: .agent, microspace: microspace, item: stamp, frame: rect)
    case .viewer(let microspace, let path):
      .init(kind: .viewer, microspace: microspace, item: path, frame: rect)
    default: nil
    }
  }
}

/// One of the macrospace's windows as it was (macs-22; the windows design's "Saving and
/// restoring"): put back at launch, one window per record.
///
/// - **What it keeps:** the frame, the list's root, the open and closed folders, the
///   selection (the focused row, and the other rows selected with it), the agent filter,
///   hidden files, whether the Services groups show, the two columns' widths and hiding,
///   and the strip's columns (macs-26).
/// - **Not kept:** what is open inside a microspace (kept against the microspace,
///   `MacroSpaceSettings.inside`).
/// - **Read leniently:** a key missing from the file takes its default.
package struct WindowRecord: Codable, Equatable, Sendable {
  /// A row selected with the focused one: a tree row by its key, or a row the settings'
  /// selection names (an agent's, a file's viewer, a place).
  package struct Row: Codable, Equatable, Sendable {
    package var tree: String?
    package var selection: MacroSpaceSettings.Selection?

    package init(tree: String? = nil, selection: MacroSpaceSettings.Selection? = nil) {
      self.tree = tree
      self.selection = selection
    }
  }

  /// One column of the window's strip (macs-26): what it shows, and whether it is the
  /// strip's front tab (macs-33; nil when not, so older records read as they are). Its
  /// width may join it later, read leniently (columns are one width today).
  package struct Column: Codable, Equatable, Sendable {
    package var item: Placed
    /// True on the one column that was the strip's front tab (`MacroWindow.stripFront`).
    package var front: Bool?

    package init(item: Placed, front: Bool? = nil) {
      self.item = item
      self.front = front
    }
  }

  /// The window's id this run (`MacroWindow.id`); a restored window gets a new one.
  package var id: String
  /// `NSStringFromRect`, as AppKit writes a frame; nil until the window has one. In global
  /// screen coordinates: the fallback for a record with no display.
  package var frame: String?
  /// The display the window was on (macs-23): its UUID (`WindowManager.displayUUID`), its name
  /// for the log, and the frame relative to its visible frame's origin.
  package var display: String?
  package var displayName: String?
  package var relativeFrame: String?
  /// In full screen at the last save (macs-23): it enters full screen again once shown.
  package var fullScreen: Bool
  /// The list's root, a `MacroSpaceTree` key.
  package var listRoot: String
  /// The macrospace's collapsed and expanded rows, sorted (`SidebarState`).
  package var collapsed: [String]
  package var expanded: [String]
  /// The focused row: the one the detail shows.
  package var selection: MacroSpaceSettings.Selection?
  /// The other rows selected with it; nil with one row selected (and in records before
  /// several were kept).
  package var selectedRows: [Row]?
  /// The agent filter's saved form (`AgentFilter(saved:)`).
  package var agentFilter: String
  package var showsHiddenFiles: Bool
  /// View › Show or Hide Services (item 133730); a record from before it reads
  /// as on.
  package var showsServices: Bool
  /// View › Show Idle Agents (003050); a record from before it reads as off.
  package var showsIdleAgents: Bool
  /// Nil: the window never chose (`MacroWindow.favouritesHidden`).
  package var favouritesHidden: Bool?
  package var navigationHidden: Bool
  /// The navigation list's and Favourites' widths as last dragged; nil until they are.
  package var navigationWidth: Double?
  package var favouritesWidth: Double?
  /// The strip's columns, left to right (macs-26); empty in records before they were kept.
  package var columns: [Column]

  package init(
    id: String, frame: String? = nil, sidebar: MacroSpaceFolder.SidebarState = .init(),
    selection: MacroSpaceSettings.Selection? = nil, selectedRows: [Row]? = nil,
    favouritesHidden: Bool? = nil,
    navigationHidden: Bool = false, navigationWidth: Double? = nil, favouritesWidth: Double? = nil,
    display: String? = nil, displayName: String? = nil, relativeFrame: String? = nil,
    fullScreen: Bool = false, columns: [Column] = []
  ) {
    self.id = id
    self.frame = frame
    self.display = display
    self.displayName = displayName
    self.relativeFrame = relativeFrame
    self.fullScreen = fullScreen
    listRoot = sidebar.root
    collapsed = sidebar.collapsed.sorted()
    expanded = sidebar.expanded.sorted()
    agentFilter = sidebar.agentFilter.rawValue
    showsHiddenFiles = sidebar.showsHiddenFiles
    showsServices = sidebar.showsServices
    showsIdleAgents = sidebar.showsIdleAgents
    self.selection = selection
    self.selectedRows = selectedRows
    self.favouritesHidden = favouritesHidden
    self.navigationHidden = navigationHidden
    self.navigationWidth = navigationWidth
    self.favouritesWidth = favouritesWidth
    self.columns = columns
  }

  private enum CodingKeys: String, CodingKey {
    case id, frame, listRoot, collapsed, expanded, selection, selectedRows, agentFilter
    case showsHiddenFiles, showsServices, showsIdleAgents
    case favouritesHidden, navigationHidden, navigationWidth, favouritesWidth
    case display, displayName, relativeFrame, fullScreen
    case columns
  }

  package init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let defaults = MacroSpaceFolder.SidebarState()
    id = try container.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
    frame = try container.decodeIfPresent(String.self, forKey: .frame)
    display = try container.decodeIfPresent(String.self, forKey: .display)
    displayName = try container.decodeIfPresent(String.self, forKey: .displayName)
    relativeFrame = try container.decodeIfPresent(String.self, forKey: .relativeFrame)
    fullScreen = try container.decodeIfPresent(Bool.self, forKey: .fullScreen) ?? false
    listRoot = try container.decodeIfPresent(String.self, forKey: .listRoot) ?? defaults.root
    collapsed = try container.decodeIfPresent([String].self, forKey: .collapsed) ?? []
    expanded = try container.decodeIfPresent([String].self, forKey: .expanded) ?? []
    selection = try? container.decodeIfPresent(MacroSpaceSettings.Selection.self, forKey: .selection)
    selectedRows = try? container.decodeIfPresent([Row].self, forKey: .selectedRows)
    agentFilter =
      try container.decodeIfPresent(String.self, forKey: .agentFilter)
      ?? defaults.agentFilter.rawValue
    showsHiddenFiles = try container.decodeIfPresent(Bool.self, forKey: .showsHiddenFiles) ?? false
    showsServices = try container.decodeIfPresent(Bool.self, forKey: .showsServices) ?? true
    showsIdleAgents = try container.decodeIfPresent(Bool.self, forKey: .showsIdleAgents) ?? false
    favouritesHidden = try container.decodeIfPresent(Bool.self, forKey: .favouritesHidden)
    navigationHidden = try container.decodeIfPresent(Bool.self, forKey: .navigationHidden) ?? false
    navigationWidth = try container.decodeIfPresent(Double.self, forKey: .navigationWidth)
    favouritesWidth = try container.decodeIfPresent(Double.self, forKey: .favouritesWidth)
    // A column this version can't read (a later one's item) is left out, not the record.
    let read = try? container.decodeIfPresent([Lenient<Column>].self, forKey: .columns)
    columns = (read ?? []).compactMap(\.value)
  }

  /// The list's state, as the sidebar keeps it.
  package var sidebar: MacroSpaceFolder.SidebarState {
    MacroSpaceFolder.SidebarState(
      collapsed: Set(collapsed), expanded: Set(expanded), agentFilter: AgentFilter(saved: agentFilter),
      showsHiddenFiles: showsHiddenFiles, showsServices: showsServices,
      showsIdleAgents: showsIdleAgents, root: listRoot)
  }

  package var rect: CGRect? { frame.map(NSRectFromString) }
  package var relativeRect: CGRect? { relativeFrame.map(NSRectFromString) }

  /// A window showing nothing with its navigation hidden: not opened again (the design).
  package var isEmptyAndHidden: Bool { selection == nil && navigationHidden && columns.isEmpty }
}

/// Reads a value, or nil when it can't be read, so one bad element of an array doesn't
/// lose the rest.
private struct Lenient<Value: Decodable>: Decodable {
  let value: Value?

  init(from decoder: Decoder) throws {
    value = try? Value(from: decoder)
  }
}

/// One macrospace's layouts: only the items whose layout differs from their default (a
/// sparse store, so a changed default reaches every item never touched), each with when
/// it last changed, the items in agent windows, in window order, and the macrospace's
/// windows, front to back (macs-22: a key added at version 1, so an older build ignores it
/// and keeps the rest).
package struct LayoutFile: Codable, Equatable, Sendable {
  package struct Entry: Codable, Equatable, Sendable {
    package var item: ItemKey
    package var layout: ItemLayout
    package var changed: Date

    package init(item: ItemKey, layout: ItemLayout, changed: Date) {
      self.item = item
      self.layout = layout
      self.changed = changed
    }
  }

  /// The format this build reads and writes. It stays 1 with `windows` (macs-22, leadarch,
  /// 2 Dec): a file without the key is one from before, and an older build reading a
  /// newer file ignores it and keeps every item layout.
  package static let currentVersion = 1
  /// How many items' layouts a file keeps, the least recently changed going first.
  package static let defaultLimit = 500

  package var version: Int
  /// The macrospace's root, for a human reading the file.
  package var macrospace: String
  package var items: [Entry]
  package var agentWindows: [AgentWindowRecord]
  /// The macrospace's windows, front to back (macs-22).
  package var windows: [WindowRecord]
  /// Whether the file has the `windows` key: false for one written before macs-22, whose
  /// window is still in the old settings. Written only when true.
  package var hasWindowsKey = true

  package init(
    macrospace: String, items: [Entry] = [], agentWindows: [AgentWindowRecord] = [],
    windows: [WindowRecord] = []
  ) {
    version = Self.currentVersion
    self.macrospace = macrospace
    self.items = items
    self.agentWindows = agentWindows
    self.windows = windows
  }

  private enum CodingKeys: String, CodingKey {
    case version, macrospace, items, agentWindows, windows
  }

  /// A file from before macs-22 has no `windows`.
  package init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    version = try container.decode(Int.self, forKey: .version)
    macrospace = try container.decode(String.self, forKey: .macrospace)
    // An entry that can't be read (a key a newer build added) is dropped, so an older build
    // keeps the rest of the layouts (050702, D6: only the new keys' layouts are lost).
    items = try container.decode([Lenient<Entry>].self, forKey: .items).compactMap(\.value)
    agentWindows = try container.decodeIfPresent([AgentWindowRecord].self, forKey: .agentWindows) ?? []
    hasWindowsKey = container.contains(.windows)
    windows = try container.decodeIfPresent([WindowRecord].self, forKey: .windows) ?? []
  }

  package func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(version, forKey: .version)
    try container.encode(macrospace, forKey: .macrospace)
    try container.encode(items, forKey: .items)
    try container.encode(agentWindows, forKey: .agentWindows)
    if hasWindowsKey { try container.encode(windows, forKey: .windows) }
  }

  // MARK: Windows (macs-22)

  /// Puts the window's record in place of its last one; a new window's goes in front.
  package mutating func setWindow(_ record: WindowRecord) {
    if let index = windows.firstIndex(where: { $0.id == record.id }) {
      windows[index] = record
    } else {
      windows.insert(record, at: 0)
    }
  }

  package mutating func removeWindow(id: String) {
    windows.removeAll { $0.id == id }
  }

  /// The window came to the front (it became key).
  package mutating func bringWindowToFront(id: String) {
    guard let index = windows.firstIndex(where: { $0.id == id }), index > 0 else { return }
    windows.insert(windows.remove(at: index), at: 0)
  }

  /// The item's layout: its stored one, else its default.
  package func layout(for item: ItemKey) -> ItemLayout {
    items.first { $0.item == item }?.layout ?? ItemLayout.defaultLayout(for: item)
  }

  /// Sets the item's layout: a default one is not stored (its entry goes); the file keeps
  /// at most `limit` items.
  package mutating func set(
    _ layout: ItemLayout, for item: ItemKey, now: Date, limit: Int = LayoutFile.defaultLimit
  ) {
    // To the second, as the file writes it, so a file read back equals the one written.
    let now = Date(timeIntervalSinceReferenceDate: now.timeIntervalSinceReferenceDate.rounded(.down))
    let index = items.firstIndex { $0.item == item }
    if layout == ItemLayout.defaultLayout(for: item) {
      if let index { items.remove(at: index) }
      return
    }
    if let index {
      guard items[index].layout != layout else { return }
      items[index].layout = layout
      items[index].changed = now
    } else {
      items.append(Entry(item: item, layout: layout, changed: now))
    }
    trim(to: limit)
  }

  /// Keeps the `limit` most recently changed items.
  package mutating func trim(to limit: Int = LayoutFile.defaultLimit) {
    guard items.count > limit else { return }
    let kept = Set(items.indices.sorted { items[$0].changed > items[$1].changed }.prefix(limit))
    items = items.indices.filter(kept.contains).map { items[$0] }
  }

  /// Drops the items `exists` says are gone (an archived or deleted agent), and the
  /// agent windows of those items.
  package mutating func prune(keeping exists: (ItemKey) -> Bool) {
    items.removeAll { !exists($0.item) }
    agentWindows.removeAll { !exists($0.item) }
  }

  // MARK: Coding

  /// Dates as ISO 8601 with this Mac's offset (`2026-11-26 14:02:35+08:00` style).
  package static func encoder() -> JSONEncoder {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let style = Date.ISO8601FormatStyle(timeZoneSeparator: .colon, timeZone: .current)
    encoder.dateEncodingStrategy = .custom { date, encoder in
      var container = encoder.singleValueContainer()
      try container.encode(date.formatted(style))
    }
    return encoder
  }

  package static func decoder() -> JSONDecoder {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    return decoder
  }
}

/// Where a macrospace's layouts live, and reading and writing them: one file per
/// macrospace in `$XDG_STATE_HOME/fx-macroscope/layouts/` (else `~/.local/state/…`),
/// never in the macrospace's `.macrospace/`.
package struct LayoutFileStore: Sendable {
  /// What reading the file found.
  package enum Loaded: Equatable, Sendable {
    /// There is no file yet: a first run, the migration's turn.
    case missing
    case file(LayoutFile)
    /// The file couldn't be read, or is of a newer format: moved aside to `….bad`, never
    /// overwritten unread; every item takes its default.
    case setAside
  }

  package let url: URL

  /// The folder the file's reads and writes start from (061732): links in the path to it
  /// are resolved once; below it, `NoFollow` refuses every link. `fx-macroscope/` under the
  /// state directory, by default the folder above the file's own.
  package let root: URL

  package init(url: URL, root: URL? = nil) {
    self.url = url
    self.root = root ?? url.deletingLastPathComponent().deletingLastPathComponent()
  }

  /// The store of the macrospace with this settings key and name, in `directory`.
  package init(directory: URL, name: String, settingsKey: String) {
    self.init(url: directory.appending(path: Self.fileName(name: name, settingsKey: settingsKey)))
  }

  /// `layouts/` under fx-macroscope's state directory, where hosts.json is.
  package static func defaultDirectory(
    environment: [String: String] = ProcessInfo.processInfo.environment
  ) -> URL {
    let base =
      environment["XDG_STATE_HOME"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
      ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: ".local/state")
    return base.appending(path: "fx-macroscope/layouts")
  }

  /// `<name>-<first 8 hex of SHA-256 of the settings key>.json`: readable, and unique for
  /// two macrospaces of one name.
  package static func fileName(name: String, settingsKey: String) -> String {
    let digest = SHA256.hash(data: Data(settingsKey.utf8))
    let hash = digest.prefix(4).map { String(format: "%02x", $0) }.joined()
    let safe = name.map { "/:\\".contains($0) || $0.isNewline ? "-" : $0 }
    let stem = String(safe).trimmingCharacters(in: .whitespaces)
    return "\(stem.isEmpty || stem.hasPrefix(".") ? "macrospace" : stem)-\(hash).json"
  }

  package var setAsideURL: URL { url.appendingPathExtension("bad") }

  /// Reads the file without following a link: a link at the file is set aside (the link
  /// itself moved to `….bad`, its target untouched); a link on the way to it, or no
  /// folder yet, reads as missing.
  package func load() -> Loaded {
    guard
      let directory = try? NoFollow.openDirectory(url.deletingLastPathComponent(), root: root)
    else { return .missing }
    let name = url.lastPathComponent
    do {
      guard let data = try NoFollow.readFile(named: name, in: directory) else { return .missing }
      if let file = try? LayoutFile.decoder().decode(LayoutFile.self, from: data),
        file.version <= LayoutFile.currentVersion
      {
        return .file(file)
      }
    } catch {
      // A link, a folder or a pipe at the name: set aside below, like a bad file.
    }
    try? NoFollow.removeFile(named: setAsideURL.lastPathComponent, in: directory)
    try? NoFollow.rename(name, to: setAsideURL.lastPathComponent, in: directory)
    return .setAside
  }

  /// Writes the file atomically, making its directory if need be; a link on the way, or
  /// at the file, is refused (`LinkRefused`).
  package func save(_ file: LayoutFile) throws {
    let directory = try NoFollow.openDirectory(
      url.deletingLastPathComponent(), root: root, create: true)
    try NoFollow.replaceFile(
      named: url.lastPathComponent, in: directory, contents: LayoutFile.encoder().encode(file))
  }
}

/// The first run's migration (design 5, "Migration"): the old settings carried into a
/// macrospace's new file.
package enum LayoutMigration {
  /// The old `panels.tabsAgents` key: `<microspace>\n<stamp>` to when it was set.
  package static let tabsAgentsKey = "panels.tabsAgents"

  /// A new file for the macrospace at `root`: every agent of it in `tabsAgents` gets Tabs,
  /// and every window of `windows` (an agent's or a viewer's) becomes an agent window
  /// record. Returns the file and the `tabsAgents` entries it took (to remove from the old
  /// key); every window is taken, so the old windows key empties.
  package static func migrate(
    root: String, tabsAgents: [String: Double],
    windows: [MacroSpaceSettings.SavedWindow], belongs: (String) -> Bool
  ) -> (file: LayoutFile, took: Set<String>) {
    var file = LayoutFile(macrospace: root)
    var took: Set<String> = []
    for (raw, seconds) in tabsAgents.sorted(by: { $0.key < $1.key }) {
      let parts = raw.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
      guard parts.count == 2, belongs(String(parts[0])) else { continue }
      let item = ItemKey.agent(microspace: String(parts[0]), stamp: String(parts[1]))
      file.set(
        ItemLayout(view: .tabs), for: item, now: Date(timeIntervalSince1970: seconds),
        limit: .max)
      took.insert(raw)
    }
    file.trim()
    carry(windows, into: &file)
    return (file, took)
  }

  /// Adds each of `windows` not recorded yet to the file's agent windows, after those it
  /// has (macs-4 part 3: a file written by part 1 or 2 left the viewers' windows in the
  /// settings).
  package static func carry(_ windows: [MacroSpaceSettings.SavedWindow], into file: inout LayoutFile) {
    for window in windows {
      let record = AgentWindowRecord(window)
      guard !file.agentWindows.contains(where: { $0.item == record.item }) else { continue }
      file.agentWindows.append(record)
    }
  }

  /// The agent windows as windows of their own (macs-31; the windows design's
  /// "Migration"), since sub windows retire:
  ///
  /// - **Each one:** a window after those the file has (behind them), at its frame, with
  ///   its navigation and favourites hidden, its side panel showing its item (the record's
  ///   selection)
  /// - **Dropped:** an item no agent window showed (a shell, a microspace)
  /// - **The sub window wins:** the other records let go of an agent it showed (`release`),
  ///   so restoring them first can't take it and leave its window blank
  /// - **The agent windows empty.**
  ///
  /// Returns whether the file changed.
  @discardableResult
  package static func retireAgentWindows(in file: inout LayoutFile) -> Bool {
    guard !file.agentWindows.isEmpty else { return false }
    // A file always has a record (`attachLayouts`); were it to have none, a plain one goes
    // first, so that no migrated window becomes the main one.
    if file.windows.isEmpty { file.windows.append(WindowRecord(id: UUID().uuidString)) }
    var moved: [WindowRecord] = []
    for record in file.agentWindows {
      let selection: MacroSpaceSettings.Selection
      switch record.item {
      case .agent(let microspace, let stamp):
        selection = .init(microspace: microspace, conversation: stamp)
      case .viewer(let microspace, let path):
        selection = .init(microspace: microspace, place: .file, file: path)
      default: continue
      }
      for index in file.windows.indices { file.windows[index].release(record.item) }
      moved.append(
        WindowRecord(
          id: UUID().uuidString, frame: record.frame, selection: selection,
          favouritesHidden: true, navigationHidden: true))
    }
    file.windows += moved
    file.agentWindows = []
    return true
  }

  /// Whether a microspace id lies in the macrospace at `root` (a path, or an
  /// `ssh://<host>/<path>`).
  package static func lies(_ microspace: String, under root: String) -> Bool {
    guard !root.isEmpty else { return false }
    let base = root.hasSuffix("/") ? String(root.dropLast()) : root
    return microspace == base || microspace.hasPrefix(base + "/")
  }
}

extension WindowRecord {
  /// Lets go of `item`, which a sub window showed (macs-31's migration), when it has one
  /// place (an agent); a viewer's file may show in any number of windows, so it stays:
  /// - a selection naming it falls back to its microspace
  /// - a row selected with it is dropped
  /// - a column of it is dropped
  fileprivate mutating func release(_ item: ItemKey) {
    guard Placed.item(item).hasOnePlace else { return }
    if let selection, Self.selection(selection, names: item) {
      self.selection = .init(microspace: selection.microspace)
    }
    selectedRows?.removeAll { row in
      row.selection.map { Self.selection($0, names: item) } ?? false
    }
    columns.removeAll { $0.item == .item(item) }
  }

  private static func selection(_ selection: MacroSpaceSettings.Selection, names item: ItemKey) -> Bool {
    switch item {
    case .agent(let microspace, let stamp):
      selection.microspace == microspace
        && selection.conversation.map { Conversation.stamp(of: $0) } == stamp
    case .viewer(let microspace, let path):
      selection.microspace == microspace && selection.place == .file && selection.file == path
    default: false
    }
  }
}
