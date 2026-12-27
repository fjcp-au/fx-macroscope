import AppKit
import FXLog
import Foundation
import MacroHarness
import MacsSharedCore
import MamaProtocol
import MicroProtocol
import Observation
import os
import MacsModel
import MacsTerminal

/// Connects the pure `MicroSpaceStore` to live terminal panes: creates and starts a pane per
/// session, routes pane events into the store, and tears panes down on close. Also tells
/// The human when a session he isn't looking at starts waiting for him.
@MainActor
@Observable
final class AppModel {
  /// Attention tracking: every gate event, screen state and notify attempt, so a live
  /// diagnosis can follow one from MICA to the glass.
  nonisolated static let log = FXLog.Logger(category: "attention")
  nonisolated var log: FXLog.Logger { Self.log }

  let store: MicroSpaceStore
  /// Shown to the user, then cleared by the UI.
  var alert: AppAlert? { didSet { ownSheet(oldValue == nil && alert != nil) } }
  /// The items a Move to Bin is working on (`AppModel+SidebarFileOps`): the same one chosen
  /// again while it waits for an editor to stop does nothing.
  @ObservationIgnored var itemsBeingBinned: Set<String> = []
  /// The suffix of a file agent's package (`SidebarFileOps.packageSuffix`); the inside
  /// tests set `.agent-test`, which the sandbox lets them write.
  @ObservationIgnored var packageSuffix = SidebarFileOps.packageSuffix
  /// The least time between two rebuilds of a list of this model's windows, and between two
  /// asks for the open rows' levels (144653): what changes within it waits for the next.
  /// The app's is 100 ms (`WindowManager.sidebarRebuildGap`); none, the tests', follows at once.
  @ObservationIgnored var sidebarRebuildGap: Duration = .zero
  /// An ask for the open rows' levels is due once the gap is out (`scheduleNavLevelsSync`).
  @ObservationIgnored var navLevelsSyncPending = false
  /// The row whose name is being edited in place (macs-3, `AppModel+ListRename`): Return
  /// or Rename… on it; the list shows its field.
  var renamingRowID: AnyHashable?
  /// The favourite whose label is being edited in column 0 (104209): its entry.
  var renamingFavourite: String?
  /// The closed scratch notes' titles and creation dates, by file (macs-6,
  /// `AppModel+ScratchNotes`).
  @ObservationIgnored let scratchNoteCache = ScratchNoteCache()
  /// The window's macrospace folder (restructuring 9): its walk is the sidebar's
  /// microspaces. Nil for the empty window, which only offers to open one.
  private(set) var macrospace: MacroSpaceFolder?
  /// The window's colour (`[macroscope] color`), read when the macrospace opens: nil for
  /// none, an anonymous window, and the empty one.
  var windowColor: WindowColor? { macrospace?.config.color }
  /// The anonymous macrospace, when this is the "(no macrospace)" window: the
  /// microspaces opened from outside every macrospace (`AppModel+Anonymous.swift`). Nil
  /// for a folder's window and the empty one. Set only there.
  var anonymous: AnonymousMacroSpace?
  /// The window's mail mover over the macrospace's folder, and the sidebar row and pane
  /// that show it.
  let macromail: MacromailController
  /// The favourite folders, this Mac's, shared by every window (`FavouriteFolders`); a
  /// test gives a model its own.
  var favourites = FavouriteFolders.shared
  /// The Providers pane's buttons (`ProviderControls`): the app's menu owners, through the
  /// window manager; nil in tests, when the account rows and the default provider are greyed.
  @ObservationIgnored var providerControls: () -> ProviderControls? = { nil }
  /// The MCP servers that sign in with OAuth (`McpOAuthServers`, item 091120): the app's,
  /// through the window manager; nil in tests, when the MCP Servers row is off and empty.
  @ObservationIgnored var mcpServers: () -> McpOAuthServers? = { nil }
  /// Whether the window's harness serves the audit log (`WindowHarness.offersAudit`), as
  /// `offersViewers`: the Auditor row, and the light watch, only then.
  var offersAudit = false
  /// The audit log as the Auditor's view shows it: the chain, the entries, the anchor and its
  /// alarms, the seen mark (scopekit's `AuditSession`). Made again from the app's anchor
  /// each time its session opens (`AppModel+Audit.swift`).
  var audit = AuditSession()
  /// The app's one anchor, shared with every window; nil (tests): this window's in memory.
  var auditAnchorKeeper: AuditAnchorKeeper?
  /// The audit session's start has been answered, and the log is connected to it. Observed:
  /// the badge hides while it is false, as the count it holds may be stale.
  var auditConnected = false
  /// A watch the harness ended with a reason (it failed) is not started again by a registry
  /// change before this moment, so a failing session doesn't loop; opening the trail retries
  /// at once.
  @ObservationIgnored var auditRetryAfter: Date?
  /// The running audit handle's token: a callback of a handle closed since (a late `ended`)
  /// carries another, and is dropped, so it can't clear the watch that replaced it.
  @ObservationIgnored var auditToken: UUID?
  /// The clock the retry's back-off reads (tests set it).
  @ObservationIgnored var auditNow: () -> Date = Date.init
  /// True while the human's accept runs, so the anchor it gives replaces the app's.
  @ObservationIgnored var auditAccepting = false
  /// The filter last set by hand in the trail's bar, shown when no preset is chosen.
  @ObservationIgnored var auditFilter = AuditFilter()
  /// The preset the trail shows when it opens (nil: `auditFilter`, set by hand): Actions at
  /// first (`AuditPreset.defaultPreset`, macs-8), the routine entries left out.
  @ObservationIgnored var auditPreset: AuditPreset? = AuditPreset.defaultPreset
  /// The seen mark the trail opened with: the rows above it stay bold for this visit, as
  /// the mark moves on under them; nil while the trail is closed or no chain has come.
  var auditVisitMark: Int?
  /// The newest seq this session asked to mark seen, so each is asked once.
  @ObservationIgnored var auditMarkSent = 0
  /// The newest seq an alert banner was weighed for (macs-8): the chain's head when the watch
  /// first connected, so the alerts already in the log get none; raised by each alert heard.
  /// Kept across reconnects, so an alert is bannered once per window.
  @ObservationIgnored var auditAlertMark: Int?
  /// The alerts bannered across windows, so an alert in a log several windows watch gets
  /// one banner (backlog 20261128030708); `WindowManager` shares one with every window.
  @ObservationIgnored var alertBanners = AlertBanners()
  /// Whether the closed trail's watch has asked to follow the notable set this connection,
  /// so the alerts reach it (a bare watch hears no entries).
  @ObservationIgnored var auditAlertFollowSent = false
  /// The last refused report logged, so each refusal is logged once per connection.
  @ObservationIgnored var auditLoggedRefusal: AuditRefusal?
  /// The running audit session, while the harness serves the log.
  @ObservationIgnored var auditHandle: HarnessAudit?
  /// Why the audit session couldn't start, ended, or a request didn't reach it. Shown as it
  /// is; nil while all is well.
  var auditProblem: String?
  /// The window's open viewers (`AppModel+Viewers.swift`): each a read-only view of one
  /// file, a session of the window's harness, with a row in the tree at its file's
  /// folder. In the order they were opened.
  var viewers: [ViewerSession] = []
  /// The window's layouts (macs-4 part 1): each item's side columns and arrangement, in
  /// memory until `WindowManager` attaches its macrospace's file.
  let layouts = LayoutBook()
  /// Each local microspace's file conversations (`meta.json`'s `about`, v1.104.0), as the
  /// last refresh read them: a file's on its row, the orphans under their old folders.
  /// Kept apart from the store's rows, which are the folder conversations.
  var fileConversations: [MicroSpace.ID: [Conversation]] = [:]
  /// Each local microspace's package agents (fx-microprotocol 6.11.0), as the window
  /// harness's `conversations` last listed them (`ConversationIndex.packages`): macs reads
  /// no package itself. Merged into every listing of the old store, so a refresh between
  /// two answers keeps the rows where they are.
  @ObservationIgnored var packageAgents: [MicroSpace.ID: [Conversation]] = [:]
  /// Each local microspace's old-store agents' emergency providers, by stamp, as the same
  /// listing gave them (`ConversationIndex.emergencies`; em-macs-1): the disk says nothing
  /// of it, so an inactive old-store row takes it from here.
  @ObservationIgnored var listedEmergencies: [MicroSpace.ID: [String: AgentEmergency]] = [:]
  /// Each local microspace's old-store agents' stop marks, by stamp, as the same listing
  /// gave them (`ConversationIndex.stops`; 110258): an inactive old-store row takes it here.
  @ObservationIgnored var listedStops: [MicroSpace.ID: [String: AgentStop]] = [:]
  /// The reasons each asleep agent last stayed under the Active filter, by session, so the
  /// debug log notes a change once (`staysListedReasons(of:)`; 122247).
  @ObservationIgnored var keptAsleepReasons: [Session.ID: [AgentFilter.Reason]] = [:]
  /// Each local microspace's old-store agents' listed state and mail, by stamp
  /// (`ConversationIndex.states`; macs-2): an inactive old-store row takes them here.
  @ObservationIgnored var listedStates: [MicroSpace.ID: [String: ListedAgentState]] = [:]
  /// A `.agent` opened from the Finder before its microspace's package agents were listed:
  /// selected when the listing comes (`openPendingPackage`).
  @ObservationIgnored var pendingPackage: (microspace: MicroSpace.ID, path: URL)?
  /// The `openPath`s that came before their microspace's agents were listed, in order: each
  /// is replayed when its own listing lands, or fails (`openPendingPath`; 085515, 091747).
  @ObservationIgnored var pendingOpens: [PendingOpen] = []
  /// The microspaces whose listing failed before any landed (091747): an open waiting on
  /// one settles, and starts no new agent beside packages that went unlisted.
  @ObservationIgnored var failedListings: Set<MicroSpace.ID> = []
  /// A relink waiting on the human's choice: the file has a conversation already.
  var relinkQuestion: RelinkQuestion? {
    didSet { ownSheet(oldValue == nil && relinkQuestion != nil) }
  }
  /// The file a folder session was just turned into (`relinked` came back): its session
  /// is selected as soon as it shows up in this window (`adopted`, `attachViewer`).
  @ObservationIgnored var adoptedFile: FilePlace?
  /// What the last Look Again said about a conversation (its stamp), until the next one
  /// or until it pairs: an outcome in words (`RepairWords`), shown beside the orphan or the
  /// folder proposal. Runtime only: this app writes nothing into `meta.json`.
  var repairNotes: [String: String] = [:]
  /// The stamps of conversations a Look Again is in flight for.
  var repairing: Set<String> = []
  /// Folder proposals the human answered Not now to (the conversation's stamp and the folder
  /// proposed), until the app quits: a changed proposal is shown again.
  var dismissedProposals: Set<String> = []
  /// An agent's Move to Bin waiting on the human's yes (Move Agent to Bin…).
  var deleteQuestion: DeleteConversationQuestion? {
    didSet { ownSheet(oldValue == nil && deleteQuestion != nil) }
  }
  /// The window whose sheets and dialogs are up (macs-19): the one active when the first
  /// of them was asked for, so they come up there and not in the model's other windows
  /// (`showsSheets(in:)`). Observed, so the other windows hear when it moves or clears.
  private(set) var sheetWindow: MacroWindow?

  /// The first sheet or dialog to open takes the active window as the owner; one opened
  /// while another is up keeps it, so a sheet never moves windows. The last to close
  /// clears it.
  private func ownSheet(_ opened: Bool) {
    if !anySheetUp {
      if sheetWindow != nil { sheetWindow = nil }
    } else if opened, sheetWindow == nil {
      sheetWindow = macroWindow
    }
  }

  /// Whether any of the model's sheets or dialogs is up.
  private var anySheetUp: Bool {
    alert != nil || relinkQuestion != nil || deleteQuestion != nil
      || closingEditorID != nil || microspaceMaking != nil
  }

  /// Whether `window` puts up the model's sheets and dialogs: the window that asked for
  /// them (another takes them over when it closes, `removeWindow`). A nil window (a test's
  /// bare view) does.
  func showsSheets(in window: MacroWindow?) -> Bool {
    guard let owner = sheetWindow, let window else { return true }
    return owner === window
  }
  /// The orphans' read-only panes, made when first shown.
  @ObservationIgnored var orphanPanes: [FileOrphan: ProtocolPane] = [:]
  /// The harness client that serves a remote microspace's history (`conversation-history`,
  /// mitp `docs/browse.md`): its file-agent pane reads an asleep conversation through it.
  /// Nil for a microspace with none (today every remote one: the Mac holds no connection to
  /// a remote harness yet).
  @ObservationIgnored var remoteHarnessClient: (MicroSpace) -> HarnessClient? = { _ in nil }
  /// Whether the window's harness starts viewers (`WindowHarness.offersViewers`), kept
  /// here so the views that offer opening a file follow it.
  var offersViewers = false
  /// Whether it starts editors (`WindowHarness.offersEditors`), as `offersViewers`.
  var offersEditors = false
  /// The editor whose ✕ was clicked with a merge waiting: the window asks how to close
  /// it (`finishClosingEditor`).
  var closingEditorID: ViewerSession.ID? {
    didSet { ownSheet(oldValue == nil && closingEditorID != nil) }
  }
  /// The column whose ✕ asked `closingEditorID`'s question (macs-29): the answer closes
  /// only the editor and that column. Nil when its row's ✕ asked. Set with each question
  /// and cleared by its answer, not by the dialog's dismissal, which may come first.
  var closingEditorColumn: Showing?
  /// Each microspace's focused editor or viewer, for its sessions' messages
  /// (`EditorFocus`, v1.103.0): made as a session's pane is, shared by its panes.
  @ObservationIgnored var editorFocuses: [MicroSpace.ID: EditorFocus] = [:]
  /// The file session last in front (`noteFrontFile`): a focus is its coming in front.
  @ObservationIgnored var frontFileID: ViewerSession.ID?
  /// Files handed over to edit (the Finder service) before this window's harness offered
  /// editors: opened as soon as it does.
  var pendingEditorFiles: [URL] = []
  /// Which microspaces have mail and where each alert stands (`AppModel+Mail.swift`).
  var mail = MailAlerts()
  /// The account's usage limits (`UsageState`): the app's one
  /// board, set by `WindowManager.makeModel`; a model of its own (tests) has its own.
  @ObservationIgnored var usage = UsageState()
  /// The active window's part (macs-17): the list's root and title, its expanded folders,
  /// the multiple selection, Back and Forward, what the detail column shows, the selected
  /// session and the panels. The active window is the key one (macs-19, `activate`), which
  /// actions and the menus act on; a window's views read their own through `within`. The
  /// pointer is not observed: a view watches only its own window's state.
  @ObservationIgnored private(set) var macroWindow = MacroWindow()
  /// Every window's part, one per window on this macrospace, in the order they opened
  /// (macs-19); the first is made with the model.
  @ObservationIgnored private(set) var macroWindows: [MacroWindow] = []
  /// Where each item is shown across the windows (macs-20, `AppModel+Placements.swift`):
  /// one place per agent, Macromail and Audit trail in each window (macs-18). Observed: a
  /// window's deck holds the panes placed in it, and changes as another window takes one.
  /// A window's columns are its selected item's, kept in its row (`stripsChanged`, 153923).
  var placements = Placements() {
    didSet {
      releasePanelEditorsWithAPlace()
      stripsChanged(from: oldValue)
    }
  }
  /// The file agents whose column shows their file's viewer while it has an editor:
  /// View › Viewer flipped it (macs-10, `AppModel+FlipFile.swift`). By the agent's key, the
  /// file's path; `syncAttachedFiles` reads it.
  @ObservationIgnored var fileAgentViewers: [ItemKey: String] = [:]
  /// Counts reveals: the sidebar scrolls the selected row into view on each change, so
  /// re-showing the session already selected scrolls too (`reveal`).
  var revealCount = 0
  /// The provider this macrospace's own default names, nil while it follows the global one;
  /// the Default Provider row reads it, so it follows a set at once. Read from the files by
  /// `refreshMacrospaceDefaultProvider` (`AppModel+DefaultProvider.swift`).
  var macrospaceDefaultProvider: String?
  /// Opens a closed file's session again for a back or forward (`openFileSession` when
  /// nil); a test watches it.
  @ObservationIgnored var reopenFile: ((FilePlace) -> Void)?
  /// Whether the window is shared with the phone through its harness
  /// (`AppModel+HarnessSharing.swift`).
  var harnessSharing: HarnessSharing = .off
  /// The sharing popover (its QR) is up.
  var isSharePopoverShown = false
  /// Make Microspace…'s sheet, while it's open (`AppModel+MakeMicrospace.swift`).
  var microspaceMaking: MicrospaceMaking? {
    didSet { ownSheet(oldValue == nil && microspaceMaking != nil) }
  }

