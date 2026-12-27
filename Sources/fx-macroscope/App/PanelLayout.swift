import FXLog
import Foundation
import Observation
import MacsModel

private let layoutsLog = FXLog.Logger(category: "layouts")

// An agent's panels side by side or as tabs (S9 part B, backlog 044850; design
// `docs/plans/2026-11-22-transcript-views-panels-design.md` in fx-agents-arch), and since
// UX wave 4 (macs-4 part 1) every item's layout: its arrangement and its side columns,
// remembered across relaunches in the macrospace's layout file (`LayoutBook`). Which tab is
// in front is the pane's (`PanelFront`), in memory only.

/// An agent's panels: side by side (today's look, the default) or as tabs in one bar.
enum PanelArrangement: String, Hashable, Sendable {
  case columns
  case tabs

  init(_ view: ItemLayout.View) {
    self = view == .tabs ? .tabs : .columns
  }

  /// As the layout file writes it.
  var view: ItemLayout.View { self == .tabs ? .tabs : .columns }
}

/// What an agent's arrangement is remembered by: its microspace and its conversation's
/// stamp, the two things that stay the same across relaunches and renames.
struct AgentLayoutKey: Hashable, Sendable {
  /// The microspace's id (`MicroSpace.ID`): its path on this Mac, or `ssh://<host>/<path>`
  /// for a remote one, so the same path on two Macs gives two keys.
  let microspace: String
  /// The conversation's stamp, `2026-11-22-125422+0800`.
  let stamp: String

  init(microspace: String, stamp: String) {
    self.microspace = microspace
    self.stamp = stamp
  }

  /// The key of a conversation named `conversation` (a directory name, or its stamp alone)
  /// in `microspace`; nil while there is no conversation, or only a short id, which is
  /// not unique (a new agent's first moments, a MICA that sends no stamp).
  init?(microspace: String, conversation: String?) {
    guard let conversation, let stamp = Self.stamp(ofDirectory: conversation) else { return nil }
    self.init(microspace: microspace, stamp: stamp)
  }

  /// What the old `panels.tabsAgents` setting kept it as (the migration reads it).
  var rawValue: String { microspace + "\n" + stamp }

  /// The agent as a navigation item of the layout file.
  var item: ItemKey { .agent(microspace: microspace, stamp: stamp) }

  /// The stamp a conversation's directory name starts with, as fx-microharness writes it
  /// (`YYYY-MM-DD-hhmmss+hhmm`, then `-slug` once renamed): the whole name when it has no
  /// slug. Nil for a name that doesn't start with one (a short id such as `125422`).
  static func stamp(ofDirectory name: String) -> String? {
    let stamp = Conversation.stamp(of: name)
    guard stamp.count == Conversation.stampLength, isStamp(stamp) else { return nil }
    let rest = name.dropFirst(Conversation.stampLength)
    guard rest.isEmpty || rest.first == "-" else { return nil }
    return stamp
  }

  /// `YYYY-MM-DD-hhmmss` then `+hhmm` or `-hhmm`.
  private static func isStamp(_ text: String) -> Bool {
    let characters = Array(text)
    for (index, character) in characters.enumerated() {
      switch index {
      case 4, 7, 10: if character != "-" { return false }
      case 17: if character != "+" && character != "-" { return false }
      default: if !character.isASCII || !character.isNumber { return false }
      }
    }
    return true
  }
}

/// A window's layouts (macs-4 part 1): its macrospace's `LayoutFile`, in memory, written
/// back a second after the last change and when the window closes or the app quits. Until
/// a store is attached (`attach`), and always in the tests, it is in memory only: nothing
/// is written anywhere.
@MainActor
@Observable
final class LayoutBook {
  private(set) var file: LayoutFile
  /// Where the file lives; nil while in memory only.
  @ObservationIgnored private(set) var store: LayoutFileStore?
  @ObservationIgnored private let now: () -> Date
  @ObservationIgnored private let delay: Duration
  @ObservationIgnored private var saveTask: Task<Void, Never>?
  /// Changed since the last write.
  @ObservationIgnored private(set) var isDirty = false

  init(
    macrospace: String = "", now: @escaping () -> Date = Date.init, delay: Duration = .seconds(1)
  ) {
    file = LayoutFile(macrospace: macrospace)
    self.now = now
    self.delay = delay
  }

  /// Reads the macrospace's file from `store` and writes there from now on. Returns what
  /// was found: `.missing` is the first run, the migration's turn (`WindowManager`).
  @discardableResult
  func attach(_ store: LayoutFileStore, macrospace: String) -> LayoutFileStore.Loaded {
    self.store = store
    let loaded = store.load()
    if case .file(let read) = loaded {
      file = read
      foldStrips(of: read, in: store)
    } else {
      file = LayoutFile(macrospace: macrospace)
    }
    file.macrospace = macrospace
    isDirty = false
    return loaded
  }

