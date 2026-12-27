import Foundation
import MacroHarness
import MacsModel
import MacsSharedCore

/// The All Files tab from maha's levels (macs-12; fx-agents-arch's
/// `2026-12-04-tree-on-expand-design.md`, and fx-macroharness's `docs/protocol.md`, "Levels"):
///
/// - **What opens:** each row shown open under All Files, in any window, is a level the app
///   asks for (`nav-open`); a row closed, or the tab left, closes it (`nav-close`).
/// - **What it holds:** a level is the row's folders, directories, files and agents, at most
///   100, with the rest counted (the "and N more" row) and a refusal kept (`denied`).
/// - **Hidden files:** maha sends hidden rows while any All Files window shows them
///   (`nav-hidden`); a window not showing them leaves them out (`SidebarNav.listedKeys`).
/// - **Open by default:** only the outline's rows (`navOutline`), never a level's, so opening
///   one row never opens a row below it.
/// - **No levels** (a harness that doesn't offer them, the tests by default): All Files shows
///   the outline alone (macs-13 dropped the merge with the disk); the tests open levels from
///   their scratch disk (`DiskNavLevels`).
@MainActor
protocol NavLevelChannel: AnyObject {
  /// The harness opens levels (`canOpenLevels`).
  var offersNavLevels: Bool { get }
  /// Asks for exactly these levels open, with hidden rows or not; true when it closed one,
  /// whose rows the copy of the tree must drop.
  @discardableResult
  func syncLevels(open: Set<String>, showsHidden: Bool) -> Bool
}

extension WindowHarness: NavLevelChannel {}

extension AppModel {
  /// Where the levels are asked for: the tests' stand-in, else the window's harness.
  var navLevelChannel: (any NavLevelChannel)? {
    navLevelChannelOverride ?? windowHarness
  }

  /// The active window draws All Files from levels.
  var usesNavLevels: Bool {
    macroWindow.agentFilter == .allFiles && (navLevelChannel?.offersNavLevels ?? false)
  }

  /// The tree without its levels: maha's outline, which says what is open by default.
  var navOutline: NavTreeStore {
    var tree = currentNavTree
    if !tree.levels.isEmpty { tree.forgetLevels(Array(tree.levels.keys)) }
    return tree
  }

  /// The keys of a tree's folder, microspace and directory rows, and the root's: the keys a
  /// level can be opened for.
  static func navOpenableKeys(_ tree: NavTreeStore) -> Set<String> {
    var keys: Set<String> = [MacroSpaceTree.rootKey]
    for node in tree.joined().flatMap(\.descendants) {
      switch node.kind {
      case .folder, .microspace, .directory: keys.insert(node.key)
      case .agent, .file, .shell, .reminder, .terminal: break
      }
    }
    return keys
  }

  /// The levels `window` shows open: none unless it shows All Files. The level holding each
  /// row down to the root that only a level holds (its parent's, so the root stays in the
  /// tree: item 184425, a plain folder as the root looped), then its root and every row
  /// shown open under it. A root the tree doesn't hold yet shows its nearest row that it
  /// does, whose level is asked for so the next step down arrives. The rows saved open
  /// that no level holds yet are asked for with the row above them, so a launch asks once.
  func wantedNavLevels(
    in window: MacroWindow, tree: NavTreeStore, openByDefault: Set<String>,
    outlineKeys: Set<String>
  ) -> Set<String> {
    guard window.agentFilter == .allFiles else { return [] }
    func isExpanded(_ key: String) -> Bool {
      openByDefault.contains(key)
        ? !window.collapsedFolders.contains(key) : window.expandedFolders.contains(key)
    }
    let known = Self.navOpenableKeys(tree)
    var wanted = Set<String>()
    var chain = [window.listRoot]
    while let last = chain.last, last != MacroSpaceTree.rootKey {
      chain.append(Self.parentKey(of: last))
    }
    var shown = MacroSpaceTree.rootKey
    for key in chain.reversed() {
      guard known.contains(key) else { break }
      shown = key
      if key != MacroSpaceTree.rootKey, !outlineKeys.contains(key) {
        wanted.insert(Self.parentKey(of: key))
      }
    }
    if shown != window.listRoot { wanted.insert(shown) }
    func walk(_ key: String) {
      guard isExpanded(key) else { return }
      wanted.insert(key)
      for child in tree.children(of: key) {
        switch child.kind {
        case .folder, .microspace, .directory: walk(child.key)
        case .agent, .file, .shell, .reminder, .terminal: break
        }
      }
    }
    walk(shown)
    let saved = window.expandedFolders.filter { key in
      !known.contains(key) && Self.isKey(key, atOrUnder: shown) && !Self.isOwnRowKey(key)
    }
    for key in saved.sorted(by: { $0.count < $1.count })
    where wanted.contains(Self.parentKey(of: key)) {
      wanted.insert(key)
    }
    return wanted
  }