  @ObservationIgnored private let factory: SessionPaneFactory
  @ObservationIgnored private let launch:
    (Session.Kind, MicroSpace, LaunchCommand.Resume) -> LaunchCommand
  @ObservationIgnored private let validate: (URL) -> Result<URL, MicroSpaceValidationError>
  @ObservationIgnored let notifier: (any AttentionNotifier)?
  /// A pane dropped from here (closed, stopped, deleted, replaced) has its views torn down,
  /// so its transcript saves the reading place (`ProtocolPane.closeViews`).
  @ObservationIgnored private var panes: [Session.ID: SessionPane] = [:] {
    didSet {
      for (id, old) in oldValue {
        guard let old = old as? ProtocolPane, (panes[id] as? ProtocolPane) !== old else { continue }
        old.closeViews()
      }
    }
  }
  /// Lists a microspace's conversations; the disk in production, a stand-in in tests.
  @ObservationIgnored var listConversations: (URL) -> [Conversation] = {
    ConversationIndex.list(in: $0)
  }
  /// Reads what a conversation's `meta.json` says of its name, given its microspace's root
  /// and its stamp (Rename…); the disk in production, a stand-in in tests.
  @ObservationIgnored var readNaming: (URL, String) -> ConversationNaming = { root, stamp in
    ConversationIndex.directory(
      ofStamp: stamp, in: AnonymousMacroSpace.conversationsDirectory(of: root)
    ).map(ConversationIndex.naming(of:)) ?? ConversationNaming()
  }
  /// Reads a microspace's macromail address (`[mail]`'s `address` in its config), given its
  /// root; the disk in production, a stand-in in tests.
  @ObservationIgnored var readMailAddress: (URL) -> String? = { AppModel.mailAddress(of: $0) }
  /// Walks a macrospace; the disk in production, a stand-in in tests.
  @ObservationIgnored var walk: (MacroSpaceFolder) -> [URL] = { $0.walk() }
  /// The scratch macrospace (`ScratchSpace.folder()`); the window whose macrospace it is is
  /// the scratch window (`isScratchWindow`). Nil: none (the app sets it, tests set their own
  /// or none).
  @ObservationIgnored var scratchFolder: URL?
  /// Brings this window forward; `WindowManager`'s.
  @ObservationIgnored var bringForward: () -> Void = {}
  /// Brings one of this macrospace's windows forward (macs-20, a reveal); `WindowManager`'s.
  @ObservationIgnored var bringWindowForward: (MacroWindow) -> Void = { _ in }
  /// Puts a window part `addWindow` made in a real window, key (macs-24, a double-click's
  /// new window); `WindowManager`'s.
  @ObservationIgnored var spawnWindow: (MacroWindow) -> Void = { _ in }
  /// Puts a window part in a real window in front of the app's others, without activating
  /// the app (095948: an agent's viewer window leaves the human's other app the focus);
  /// `WindowManager`'s.
  @ObservationIgnored var spawnWindowQuietly: (MacroWindow) -> Void = { _ in }
  /// The harness's `show-window`s waiting for their viewer to attach, by session, with when
  /// each came (`AppModel+ViewerWindow`).
  @ObservationIgnored var viewerWindowsWaiting: [HarnessSessionID: Date] = [:]
  /// A click's reveal in another window, waiting out the double-click interval so that a
  /// double-click can cancel it (macs-24, `AppModel+DoubleClick.swift`).
  @ObservationIgnored var pendingReveal: Task<Void, Never>?
  /// Set while a single click's selection runs: a reveal it makes waits (`pendingReveal`).
  @ObservationIgnored var selectingByClick = false
  /// Set while `reseatFreedSelections` runs, so its own placing doesn't start it again.
  @ObservationIgnored var reseating = false
  /// How long a click's reveal waits: the system's double-click interval; tests shorten it.
  @ObservationIgnored var revealDelay: TimeInterval = NSEvent.doubleClickInterval
  /// What the last click put in its window's side panel, and when: nil when it changed
  /// nothing there. A double-click puts the opener back only after such a click
  /// (`firstClickShowed`).
  @ObservationIgnored var lastClick: (window: UUID, showed: Placed?, at: Date)?
  /// Whether a folder of the anonymous macrospace may stay (it may have gone); the disk
  /// in production, a stand-in in tests.
  @ObservationIgnored var isAnonymousFolder: (URL) -> Bool = { AnonymousMacroSpace.canHold($0) }
  /// Whether a folder of the anonymous macrospace is a microspace rather than a plain
  /// folder (its row's icon); the disk in production, a stand-in in tests.
  @ObservationIgnored var isMicroSpaceFolder: (URL) -> Bool = {
    MacroSpaceFolder.isMicroSpace($0, fileManager: .default)
  }
  /// Where the window keeps its sidebar's state and its sharing (and the anonymous
  /// macrospace its folders): this Mac's settings, the window manager's
  /// (`WindowManager.makeModel`).
  @ObservationIgnored var settings = MacroSpaceSettings()
  /// Reads one conversation's lock just before a start or a post.
  @ObservationIgnored var readLock: (URL) -> Conversation.Lock = { ConversationIndex.lock(of: $0) }
  /// Runs one-shot commands (`fx-macromail recipient`); a stand-in in tests.
  @ObservationIgnored var commandRunner: any CommandRunner = ProcessRunner()
  /// The last `fx-macromail recipient --set` (Make Mail Recipient); each waits for the
  /// one before, so the latest is the one that stays.
  @ObservationIgnored var recipientTask: Task<Void, Never>?
  /// The conversation stamps the harness named that weren't listed, each re-listed once
  /// (`AppModel+HarnessMail.swift`), so an unknown one doesn't re-read the disk each time.
  @ObservationIgnored var relistedForHarness: Set<String> = []
  /// The harness client whose package agents this window has listed (`packagesOffered`):
  /// each new one's `hello` lists them again.
  @ObservationIgnored var packagesListedForClient: Int?
  /// What the last rescans saw of each microspace's folders (`rescanPackages(onlyChanged:)`).
  @ObservationIgnored var rescanBook = RescanBook()
  /// The clock the rescans' ten minutes run on; a test sets it.
  @ObservationIgnored var rescanNow: () -> Date = Date.init
  /// Each microspace's package listings, numbered as sent (`listPackageAgents`), and the
  /// number of the last one applied: a listing answered after a later one is dropped, so an
  /// older reply never replaces a newer microspace's packages.
  @ObservationIgnored var packageListingsSent: [MicroSpace.ID: Int] = [:]
  @ObservationIgnored var packageListingApplied: [MicroSpace.ID: Int] = [:]
  /// The harness sessions this window has attached a pane to by itself
  /// (`attachUnwatchedHarnessSessions`), each once: one whose pane the human closed while
  /// another client still watches it isn't attached again.
  @ObservationIgnored var autoAttachedHarnessSessions: Set<String> = []
  /// Agent sessions already logged as waiting for their node (133652): one line each.
  @ObservationIgnored var loggedWaitingForNode: Set<String> = []
  /// Whether a local microspace has a mailbox on disk (`.microspace/mail/` a directory,
  /// fx-macromail 2.0.0), for a session that starts before the mover has reported; the
  /// disk in production, a stand-in in tests.
  @ObservationIgnored var microboxExists: (URL) -> Bool = { AppModel.hasMailbox($0) }
  /// A microspace's nominated mail recipient, from the `[mail]` section of its
  /// `.microspace/config.local.toml` (`recipient` with `nominated = true`, fx-macromail
  /// 2.0.0); nil when the recipient is only followed, or there's none. The disk in
  /// production, a stand-in in tests.
  @ObservationIgnored var readNomination: (URL) -> String? = { AppModel.nomination(in: $0) }
  /// Each microspace's nominated recipient, read again at every mover report and after
  /// every `fx-macromail recipient` MACS runs: the sidebar fills a nominated recipient's
  /// envelope, and outlines a followed one's.
  var nominatedRecipients: [MicroSpace.ID: String] = [:]
  /// Each microspace's mail recipient as the mover last reported it, and the microspaces
  /// with a microbox: kept here, set only when they differ, so a row's body reads a
  /// dictionary and a report that changes nothing redraws nothing (`refreshNominations`).
  var reportedRecipients: [MicroSpace.ID: String] = [:]
  /// The mail keys whose last report was one that gets a banner (`bannerWanted`, 015351),
  /// so a key that becomes wanted at the same count still notifies.
  var bannerKeys: Set<MailAlerts.Key> = []
  var microboxIDs: Set<MicroSpace.ID> = []
  /// Each microspace's scheduled prompts, keyed by its id, as the window's harness last
  /// sent them (`scheduled-prompts`, scki 15.0.0): each prompt is a reminder row under its
  /// agent (`AppModel+Reminders.swift`).
  var scheduledPrompts = ScheduledPromptBoard()
  /// The microspaces' declared processes, as the window's harness last sent them (`processes`,
  /// item 074504): each is a row in the macrospace's Services group
  /// (`AppModel+DeclaredProcesses.swift`).
  var declaredProcesses: [HarnessDeclaredProcess] = []
  /// The navigation tree the window's harness sent (`nav-tree`, scki 20.2.0), when it offers
  /// one: every tab is drawn from it (`AppModel+NavTree.swift`). Nil otherwise, and the
  /// sidebar lists no microspaces (macs-12: the app's own builders are gone).
  var navTree: NavTreeStore? {
    didSet { navAgentPlacesCache = nil }
  }
  /// A stand-in for the harness's tree, for tests: the tree the sidebar draws while
  /// `navTree` is nil (`currentNavTree`). Nil in production.
  @ObservationIgnored var navTreeTraffic = NavTreeTraffic()
  @ObservationIgnored var navTreeSource: (@MainActor (AppModel) -> NavTreeStore)?
  /// A stand-in for the harness's levels (`navLevelChannel`), for tests. Nil in production.
  @ObservationIgnored var navLevelChannelOverride: (any NavLevelChannel)?
  /// The microspaces' row keys with what they were worked out from (`sidebarMicrospaceKeys`),
  /// and how many times they were worked out (a test reads it).
  @ObservationIgnored var microspaceKeysCache:
    (microspaces: [MicroSpace], root: URL?, isAnonymous: Bool, keys: [String: MicroSpace.ID])?
  @ObservationIgnored var microspaceKeysComputed = 0
  /// Where the tree puts each agent, worked out once per `navTree` and the microspaces' keys
  /// it was worked out with (`navAgentPlaces`).
  @ObservationIgnored var navAgentPlacesCache:
    (keys: [String: MicroSpace.ID], places: [MicroSpace.ID: NavAgentPlaces])?
  /// Stand-ins for a macrospace's sidebar state, saved share port and shared flag, for
  /// tests; nil in production, where `settings` keeps them (`AppModel+Sidebar.swift`,
  /// `AppModel+HarnessSharing.swift`).
  @ObservationIgnored var readSidebarState: ((MacroSpaceFolder) -> MacroSpaceFolder.SidebarState)?
  @ObservationIgnored var writeSidebarState: ((MacroSpaceFolder, MacroSpaceFolder.SidebarState) -> Void)?
  @ObservationIgnored var readSharePort: ((MacroSpaceFolder) -> Int?)?
  @ObservationIgnored var writeSharePort: ((MacroSpaceFolder, Int) -> Void)?
  @ObservationIgnored var readShared: ((MacroSpaceFolder) -> Bool)?
  @ObservationIgnored var writeShared: ((MacroSpaceFolder, Bool) -> Void)?
  /// The Mac's sharing token, from the window manager: what sharing again needs. Nil
  /// until registered.
  @ObservationIgnored var sharingToken: @MainActor () -> String? = { nil }
  /// The pids of sessions this window ended: a quitting MICA can hold its lock for a
  /// moment after its pane has gone, and must not read as another app's session.
  @ObservationIgnored private var endedPIDs: Set<pid_t> = []
  /// Whether this model's window is the key window; a background window's selected
  /// session still counts as unseen. Real windows get a real check on registration.
  @ObservationIgnored var isKey: () -> Bool = { true }
  /// Called after attention state changes; the app aggregates the Dock badge across all
  /// windows here.
  @ObservationIgnored var onAttentionChanged: (() -> Void)?
  /// Asked before opening a microspace this window doesn't have: true means another window
  /// has it and has been brought forward instead. Set by the manager.
  @ObservationIgnored var raiseElsewhere: (MicroSpace.ID) -> Bool = { _ in false }
  /// Which of this window's views is in front, while the app is active (`FrontView`);
  /// nil otherwise. Set by the manager; a headless model has none in front.
  @ObservationIgnored var frontView: () -> FrontView? = { nil }
  /// The human is away from the Mac (`AwayWatcher`, 135114): the harness is told nothing is on
  /// screen. Set by the manager; never away without one.
  @ObservationIgnored var isAway: () -> Bool = { false }
  /// Whether a window of this model was in front at the last `syncFocus`: going back from
  /// front saves every editor at once (macs-11).
  @ObservationIgnored var wasInFront = false
  /// Stands in for the SwiftTerm buffer read when set — tests count reads with it (the
  /// fakes have no buffer). Nil in production.
  @ObservationIgnored var screenReader: ((Session.ID) -> String?)?
  /// The window's macro harness (`AppModel+Harness.swift`); nil before its macrospace's
  /// is made, and in a test run. Observed: the sidebar's footer draws the Share button
  /// (and its popover) once there is one, and the window is drawn before its harness is
  /// made (the human, 8 Nov: ignored, the popover was anchored to a button never drawn).
  var windowHarness: WindowHarness?
  /// The Red Alert that is on, with the button the banner waits on (item 093439); nil when none
  /// is on. Set from the hub's `red-alert` broadcast (`AppModel+RedAlert.swift`).
  var redAlertBanner: RedAlertBanner?
  /// Stands in for the hub request when set: tests see which action a button asked for. Nil in
  /// production.
  @ObservationIgnored var redAlertSend: ((RedAlertAction) -> Void)?
  /// The window's link to its harness: when it began connecting, and whether it failed or
  /// has waited too long for the agents' list (item 103339). Observed: the microspace and
  /// macrospace rows redraw on each change.
  var harnessLink = HarnessLink()
  /// Opens a file or folder with its default app, as a double-click in the Finder does
  /// (a link to the web, a process's log); a stand-in in tests.
  @ObservationIgnored var openInDefaultApp: (URL) -> Void = {
    if AppModel.runsHarnesses() { NSWorkspace.shared.open($0) }
  }
  /// The same, left behind FXMacroscope (a ⌘-clicked web link, 045514); a stand-in in tests.
  @ObservationIgnored var openBehind: (URL) -> Void = {
    if AppModel.runsHarnesses() { LinkOpener.system.openBehind($0) }
  }
  /// The link policy's opener (205003) on these two: a link's open goes through it.
  var linkOpener: LinkOpener {
    LinkOpener(
      open: { [weak self] in self?.openInDefaultApp($0) },
      openBehind: { [weak self] in self?.openBehind($0) },
      reveal: LinkOpener.system.reveal, refuse: LinkOpener.system.refuse)
  }
  /// What Open With ▸ asks the Mac (macs-6): the apps for a file, and opening with one; a
  /// stand-in in tests.
  @ObservationIgnored var openWithApps = OpenWithApps.mac
  /// Shows a file or folder in Finder, selected in its parent (a session row's Show in
  /// Finder); a stand-in in tests.
  @ObservationIgnored var showInFinder: (URL) -> Void = { AppModel.revealInFinder($0) }
  /// Whether a folder is on disk (an agent's package or home, for Show in Finder); a
  /// stand-in in tests, which can't make a `*.agent` folder in the sandbox.
  @ObservationIgnored var directoryExists: (URL) -> Bool = { AppModel.isDirectory($0.path) }
  /// Makes the harness for a macrospace's root (nil outside the app bundle); tests hand
  /// in one over a fake connection.
  @ObservationIgnored var makeHarness: (URL) -> WindowHarness? = { root in
    AppModel.runsHarnesses() ? WindowHarness(root: root) : nil
  }
  /// Whether Option is held as a window's harness is made: resume this once, as `ask`
  /// (`[macroharness] resume`); a stand-in in tests.
  @ObservationIgnored var resumeAskedOnce: () -> Bool = {
    NSEvent.modifierFlags.contains(.option)
  }
  /// Makes the "(no macrospace)" window's anonymous harness for its folders (nil outside
  /// the app bundle); tests hand in one over a fake connection.
  @ObservationIgnored var makeAnonymousHarness: ([URL]) -> WindowHarness? = { folders in
    AppModel.runsHarnesses() ? WindowHarness(anonymousFolders: folders) : nil
  }

