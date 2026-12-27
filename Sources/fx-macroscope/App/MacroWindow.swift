import Foundation
import MacsModel
import MacsSharedCore
import Observation

/// One window's part of a macrospace (macs-17, the windows and columns design): what its
/// navigation list shows and where it has been, what its detail column shows (macs-18), its
/// selected session and its panels. `AppModel` keeps the shared part (the store, the
/// harness, sessions, mail) and a `MacroWindow` for each of the macrospace's windows
/// (macs-19). The logic stays in `AppModel`'s extensions, which reach the active window as
/// `macroWindow`: the selection is set only through `AppModel`'s select… functions, which
/// keep its parts consistent.
@MainActor
@Observable
final class MacroWindow {
  /// What the detail column shows in place of the selected session's pane, if anything.
  enum Shown: Equatable {
    case session, macromail, audit, resuming, pacer, providers, mcpServers, location, defaultProvider
    case viewer(ViewerSession.ID)
  }

  /// The window's id in the macrospace's `Placements` (macs-20): its places are recorded
  /// under it, and dropped when the window closes.
  let id = UUID()

  /// The window's selected session (macs-19): the store sets it, and moves it on when its
  /// session goes (`MicroSpaceStore.select(_:in:)`).
  let selection = SessionSelection()
  var selectedSessionID: Session.ID? { selection.id }

  /// The list's root (macs-3, the Finder look; `AppModel+ListRoot.swift`): the folder or
  /// microspace column 1 lists, as a `MacroSpaceTree` key, kept beside `collapsedFolders`.
  var listRoot = MacroSpaceTree.rootKey
  /// The sidebar tree's collapsed rows among those open by default (`MacroSpaceTree`
  /// paths), kept in the macrospace's `config.local.toml` (`AppModel+Sidebar.swift`).
  var collapsedFolders: Set<String> = []
  /// The rows opened among those closed by default (the Files and All tabs' folders),
  /// kept beside `collapsedFolders`.
  var expandedFolders: Set<String> = []
  /// The list's agent filter (Selected, Active or All; macs-8), per window (macs-21): it
  /// filters agents only, files show under every level.
  var agentFilter = AgentFilter.standard
  /// Whether the list shows hidden files (dot files and git-ignored ones, dimmed; macs-8),
  /// per window (macs-21); View › Visible Items › Show or Hide Hidden Files (⌘⇧.).
  var showsHiddenFiles = false
  /// Whether the list shows both Services groups and their services (item 133730), per
  /// window; View › Show or Hide Services.
  var showsServices = true
  /// Whether Active lists idle agents too (003050), per window; View › Show Idle Agents (⇧⌘I).
  var showsIdleAgents = false
  /// Whether View › Hide Favourites hides the window's Favourites column (macs-21): nil until
  /// the window has its own, when the macrospace's last choice applies (`SidebarWidthKeeper`).
  var favouritesHidden: Bool?
  /// Whether View › Hide Navigation ⌃⌘S hides the window's navigation list (macs-21).
  var navigationHidden = false
  /// The window's frame (`NSStringFromRect`), kept by the window manager as it moves and
  /// resizes, for its record in the layout file (macs-22); nil headless.
  var frame: String?
  /// The display the window is on, its name and the frame relative to its visible
  /// frame (macs-23, `WindowPlacement.relative`); kept with `frame`, nil headless.
  var display: String?
  var displayName: String?
  var relativeFrame: String?
  /// Whether the window is in full screen (macs-23); its frame stays the one it had before.
  var fullScreen = false
  /// The navigation list's and Favourites' widths as last dragged, for the record
  /// (`SidebarWidthKeeper`, macs-22); nil until they are.
  var navigationWidth: Double?
  var favouritesWidth: Double?
  /// A filter the bar chose, waiting for its fill to land before the tree changes
  /// (`AppModel.chooseAgentFilter`, 021800).
  @ObservationIgnored var agentFilterChange: Task<Void, Never>?
  /// The filter `agentFilterChange` will set; nil when none waits (tests: a click on the
  /// bar's control, whose choice can't land while a synchronous test runs).
  @ObservationIgnored var agentFilterWaiting: AgentFilter?
  /// Several sidebar rows selected together (⌘-click, ⇧-click; `AppModel+MultiSelect.swift`);
  /// nil while one row, or none, is. Ignored once the primary selection has moved on.
  var multiSelection: MultiSelection?
  /// The window's back and forward lists (`AppModel+Places.swift`), recorded from what the
  /// detail column shows, each with the list's root then.
  @ObservationIgnored var places = NavHistory<Stop>()
  /// Whether Back and Forward can go: the toolbar's chevrons follow it.
  var placeNav = PlaceNav()
  /// A back or forward is showing a place: what it shows is not a new visit.
  @ObservationIgnored var isRestoringPlace = false
  /// A saved place that can't be shown yet (macs-7): the Audit trail, until the harness
  /// serves the log; a file, until it offers viewers (item 133304). Dropped once anything
  /// else is shown, or a row is clicked. Observed: the detail column shows a waiting file
  /// as "Opening".
  var pendingPlace: Place?
  /// A saved shell of the restored agent that the harness hasn't listed yet (042429); put
  /// back when it is listed (`settlePendingShell`), dropped by a click on any row. One that never lists
  /// stays here, and is saved, until a click.
  @ObservationIgnored var pendingShell: ShellPlace?
  /// The saved record this window restores from once every microspace it names an agent
  /// of has been listed by the harness (macs-3, 142505). Held as it was, never trimmed;
  /// nothing is saved over it while it waits. A click on a row drops it.
  @ObservationIgnored var heldRecord: WindowRecord?

