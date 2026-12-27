import Foundation
import MacsSharedCore

/// How this Mac shows its macrospaces (restructuring 9): which were open at quit, and
/// each one's selection, column widths, Favourites' hiding, sidebar state, saved share port
/// and shared flag, keyed by the macrospace's `settingsKey` (`local:` and its path); and
/// what is open inside each microspace, keyed by its folder's path (macs-7).
/// MACS's own settings (UserDefaults), never the macrospace's `.macrospace/`, which MACS
/// doesn't write (config v2: the sidebar's state is app state, not config). The window
/// frame is AppKit's, autosaved under `frameName(for:)`. The anonymous macrospace
/// (`AnonymousMacroSpace`) keeps everything here too: its folders, and its sidebar's state
/// and sharing under keys of its own. The place source (the Location item) is the Mac's,
/// kept here beside them.
package struct MacroSpaceSettings {
  /// What a window had selected: the microspace by path, and the conversation in it
  /// (nil: a shell, or a fresh session, which aren't saved); or a place of the window's
  /// own (macs-7, tour finding 81): Macromail, Audit, Resuming, the Pacer, Providers,
  /// MCP Servers, Location, or a file's viewer, by its path in the microspace. Saved before macs-7, it
  /// has no place; a place this build doesn't know (`harnessWorkers`, gone with its place
  /// on 1 Dec, item 111725) reads as no selection.
  package struct Selection: Codable, Equatable, Sendable {
    /// A place that isn't an agent's row.
    package enum Place: String, Codable, Sendable {
      case macromail, audit, resuming, pacer, providers, mcpServers, location, defaultProvider, file
    }

    package init(
      microspace: String? = nil, conversation: String? = nil, place: Place? = nil,
      file: String? = nil, shell: String? = nil
    ) {
      self.microspace = microspace
      self.conversation = conversation
      self.place = place
      self.file = file
      self.shell = shell
    }

    /// The microspace's path; nil for a place of the window's own.
    package var microspace: String?
    package var conversation: String?
    package var place: Place?
    /// A file's path, relative to the microspace (`place` is `.file`).
    package var file: String?
    /// The name of the selected agent's shell, when a shell of its row was selected (042429).
    package var shell: String?
  }

  /// What is open and closed inside a microspace (macs-7, tour finding 81): its rows'
  /// keys, relative to the microspace's folder, kept against the microspace rather than
  /// the macrospace, so they go with it into any macrospace.
  package struct InsideState: Equatable {
    package init(collapsed: Set<String> = [], expanded: Set<String> = []) {
      self.collapsed = collapsed
      self.expanded = expanded
    }

    package var collapsed: Set<String>
    package var expanded: Set<String>
  }

  /// A window of its own a macrospace's window had open (M1, backlog `20261122225540`):
  /// an agent's, by its conversation's stamp, or a viewer's, by its file; with its frame.
  package struct SavedWindow: Codable, Equatable {
    package enum Kind: String, Codable { case agent, viewer }

    package init(kind: Kind, microspace: String, item: String, frame: CGRect) {
      self.kind = kind
      self.microspace = microspace
      self.item = item
      self.frame = frame
    }

    package var kind: Kind
    /// The microspace's id (`MicroSpace.ID`).
    package var microspace: String
    /// An agent's conversation stamp; a viewer's path, relative to the microspace.
    package var item: String
    package var frame: CGRect
  }

  private let defaults: UserDefaults

  package init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
  }

  package static let openKey = "macrospaces.open"
  package static let selectionPrefix = "macrospaces.selection."
  package static let sidebarWidthPrefix = "macrospaces.sidebar-width."
  package static let favouritesWidthPrefix = "macrospaces.favourites-width."
  package static let favouritesHiddenPrefix = "macrospaces.favourites-hidden."
  package static let insideCollapsedPrefix = "microspaces.collapsed."
  package static let insideExpandedPrefix = "microspaces.expanded."
  package static let windowsPrefix = "macrospaces.windows."
  /// The old cumulative bar's level, read once to migrate it (`filters(sidebarTab:)`).
  package static let sidebarTabPrefix = "macrospaces.sidebar-tab."
  package static let agentFilterPrefix = "macrospaces.agent-filter."
  package static let hiddenFilesPrefix = "macrospaces.hidden-files."
  package static let servicesPrefix = "macrospaces.services."
  package static let idleAgentsPrefix = "macrospaces.idle-agents."
  package static let collapsedPrefix = "macrospaces.collapsed."
  package static let expandedPrefix = "macrospaces.expanded."
  package static let listRootPrefix = "macrospaces.list-root."
  package static let sharePortPrefix = "macrospaces.share-port."
  package static let sharedPrefix = "macrospaces.shared."
  package static let anonymousFoldersKey = "macrospaces.anonymous.folders"
  package static let anonymousCollapsedKey = "macrospaces.anonymous.collapsed"
  package static let anonymousExpandedKey = "macrospaces.anonymous.expanded"
  package static let anonymousSidebarTabKey = "macrospaces.anonymous.sidebar-tab"
  package static let anonymousAgentFilterKey = "macrospaces.anonymous.agent-filter"
  package static let anonymousHiddenFilesKey = "macrospaces.anonymous.hidden-files"
  package static let anonymousServicesKey = "macrospaces.anonymous.services"
  package static let anonymousIdleAgentsKey = "macrospaces.anonymous.idle-agents"
  package static let anonymousListRootKey = "macrospaces.anonymous.list-root"
  package static let anonymousSharePortKey = "macrospaces.anonymous.share-port"
  package static let anonymousSharedKey = "macrospaces.anonymous.shared"
  package static let placeSourceKey = "location.place-source"
  package static let placeDeclinedKey = "location.declined"

  /// The macrospace folders open at the last quit (or now), in window order, as paths;
  /// the anonymous macrospace as `AnonymousMacroSpace.openRootsEntry`.
  package var openRoots: [String] {
    get { defaults.stringArray(forKey: Self.openKey) ?? [] }
    nonmutating set { defaults.set(newValue, forKey: Self.openKey) }
  }

  /// The old per-agent Tabs setting (`panels.tabsAgents`: `<microspace>\n<stamp>` to when it
  /// was set), read only by the migration into the layout files (macs-4 part 1); set empty,
  /// it is removed.
  package var tabsAgents: [String: Double] {
    get {
      defaults.dictionary(forKey: LayoutMigration.tabsAgentsKey)?.compactMapValues { $0 as? Double }
        ?? [:]
    }
    nonmutating set {
      if newValue.isEmpty {
        defaults.removeObject(forKey: LayoutMigration.tabsAgentsKey)
      } else {
        defaults.set(newValue, forKey: LayoutMigration.tabsAgentsKey)
      }
    }
  }

  package func selection(for key: String) -> Selection? {
    guard let data = defaults.data(forKey: Self.selectionPrefix + key) else { return nil }
    return try? JSONDecoder().decode(Selection.self, from: data)
  }

  package func setSelection(_ selection: Selection?, for key: String) {
    let name = Self.selectionPrefix + key
    guard let selection, let data = try? JSONEncoder().encode(selection) else {
      defaults.removeObject(forKey: name)
      return
    }
    defaults.set(data, forKey: name)
  }

  /// The sidebar's width as last dragged (v1.95.1, the human), or nil until it has been.
  package func sidebarWidth(for key: String) -> CGFloat? {
    let width = defaults.double(forKey: Self.sidebarWidthPrefix + key)
    return width > 0 ? CGFloat(width) : nil
  }

  package func setSidebarWidth(_ width: CGFloat, for key: String) {
    defaults.set(Double(width), forKey: Self.sidebarWidthPrefix + key)
  }

  /// Favourites' width (column 0) as last dragged (macs-7), or nil until it has been.
  package func favouritesWidth(for key: String) -> CGFloat? {
    let width = defaults.double(forKey: Self.favouritesWidthPrefix + key)
    return width > 0 ? CGFloat(width) : nil
  }

  package func setFavouritesWidth(_ width: CGFloat, for key: String) {
    defaults.set(Double(width), forKey: Self.favouritesWidthPrefix + key)
  }

  /// Whether Favourites was hidden (View › Hide Favourites, or dragged shut) (macs-7).
  package func favouritesHidden(for key: String) -> Bool {
    defaults.bool(forKey: Self.favouritesHiddenPrefix + key)
  }

  package func setFavouritesHidden(_ hidden: Bool, for key: String) {
    defaults.set(hidden, forKey: Self.favouritesHiddenPrefix + key)
  }

  /// What is open and closed inside the microspace at `path` (its folder's absolute
  /// path), or nil until something's been saved for it.
  package func inside(of path: String) -> InsideState? {
    guard let collapsed = defaults.stringArray(forKey: Self.insideCollapsedPrefix + path)
    else { return nil }
    return InsideState(
      collapsed: Set(collapsed),
      expanded: Set(defaults.stringArray(forKey: Self.insideExpandedPrefix + path) ?? []))
  }

  package func setInside(_ state: InsideState, of path: String) {
    defaults.set(state.collapsed.sorted(), forKey: Self.insideCollapsedPrefix + path)
    defaults.set(state.expanded.sorted(), forKey: Self.insideExpandedPrefix + path)
  }

  /// The windows of their own the macrospace's window had open, for the next launch.
  package func windows(for key: String) -> [SavedWindow] {
    guard let data = defaults.data(forKey: Self.windowsPrefix + key) else { return [] }
    return (try? JSONDecoder().decode([SavedWindow].self, from: data)) ?? []
  }

  package func setWindows(_ windows: [SavedWindow], for key: String) {
    let name = Self.windowsPrefix + key
    guard !windows.isEmpty, let data = try? JSONEncoder().encode(windows) else {
      defaults.removeObject(forKey: name)
      return
    }
    defaults.set(data, forKey: name)
  }

  /// The window frame's autosave name for a macrospace.
  package static func frameName(for key: String) -> String { "FXMacroscope \(key)" }

  /// Where AppKit keeps the frame autosaved under `frameName(for:)`.
  package static func frameKey(for key: String) -> String { "NSWindow Frame " + frameName(for: key) }

  /// A frame as AppKit autosaves it (`x y width height` and the screen's four): its rect.
  package static func rect(fromFrameDescriptor descriptor: String) -> CGRect? {
    let numbers = descriptor.split(separator: " ").compactMap { Double($0) }
    guard numbers.count >= 4, numbers[2] > 0, numbers[3] > 0 else { return nil }
    return CGRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3])
  }

  // MARK: The one window's old keys (macs-22)

  /// The macrospace's window as these settings kept it before the layout file kept its
  /// windows (macs-22): its frame, sidebar state, selection, and the columns' widths and
  /// hiding; the anonymous macrospace's from its own keys. The migration's first window.
  package func legacyWindow(for key: String, id: String) -> WindowRecord {
    let sidebar =
      key == AnonymousMacroSpace.settingsKey ? anonymousSidebar : (sidebar(for: key) ?? .init())
    let frame = defaults.string(forKey: Self.frameKey(for: key))
      .flatMap(Self.rect(fromFrameDescriptor:))
    let hidden =
      defaults.object(forKey: Self.favouritesHiddenPrefix + key) == nil
      ? nil : favouritesHidden(for: key)
    return WindowRecord(
      id: id, frame: frame.map(NSStringFromRect), sidebar: sidebar, selection: selection(for: key),
      favouritesHidden: hidden, navigationWidth: sidebarWidth(for: key).map(Double.init),
      favouritesWidth: favouritesWidth(for: key).map(Double.init))
  }

  /// Deletes the keys `legacyWindow(for:id:)` reads, once the layout file has them.
  package func removeLegacyWindow(for key: String) {
    var names =
      [Self.selectionPrefix, Self.sidebarWidthPrefix, Self.favouritesWidthPrefix, Self.favouritesHiddenPrefix]
      .map { $0 + key } + [Self.frameKey(for: key)]
    if key == AnonymousMacroSpace.settingsKey {
      names += [
        Self.anonymousCollapsedKey, Self.anonymousExpandedKey, Self.anonymousSidebarTabKey,
        Self.anonymousAgentFilterKey, Self.anonymousHiddenFilesKey, Self.anonymousServicesKey,
        Self.anonymousIdleAgentsKey, Self.anonymousListRootKey,
      ]
    } else {
      names += [
        Self.collapsedPrefix, Self.expandedPrefix, Self.sidebarTabPrefix, Self.agentFilterPrefix,
        Self.hiddenFilesPrefix, Self.servicesPrefix, Self.idleAgentsPrefix, Self.listRootPrefix,
      ].map { $0 + key }
    }
    for name in names { defaults.removeObject(forKey: name) }
  }

  // MARK: A macrospace's sidebar state and sharing (config v2)

  /// The macrospace's sidebar state, or nil until one's been saved (everything open
  /// by default, All, no hidden files). A state saved before macs-8 has the old bar's level
  /// instead of the two filters: it is migrated (`filters(sidebarTab:)`), and the next save
  /// drops it.
  package func sidebar(for key: String) -> MacroSpaceFolder.SidebarState? {
    guard
      let filters = filters(
        agentFilter: Self.agentFilterPrefix + key, hiddenFiles: Self.hiddenFilesPrefix + key,
        sidebarTab: Self.sidebarTabPrefix + key)
    else { return nil }
    return MacroSpaceFolder.SidebarState(
      collapsed: Set(defaults.stringArray(forKey: Self.collapsedPrefix + key) ?? []),
      expanded: Set(defaults.stringArray(forKey: Self.expandedPrefix + key) ?? []),
      agentFilter: filters.agentFilter, showsHiddenFiles: filters.showsHiddenFiles,
      showsServices: showsServices(forKey: Self.servicesPrefix + key),
      showsIdleAgents: defaults.bool(forKey: Self.idleAgentsPrefix + key),
      root: defaults.string(forKey: Self.listRootPrefix + key) ?? MacroSpaceTree.rootKey)
  }

  /// Show Services as saved under `name`: on when nothing is (item 133730).
  private func showsServices(forKey name: String) -> Bool {
    defaults.object(forKey: name) as? Bool ?? true
  }

  package func setSidebar(_ state: MacroSpaceFolder.SidebarState, for key: String) {
    defaults.set(state.collapsed.sorted(), forKey: Self.collapsedPrefix + key)
    defaults.set(state.expanded.sorted(), forKey: Self.expandedPrefix + key)
    defaults.set(state.agentFilter.rawValue, forKey: Self.agentFilterPrefix + key)
    defaults.set(state.showsHiddenFiles, forKey: Self.hiddenFilesPrefix + key)
    defaults.set(state.showsServices, forKey: Self.servicesPrefix + key)
    defaults.set(state.showsIdleAgents, forKey: Self.idleAgentsPrefix + key)
    defaults.removeObject(forKey: Self.sidebarTabPrefix + key)
    defaults.set(state.root, forKey: Self.listRootPrefix + key)
  }

  /// The two filters saved under `agentFilter` and `hiddenFiles`; else the old bar's level
  /// under `sidebarTab`, migrated; nil when neither is saved.
  private func filters(
    agentFilter: String, hiddenFiles: String, sidebarTab: String
  ) -> (agentFilter: AgentFilter, showsHiddenFiles: Bool)? {
    if let saved = defaults.string(forKey: agentFilter) {
      return (AgentFilter(saved: saved), defaults.bool(forKey: hiddenFiles))
    }
    guard let tab = defaults.string(forKey: sidebarTab) else { return nil }
    return Self.filters(sidebarTab: tab)
  }

  /// The filters an old `sidebar-tab` level stands for (the design's migration): Selected
  /// and Active keep their level; Inactive (`agents`) and Files are All Files; Hidden (`all`)
  /// is All Files with hidden files shown. Anything else is the default.
  package static func filters(
    sidebarTab value: String
  ) -> (agentFilter: AgentFilter, showsHiddenFiles: Bool) {
    switch value {
    case "selected": (.selected, false)
    case "active": (.active, false)
    case "all": (.allFiles, true)
    default: (.allFiles, false)
    }
  }

  /// The port saved from the macrospace's last share, so a phone's pairing lasts; nil
  /// until then. The macrospace config's `[macroscope] share-port`, when set, wins.
  package func sharePort(for key: String) -> Int? {
    let port = defaults.integer(forKey: Self.sharePortPrefix + key)
    return (1...65535).contains(port) ? port : nil
  }

  package func setSharePort(_ port: Int, for key: String) {
    defaults.set(port, forKey: Self.sharePortPrefix + key)
  }

  /// Whether the macrospace's window is shared: set by a share, cleared only by Stop
  /// Sharing, so it shares again whenever its harness starts.
  package func shared(for key: String) -> Bool {
    defaults.bool(forKey: Self.sharedPrefix + key)
  }

  package func setShared(_ shared: Bool, for key: String) {
    defaults.set(shared, forKey: Self.sharedPrefix + key)
  }

  // MARK: The anonymous macrospace

  /// Its folders, in the order they were added.
  package var anonymous: AnonymousMacroSpace {
    get {
      AnonymousMacroSpace(
        folders: (defaults.stringArray(forKey: Self.anonymousFoldersKey) ?? []).map {
          URL(fileURLWithPath: $0, isDirectory: true)
        })
    }
    nonmutating set {
      defaults.set(newValue.folders.map(\.path), forKey: Self.anonymousFoldersKey)
    }
  }

  /// The port its harness shares on, saved from the first share so a phone's pairing
  /// lasts (a macrospace's is `sharePort(for:)`); nil until then.
  package var anonymousSharePort: Int? {
    get {
      let port = defaults.integer(forKey: Self.anonymousSharePortKey)
      return (1...65535).contains(port) ? port : nil
    }
    nonmutating set { defaults.set(newValue, forKey: Self.anonymousSharePortKey) }
  }

  /// Whether it's shared, so it shares again whenever its harness starts; cleared only by
  /// Stop Sharing.
  package var anonymousShared: Bool {
    get { defaults.bool(forKey: Self.anonymousSharedKey) }
    nonmutating set { defaults.set(newValue, forKey: Self.anonymousSharedKey) }
  }

  /// Its sidebar's state: everything expanded and shown until something's saved.
  package var anonymousSidebar: MacroSpaceFolder.SidebarState {
    get {
      let filters = filters(
        agentFilter: Self.anonymousAgentFilterKey, hiddenFiles: Self.anonymousHiddenFilesKey,
        sidebarTab: Self.anonymousSidebarTabKey)
      return MacroSpaceFolder.SidebarState(
        collapsed: Set(defaults.stringArray(forKey: Self.anonymousCollapsedKey) ?? []),
        expanded: Set(defaults.stringArray(forKey: Self.anonymousExpandedKey) ?? []),
        agentFilter: filters?.agentFilter ?? .standard,
        showsHiddenFiles: filters?.showsHiddenFiles ?? false,
        showsServices: showsServices(forKey: Self.anonymousServicesKey),
        showsIdleAgents: defaults.bool(forKey: Self.anonymousIdleAgentsKey),
        root: defaults.string(forKey: Self.anonymousListRootKey) ?? MacroSpaceTree.rootKey)
    }
    nonmutating set {
      defaults.set(newValue.collapsed.sorted(), forKey: Self.anonymousCollapsedKey)
      defaults.set(newValue.expanded.sorted(), forKey: Self.anonymousExpandedKey)
      defaults.set(newValue.agentFilter.rawValue, forKey: Self.anonymousAgentFilterKey)
      defaults.set(newValue.showsHiddenFiles, forKey: Self.anonymousHiddenFilesKey)
      defaults.set(newValue.showsServices, forKey: Self.anonymousServicesKey)
      defaults.set(newValue.showsIdleAgents, forKey: Self.anonymousIdleAgentsKey)
      defaults.removeObject(forKey: Self.anonymousSidebarTabKey)
      defaults.set(newValue.root, forKey: Self.anonymousListRootKey)
    }
  }

  // MARK: Location (the agent-location design)

  /// The device whose place is the Mac's agents' (the Location item's source), the Mac's
  /// alone, for every macrospace: each window's harness is told it in `share`. Nil until
  /// he says Use It.
  package var placeSource: PlaceDevice? {
    get {
      defaults.data(forKey: Self.placeSourceKey).flatMap {
        try? JSONDecoder().decode(PlaceDevice.self, from: $0)
      }
    }
    nonmutating set {
      if let newValue, let data = try? JSONEncoder().encode(newValue) {
        defaults.set(data, forKey: Self.placeSourceKey)
      } else {
        defaults.removeObject(forKey: Self.placeSourceKey)
      }
    }
  }

  /// The devices he answered Not This Device for (or stopped using), so they aren't asked
  /// about again.
  package var placeDeclined: [PlaceDevice] {
    get {
      defaults.data(forKey: Self.placeDeclinedKey).flatMap {
        try? JSONDecoder().decode([PlaceDevice].self, from: $0)
      } ?? []
    }
    nonmutating set {
      defaults.set(try? JSONEncoder().encode(newValue), forKey: Self.placeDeclinedKey)
    }
  }
}