  init(
    store: MicroSpaceStore = MicroSpaceStore(),
    factory: SessionPaneFactory,
    launch:
      @escaping (Session.Kind, MicroSpace, LaunchCommand.Resume) -> LaunchCommand = {
        LaunchCommand.session($0, in: $1, resume: $2)
      },
    validate: @escaping (URL) -> Result<URL, MicroSpaceValidationError> = {
      MicroSpaceValidator.validate($0)
    },
    notifier: (any AttentionNotifier)? = nil,
    macromail: MacromailController = MacromailController()
  ) {
    self.store = store
    self.factory = factory
    self.launch = launch
    self.validate = validate
    self.notifier = notifier
    self.macromail = macromail
    macroWindow.panels.layouts = layouts
    macroWindows = [macroWindow]
    placements.addWindow(macroWindow.id)
    wire(macroWindow)
    store.activate(macroWindow.selection)
    observeStore()
    macromail.onEffect = { [weak self] effect in self?.macromailEffect(effect) }
    macromail.onReset = { [weak self] in self?.refreshNominations() }
    macromail.harnessMover = { [weak self] deliver in self?.windowHarness?.mover(deliver: deliver) }
    // An agent that just went idle stays under Active for its linger, then the list is
    // built again without it (003050).
    store.onIdleBegan = { [weak self] ends in
      let wait = max(0, ends.timeIntervalSinceNow) + 0.5
      Task { @MainActor [weak self] in
        try? await Task.sleep(for: .seconds(wait))
        self?.store.lingerEnded()
      }
    }
    store.onSelect = { [weak self] session, selection in
      guard let self, let window = self.macroWindows.first(where: { $0.selection === selection })
      else { return }
      // A removal in one window's `within` moves another window's selection on: that
      // window reveals its row on the next turn, never in a nested `within`.
      if let outer = self.withinWindow, outer !== window {
        DispatchQueue.main.async { [weak self, weak window] in
          MainActor.assumeIsolated {
            guard let self, let window else { return }
            self.within(window) { self.reveal(session) }
          }
        }
        return
      }
      self.within(window) { self.reveal(session) }
    }
    observePlaces(in: macroWindow)
    observeWindowRecord(macroWindow)
  }

  // MARK: The windows (macs-19)

  /// A new window's part, on this macrospace (File › New Window), opened from the active
  /// window: at the root, with its expanded and collapsed folders. Its window makes it the
  /// active one when it becomes key. `opener`, when given, is the window it copies instead
  /// (macs-24, Open in New Window from a window not active).
  func addWindow(from opener: MacroWindow? = nil) -> MacroWindow {
    let window = (opener ?? macroWindow).opening()
    macroWindows.append(window)
    placements.addWindow(window.id)
    wire(window)
    store.track(window.selection)
    observePlaces(in: window)
    observeWindowRecord(window)
    // The store's observation reads every window's selection: it starts again with this
    // one among them.
    observeStore()
    syncNavLevels()
    return window
  }

  /// A window's hooks into the model, acting in that window.
  private func wire(_ window: MacroWindow) {
    window.onLeaveViewer = { [weak self, weak window] id in
      guard let self, let window else { return }
      self.within(window) { self.closeViewerLeft(id, in: window) }
    }
    window.onAuditSelectionChanged = { [weak self, weak window] in
      guard let self, let window else { return }
      self.within(window) { self.auditSelectionChanged() }
    }
  }

  /// Makes `window` the active one, the one actions and the menus act on: its window
  /// became key.
  func activate(_ window: MacroWindow) {
    guard macroWindows.contains(where: { $0 === window }) else { return }
    // The window in front holds its item's viewers (153923 4b).
    frontWindow = window
    takeViewers(into: window)
    // A window made key during a `within` (an action bringing it forward) takes over
    // when the `within` ends.
    if withinWindow != nil {
      activeAfterWithin = window
      return
    }
    guard window !== macroWindow else { return }
    setActive(window)
    refreshMenuState()
  }

  /// Drops a closed window's part and its places, its agents running on (the first
  /// window's deck takes their panes); the first window left becomes the active one if it
  /// was. Its sheets and dialogs move to the active window. A file opened only for its
  /// columns, shown nowhere else now, is let go (macs-28), an attached agent's file too,
  /// which its column showed (macs-30). Each editor it showed saves at once; one another
  /// window shows stays open there (macs-22).
  func removeWindow(_ window: MacroWindow) {
    guard macroWindows.count > 1 else { return }
    macroWindows.removeAll { $0 === window }
    // Its viewers go to a window waiting for them (153923 4b).
    handOffViewers(of: window)
    endSideViewers(of: window)
    // The files its attached agents' places showed, read before those places go.
    let shown = placements.window(window.id)
    let places =
      [Placements.Place.sidePanel(window.id)]
      + shown.columns.indices.map { Placements.Place.column($0, in: window.id) }
    let fileViews = places.compactMap { placements.fileView(at: $0) }
    // Its strip is let go, not written: the row keeps its columns for the next window to
    // select the item (153923); `everyWindow` still holds it while it is the active one.
    window.stripItem = nil
    let closed = placements.closeWindow(window.id)
    for item in closed.map(\.item) + fileViews {
      if case .editor = item, let editor = viewer(placed: item) { saveNow(editor) }
      letGoOfUnshownFile(item)
    }
    // The views it drew of panes that draw in many windows go (macs-17).
    for pane in panes.values { pane.dropView(in: window.id) }
    // So do its shells' terminal views (macs-21): another window sizes a shell it sized.
    for case let pane as ProtocolPane in panes.values { pane.shells.dropViews(in: window.panels.id) }
    store.forget(window.selection)
    if window === macroWindow, let next = macroWindows.first { activate(next) }
    if sheetWindow === window {
      sheetWindow = macroWindows.contains { $0 === macroWindow } ? macroWindow : macroWindows.first
    }
    observeStore()
    // The levels only it showed open close (macs-12).
    syncNavLevels()
    // An agent it showed goes back to a window that selects it (085219).
    reseatFreedSelections()
  }

  /// A closing window's side viewers that no window took over end (153923, engineer-3's
  /// leak): those in its slots and in its parked items' slots, unless another window still
  /// shows or parks the same one. The rows keep their columns; the next window to select
  /// the item opens a viewer of its own.
  func endSideViewers(of window: MacroWindow) {
    func sides(_ panels: WindowPanels) -> [SideViewer] {
      (panels.slots + panels.parked.values.flatMap(\.slots)).compactMap { $0?.viewer }
    }
    let kept = macroWindows.filter { $0 !== window }.flatMap { sides($0.panels) }
    let panels = window.panels
    panels.owner = nil  // No saving: the rows keep the columns.
    for side in sides(panels) where !kept.contains(where: { $0 === side }) { end(side) }
    panels.slots = Array(repeating: nil, count: WindowPanels.slotCount)
    panels.parked = [:]
  }

  /// Runs `body` with `window` as the active one, then puts the active one back: a
  /// window's views read the model through it, so every query reads (and observation
  /// records) that window's own state.
  ///
  /// - **Synchronous only:** nothing can hold it across an `await`; an action that runs
  ///   later (a button, a binding's set, a drop) calls `within` again with its window.
  /// - **Not nested for another window:** a debug assertion; the same window nests freely.
  /// - **A window that has gone** (a view still drawing as its window closes) reads the
  ///   active one.
  @discardableResult
  func within<Result>(_ window: MacroWindow, _ body: () throws -> Result) rethrows -> Result {
    if let outer = withinWindow {
      assert(outer === window, "within: nested for another window")
      return try body()
    }
    guard macroWindows.contains(where: { $0 === window }) else { return try body() }
    let active = macroWindow
    withinWindow = window
    setActive(window)
    defer {
      withinWindow = nil
      let wanted = activeAfterWithin ?? active
      activeAfterWithin = nil
      // The window to go back to may have closed in the body: the first one left instead.
      let next = macroWindows.contains { $0 === wanted } ? wanted : (macroWindows.first ?? wanted)
      setActive(next)
      if next !== active { refreshMenuState() }
    }
    return try body()
  }

  /// As `within(_:_:)`, for a view whose environment may have no window (a preview, a
  /// test's bare view): nil reads the active one.
  @discardableResult
  func within<Result>(_ window: MacroWindow?, _ body: () throws -> Result) rethrows -> Result {
    guard let window else { return try body() }
    return try within(window, body)
  }

  /// The window a `within` is running for; nil outside one.
  @ObservationIgnored private(set) var withinWindow: MacroWindow?
  /// The window last made key (`activate`): the one in front, which holds its item's
  /// viewers (153923 4b).
  @ObservationIgnored weak var frontWindow: MacroWindow?
  /// A window activated during a `within`, active once it ends.
  @ObservationIgnored private var activeAfterWithin: MacroWindow?

  private func setActive(_ window: MacroWindow) {
    guard window !== macroWindow else { return }
    macroWindow = window
    store.activate(window.selection)
  }

  /// The window's title: the macrospace folder's name, or the anonymous one's.
  var displayName: String {
    if let macrospace { return macrospace.name }
    return anonymous != nil ? AnonymousMacroSpace.name : "FXMacroscope"
  }

  /// The window shows a macrospace, a folder or the anonymous one: not the empty window.
  var hasMacroSpace: Bool { macrospace != nil || anonymous != nil }

  /// The window's key among this Mac's settings (its selection, its frame).
  var settingsKey: String? {
    macrospace?.settingsKey ?? (anonymous != nil ? AnonymousMacroSpace.settingsKey : nil)
  }

  /// Plain-value snapshot the File menu reads for its enabled states (see AppCommands):
  /// a window publishes it via `focusedValue`, and — unlike the model itself — a change to
  /// a plain value re-evaluates the Commands body.
  struct MenuState: Equatable {
    var hasMicroSpace = false
    var hasSelectedSession = false
  }

  private(set) var menuState = MenuState()

  func pane(for id: Session.ID) -> (SessionPane)? { panes[id] }

  /// The hub's `output-ticks` named these workers: every agent's shells here turn the cogs
  /// of those that are theirs (the agent and worker states design, macs-1).
  func noteShellOutput(workers: [String], at now: Date = Date()) {
    let workers = Set(workers)
    for case let pane as ProtocolPane in panes.values {
      pane.shells.noteOutput(workers: workers, at: now)
    }
  }

  /// The agent session shown in this window's pane: the selected one, unless the
  /// Mailer row, a viewer or an orphan is shown instead (v1.105.0, the terminal's
  /// View menu item).
  var shownAgentPane: ProtocolPane? {
    let window = macroWindow
    guard !window.isMacromailSelected, !window.isAuditSelected, !window.isResumingSelected,
      !window.isPacerSelected, !window.isProvidersSelected, !window.isMcpServersSelected,
      !window.isLocationSelected, !window.isDefaultProviderSelected,
      window.selectedViewerID == nil, window.selectedOrphan == nil,
      let id = store.selectedSessionID
    else { return nil }
    return panes[id] as? ProtocolPane
  }

  /// What a session's arrangement, Columns or Tabs, is remembered by: its microspace and
  /// its conversation's stamp (`Session.conversationID`: the announced stamp, else the
  /// saved conversation it resumes); nil until that is known, and for a short id alone.
  func layoutKey(of id: Session.ID) -> AgentLayoutKey? {
    guard let session = store.session(id) else { return nil }
    // A folder agent's row names its package path; the harness's listing says its stamp
    // (142505): the layout follows the stamp, as it did before the row had a package.
    if let listed = session.listedStamp {
      return AgentLayoutKey(microspace: session.microspaceID, stamp: listed)
    }
    // Then the stamp the run announced, so the key doesn't flip when the listing lands.
    if let announced = session.announcedStamp {
      return AgentLayoutKey(microspace: session.microspaceID, stamp: announced)
    }
    return AgentLayoutKey(microspace: session.microspaceID, conversation: session.conversationID)
  }

  /// The agent's own background colour (item 073538): the macrospace's pin for its start
  /// stamp (a name or none), else the macrospace's default (none, or the hash of it); nil
  /// for no colour, and while the row has no stamp (144913).
  func agentColor(of id: Session.ID) -> WindowColor.Name? {
    AgentColorLook.name(
      stamp: layoutKey(of: id)?.stamp, pins: macrospace?.config.agentColors ?? [:],
      default: macrospace?.config.agentColorDefault ?? .auto)
  }

  /// The panes the active window's deck holds, in sidebar order: those placed in it, and in
  /// the first window also those placed nowhere, so each pane has one host (macs-20).
  var deckPanes: [SessionPane] {
    store.sessions.compactMap { session in deckHolds(session.id) ? panes[session.id] : nil }
  }

  // MARK: Commands