  // MARK: What the detail column shows (macs-18)

  /// The Mailer row is selected: the detail column shows its pane instead of the
  /// selected session's (which stays selected underneath, for when a row is clicked).
  private(set) var isMacromailSelected = false
  /// The Auditor row is selected (`AppModel+Audit.swift`): the detail column shows the
  /// trail, and its session follows the log (a preset or a filter) only while it does;
  /// otherwise it is a light watch, for the badge. A change calls `onAuditSelectionChanged`.
  private(set) var isAuditSelected = false {
    didSet { if oldValue != isAuditSelected { onAuditSelectionChanged?() } }
  }
  /// `AppModel.auditSelectionChanged`, in this window, wired by `AppModel.wire`.
  @ObservationIgnored var onAuditSelectionChanged: (() -> Void)?
  /// Called with the viewer the window showed, once it shows something else (103321): the
  /// model closes that file if nothing pins it.
  @ObservationIgnored var onLeaveViewer: ((ViewerSession.ID) -> Void)?
  /// Set while the window gives a viewer up to another view of it (`putBack`): leaving it
  /// then doesn't close the file (103321).
  @ObservationIgnored var handsViewerOver = false
  /// The Resumer row is selected (`AppModel+Resuming.swift`): the detail column shows the
  /// harness's resume queue after a relaunch, with Pause, Resume now and Skip.
  private(set) var isResumingSelected = false
  /// The Pacer row is selected (`AppModel+Pacer.swift`): the detail column shows the pacer's
  /// pane, the selected session staying selected underneath, as for the Mailer.
  private(set) var isPacerSelected = false
  /// The Providers row is selected (`AppModel+Providers.swift`): the detail column shows the
  /// Providers pane, the selected session staying selected underneath, as for the Pacer.
  private(set) var isProvidersSelected = false
  /// The MCP Servers row is selected (`AppModel+McpServers.swift`): the detail column shows
  /// the OAuth servers the agents asked for, the selected session staying selected underneath.
  private(set) var isMcpServersSelected = false
  /// The Locator row is selected (`AppModel+Location.swift`, tour finding 14): the detail
  /// column shows the Locator pane, the selected session staying selected underneath.
  private(set) var isLocationSelected = false
  /// The Default Provider row is selected (`AppModel+DefaultProvider.swift`, item 150511): the
  /// detail column shows the macrospace's default provider pane, the selected session staying
  /// selected underneath.
  private(set) var isDefaultProviderSelected = false
  /// The Services group whose row is selected (`AppModel+ServicesGroups.swift`), as the
  /// macrospace row can be; nil while none is.
  var selectedServicesGroup: ServicesGroupID.Scope?
  /// The viewer whose row is selected: the detail column shows it instead of the
  /// selected session's pane (which stays selected underneath, as under Macromail).
  private(set) var selectedViewerID: ViewerSession.ID?
  /// The selected viewer's file is shown from its agent's row, not the file's (084222):
  /// set after `show(.viewer)`, which clears it.
  var selectsFileAgent = false
  /// The orphaned file conversation whose row is selected (v1.104.0): the detail column
  /// shows its transcript, readable, not startable.
  var selectedOrphan: FileOrphan?
  /// The folder or microspace row selected in the list (a click, ↑/↓, or ← moving up to
  /// it; v1.30.25), keyed as `MacroSpaceTree`'s rows are; nil when a session or Macromail
  /// is. The detail column keeps showing what it showed.
  var selectedTreeKey: String? {
    didSet { if let key = newItemKey, selectedTreeKey != key { newItemKey = nil } }
  }
  /// The tree key of the file or folder New Text File or New Folder made last
  /// (`AppModel+SidebarFileOps`): its row shows while selected, whatever the level hides
  /// (the tour's finding 17); cleared once the selection leaves it.
  var newItemKey: String?
  /// The entry whose detail the Auditor's view shows.
  var selectedAuditSeq: Int?
  /// The window's panels (macs-9): its two side slots and the shell the main column shows,
  /// as its agents' tab bars see them (`AppModel+SideViewer.swift`).
  let panels = WindowPanels()
  /// The files whose attached agent shows beside them (103321): a file shows only its
  /// viewer unless it is in here. A click never changes it.
  var agentShownFiles: Set<FilePlace> = []
  /// The column whose view takes the keyboard focus once it is drawn (a ⇧⌘-clicked link,
  /// 045514), by what it shows in the selected row: the row column showing it (an item's,
  /// a viewer's) reads it, and its marker clears it (`ItemRowView`, 153923). A ⌘-click
  /// clears it, so the focus stays where it was.
  var columnToFocus: RowColumn.Content?
  /// The strip's spilled column in front (macs-26), by its `Showing` id: nil, or one no
  /// longer a tab, shows the host's own. Since the strip folded into the rows (153923) it
  /// is the selected item's: loaded from its row's `front` on the swap, and kept there
  /// (`AppModel.writeStripToRow`).
  var stripFront: UUID?
  /// Each strip column's own width, by its `Showing` id, once the human has dragged one of the
  /// strip's dividers (item 043519); a column with none takes its share of
  /// the row's room (`ItemRowLayout.sized`). The selected item's, as `stripFront`: its row's column widths.
  var stripWidths: [UUID: CGFloat] = [:]
  /// The item whose `.item` columns the window's strip holds (`AppModel.loadStrip`); nil
  /// while none does, or while they are swapped, so nothing is written back then.
  @ObservationIgnored var stripItem: ItemKey?
  /// The row's `.item` columns the strip left out when it loaded, another window showing
  /// them (`isHostedElsewhere`): the row keeps them when the strip is written back, even
  /// once that other window has let go (085219).
  @ObservationIgnored var stripLeftOut: Set<Placed> = []
  /// What Close Column closes (macs-8, `AppModel+CloseColumn.swift`): the column last
  /// clicked in, opened or brought forward; nil while the selected row's own column (the
  /// side panel) or the navigation was clicked last.
  var activeColumn: ActiveColumn?
  /// The selected item's panels at the last `syncFocus` (`AppModel.leaveColumnTabOnItemSwitch`).
  @ObservationIgnored var shownPanels: AgentPanels?
  /// The editor in front of the selected row when last looked (153923): one that leaves the
  /// front, by a row tab, an item switch or the agent-shown switch, saves at once
  /// (`AppModel.leaveRowFrontEditor`, macs-11).
  @ObservationIgnored var rowFrontEditor: Placed?