  /// Replaces the whole file (the migration's), and writes it now; throws when it can't
  /// be written, so the old settings it came from stay.
  func adopt(_ migrated: LayoutFile) throws {
    file = migrated
    isDirty = true
    try write()
  }

  /// 153923's migration of the strip: the windows' strip columns move into the rows of the
  /// items they had selected. The file as it was is kept beside it first
  /// (`….before-153923`); when that can't be written, nothing moves. `attach` calls it on
  /// the file it read (the human, 8 Dec: the strip goes).
  func foldStrips(of read: LayoutFile, in store: LayoutFileStore) {
    let (folded, moved) = read.foldingStrips(now: now(), itemOf: Self.item(ofSaved:))
    guard moved > 0 else { return }
    do {
      try store.backUp(read, before: "153923")
      try store.save(folded)
      file = folded
    } catch {
      return
    }
  }

  /// The item a window's saved selection names, for the migration: a place with a layout,
  /// a file's viewer, or an agent by its conversation's stamp; nil for none (Location,
  /// Resuming, MCP Servers, a shell, a conversation with no stamp).
  static func item(ofSaved selection: MacroSpaceSettings.Selection) -> ItemKey? {
    switch selection.place {
    case .macromail?: return .macromail
    case .audit?: return .audit
    case .pacer?: return .pacer
    case .providers?: return .providers
    case .resuming?, .mcpServers?, .location?, .defaultProvider?: return nil
    case .file?:
      guard let path = selection.microspace, let file = selection.file else { return nil }
      return .viewer(microspace: MicroSpace(url: URL(fileURLWithPath: path)).id, path: file)
    case nil:
      guard let path = selection.microspace else { return nil }
      let microspace = MicroSpace(url: URL(fileURLWithPath: path)).id
      return AgentLayoutKey(microspace: microspace, conversation: selection.conversation)?.item
    }
  }

  // MARK: Items

  func layout(for item: ItemKey) -> ItemLayout { file.layout(for: item) }

  /// The default tree of each kind of item (050702), read from the defaults file beside the
  /// layouts; empty (today's look) until `loadDefaults`, and always in the tests.
  private(set) var defaultTrees = DefaultTrees()

  /// Reads the defaults file in `directory`. A missing or bad file leaves today's look; a bad
  /// one is set aside and says why in the log.
  func loadDefaults(in directory: URL) {
    switch DefaultTrees.load(directory: directory) {
    case .file(let read): defaultTrees = read
    case .missing: layoutsLog.debug("no \(DefaultTrees.fileName) in \(directory.path): built-in defaults")
    case .setAside(let reason):
      layoutsLog.warning(
        "\(DefaultTrees.fileName) set aside as .bad (\(reason)); built-in defaults")
    }
  }

  /// Sets the defaults without a file (the tests').
  func useDefaults(_ trees: DefaultTrees) { defaultTrees = trees }

  /// The agent's arrangement: Columns for no key.
  func arrangement(for key: AgentLayoutKey?) -> PanelArrangement {
    guard let key else { return .columns }
    return PanelArrangement(layout(for: key.item).view)
  }

  /// Remembers the agent's arrangement; nothing for no key (the pane keeps a choice made
  /// before its key arrived, and sets it here once it has one).
  func set(_ arrangement: PanelArrangement, for key: AgentLayoutKey?) {
    guard let key else { return }
    var layout = layout(for: key.item)
    layout.view = arrangement.view
    set(layout, for: key.item)
  }

  /// The agent's Tool Calls tab shows (design 133730): hidden for no key.
  func toolCalls(for key: AgentLayoutKey?) -> Bool {
    guard let key else { return false }
    return layout(for: key.item).toolCalls == true
  }

  /// Shows or hides the agent's Tool Calls tab; hiding it also forgets it was in front.
  func setToolCalls(_ shown: Bool, for key: AgentLayoutKey?) {
    guard let key else { return }
    var layout = layout(for: key.item)
    layout.toolCalls = shown ? true : nil
    if !shown { layout.toolCallsFront = nil }
    set(layout, for: key.item)
  }

  /// In Tabs, the agent's Tool Calls tab is in front.
  func toolCallsFront(for key: AgentLayoutKey?) -> Bool {
    guard let key else { return false }
    return layout(for: key.item).toolCallsFront == true
  }

  func setToolCallsFront(_ front: Bool, for key: AgentLayoutKey?) {
    guard let key else { return }
    var layout = layout(for: key.item)
    layout.toolCallsFront = front ? true : nil
    set(layout, for: key.item)
  }

  /// The Tool Calls side's width in Columns; nil is the default.
  func toolCallsWidth(for key: AgentLayoutKey?) -> Double? {
    guard let key else { return nil }
    return layout(for: key.item).toolCallsWidth
  }

  func setToolCallsWidth(_ width: Double?, for key: AgentLayoutKey?) {
    guard let key else { return }
    var layout = layout(for: key.item)
    layout.toolCallsWidth = width
    set(layout, for: key.item)
  }