  /// Validates and opens a microspace. A newly opened microspace gets its first session
  /// straight away — its conversation when the caller supplied one (`macs
  /// <dir>:<conversation>`, the URL's `&conversation=`); re-opening one that's already
  /// open just selects it.
  func openMicroSpace(at url: URL, conversation: String? = nil) {
    switch validate(url) {
    case .failure(let error):
      alert = AppAlert(error)
    case .success(let dir):
      open(MicroSpace(url: dir), conversation: conversation)
    }
  }

  /// Opens (or selects) a microspace, unless another window already has it. A first
  /// session carries the conversation when one was asked for.
  private func open(_ microspace: MicroSpace, conversation: String? = nil) {
    if store.microspace(microspace.id) == nil, raiseElsewhere(microspace.id) { return }
    let ws = store.openMicroSpace(microspace)
    if store.sessions(in: ws.id).isEmpty {
      newSession(in: ws.id, conversation: conversation)
    } else {
      selectMicroSpace(ws.id)
    }
  }

  /// The `fx-macroscope://open?path=...` scheme the `macs` shim hands paths to.
  static let openURLScheme = "fx-macroscope"

  /// Opens a microspace on an SSH host. The caller (the remote browser) has already checked
  /// the marker over SSH. Like a local one: first session straight away, or select it.
  func openRemoteMicroSpace(on host: SSHHost, at path: String) {
    open(MicroSpace(host: host, path: path))
  }

  /// A MICA session — always a protocol transcript (v1.23.0): MICA speaking its JSONL
  /// protocol, MACS drawing the transcript. `directory` (a subdirectory of the microspace, a
  /// subdirectory row's New Agent Session) launches MICA there and saves/restores with the
  /// session.
  /// `file` starts a new agent attached to a file, with its view (103935).
  @discardableResult
  func newSession(
    in microspaceID: MicroSpace.ID, conversation: String? = nil, directory: String? = nil,
    file: FileStart? = nil
  ) -> Session.ID? {
    startingOnFile = conversation == nil ? file : nil
    defer { startingOnFile = nil }
    let id = startSession(
      .microAgent, in: microspaceID, conversation: conversation, directory: directory)
    // A new agent (not a resume) takes the keyboard when first shown, navigator or not.
    if conversation == nil, let id {
      (panes[id] as? ProtocolPane)?.focusOnFirstShow = true
      if file == nil { newAgentsAwaitingRow.insert(id) }
    }
    return id
  }

  private func startSession(
    _ kind: Session.Kind, in microspaceID: MicroSpace.ID, conversation: String? = nil,
    directory: String? = nil
  ) -> Session.ID? {
    guard let ws = store.microspace(microspaceID),
      let session = store.addSession(
        to: ws.id, kind: kind, conversation: conversation, directory: directory)
    else { return nil }
    attachPane(to: session, in: ws)
    syncAttention()
    return session.id
  }

  /// Makes a pane for `session`, routes its events here, and starts its process —
  /// resuming the session's saved conversation and directory, when it has them.
  @discardableResult
  func attachPane(to session: Session, in ws: MicroSpace) -> SessionPane {
    let pane = factory.makePane()
    let id = session.id
    route(pane, for: id)
    panes[id] = pane
    (pane as? ProtocolPane)?.viewerLinks = viewerLinks(in: ws.id)
    (pane as? ProtocolPane)?.editorFocus = editorFocus(in: ws.id)
    (pane as? ProtocolPane)?.panelTitle = { [weak self] in
      self?.store.session(id).map { SessionRowPresentation($0).title } ?? ""
    }
    (pane as? ProtocolPane)?.panelSymbol = { [weak self] in
      self?.store.session(id).map { SessionRowPresentation.kindSymbol($0.kind) }
    }
    (pane as? ProtocolPane)?.panelProgress = { [weak self] in self?.store.session(id)?.progress }
    (pane as? ProtocolPane)?.openCall = { [weak self] in self?.store.session(id)?.toolCall.openCall }
    (pane as? ProtocolPane)?.startsWith = { [weak self] in self?.store.session(id)?.startsWith }
    (pane as? ProtocolPane)?.sendsEditorContext = { [weak self] in
      self?.macrospace?.config.sendEditorContext ?? false
    }
    (pane as? ProtocolPane)?.panelHome = { [weak self] in
      self?.store.session(id).flatMap { SessionRowPresentation($0).homeLine }
    }
    // Open Panel in New Window (102328): the panel of the window the header is drawn in.
    (pane as? ProtocolPane)?.panelPopOut = { [weak self] panels in
      guard let self, self.store.session(id) != nil else { return nil }
      let window = self.macroWindows.first { $0.panels === panels } ?? self.macroWindow
      return { [weak self, weak window] in
        guard let self, let window else { return }
        self.openPanelInNewWindow(from: window)
      }
    }
    (pane as? ProtocolPane)?.layoutKey = { [weak self] in self?.layoutKey(of: id) }
    (pane as? ProtocolPane)?.agentColor = { [weak self] in self?.agentColor(of: id) }
    if let pane = pane as? ProtocolPane {
      pane.agentID = id
      wireShells(of: pane, owner: id)
      wireAttachedFile(of: pane, session: id)
      // A start on a file (103935): its first line carries the file's cursor.
      pane.transcript.takesEditorContextBeforeHello =
        session.attachedFile != nil || startingOnFile != nil
    }
    startProcess(in: pane, for: session, in: ws, resume: LaunchCommand.Resume(session))
    return pane
  }

  /// New session in the selected session's microspace, or the only open microspace.
  @discardableResult
  func newSessionInCurrentMicroSpace() -> Session.ID? {
    guard let ws = currentMicroSpaceID else { return nil }
    return newSession(in: ws)
  }

  /// New Agent Session on a subdirectory's row (a `.directory` row's context menu, in any
  /// tab; the human, 17 Nov, replacing the microspace menu's picker): a session in that row's
  /// microspace (the innermost one holding the folder: a nested microspace's own folders
  /// are its rows) with the folder as its working directory, which launches MICA there
  /// (`--cwd`) and saves/restores with the session. Nil, and nothing
  /// started, for any other row, and for a remote microspace's folder (no path on this Mac).
  @discardableResult
  func newAgentSession(on node: MacroSpaceTree.Node) -> Session.ID? {
    guard case .directory(let id, _) = node.kind, let url = sidebarURL(of: node) else {
      return nil
    }
    return newSession(in: id, directory: url.path)
  }

  /// Starts panes for store sessions that have none: macrospace restore adds sessions
  /// at the store level, so this is what actually launches their processes. A no-op when
  /// every session already has a pane. Nothing is replayed here: a resumed MICA session
  /// replays its own conversation (protocol 2's `history`).
  func startPendingSessions() {
    for session in store.sessions where panes[session.id] == nil && session.state != .inactive {
      guard let ws = store.microspace(session.microspaceID) else { continue }
      attachPane(to: session, in: ws)
    }
    syncAttention()
  }

  var currentMicroSpaceID: MicroSpace.ID? {
    store.selectedMicroSpaceID ?? (store.microspaces.count == 1 ? store.microspaces.first?.id : nil)
  }

  // MARK: The macrospace (restructuring 9)

  /// Makes `folder` this window's macrospace: walks it, lists every conversation
  /// (inactive), and starts its mail mover there. Nothing else starts.
  func open(macrospace folder: MacroSpaceFolder) {
    macrospace = folder
    anonymous = nil
    for problem in [folder.config.colorProblem, folder.config.sendEditorContextProblem]
      .compactMap({ $0 }) + [folder.config.agentColorDefaultProblem].compactMap({ $0 })
      + folder.config.agentColorProblems
    {
      WindowColorLook.log.warning("\(folder.name): \(problem)")
    }
    let sidebar =
      readSidebarState?(folder) ?? settings.sidebar(for: folder.settingsKey) ?? .init()
    dropAgentFilterChange()
    macroWindow.collapsedFolders = sidebar.collapsed
    macroWindow.expandedFolders = sidebar.expanded
    macroWindow.agentFilter = sidebar.agentFilter
    macroWindow.showsHiddenFiles = sidebar.showsHiddenFiles
    macroWindow.showsServices = sidebar.showsServices
    macroWindow.showsIdleAgents = sidebar.showsIdleAgents
    macroWindow.listRoot = sidebar.root
    refresh()
    // A microspace the last macrospace had too isn't new to the window (macs-7).
    applyInsideState(of: store.microspaces.map(\.id))
    macromailMicrospaces = Set(store.microspaces.map(\.id))
    // The harness first: the mover runs in it.
    harnessRootChanged(to: folder.root)
    macromail.rootChanged(to: folder.root)
  }

  /// View › Refresh: walks the macrospace again and re-lists every conversation. The
  /// anonymous macrospace has no walk: its list is what's left of its folders.
  func refresh() {
    let walked: [MicroSpace]
    if let folder = macrospace {
      walked = walk(folder).map { MicroSpace(url: $0) }
    } else if let anonymous {
      let folders = keptAnonymousFolders(anonymous)
      walked = folders.map { MicroSpace(url: $0) }
      // Its harness (made the first time) lists the same folders, before any session
      // starts in a new one.
      harnessFoldersChanged(to: folders)
    } else {
      return
    }
    let known = Set(store.microspaces.map(\.id))
    for id in store.setMicroSpaces(decoratingScratch(walked)) {
      panes.removeValue(forKey: id)?.terminate()
      forgetRestart(id)
    }
    // A microspace new to the window brings what was open inside it (macs-7).
    applyInsideState(of: store.microspaces.map(\.id).filter { !known.contains($0) })
    refreshConversations()
  }

  /// Re-lists the conversations of `ids` (nil: every microspace) and re-reads their
  /// locks. Cheap enough to run whenever the app comes forward.
  func refreshConversations(in ids: [MicroSpace.ID]? = nil) {
    let signpost = Responsiveness.signposter.beginInterval("refreshConversations")
    defer { Responsiveness.signposter.endInterval("refreshConversations", signpost) }
    for microspace in store.microspaces where ids?.contains(microspace.id) ?? true {
      guard let url = microspace.url else { continue }
      apply(conversations(of: microspace.id, at: url), to: microspace.id)
    }
    syncAttention()
    listPackageAgents(in: ids)
  }

  /// A microspace's conversations: the old store's, read from disk, with its package
  /// agents as the harness last listed them.
  private func conversations(of id: MicroSpace.ID, at url: URL) -> [Conversation] {
    ConversationIndex.merged(
      listConversations(url), packages: packageAgents[id] ?? [],
      emergencies: listedEmergencies[id] ?? [:], stops: listedStops[id] ?? [:],
      states: listedStates[id] ?? [:], resuming: resumingStamps(in: id))
  }

  /// Makes `all` the microspace's rows: the file agents apart, the folder agents the store's.
  /// `packageListingAsked`: a harness listing just arrived, asked at that package event
  /// count (`MicroSpaceStore.reconcile`): a running row takes its package path.
  private func apply(
    _ all: [Conversation], to id: MicroSpace.ID, packageListingAsked: Int? = nil
  ) {
    let files = all.filter(\.isFileConversation)
    if fileConversations[id, default: []] != files { fileConversations[id] = files }
    store.reconcile(
      id, with: all.filter { !$0.isFileConversation }, packageListingAsked: packageListingAsked,
      isOurs: isOurs)
  }

  /// Asks the window's harness for the package agents of `ids` (nil: every local
  /// microspace), when it offers packages, and applies a listing that changed. A harness
  /// without packages, or none running, changes nothing. Mail beginning or stopping to wait
  /// calls it alone (M2-2): the listing carries `status` and `mail`, so the old store isn't
  /// read again from disk. Each listing is numbered as sent, and a reply older than the last
  /// one applied is dropped (two listings may cross: the app came to the front while a copy
  /// was made a new agent).
  func listPackageAgents(in ids: [MicroSpace.ID]?) {
    guard let harness = windowHarness, harness.offersPackages else { return }
    for microspace in store.microspaces where ids?.contains(microspace.id) ?? true {
      guard let url = microspace.url, let location = harness.location(of: url) else { continue }
      let id = microspace.id
      let number = packageListingsSent[id, default: 0] + 1
      packageListingsSent[id] = number
      let asked = store.packageEvents
      Task { @MainActor [weak self] in
        let listed = await harness.listedConversations(location: location)
        guard let self, self.windowHarness === harness else { return }
        guard let items = listed else {
          // Refused or failed (091747): the opens waiting on it settle, rather than wait for
          // a listing that may never come.
          if self.packageListingApplied[id] == nil {
            self.failedListings.insert(id)
            self.openPendingPath()
          }
          return
        }
        guard number > self.packageListingApplied[id, default: 0] else { return }
        self.packageListingApplied[id] = number
        self.failedListings.remove(id)
        let packages = ConversationIndex.packages(items)
        let emergencies = ConversationIndex.emergencies(items)
        let stops = ConversationIndex.stops(items)
        let states = ConversationIndex.states(items)
        if self.packageAgents[id, default: []] != packages
          || self.listedEmergencies[id, default: [:]] != emergencies
          || self.listedStops[id, default: [:]] != stops
          || self.listedStates[id, default: [:]] != states
        {
          self.packageAgents[id] = packages
          self.listedEmergencies[id] = emergencies
          self.listedStops[id] = stops
          self.listedStates[id] = states
          self.apply(self.conversations(of: id, at: url), to: id, packageListingAsked: asked)
          self.syncAttention()
        }
        self.openPendingPackage(in: id)
        self.settleHeldRecords()
        self.openPendingPath()
      }
    }
  }

  /// Lists every microspace's package agents once the harness's `hello` offers them, once
  /// per client. The launch's first listing comes before the harness has said hello, so it
  /// lists none: without this, an inactive agent has no row after a relaunch (item 104657).
  func packagesOffered() {
    guard let harness = windowHarness, harness.offersPackages,
      packagesListedForClient != harness.clientID
    else { return }
    packagesListedForClient = harness.clientID
    listPackageAgents(in: nil)
  }

  /// Has the window's harness scan every local microspace for agent packages again (the
  /// app came to the front: a package may have been moved, copied or made in the Finder),
  /// then lists them afresh. Nothing without a harness that offers packages.
  ///
  /// `onlyChanged` (coming to the front, 115939) rescans only the microspaces whose folders'
  /// times moved since the last rescan (`RescanBook`); a drop or an agent copy rescans all.
  func rescanPackages(onlyChanged: Bool = false) {
    guard let harness = windowHarness, harness.offersPackages else { return }
    var local: [(microspace: MicroSpace, url: URL, location: String)] = []
    for microspace in store.microspaces {
      guard let url = microspace.url, let location = harness.location(of: url) else { continue }
      local.append((microspace, url, location))
    }
    let wanted = Set(
      rescanBook.due(
        local.map { (id: $0.microspace.id, times: RescanBook.FolderTimes.read(of: $0.url)) },
        all: !onlyChanged, now: rescanNow()))
    for (microspace, _, location) in local where wanted.contains(microspace.id) {
      let id = microspace.id
      Task { @MainActor [weak self] in
        guard await harness.rescan(location: location) == nil, let self else { return }
        self.listPackageAgents(in: [id])
      }
    }
  }

  /// A pid this window runs (or just ended): its lock isn't another app's.
  private func isOurs(_ pid: pid_t) -> Bool {
    endedPIDs.contains(pid) || panes.values.contains { $0.processID == pid }
      || windowHarness?.owns(pid) == true
  }