  /// The "and N more" row's name (sentence style: it reports).
  static func moreRowName(_ count: Int) -> String { "and \(count) more" }

  /// A row a click or an arrow key may select: every one but "and N more".
  nonisolated static func isSelectableRow(_ kind: SidebarItem.Kind) -> Bool {
    if case .more = kind { return false }
    return true
  }

  /// The rows a proposed selection may select (`isSelectableRow`, by each row's kind; nil for
  /// a row with none). A proposal of only unselectable rows (a click on "and N more", or Down
  /// onto it) keeps the selection as it is, rather than clearing it.
  static func allowedSelection(
    _ proposed: IndexSet, current: IndexSet, kind: (Int) -> SidebarItem.Kind?
  ) -> IndexSet {
    let allowed = proposed.filteredIndexSet { row in kind(row).map(isSelectableRow) ?? true }
    return allowed.isEmpty && !proposed.isEmpty ? current : allowed
  }

  /// The "and N more" row's help.
  static let moreRowHelp = "The harness lists the first 100 items in a folder."

  /// A key of a row that is no folder: a shell's, an agent's, a Services group's, Notes'.
  static func isOwnRowKey(_ key: String) -> Bool {
    key.hasPrefix("shells:") || key.hasPrefix("agent:") || ServicesGroupID.keys.contains(key)
      || key == scratchNotesRowID
  }

  /// Asks the harness for the levels every window shows open, and for hidden rows while an
  /// All Files window shows them; a level closed leaves the copy of the tree.
  func syncNavLevels() {
    guard let channel = navLevelChannel, channel.offersNavLevels else { return }
    let tree = currentNavTree
    let openByDefault = sidebarOpenByDefault
    let outlineKeys = Self.navOpenableKeys(navOutline)
    var open = Set<String>()
    var showsHidden = false
    for window in macroWindows {
      open.formUnion(
        wantedNavLevels(
          in: window, tree: tree, openByDefault: openByDefault, outlineKeys: outlineKeys))
      if window.agentFilter == .allFiles, window.showsHiddenFiles { showsHidden = true }
    }
    if channel.syncLevels(open: open, showsHidden: showsHidden) { navTreeChanged() }
  }

  /// `syncNavLevels` after a change of the harness's tree, at most once per
  /// `sidebarRebuildGap` (144653): a burst of the tree's changes asks once, at the gap's
  /// end, with the tree as it then is. With no gap (the tests'), at once.
  func scheduleNavLevelsSync() {
    guard sidebarRebuildGap > .zero else { return syncNavLevels() }
    guard !navLevelsSyncPending else { return }
    navLevelsSyncPending = true
    Task { @MainActor [weak self, gap = sidebarRebuildGap] in
      try? await Task.sleep(for: gap)
      guard let self else { return }
      navLevelsSyncPending = false
      syncNavLevels()
    }
  }
}