  /// Remembers the item's side columns, keeping its arrangement.
  func setColumns(_ columns: [LayoutColumn], for item: ItemKey) {
    var layout = layout(for: item)
    layout.columns = columns
    if let front = layout.front, !columns.indices.contains(front) { layout.front = nil }
    set(layout, for: item)
  }

  /// The item's one row of columns (153923): the saved one, else the older fields folded.
  func row(for item: ItemKey) -> ItemRow {
    let layout = layout(for: item)
    if let row = layout.row { return row.normalized }
    let folded = layout.resolvedRow
    return folded == .conversationOnly ? defaultRow(for: item) : folded
  }

  /// The row of an item with none of its own (050702): the conversation, and Tool Calls when
  /// its kind's default tree names them and it has an agent. The sparse file compares with
  /// this row, so a Tool Calls column closed by hand is stored as a row without it and stays
  /// closed.
  func defaultRow(for item: ItemKey) -> ItemRow {
    guard let tree = defaultTrees.resolvedTree(for: item),
      DefaultTrees.showable(for: item, hasAgent: DefaultTrees.hasAgent(item))
        .contains(.toolCalls),
      tree.contents.contains(.toolCalls)
    else { return .conversationOnly }
    return ItemRow(columns: [RowColumn(.conversation), RowColumn(.toolCalls)])
  }

  /// Keeps the item's row, and its older fields in step with it. A row equal to the item's
  /// default row is kept as none; any other, even the conversation alone, is kept.
  func setRow(_ row: ItemRow, for item: ItemKey) {
    let row = row.normalized
    let isDefault = row == defaultRow(for: item)
    var layout = layout(for: item).unfolding(isDefault ? .conversationOnly : row)
    if isDefault { layout.row = nil }
    set(layout, for: item)
  }

  /// Every row holding `old` gets `new` in its place (`ItemRow.replacing`): a new agent's
  /// stamp, a fresh agent started. The items whose rows changed.
  @discardableResult
  func replaceInRows(_ old: RowColumn.Content, with new: RowColumn.Content) -> [ItemKey] {
    var changed: [ItemKey] = []
    for item in file.items.map(\.item) {
      let row = row(for: item)
      guard row.index(of: old) != nil else { continue }
      setRow(row.replacing(old, with: new), for: item)
      changed.append(item)
    }
    return changed
  }

  /// Keeps the item's layout, its row and older fields in step (`ItemLayout.syncing`).
  ///
  /// An item with nothing stored shows its default row. A write to its older fields (a
  /// viewer put in a slot) starts from that row, so the default's Tool Calls stay; a result
  /// equal to the default row is stored as nothing.
  func set(_ layout: ItemLayout, for item: ItemKey) {
    var layout = layout
    var previous = file.layout(for: item)
    let base = defaultRow(for: item)
    let seeded =
      layout.row == nil && previous.row == nil && base != .conversationOnly
      && previous.resolvedRow == .conversationOnly
    if seeded {
      layout.row = base
      previous.row = base
      if layout.toolCalls == nil { layout.toolCalls = true }
    }
    var synced = layout.syncing(previous: previous)
    if seeded, synced.row == base {
      synced = synced.unfolding(.conversationOnly)
      synced.row = nil
    }
    var next = file
    next.set(synced, for: item, now: now())
    guard next != file else { return }
    file = next
    changed()
  }

  // MARK: Agent windows

  var agentWindows: [AgentWindowRecord] {
    get { file.agentWindows }
    set {
      guard newValue != file.agentWindows else { return }
      file.agentWindows = newValue
      changed()
    }
  }

  /// The agent windows become windows of their own (macs-31,
  /// `LayoutMigration.retireAgentWindows`).
  func retireAgentWindows() {
    var next = file
    guard LayoutMigration.retireAgentWindows(in: &next) else { return }
    file = next
    changed()
  }

  // MARK: The macrospace's windows (macs-22)

  /// Front to back.
  var windows: [WindowRecord] {
    get { file.windows }
    set {
      guard newValue != file.windows else { return }
      file.windows = newValue
      changed()
    }
  }

  func setWindow(_ record: WindowRecord) {
    var next = file
    next.setWindow(record)
    windows = next.windows
  }

  func removeWindow(id: String) {
    var next = file
    next.removeWindow(id: id)
    windows = next.windows
  }

  func bringWindowToFront(id: String) {
    var next = file
    next.bringWindowToFront(id: id)
    windows = next.windows
  }

  // MARK: Writing

  /// A change: written `delay` after the last one.
  private func changed() {
    isDirty = true
    guard store != nil else { return }
    saveTask?.cancel()
    saveTask = Task { [weak self, delay] in
      try? await Task.sleep(for: delay)
      guard !Task.isCancelled else { return }
      self?.saveNow()
    }
  }

  /// Writes what changed now (the window closing, the app quitting).
  func saveNow() {
    saveTask?.cancel()
    saveTask = nil
    guard isDirty, store != nil else { return }
    try? write()
  }

  private func write() throws {
    guard let store else { return }
    try store.save(file)
    isDirty = false
  }
}