  /// Where a conversation row's lock is, when its microspace is local. Found by stamp: a
  /// rename leaves the saved full name pointing at nothing.
  private func lockFile(of session: Session) -> URL? {
    guard let conversation = session.savedConversation,
      let root = store.microspace(session.microspaceID)?.url
    else { return nil }
    return ConversationIndex.directory(
      ofSaved: conversation, in: AnonymousMacroSpace.conversationsDirectory(of: root))
  }

  /// Whether another app holds the row's conversation right now (read fresh); marks the
  /// row when it does.
  private func heldElsewhere(_ session: Session) -> Bool {
    guard let dir = lockFile(of: session), case .held(let pid) = readLock(dir), !isOurs(pid)
    else { return false }
    store.reconcile(
      session.microspaceID,
      with: conversations(
        of: session.microspaceID, at: store.microspace(session.microspaceID)!.url!
      ).filter { !$0.isFileConversation },
      isOurs: isOurs)
    return true
  }

  /// Starts an inactive conversation's session: MICA resumes it by name. Refused, with
  /// an alert, when another app holds it (MICA would refuse it too). True once started.
  /// `liftStop` lifts the agent's stop as the harness starts it (macs-10).
  @discardableResult
  func startConversation(
    _ id: Session.ID, quietly: Bool = false, selecting: Bool = true, liftStop: Bool = false
  ) -> Bool {
    guard let session = store.session(id), session.state == .inactive,
      let microspace = store.microspace(session.microspaceID)
    else { return false }
    // A copy of a package shares its original's stamp, so starting it would start the
    // original (arch 20261128000245): it is reached by its menu's actions alone.
    if session.packageNotice == .copy {
      if !quietly {
        alert = AppAlert(
          title: "\(session.title) can't be started",
          message: AppModel.copyNote)
      }
      return false
    }
    // A conversation the window's harness runs (started for mail) is held by it, not by
    // another app: the pane attaches to it. A package agent's lock is the harness's word.
    let packageHeld = session.package != nil && session.activeElsewhere
    if session.harnessRun == nil, packageHeld || heldElsewhere(session) {
      if !quietly {
        alert = AppAlert(
          title: "\(session.title) is active in another app",
          message: "Another app (fx-microscope or a terminal) is running this agent. "
            + "Stop it there to work on it here.")
      }
      return false
    }
    store.markStarting(id)
    guard let ready = store.session(id) else { return false }
    if liftStop { liftStopOnStart.insert(id) }
    defer { liftStopOnStart.remove(id) }
    attachPane(to: ready, in: microspace)
    if selecting { select(id) } else { syncAttention() }
    return true
  }

  /// A `macs` handoff inside this window's macrospace: `path` (the root or below) picks
  /// the microspace holding it. With a conversation, that conversation's row is selected
  /// and started; otherwise the
  /// microspace's work resumes as a bare `mica` would: its live session here if it has
  /// one, else its most recently active conversation no one holds, else a new one.
  func openPath(_ path: URL, conversation: String? = nil) {
    let target = Self.openTarget(path)
    guard let microspace = microspace(containing: target) else {
      if conversation != nil {
        alert = AppAlert(
          title: "Not in a microspace",
          message: "“\(target.lastPathComponent)” isn't inside any of \(displayName)'s microspaces.")
      }
      return
    }
    if conversation == nil, target.pathExtension == SidebarFiles.packageExtension {
      openPackage(target, in: microspace.id)
      return
    }
    // Before the listing, the microspace has no rows: it would look empty, and a new agent
    // would start beside the ones on disk (085515). The open waits for the listing.
    if awaitsAgentListing(microspace.id) {
      pendingOpens.append(
        PendingOpen(
          window: macroWindow, microspace: microspace.id, path: path, conversation: conversation))
      windowLog.info(
        "open of \(target.lastPathComponent) waits for \(microspace.title)'s agents to be listed")
      startHarnessForListing()
      return
    }
    if let conversation {
      guard let row = conversationRow(named: conversation, in: microspace.id) else {
        alert = AppAlert(
          title: "No such agent",
          message: "\(microspace.title) has no agent called “\(conversation)”.")
        return
      }
      if row.state == .inactive { startConversation(row.id) } else { select(row.id) }
      return
    }
    resumeWork(in: microspace.id)
  }

  /// The microspace where `openPath(path, conversation:)` would make an agent active,
  /// starting a conversation or resuming work with none live; nil when it would make none
  /// active (it selects one, opens a package's row, or finds nothing). The open URL asks
  /// first when it would (205002).
  func microspaceStartingAgent(opening path: URL, conversation: String?) -> MicroSpace? {
    let target = Self.openTarget(path)
    guard let microspace = microspace(containing: target) else { return nil }
    if conversation == nil, target.pathExtension == SidebarFiles.packageExtension { return nil }
    if let conversation {
      let row = conversationRow(named: conversation, in: microspace.id)
      return row?.state == .inactive ? microspace : nil
    }
    let live = store.sessions(in: microspace.id).contains {
      $0.kind == .microAgent && $0.state.isLive
    }
    return live ? nil : microspace
  }

  /// The folder `openPath` opens for `path`: the path itself, or a file's folder, as the
  /// shim does.
  private static func openTarget(_ path: URL) -> URL {
    let target = path.standardizedFileURL.resolvingSymlinksInPath()
    var isDirectory: ObjCBool = true
    if FileManager.default.fileExists(atPath: target.path, isDirectory: &isDirectory),
      !isDirectory.boolValue
    {
      return target.deletingLastPathComponent()
    }
    return target
  }

  /// The selection as this Mac's settings keep it: the microspace's path and, for a
  /// conversation's row, the conversation; or the place the detail shows, a file's by its
  /// path (macs-7). Nil when nothing is selected.
  var selectionToSave: MacroSpaceSettings.Selection? {
    let place = currentPlace
    switch place {
    case .macromail: return .init(place: .macromail)
    case .audit: return .init(place: .audit)
    case .resuming: return .init(place: .resuming)
    case .pacer: return .init(place: .pacer)
    case .providers: return .init(place: .providers)
    case .mcpServers: return .init(place: .mcpServers)
    case .location: return .init(place: .location)
    case .defaultProvider: return .init(place: .defaultProvider)
    case .file(let file, _):
      guard let path = store.microspace(file.microspaceID)?.url?.path else { return nil }
      return .init(microspace: path, place: .file, file: file.path)
    case nil where macroWindow.pendingPlace == .audit:
      // Still waiting for the harness: the trail is what was chosen.
      return .init(place: .audit)
    case nil:
      // A file waiting for viewers (item 133304): a window saved before the harness's hello
      // keeps it for the next launch.
      guard case .file(let file, _)? = macroWindow.pendingPlace else { break }
      guard let path = store.microspace(file.microspaceID)?.url?.path else { return nil }
      return .init(microspace: path, place: .file, file: file.path)
    default: break
    }
    guard let session = store.selectedSession,
      let path = store.microspace(session.microspaceID)?.url?.path
    else { return nil }
    // A folder agent not yet running names its package path as its conversation: its listed
    // stamp is what a restore matches (142505).
    let conversation =
      session.package != nil && session.announcedStamp == nil
      ? (session.listedStamp ?? session.conversationID) : session.conversationID
    // The agent's selected shell, or the saved one still waiting to be listed (042429).
    let shell = [macroWindow.panels.selectedShell, macroWindow.pendingShell]
      .compactMap { $0 }.first { $0.owner == session.id }?.name
    return .init(
      microspace: path, conversation: session.kind == .microAgent ? conversation : nil,
      shell: session.kind == .microAgent ? shell : nil)
  }

  /// Puts back a saved selection without starting anything: the conversation's row (or
  /// the microspace's first) is selected, and an inactive one stays inactive. A place of
  /// the window's own is shown again; a file's viewer is opened again, as Back opens one
  /// (macs-7), if it is still there; a file since deleted puts back the microspace's row.
  /// The Audit trail waits for the harness to serve the log (`pendingPlace`), and a file
  /// for it to offer viewers (item 133304, `settlePendingFiles`). A service
  /// whose row Show Services hides selects the list's root row instead (item 133730).
  func restoreSelection(_ saved: MacroSpaceSettings.Selection) {
    macroWindow.pendingPlace = nil
    macroWindow.pendingShell = nil
    if let place = saved.place, place != .file {
      if macroWindow.showsServices {
        restorePlace(place)
      } else {
        selectListRootRow()
      }
      return
    }
    guard let microspace = saved.microspace else { return }
    let id = MicroSpace(url: URL(fileURLWithPath: microspace)).id
    guard let found = store.microspace(id) else { return }
    if saved.place == .file, let file = saved.file, let folder = found.url,
      FileManager.default.fileExists(atPath: folder.appendingPathComponent(file).path)
    {
      let place = Place.file(FilePlace(microspaceID: id, path: file), front: nil)
      // At launch the window restores before the harness's hello: a viewer would be
      // refused, so the file waits (item 133304).
      guard offersViewers else {
        macroWindow.pendingPlace = place
        return
      }
      if showPlace(place) { return }
    }
    if let conversation = saved.conversation, let row = conversationRow(named: conversation, in: id) {
      select(row.id)
      if let name = saved.shell {
        let place = ShellPlace(owner: row.id, name: name)
        if shells(of: row.id)?.shell(name) != nil {
          selectShell(place)
        } else {
          // Not listed yet (at launch the harness hasn't answered): put back when it is.
          macroWindow.pendingShell = place
        }
      }
    } else {
      // The record is held until the microspace is listed (macs-3), so a conversation not
      // found here is gone: its microspace's row stands in, and the log says so.
      if saved.conversation != nil {
        windowLog.info("window restore: the saved agent is no longer listed; selecting its microspace")
      }
      selectMicroSpace(id)
    }
  }

  /// Shows a saved place of the window's own, when it can be shown.
  private func restorePlace(_ place: MacroSpaceSettings.Selection.Place) {
    switch place {
    case .macromail: selectMacromail()
    case .audit:
      if offersAudit { selectAudit() } else { macroWindow.pendingPlace = .audit }
    case .resuming: selectResuming()
    case .pacer: if showsPacer { selectPacer() }
    case .providers: selectProviders()
    case .mcpServers: selectMcpServers()
    case .location: selectLocation()
    case .defaultProvider: if canGo(.defaultProvider) { selectDefaultProvider() }
    case .file: break
    }
  }

  /// The bare-launch rule (see `openPath`).
  func resumeWork(in id: MicroSpace.ID) {
    let rows = store.sessions(in: id)
    let name = store.microspace(id)?.title ?? "?"
    if let live = rows.first(where: { $0.kind == .microAgent && $0.state.isLive }) {
      windowLog.info("open of \(name): selects its live agent")
      select(live.id)
    } else if let idle = rows.first(where: {
      $0.kind == .microAgent && $0.state == .inactive && !$0.activeElsewhere
    }), startConversation(idle.id, quietly: true) {
      windowLog.info("open of \(name): starts its agent \(idle.stamp ?? "-")")
    } else if listingFailed(id) {
      // Its packages went unlisted: a new agent could stand beside them (091747).
      windowLog.info("open of \(name): its agents couldn't be listed (\(rows.count) rows); starts none")
    } else {
      windowLog.info("open of \(name): no agent listed to resume (\(rows.count) rows); starts a new one")
      newSession(in: id)
    }
  }

  /// The deepest microspace holding `path`.
  func microspace(containing path: URL) -> MicroSpace? {
    store.microspaces.filter { microspace in
      guard let base = microspace.url?.path else { return false }
      return path.path == base || path.path.hasPrefix(base + "/")
    }.max { ($0.url?.path.count ?? 0) < ($1.url?.path.count ?? 0) }
  }

  /// A conversation row by any name MICA accepts here: the full id, its stamp, or its
  /// short ID (the slug, or the stamp's time); a package agent's by its listed stamp, short
  /// id and slug too, since its id is its package's path (macs-11; the stamp, macs-9).
  func conversationRow(named name: String, in id: MicroSpace.ID) -> Session? {
    store.sessions(in: id).first { session in
      guard session.kind == .microAgent, let conversation = session.conversationID else {
        return false
      }
      return Conversation.same(conversation, name) || conversation == name
        || Conversation.shortID(of: conversation) == name
        || session.conversationShortID == name || session.conversationSlug == name
        || session.stamp == name
        || session.announcedConversation == name
    }
  }

  /// Agent › Stop Now (⌥⌘. since 034812; Stop Session on ⇧⌘. from v1.29.3, Close Session on
  /// ⌘W before): a live session asks first
  /// (`confirm`, the modal alert by default), an exited one stops without asking. Nothing
  /// is remembered — a refusal leaves the session for next time. A conversation's row
  /// stays, inactive (restructuring 9): the conversation is still on disk; only its
  /// session ends. A shell's row, and a fresh session MICA never named, go. An inactive
  /// row has nothing to stop.
  func stopSession(
    _ id: Session.ID,
    confirm: @escaping @MainActor (StopSessionQuestion) -> Bool = confirmSessionEnd
  ) {
    guard let session = store.session(id), session.state != .inactive else { return }
    guard
      !session.state.isLive
        || confirm(StopSessionQuestion.session(session.title))
    else { return }
    endAsStopped(session)
  }

  /// Another client stopped the session (the harness's `stopped` end: the phone's close;
  /// item 20261121102005): it ends as Stop Session ends it, a conversation's row
  /// inactive, not exited.
  func stoppedElsewhere(_ id: Session.ID) {
    guard let session = store.session(id), session.state != .inactive else { return }
    endAsStopped(session)
  }

  /// A Stop's ending: the pane goes, and the row goes inactive (a conversation's) or goes.
  private func endAsStopped(_ session: Session) {
    let id = session.id
    if let pane = panes.removeValue(forKey: id) {
      if let pid = pane.processID { endedPIDs.insert(pid) }
      pane.terminate()
    }
    forgetRestart(id)
    notifier?.withdraw(id)
    if session.isConversationRow {
      store.markInactive(id)
      // The disk names it as it stands now (a rename while it ran included).
      refreshConversations(in: [session.microspaceID])
    } else {
      store.removeSession(id)
    }
    syncAttention()
  }

  /// The session's MICA deleted its own conversation (`/delete-convo` on the current
  /// one; fx-macroharness 1.1.0 ends the session with `conversation-deleted`; the human, 11
  /// Nov): the row goes, as a shell's does on Stop, with no ended state and no Restart
  /// (it could only bring back a conversation that's gone). Its pane goes with it. A
  /// selected row hands the selection to its microspace's row. Nothing starts in its place, and nothing notifies. The disk
  /// listing can't bring it back: the conversation's directory is gone.
  func conversationDeleted(_ id: Session.ID) {
    guard let session = store.session(id) else { return }
    let wasSelected = sidebarSelection == AnyHashable(id)
    if let pane = panes.removeValue(forKey: id) {
      if let pid = pane.processID { endedPIDs.insert(pid) }
      pane.terminate()
    }
    awaitingConversation.remove(id)
    forgetRestart(id)
    notifier?.withdraw(id)
    store.removeSession(id)
    if wasSelected {
      selectTreeRow(microspaceKey(session.microspaceID) ?? MacroSpaceTree.rootKey)
    }
    refreshConversations(in: [session.microspaceID])
  }

  func stopSelectedSession(
    confirm: @escaping @MainActor (StopSessionQuestion) -> Bool = confirmSessionEnd
  ) {
    if let id = store.selectedSessionID { stopSession(id, confirm: confirm) }
  }

  // MARK: Pausing