  init() {
    panels.onActivate = { [weak self] in self?.activeColumn = .sideSlot }
  }

  /// A column opened or brought forward (macs-8): it becomes the active one, its column of
  /// the row in front (153923).
  func bringColumnForward(_ id: UUID?) {
    guard let id else { return }
    activeColumn = .strip(id)
    panels.onBringColumnForward?(id)
  }

  /// Whether the detail column shows the selected session's pane: no viewer, screen or
  /// trail over it (044225: an agent's `file-view` shows only where its transcript does).
  var showsSession: Bool {
    selectedViewerID == nil && !isMacromailSelected && !isAuditSelected && !isResumingSelected
      && !isPacerSelected && !isProvidersSelected && !isMcpServersSelected && !isLocationSelected
      && !isDefaultProviderSelected
  }

  /// Shows `shown` in the detail column, and no other pane or viewer; the Audit trail's
  /// flag goes last, so its change hook sees the others settled.
  func show(_ shown: Shown) {
    isMacromailSelected = shown == .macromail
    isResumingSelected = shown == .resuming
    isPacerSelected = shown == .pacer
    isProvidersSelected = shown == .providers
    isMcpServersSelected = shown == .mcpServers
    isLocationSelected = shown == .location
    isDefaultProviderSelected = shown == .defaultProvider
    let before = selectedViewerID
    if case .viewer(let id) = shown { selectedViewerID = id } else { selectedViewerID = nil }
    selectsFileAgent = false
    isAuditSelected = shown == .audit
    if let before, before != selectedViewerID { onLeaveViewer?(before) }
  }

  /// Drops the viewer, back to what was under it, leaving the panes' flags as they are.
  func dropViewer() {
    let before = selectedViewerID
    selectedViewerID = nil
    selectsFileAgent = false
    if let before { onLeaveViewer?(before) }
  }

  /// A new window on the same macrospace (File › New Window): it starts at the root, with
  /// this window's expanded and collapsed folders, agent filter, hidden files, Show
  /// Services, whether Favourites is hidden and the columns' widths, which then go their
  /// own way. Its navigation list shows.
  func opening() -> MacroWindow {
    let window = MacroWindow()
    window.collapsedFolders = collapsedFolders
    window.expandedFolders = expandedFolders
    window.agentFilter = agentFilter
    window.showsHiddenFiles = showsHiddenFiles
    window.showsServices = showsServices
    window.showsIdleAgents = showsIdleAgents
    window.favouritesHidden = favouritesHidden
    window.navigationWidth = navigationWidth
    window.favouritesWidth = favouritesWidth
    window.panels.layouts = panels.layouts
    return window
  }
}