  /// Pause applies: an agent session idle at its prompt, so Pause can send its three
  /// blank Enters (`ProtocolPane.pause`: the harness's `pause` for a harness session).
  func canPauseSession(_ id: Session.ID) -> Bool {
    (pane(for: id) as? ProtocolPane)?.canPause == true
  }

  /// Pauses one session, as three blank Enters at its prompt would. False when Pause
  /// doesn't apply.
  @discardableResult
  func pauseSession(_ id: Session.ID) -> Bool {
    (pane(for: id) as? ProtocolPane)?.pause() == true
  }

  /// An agent session that is paused (MICA away): Pause's place in its menus says
  /// Unpause.
  func isSessionPaused(_ id: Session.ID) -> Bool {
    (pane(for: id) as? ProtocolPane)?.isPaused == true
  }

  /// Unpause applies: a paused agent session whose harness (or MICA) offers `unpause`.
  func canUnpauseSession(_ id: Session.ID) -> Bool {
    (pane(for: id) as? ProtocolPane)?.canUnpause == true
  }

  /// Brings a paused agent session back to idle at its prompt; no turn starts. False
  /// when Unpause doesn't apply. `liftStop` lifts the agent's stop too (macs-10).
  @discardableResult
  func unpauseSession(_ id: Session.ID, liftStop: Bool = false) -> Bool {
    (pane(for: id) as? ProtocolPane)?.unpause(liftStop: liftStop) == true
  }

  /// The sessions Pause Inactive Sessions would pause: agent sessions idle at MICA's
  /// prompt, in one microspace or (nil) the whole macrospace. Working sessions, open
  /// approvals and questions, and the already paused are left alone. The harness checks
  /// an agent again: a `pause` it refuses was for a session that wasn't inactive.
  func inactiveSessionIDs(in microspace: MicroSpace.ID? = nil) -> [Session.ID] {
    let scope = microspace.map { [$0] } ?? store.microspaces.map(\.id)
    return scope.flatMap { store.sessions(in: $0) }
      .map(\.id).filter(canPauseSession)
  }

  /// Pauses every inactive session in one microspace or (nil) the whole macrospace;
  /// returns how many pauses started.
  @discardableResult
  func pauseInactiveSessions(in microspace: MicroSpace.ID? = nil) -> Int {
    inactiveSessionIDs(in: microspace).filter(pauseSession).count
  }

  // MARK: Restarting a session in place

  /// Restart a session without closing its row (the human, 12 Oct; for MICA upgrades,
  /// config changes, and a session dropped off the network — "Exited (255)"). The
  /// conversation is kept: the new process resumes it by ID, read fresh from the live
  /// title (a `/switch-convo` mid-session beats the save-time ID). A live session must
  /// exit first — MICA locks a conversation to one running agent — so this asks first,
  /// then terminates and relaunches on the exit event; an exited session relaunches at
  /// once. The row keeps its identity, ordinal, name and place; the pane is reset, so a
  /// MICA session's history is what MICA replays on resume and a shell starts empty.
  func restartSession(
    _ id: Session.ID, liftStop: Bool = false,
    confirm: @escaping @MainActor (RestartSessionQuestion) -> Bool = confirmRestart
  ) {
    restart(id, liftStop: liftStop, confirm: confirm)
  }

  /// Restart applies, as a row's context menu offers it: a session that has started
  /// here (live or ended, not an inactive conversation), with a pane, and not already
  /// restarting. File › Restart Session asks it for the open session.
  func canRestartSession(_ id: Session.ID) -> Bool {
    guard let session = store.session(id), session.state != .inactive else { return false }
    return panes[id] != nil && !restarting.contains(id)
  }

  /// Starts a restart and says how it went: nil for an unknown session, false when one
  /// is already in progress (or the confirm said no), true once it has begun. `liftStop`
  /// lifts the agent's stop as the fresh process starts (macs-10).
  @discardableResult
  func restart(
    _ id: Session.ID, liftStop: Bool = false,
    confirm: @MainActor (RestartSessionQuestion) -> Bool
  ) -> Bool? {
    guard let session = store.session(id), panes[id] != nil else { return nil }
    guard !restarting.contains(id) else { return false }
    // A live session asks first; an ended one (no question) restarts at once.
    if session.state.isLive,
      let question = RestartSessionQuestion.session(
        AttachedFile.agentName(of: session), status: session.status),
      !confirm(question)
    {
      return false
    }
    let wasLive = session.state.isLive
    // The hub's restart where it offers one (122248): the agent restarts in place, its
    // queued lines moving to the new session, and the pane follows the handover.
    if wasLive, let handle = hubRestart(of: id) {
      handle.restartAgent(liftStop: liftStop) { [weak self] message in
        (self?.panes[id] as? ProtocolPane)?.transcript.note("Restart refused: \(message).")
      }
      return true
    }
    if liftStop { liftStopOnStart.insert(id) }
    store.prepareRestart(id)
    if wasLive {
      // The exit event drives the relaunch (handle(.exited)); until it arrives the pane
      // is mid-teardown and starting a second process in it would be a corruption.
      restarting.insert(id)
      panes[id]?.terminate()
      watchRestart(id)
    } else {
      startRestartedPane(id)
    }
    return true
  }

  /// The hub handle of a running agent session whose hub offers `restart-agent` for it
  /// (`restart-folder-agent`); nil for a shell, an older hub, or no harness. Without it,
  /// Restart ends the pane's session and launches again, and the hub drops its queue.
  private func hubRestart(of id: Session.ID) -> HarnessSessionHandle? {
    guard let handle = panes[id]?.harness, handle.hubOffersAgentRestart else { return nil }
    return handle
  }

  /// The sessions awaiting their exit event before relaunch (see `restartSession`).
  @ObservationIgnored private(set) var restarting: Set<Session.ID> = []

  /// The sessions whose next harness `start` lifts their stop (macs-10): a confirmed Start,
  /// or a confirmed Restart until its fresh process starts. `harnessChannel` takes it.
  @ObservationIgnored var liftStopOnStart: Set<Session.ID> = []
  /// The file the agent `newSession` is starting is attached to, with its view (103935's
  /// Start an agent on this file): read by its start (`harnessChannel`), then cleared.
  @ObservationIgnored var startingOnFile: FileStart?
  /// The new agents macs started, whose row the listing hasn't brought yet: each opens its
  /// name field when its node arrives (`openNameFieldOfNewAgents`, 142506).
  @ObservationIgnored var newAgentsAwaitingRow: Set<Session.ID> = []
  /// The new agents with no stamp yet that a row has had as a column (153923), by session:
  /// `rekeyNewAgents` gives those rows the stamp's key too, shown or not, with no scan of
  /// every row.
  @ObservationIgnored var newAgentsInRows: Set<String> = []
  /// The files that had a live attached agent at the store's last change
  /// (`closeEditorsOfStoppedAgents`).
  @ObservationIgnored var liveAttachedFiles: Set<FilePlace> = []
  /// The agents a file's Start began, with the view whose strip shows it: until each
  /// attaches, or is refused (`fileStartRefused`).
  @ObservationIgnored var fileStarts: [Session.ID: ViewerSession.ID] = [:]

  /// How long a restart waits for the old process's exit event. The SwiftTerm pane
  /// escalates to SIGKILL after half a second, so the event is normally prompt; past
  /// this the row reads as ended (restart it again) instead of "Starting" forever.
  @ObservationIgnored var restartTimeout: Duration = .seconds(5)

  /// Gives up on a restart whose exit event never came (review ISSUE-013).
  private func watchRestart(_ id: Session.ID) {
    Task { @MainActor [weak self, restartTimeout] in
      try? await Task.sleep(for: restartTimeout)
      guard let self, self.restarting.remove(id) != nil else { return }
      self.liftStopOnStart.remove(id)
      self.store.markExited(id, code: nil)
      self.syncAttention()
    }
  }

  /// Forgets a closing session's pending restart, if any.
  private func forgetRestart(_ id: Session.ID) {
    restarting.remove(id)
    liftStopOnStart.remove(id)
    awaitingConversation.remove(id)
    // A stop or close is the user's, not a failed start: no alert when its exit follows.
    newAgentsAwaitingRow.remove(id)
  }

  /// Launches the fresh process of a restarted session in its reset pane. Nothing
  /// launches once the microspace is gone (never a fallback directory).
  private func startRestartedPane(_ id: Session.ID) {
    defer { liftStopOnStart.remove(id) }
    guard let session = store.session(id), let pane = panes[id],
      let microspace = store.microspace(session.microspaceID)
    else { return }
    // The view is reused across the restart: reset it first (the old screen is the dead
    // process's; a resumed MICA conversation replays itself).
    pane.reset()
    startProcess(in: pane, for: session, in: microspace, resume: store.resume(of: id))
  }

  /// Routes `pane`'s events to session `id` — only while it is still that session's pane
  /// (review 2026-10-20 ISSUE-010): a replaced pane's stray events, a late `.exited`
  /// above all, are dropped instead of marking the new process exited or consuming a
  /// later restart.
  private func route(_ pane: SessionPane, for id: Session.ID) {
    pane.onEvent = { [weak self, weak pane] event in
      guard let self, let pane, self.panes[id] === pane else { return }
      self.handle(event, from: id)
    }
  }

  // MARK: Launching, and a saved conversation that's gone

  /// The MICA sessions launched into a saved conversation that haven't yet heard
  /// `conversation-changed` from it: an exit with code 2 before then means MICA found
  /// no conversation by that name (deleted, say) and opened nothing.
  @ObservationIgnored private(set) var awaitingConversation: Set<Session.ID> = []

  /// Every launch goes through here, so a resume is tracked until MICA confirms it.
  private func startProcess(
    in pane: SessionPane, for session: Session, in microspace: MicroSpace,
    resume: LaunchCommand.Resume
  ) {
    if session.kind == .microAgent, resume.conversation != nil {
      awaitingConversation.insert(session.id)
    } else {
      awaitingConversation.remove(session.id)
    }
    pane.agentChannel = harnessChannel(for: session, in: microspace, resume: resume)
    let command = launch(session.kind, microspace, resume)
    // A plain folder's MICA runs anonymously (the harness's does so of itself).
    let plain = session.kind == .microAgent && isPlainFolder(microspace.id)
    pane.start(plain ? command.anonymous() : command)
  }

  /// MICA refuses a launch name that matches no conversation: `[ERROR: no conversation
  /// matching '…']` on stderr, exit 2, no `conversation-changed` (fx-microharness
  /// 2d9b464), and advises relaunching with `-`. This does that once, in the same row,
  /// with a note under MICA's own error; the fresh launch passes `-`, so a second
  /// failure ends the row as usual and can't loop. Any other exit, or one after MICA
  /// announced a conversation, is left alone, so real errors still show.
  private func startFreshIfConversationGone(_ id: Session.ID, code: Int32?) -> Bool {
    guard awaitingConversation.remove(id) != nil, code == 2, let pane = panes[id],
      let microspace = store.session(id).flatMap({ store.microspace($0.microspaceID) })
    else { return false }
    // 220501: with the package on disk, exit 2 is MICA's refusal (in use, a copy), not a
    // lost conversation: no fresh agent. The pane shows MICA's reason (on stderr).
    if let row = store.session(id), let url = packageURL(of: row),
      FileManager.default.fileExists(atPath: url.path)
    {
      log.warning(
        "agent \(logName(of: id)): exit 2 with its package on disk (\(url.path)): a refused start, not a lost conversation"
      )
      // The agent runs elsewhere (the first of two starts, a queue start, the phone): the
      // row ends as a Stop ends it, and takes the running mark from the hub's list.
      if let harness = windowHarness,
        harness.agents.values.contains(where: {
          microspaceID(atHarnessLocation: $0.location, in: harness) == row.microspaceID
            && navRow(ofHarnessSession: $0.session, in: row.microspaceID)?.id == id
        })
      {
        endAsStopped(row)
        // The row is inactive now: the registry pass gives it its running mark.
        harnessRegistryChanged()
        return true
      }
      return false
    }
    store.prepareFreshConversation(id)
    guard let session = store.session(id) else { return false }
    pane.note("MICA couldn't open the saved conversation, so this agent starts a new one.")
    startProcess(in: pane, for: session, in: microspace, resume: store.resume(of: id))
    return true
  }

  /// Relaunches `id` if its exit was a restart's; false for an ordinary exit.
  private func relaunchIfRestarting(_ id: Session.ID) -> Bool {
    guard restarting.remove(id) != nil else { return false }
    startRestartedPane(id)
    return true
  }

  /// MicroSpace-level close: asks once when any of its sessions is live (the question
  /// names the microspace and the live count), never when they've all exited.
  func closeMicroSpace(
    _ id: MicroSpace.ID,
    confirm: @escaping @MainActor (StopSessionQuestion) -> Bool = confirmSessionEnd
  ) {
    let live = store.sessions(in: id).count(where: \.state.isLive)
    guard
      live == 0
        || confirm(
          StopSessionQuestion.microspace(store.microspace(id)?.title ?? "", liveCount: live))
    else { return }
    for sessionID in store.closeMicroSpace(id) {
      panes.removeValue(forKey: sessionID)?.terminate()
      forgetRestart(sessionID)
      notifier?.withdraw(sessionID)
    }
    syncAttention()
  }

  func closeCurrentMicroSpace(
    confirm: @escaping @MainActor (StopSessionQuestion) -> Bool = confirmSessionEnd
  ) {
    if let id = currentMicroSpaceID { closeMicroSpace(id, confirm: confirm) }
  }

  /// File › Close Macrospace: the document IS the window, so this is the close button —
  /// the same flow (the save-changes question, then the end-sessions one), via the close
  /// button the window already has.
  func closeMacroSpace() {
    NSApp.keyWindow?.performClose(nil)
  }

  /// Selects a session; the sidebar and notification clicks come through here. `fronting`
  /// (a click on the agent's own row, 110708) brings its conversation in front of the row, so
  /// a console shown earlier doesn't stay up; a notification or `selectShell` leaves the front.
  func select(_ id: Session.ID?, fronting: Bool = false) {
    // An agent another window shows is selected here too (085219): this window shows a
    // placeholder with a button that brings that window forward, and never jumps there.
    let window = macroWindow
    window.selectedServicesGroup = nil
    window.show(.session)
    leaveShell()
    window.selectedOrphan = nil
    window.selectedTreeKey = nil
    store.select(id)
    // Opening a conversation the harness runs unwatched (started for mail) attaches to
    // it: it is already running, so there is nothing to Start.
    if let id, store.session(id)?.harnessRun != nil {
      startConversation(id, quietly: true, selecting: false)
    }
    // An attached agent shows beside its file (084222): its file's view comes up, with the
    // agent's transcript in the column, and the agent stays selected underneath.
    if let id { showAttachedFile(ofSession: id) }
    placeSidePanel()
    if fronting, id != nil, let row = selectedRow, row.index(of: .conversation) != nil,
      row.columns[row.frontIndex].content != .conversation
    {
      showInRow(.conversation)
    }
    reseatFreedSelections()
    syncAttention()
  }

  func selectMicroSpace(_ id: MicroSpace.ID) {
    let window = macroWindow
    window.selectedServicesGroup = nil
    window.show(.session)
    leaveShell()
    store.selectMicroSpace(id)
    placeSidePanel()
    syncAttention()
  }

  /// Shows the Mailer's pane (the sidebar row, a held message's notification).
  func selectMacromail() {
    if revealElsewhere(.item(.macromail)) { return }
    let window = macroWindow
    window.selectedServicesGroup = nil
    window.show(.macromail)
    leaveShell()
    window.selectedOrphan = nil
    window.selectedTreeKey = nil
    // Its row is in the macrospace's Services group: a closed group and root open.
    revealServiceRow(.macrospace)
    revealCount += 1
    placeSidePanel()
    syncAttention()
  }

  /// Shows a viewer in the detail column (nil: back to what was under it), leaving the
  /// selected session selected underneath. `AppModel+Viewers.swift` reveals its row.
  func setSelectedViewer(_ id: ViewerSession.ID?) {
    let window = macroWindow
    guard let id else {
      window.dropViewer()
      leaveShell()
      placeSidePanel()
      return syncFocus()
    }
    window.show(.viewer(id))
    leaveShell()
    window.selectedServicesGroup = nil
    window.selectedOrphan = nil
    window.selectedTreeKey = nil
    placeSidePanel()
    syncAttention()
  }

  /// Shows an orphaned file conversation's transcript in the detail column (v1.104.0),
  /// leaving the selected session selected underneath, as a viewer does.
  func selectOrphan(_ orphan: FileOrphan) {
    let window = macroWindow
    window.selectedServicesGroup = nil
    window.show(.session)
    setSelectedViewer(nil)
    window.selectedTreeKey = nil
    window.selectedOrphan = orphan
    revealCount += 1
    placeSidePanel()
  }

  /// Coming back to the app means the selected session has now been seen.
  func appDidBecomeActive() {
    // Another app may have started or ended a session meanwhile: re-read the locks.
    refreshConversations()
    // A package may have been moved, copied or made in the Finder meanwhile: rescan the
    // microspaces whose folders changed (and all, every ten minutes).
    rescanPackages(onlyChanged: true)
  }

  /// Reveals a directory in Finder with it selected. Local only: a remote path is not
  /// revealable on this Mac. This is the microspace row/header and the session rows.
  static func revealInFinder(_ url: URL) {
    guard runsHarnesses() else { return }  // a test run never touches the Mac's apps (085937)
    NSWorkspace.shared.activateFileViewerSelecting([url])
  }

  /// The URL Show in Finder selects for a session: a local session's CURRENT
  /// directory when it has reported one (a shell's cwd, or an agent session's chosen
  /// subdirectory — verified to exist so a since-deleted directory falls back), else its
  /// microspace's directory (also existence-checked — a deleted microspace reveals
  /// nothing). Nil for a remote session (nothing here to reveal) or when nothing exists.
  func finderTarget(for sessionID: Session.ID) -> URL? {
    guard let session = store.session(sessionID), let microspace = store.microspace(session.microspaceID)
    else { return nil }
    if let reported = session.currentDirectory ?? session.savedDirectory, Self.isDirectory(reported) {
      return URL(fileURLWithPath: reported, isDirectory: true)
    }
    guard let url = microspace.url, Self.isDirectory(url.path) else { return nil }
    return url
  }

  static func isDirectory(_ path: String) -> Bool {
    var isDirectory: ObjCBool = false
    return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
  }

  /// What Show in Finder selects for a session (macs-40, 105507): an agent's package folder,
  /// `<slug>.agent`, selected in its parent folder; an old-store agent's home folder. A
  /// package path may be absolute, as `AgentPackageOpen` accepts it. A shell, an agent with
  /// neither, or one whose folder isn't on disk: `finderTarget`. Nil where nothing local
  /// exists.
  func revealTarget(for sessionID: Session.ID) -> URL? {
    guard let session = store.session(sessionID), session.kind == .microAgent,
      let root = store.microspace(session.microspaceID)?.url, root.isFileURL,
      let place = session.package ?? session.home
    else { return finderTarget(for: sessionID) }
    let url =
      place.hasPrefix("/")
      ? URL(fileURLWithPath: place, isDirectory: true).standardizedFileURL
      : root.appendingPathComponent(place, isDirectory: true).standardizedFileURL
    return directoryExists(url) ? url : finderTarget(for: sessionID)
  }

  /// Show in Finder for a session (a multi-selection's, a row's, File › Show in Finder):
  /// an agent's package (see `revealTarget`), a shell's working directory.
  func openSessionInFinder(_ id: Session.ID) {
    guard let url = revealTarget(for: id) else { return }
    showInFinder(url)
  }

  /// Show in Finder for a microspace (a multi-selection's): its directory; local only.
  func openMicroSpaceInFinder(_ id: MicroSpace.ID) {
    guard let url = store.microspace(id)?.url else { return }
    Self.revealInFinder(url)
  }

  /// "Open with Default App" on a session row: its working directory (see
  /// `finderTarget`), opened as a double-click in the Finder would (the human, 22 Nov);
  /// nothing for a remote session, where no local path can be meant.
  func openSessionInDefaultApp(_ id: Session.ID) {
    guard let url = finderTarget(for: id) else { return }
    openInDefaultApp(url)
  }

  /// "Open with Default App" on a microspace row or header: its root folder; local only.
  func openMicroSpaceInDefaultApp(_ id: MicroSpace.ID) {
    guard let url = store.microspace(id)?.url, url.isFileURL else { return }
    openInDefaultApp(url)
  }

  /// Terminates every process; called when the app quits (and a window closes). The
  /// pids of the processes it ended, so quit can wait them out (`ChildReaper`).
  ///
  /// How the harness's sessions end when `shutDown` runs.
  enum SessionEnd {
    /// The app is quitting: the harness's sessions are released first
    /// (`WindowHarness.releaseSessions()`), so no `detach` or `stop` is queued at all (the
    /// mover's included, which `macromail.shutDown()` would otherwise stop), and the
    /// harness sees only the end of its input: its agents resume after a relaunch (and
    /// mail wakes them).
    case quit
    /// The human closed the window: the harness cannot tell that from a quit on the wire, so
    /// each agent session of the window is stopped, not detached
    /// (`WindowHarness.stopAgentsThenShutDown`), the answers are waited for (a few
    /// seconds at most), and only then is the harness's stdin closed: the harness does
    /// not resume what was stopped.
    case windowClose
  }

  /// Terminates every process; called when the app quits (`.quit`) and when a window
  /// closes (`.windowClose`; it is safe to call twice). Every caller says which. The pids of the processes it ended, so quit can wait them out
  /// (`ChildReaper`). Other panes are terminated as before.
  @discardableResult
  func shutDown(_ end: SessionEnd) -> [pid_t] {
    // First, for either: the sessions are released (or stopped) before anything else
    // closes a handle, `macromail.shutDown()` ending the mover's included.
    // Every editor saves first, its frame sent ahead of the release (macs-33).
    saveEditors()
    var harnessPID: pid_t?
    switch end {
    case .quit: windowHarness?.releaseSessions()
    case .windowClose: harnessPID = windowHarness?.stopAgentsThenShutDown()
    }
    let pids =
      panes.values.compactMap(\.processID) + [macromail.shutDown()].compactMap { $0 }
    for pane in panes.values {
      pane.onEvent = nil
      pane.terminate()
    }
    panes.removeAll()
    // Closing its stdin stops the harness and whatever it still runs (a window close's,
    // once its stops are answered).
    if end == .quit { harnessPID = windowHarness?.shutDown() }
    return pids + [harnessPID].compactMap { $0 }
  }

  // MARK: Menu state

  /// A pane's whole history as text — a terminal's buffer escape-decoded, scrollback
  /// included, or a protocol session's transcript — or nil when the pane keeps none
  /// (the fakes in tests). Feeds the phone's screen view.
  func paneScreenText(for id: Session.ID) -> String? {
    if let screenReader { return screenReader(id) }
    return panes[id]?.historyText
  }

  /// Any change to the store's shape — microspaces, sessions, selection — refreshes the
  /// menu snapshot and tells the window manager (the per-Mac selection). Observation tracking funnels every
  /// mutation, now and in future code, through `storeChanged`; nothing else needs to
  /// remember to call in.
  ///
  /// Started again when a window opens or closes (macs-19), as it reads every window's
  /// selection; only the newest observation acts (`storeObservation`).
  private func observeStore() {
    storeObservation &+= 1
    let generation = storeObservation
    withObservationTracking {
      _ = store.microspaces
      _ = store.sessions
      for window in macroWindows { _ = window.selectedSessionID }
    } onChange: { [weak self] in
      MainActor.assumeIsolated {
        guard let self, generation == self.storeObservation else { return }
        self.storeChanged()
      }
    }
  }

  /// The newest store observation; an older one that fires does nothing.
  @ObservationIgnored private var storeObservation = 0

  private func storeChanged() {
    // The observation fires as the change begins; the microspaces are compared once it
    // has landed.
    DispatchQueue.main.async { [weak self] in self?.syncMacromailMicrospaces() }
    // A new agent's stamp may have arrived: its place takes the stamp's key (macs-21).
    DispatchQueue.main.async { [weak self] in self?.rekeyNewAgents() }
    // An agent attached or detached: its place shows its file's view, or leaves it (macs-30);
    // an attached agent gone inactive closes its file's hidden editors (103935); and the
    // windows' records are saved. Only when what they read changed (115118).
    DispatchQueue.main.async { [weak self] in self?.storeShapeMayHaveChanged() }
    // The menus show the key window's state, worked out once the change has landed and
    // any `within` for another window has ended (macs-19), from the window active then.
    DispatchQueue.main.async { [weak self] in self?.refreshMenuState() }
    observeStore()
  }

  /// What the attached files and the windows' records read from the store (115118): the
  /// microspaces, each window's selection, and each session's place, state, conversation,
  /// folder and file. A title, an activity or progress changes none of it.
  struct StoreShape: Equatable {
    struct Row: Equatable {
      let id: Session.ID
      let microspace: MicroSpace.ID
      let state: Session.State
      let conversation: String?
      let directory: String?
      let attachedFile: String?
    }

    let microspaces: [MicroSpace]
    let rows: [Row]
    let selections: [Session.ID?]
  }

  var storeShape: StoreShape {
    StoreShape(
      microspaces: store.microspaces,
      rows: store.sessions.map {
        StoreShape.Row(
          id: $0.id, microspace: $0.microspaceID, state: $0.state,
          conversation: $0.conversationID, directory: $0.savedDirectory,
          attachedFile: $0.attachedFile)
      },
      selections: macroWindows.map(\.selectedSessionID))
  }

  /// Syncs the attached files, closes the hidden editors of stopped agents' files and ends
  /// the Starts whose agents attached (103935), and saves the windows' records, when the
  /// store's shape moved.
  private func storeShapeMayHaveChanged() {
    let shape = storeShape
    guard shape != lastStoreShape else { return }
    lastStoreShape = shape
    syncAttachedFiles()
    closeEditorsOfStoppedAgents()
    onSelectionChanged?()
  }

  /// The shape the last sync and save saw.
  @ObservationIgnored private var lastStoreShape: StoreShape?

  /// Sets the menus' state from the active window, when it differs.
  private func refreshMenuState() {
    let state = currentMenuState
    if state != menuState { menuState = state }
  }

  /// The menus' state, from the active window.
  private var currentMenuState: MenuState {
    MenuState(
      hasMicroSpace: currentMicroSpaceID != nil,
      hasSelectedSession: store.selectedSessionID != nil)
  }

  /// Called (on the next turn) after the store changes: the manager saves the window's
  /// selection to this Mac's settings.
  @ObservationIgnored var onSelectionChanged: (() -> Void)?
  /// Whether the windows' records may be saved now (macs-22): the manager says no while
  /// quitting and once the model's last window has closed; always yes headless.
  @ObservationIgnored var recordsWindows: () -> Bool = { true }

  // MARK: Events

  func handle(_ event: SessionEvent, from id: Session.ID) {
    switch event {
    case .output: store.recordActivity(id)
    case .titleChanged(let title): titleChanged(id, to: title)
    case .activityChanged(let stated):
      store.recordActivity(id, stated: stated)
      syncAttention()
    case .directoryChanged(let path):
      store.recordDirectory(id, path: path)
    case .startedBy(let text):
      store.recordStartedBy(id, text)
    case .role(let role):
      store.recordRole(id, role)
    case .endsItself(let endsItself):
      store.recordEndsItself(id, endsItself)
    case .agentProgress(let progress):
      store.recordProgress(id, progress)
    case .toolCall(let open):
      recordToolCall(id, open: open)
    case .openCall(let call):
      store.recordOpenCall(id, call)
    case .starred(let starred):
      store.recordStarred(id, starred)
    case .staysAwake(let stays):
      store.recordStaysAwake(id, stays)
    case .workdirChanged(let cwd):
      store.recordWorkdir(id, cwd: cwd)
    case .homeChanged(let home):
      store.recordHome(id, home: home)
    case .packageChanged(let package, let notice):
      store.recordPackage(id, package: package, notice: notice)
    case .attachedChanged(let path):
      let learnsItsFile = path != nil && store.session(id)?.attachedFile == nil
      store.recordAttachedFile(id, path: path)
      if learnsItsFile { showAttachedFileWhereSelected(id) }
    case .conversationChanged(let conversation, let stamp):
      awaitingConversation.remove(id)
      store.recordConversation(id, conversation: conversation, stamp: stamp)
      // A new conversation's directory, or a switch's, is on disk by now: its row
      // follows (a fresh session joins the list; the one it left gets its row back).
      if let microspaceID = store.session(id)?.microspaceID {
        refreshConversations(in: [microspaceID])
      }
    case .notificationReceived(_, let body):
      micaAsked(id, what: body)
    case .conversationDeleted:
      conversationDeleted(id)
    case .stopped:
      stoppedElsewhere(id)
    case .usageLimits(let limits):
      usage.board.keep(limits)
    case .usageSpend(let spend):
      usage.spend.keep(spend)
    case .providerReportsUsage(let reports):
      usage.providerReportsUsage = reports
    case .limitChanged(let limit):
      store.recordLimit(id, limit)
    case .contextChanged(let tokens, let maxTokens, let estimate):
      store.recordContext(id, tokens: tokens, maxTokens: maxTokens, estimate: estimate)
    case .paceHoldChanged(let hold):
      store.recordPaceHold(id, hold)
    case .stopChanged(let stop):
      store.recordStop(id, stop)
    case .agentStatusChanged(let status):
      store.recordAgentStatus(id, status)
    case .emergencyChanged(let emergency):
      store.recordEmergency(id, emergency)
    case .modelChanged(let model):
      store.recordModel(id, model)
    case .providerTierChanged(let provider, let account, let tier):
      store.recordProviderTier(id, provider: provider, account: account, tier: tier)
    case .askDismissed:
      askDismissed(id)
    case .approvalClicked(let answer, let ask):
      log.info(
        "card action \(ProtocolPane.decisionWord(answer)): ask \(ask ?? "-") agent \(logName(of: id))"
      )
    case .startRefused(let message):
      startRefused(id, message: message)
    case .openedViewer(let path):
      showAgentViewer(path: path, of: id)
    case .exited(let code):
      // A New Agent that ends before any node joins it has no row to show why (142506).
      if newAgentsAwaitingRow.remove(id) != nil {
        newAgentFailed(id, message: "It ended before the listing showed it (exit code \(code.map(String.init) ?? "none")).")
      }
      // A stopped session's row is inactive already: its pane's exit is stale.
      if store.session(id)?.state == .inactive { break }
      if relaunchIfRestarting(id) { break }
      if startFreshIfConversationGone(id, code: code) { break }
      // A helper's exit 0 is its `end-agent` (item 004700): it ends as Stop ends it, its
      // row inactive and out of Active. Any other exit is marked "Exited"; it leaves
      // Active like every ended agent (215319) and shows under All Agents.
      if code == 0, let session = store.session(id), session.endsItself {
        endAsStopped(session)
        break
      }
      store.markExited(id, code: code)
      syncAttention()
    case .failedToStart(let reason):
      store.markStartFailed(id)
      syncAttention()
      alert = AppAlert(title: "Couldn't start FXMacroscope", message: reason)
    }
  }

  // MARK: Attention

  /// A shell's title (the only kind left — MICA sessions are transcripts, v1.23.0, and
  /// their asks travel as gates, not titles): a sign of life, a row name, nothing more.
  /// No ask can open here, so no banner logic runs.
  private func titleChanged(_ id: Session.ID, to title: String) {
    store.updateTerminalTitle(id, to: title)
    syncAttention()
  }

  /// Selected, with the window key and the app frontmost. Without a notifier (tests), a key
  /// window counts as active.
  private func isOnScreen(_ id: Session.ID) -> Bool {
    let shownInMain =
      store.selectedSessionID == id && !macroWindow.isMacromailSelected
      && !macroWindow.isAuditSelected && !macroWindow.isResumingSelected
      && !macroWindow.isPacerSelected && !macroWindow.isProvidersSelected
      && !macroWindow.isMcpServersSelected && !macroWindow.isLocationSelected
      && !macroWindow.isDefaultProviderSelected && macroWindow.selectedViewerID == nil
    guard shownInMain else { return false }
    return isKey() && (notifier?.isAppActive ?? true)
  }

  /// MICA refused to start (ae-macs-1): the transcript says why already; a notification
  /// says so too, unless the agent is on screen (`alertIfUnseen`), since an agent arch
  /// starts unattended would otherwise sit there unnoticed. Its row is marked; the exit
  /// that follows leaves it "Exited".
  private func startRefused(_ id: Session.ID, message: String) {
    if newAgentsAwaitingRow.remove(id) != nil { newAgentFailed(id, message: message) }
    // A file's Start began it: the file's strip says why (103321).
    fileStartRefused(id, message: message)
    guard let session = store.session(id), session.state != .inactive else { return }
    let title = store.microspace(session.microspaceID)?.title ?? "FXMacroscope"
    let body = StartRefusal.notificationBody(message, agent: session.title)
    store.recordNotification(id, body: body)
    alertIfUnseen(id, title: title, body: body, duplicate: false)
  }

  /// A New Agent macs asked for failed before the listing brought its row (142506, designer-11:
  /// an alert on the window that asked, never a row): the harness's error line (the path and
  /// the reason), and the log.
  func newAgentFailed(_ id: Session.ID, message: String) {
    let name = store.session(id).map { logName(of: $0.id) } ?? "-"
    log.error("new agent \(name) failed before it was listed: \(message)")
    alert = AppAlert(title: "The new agent couldn\u{2019}t start", message: message)
  }

  /// MICA asked for something (the protocol gate's note): record it for the row and the
  /// phone, and banner it if the session isn't visible right now. The same body twice
  /// for one open ask is a program's re-send — the banner already out covers it.
  private func micaAsked(_ id: Session.ID, what body: String) {
    guard let session = store.session(id), session.state.isLive else { return }
    store.recordNotification(id, body: body)
    let title = store.microspace(session.microspaceID)?.title ?? "FXMacroscope"
    let duplicate =
      session.banneredThisAsk && body == session.lastNotification
      && session.activity?.isAnOpenAsk == true
    // An approval that can be answered by its id gets Approve and Deny on its banner (and
    // Approve for 5 Minutes when it offers that), or its choices' buttons when it is a
    // cold-resume or yes/no/cancel gate; a question, or an approval with no id, keeps the
    // plain one.
    let answering = panes[id] as? ApprovalAnswering
    alertIfUnseen(
      id, title: title, body: body, duplicate: duplicate,
      approvalAsk: answering?.openApprovalAsk,
      fiveMinutes: answering?.openApprovalOffersFiveMinutes ?? false,
      choiceCategory: answering?.openApprovalChoiceCategory)
    syncAttention()
  }

  /// An answer chosen on a session's notification: answered by the ask's id, exactly as
  /// the card's buttons answer, or not at all (an ask answered meanwhile, a session that
  /// has gone or ended, a harness not connected) with the reason for the notifier to say.
  /// The window comes forward for none of it.
  /// `outcome` later hears how the harness took an answer that was sent.
  func answerApproval(
    _ id: Session.ID, ask: String, verdict: ApprovalVerdict,
    outcome: @escaping @MainActor (ApprovalOutcome) -> Void = { _ in }
  ) -> ApprovalAnswer {
    guard store.session(id) != nil, let pane = panes[id] as? ApprovalAnswering else {
      return .notAnswered("That agent has gone.")
    }
    return pane.answerApproval(ask: ask, verdict: verdict, outcome: outcome)
  }

  /// The agent as the attention log names it: its `CODE/NAME`, else its session's id.
  func logName(of id: Session.ID) -> String {
    store.session(id).flatMap(agentAddress(of:)) ?? id.uuidString
  }

  /// THE one place a banner is decided (the human, 20 Oct): at the moment of the ask, and only
  /// when the session isn't visible — another session is selected, its window isn't key,
  /// or the app isn't frontmost. Never after the fact: switching away from an ask, or
  /// leaving the app, notifies nobody. One banner per ask: a protocol approval arrives as
  /// both a gate note and a 🛑 title, a terminal one as a 🛑 title and OSC 777, and only
  /// the first of the pair posts (the second used to replace it mid-display). What the
  /// phone shows (the harness's `on-screen`) no longer matters here (110830, the human 19:20):
  /// each place decides for itself, and every skip is logged with its reason.
  private func alertIfUnseen(
    _ id: Session.ID, title: String, body: String, duplicate: Bool, approvalAsk: String? = nil,
    fiveMinutes: Bool = false, choiceCategory: String? = nil
  ) {
    let onScreen = isOnScreen(id)
    // Another client's claim (the phone's `on-screen`) is logged only: it never silences
    // the Mac (110830).
    let elsewhere = !onScreen && isOnScreenElsewhere(id)
    let ask = approvalAsk ?? (panes[id] as? ApprovalAnswering)?.openAsk
    log.info(
      AttentionLogLine.ask(
        id, agent: attentionLogAgent(id), title: title, onScreen: onScreen,
        elsewhere: elsewhere, duplicate: duplicate)
        + " gate \(ask ?? "-") five-minutes \(fiveMinutes)")
    guard !onScreen else {
      log.info(
        AttentionLogLine.skipped(
          id, why: "the agent shows in the frontmost active window (selected, window key, app active)"))
      return
    }
    guard !duplicate else {
      log.info(AttentionLogLine.skipped(id, why: "the banner already out covers this ask"))
      return
    }
    // Already dismissed on another client (the summary's `dismissed` came before the gate,
    // as after a relaunch or a reconnect): seen, so no banner and no badge count; the row
    // is still marked, as the ask still waits.
    store.markNeedsAttention(id)
    store.markBannered(id)
    if (panes[id] as? ApprovalAnswering)?.openAskDismissed == true {
      store.markAskDismissed(id)
      log.info(AttentionLogLine.skipped(id, why: "the ask was already dismissed on another client"))
      return
    }
    // The agent's conversation travels with it: the session's id does not outlive a
    // relaunch, and a click made after one still has to find the agent.
    let conversation = store.session(id)?.conversationID
    let microspace = store.session(id)?.microspaceID
    guard let notifier else { return }
    if let approvalAsk {
      notifier.notifyApproval(
        id, conversation: conversation, microspace: microspace, ask: approvalAsk,
        fiveMinutes: fiveMinutes, choiceCategory: choiceCategory, title: title, body: body)
    } else {
      // A question (or an approval that can't be answered by id) carries its ask, where it
      // has one, so a dismissal can name it.
      notifier.notify(
        id, conversation: conversation, microspace: microspace, ask: ask, title: title,
        body: body)
    }
    // The banner is on the audit trail too (`audit-notified`), with its own words.
    reportAuditBanner(auditTarget(ofSession: id), what: .ask, ask: ask, title: title, body: body)
  }

  /// A session's notification was dismissed (its close button, not a click): the harness
  /// hears the ask was seen, so every client clears it, when the hub offers `dismiss` and
  /// `ask` is still the open one; otherwise nothing happens. Here, the row stops counting
  /// on the badge, though it stays marked while the ask waits.
  func notificationDismissed(_ id: Session.ID, ask: String) {
    guard store.session(id) != nil, let pane = panes[id] as? ApprovalAnswering,
      pane.openAsk == ask
    else { return }
    pane.dismissAsk(ask)
    store.markAskDismissed(id)
    syncAttention()
  }

  /// A client dismissed the open ask's notification (the summary's `dismissed`, told
  /// only when it is the open ask): seen, so no banner here and no badge count; the row
  /// stays marked, as the ask waits for its answer.
  private func askDismissed(_ id: Session.ID) {
    store.markAskDismissed(id)
    syncAttention()
  }

  /// A held message's notification was dismissed: the mover's session hears it was seen
  /// (`dismiss` with the ask `held`), when the hub offers it.
  func heldNotificationDismissed() {
    macromail.harnessHandle?.dismiss(ask: ApprovalNotification.heldAsk)
  }

  /// Clears the selected session's flag when it's on screen, withdraws notifications for
  /// sessions no longer waiting, and updates the badge. A managed model (one with an
  /// `onAttentionChanged`) leaves the badge to the manager's app-wide aggregate.
  func syncAttention() {
    if let id = store.selectedSessionID, isOnScreen(id) { store.clearNeedsAttention(id) }
    syncFocus()
    guard let notifier else { return }
    for session in store.sessions where !session.needsAttention || session.askDismissed {
      notifier.withdraw(session.id)
    }
    if onAttentionChanged == nil {
      notifier.setBadge(count: attentionCount)
    } else {
      onAttentionChanged?()
    }
  }

  /// This window's share of the Dock badge: sessions waiting for the human, microspaces
  /// whose row carries mail (no session to post it to), and the messages its mover
  /// holds.
  var attentionCount: Int {
    store.attentionCount + mail.markedCount + macromail.monitor.heldCount
  }

  // MARK: Audit trail

  /// Shows the Audit trail (the sidebar row), leaving the selected session selected
  /// underneath, as Macromail does; opening it shows the trail (`auditSelectionChanged`).
  /// Its row is in the top Services group: a closed group opens.
  func selectAudit() {
    if revealElsewhere(.item(.audit)) { return }
    let window = macroWindow
    window.selectedServicesGroup = nil
    window.show(.audit)
    leaveShell()
    window.selectedOrphan = nil
    window.selectedTreeKey = nil
    revealServiceRow(.top)
    revealCount += 1
    placeSidePanel()
    syncAttention()
  }

  // MARK: Resuming

  /// Shows the Resumer's view (the sidebar row), leaving the selected session selected
  /// underneath, as the Auditor does. Its row is in the macrospace's Services group: a
  /// closed group and root open.
  func selectResuming() {
    let window = macroWindow
    window.selectedServicesGroup = nil
    window.show(.resuming)
    leaveShell()
    window.selectedOrphan = nil
    window.selectedTreeKey = nil
    revealServiceRow(.macrospace)
    revealCount += 1
    placeSidePanel()
    syncAttention()
  }

  // MARK: Pacer

  /// Shows the Pacer pane (the sidebar row), leaving the selected session selected
  /// underneath, as Macromail does. Its row is in the top Services group, after the root:
  /// a closed group opens, and the root stays as it is.
  func selectPacer() {
    let window = macroWindow
    window.selectedServicesGroup = nil
    window.show(.pacer)
    leaveShell()
    window.selectedOrphan = nil
    window.selectedTreeKey = nil
    revealServiceRow(.top)
    revealCount += 1
    placeSidePanel()
    syncAttention()
  }

  // MARK: Providers

  /// Shows the Providers pane (column 0's row, the Go menu), leaving the selected session
  /// selected underneath, as the Pacer does. Its row is in the top Services group, outside
  /// the root: a closed group opens.
  func selectProviders() {
    let window = macroWindow
    window.selectedServicesGroup = nil
    window.show(.providers)
    leaveShell()
    window.selectedOrphan = nil
    window.selectedTreeKey = nil
    revealServiceRow(.top)
    revealCount += 1
    placeSidePanel()
    syncAttention()
  }

  // MARK: Location

  /// Shows the Locator's pane (the navigation column's row, tour finding 14), leaving the
  /// selected session selected underneath, as the Pacer does. Its row is in the top
  /// Services group, after the root: a closed group opens, and the root stays as it is.
  func selectLocation() {
    let window = macroWindow
    window.selectedServicesGroup = nil
    window.show(.location)
    leaveShell()
    window.selectedOrphan = nil
    window.selectedTreeKey = nil
    revealServiceRow(.top)
    revealCount += 1
    placeSidePanel()
    syncAttention()
  }

  // MARK: Services groups

  /// Selects a Services group's row (the services groups design), as a click on the
  /// macrospace row selects it: nothing else stays selected. It isn't a place, so it makes
  /// no back or forward stop and isn't saved.
  func selectServicesGroup(_ scope: ServicesGroupID.Scope) {
    let window = macroWindow
    window.show(.session)
    leaveShell()
    window.selectedOrphan = nil
    window.selectedTreeKey = nil
    // The store directly, not `select(nil)`, which would clear the group again: no agent's
    // pane stays shown under a group.
    store.select(nil)
    window.selectedServicesGroup = scope
    revealCount += 1
    placeSidePanel()
    syncAttention()
  }

  // MARK: Macromail

  /// The microspaces the mover last walked for, by ID; a change sends it `restart`.
  @ObservationIgnored var macromailMicrospaces: Set<MicroSpace.ID> = []

  /// Whether the Macromail column's All microspaces is open: closed when the window
  /// opens, then as it was left while the window stays open (not saved).
  @ObservationIgnored var isAllMicroboxesOpen = false

  /// A microspace was added to or removed from the window since the mover last walked:
  /// it walks again. Reordering, selection and sessions change nothing here.
  func syncMacromailMicrospaces() {
    let current = Set(store.microspaces.map(\.id))
    guard current != macromailMicrospaces else { return }
    macromailMicrospaces = current
    macromail.microspacesChanged()
  }

  /// A held message posts one notification, and a delivered or withdrawn one clears
  /// it; either way the badge is recounted.
  private func macromailEffect(_ effect: MacromailMonitor.Effect) {
    switch effect {
    case .notify(let hold):
      // The Mailer in front here: no banner (its count still shows).
      guard !isMoverOnScreen else {
        log.info("held \(hold.id) no banner: the Mailer shows in the frontmost active window")
        break
      }
      guard let notifier else { break }
      let title = "Macromail held a message (\(displayName))"
      let body = "\(hold.id): \(MacromailPresentation.holdText(hold))"
      notifier.notifyHeld(hold.id, title: title, body: body)
      reportAuditBanner(
        macromail.harnessHandle?.session.map { .session($0) }, what: .held,
        ask: ApprovalNotification.heldAsk, title: title, body: body)
    case .withdraw(let id):
      notifier?.withdrawHeld(id)
    case .inboxes:
      refreshNominations()
    case .stop:
      break
    }
    syncAttention()
  }
}
