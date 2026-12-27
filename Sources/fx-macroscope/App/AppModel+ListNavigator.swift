import Foundation
import MacroHarness
import MacsModel
import MacsSharedCore
import MicroProtocol

/// Column 1 as an outline (macs-3, fx-agents-arch's Finder look design, "Column 1"): what
/// `ListNavigatorController` asks of the model, kept here so that it can be tested without
/// a window.
///
/// - **The tree:** `listItems` is flat, each row at its depth; `ListNode.tree` nests it.
///   Every folder, microspace and agent has a row of its own (backlog 20261129233029); at
///   the macrospace, the macrospace's own row holds the suite's rows and the folders
///   (backlog 20261129233505).
/// - **A triangle:** a folder, a microspace or the Notes row, in every tab (Finder's way:
///   whatever has contents can be closed, tour finding 58); an agent's row while it has
///   shells; a file's row while it has an agent (`ListDisclosure`, 084222).
/// - **A row's look:** its name, its icon and whether it is drawn quietly (`ListRowLook`).
///   The icon (item 232958, fx-agents-arch's row icons design): an agent's sparkle or a
///   shell's cog (`RowIconLook`); Finder's for a file or folder; Notes' filled symbol in the
///   folders' blue. A file's agent is a row of its own under its file (084222), with its
///   sparkle, outlined while inactive.
/// - **The navigation rows' states** (the navigation states design, `navState(of:)`): the
///   suite's rows, a microspace and the macrospace wear their state's look, an outline when
///   off and filled when on, blue resting, green working, red waiting on the human, grey off
///   (`ListIconTint.tone`); Macromail's tray pulses for a moment after a delivery. No fades:
///   only a hidden or noted row is quiet.
/// - **The columns:** Name, then State, Progress, Last Active and Kind (`ListColumn`), every
///   one shown; all but Name can be dragged to a new place (item 135233, tour findings 84 to
///   89). Workers went (item 111936): an agent's workers are rows beneath it.
/// - **The marks after a name** (`ListNameMarks`, findings 84 and 87): the recipient's
///   envelope and the waiting-mail envelope follow the name, so they sit at a jagged
///   position. A file has no close X: the open/closed state went (084222).
extension AppModel {
  /// What a row's triangle opens.
  enum ListDisclosure: Equatable {
    /// A leaf: no triangle.
    case none
    /// A folder, microspace or Notes row, by its key.
    case folder(String)
    /// An agent's shells (macs-9), by its session's or viewer's id.
    case shells(UUID)
    /// A file's agent row (084222), by the file's tree key.
    case fileAgent(String)
  }

  /// The row's triangle: what it opens, or `.none`.
  func listDisclosure(of item: SidebarItem) -> ListDisclosure {
    switch item.kind {
    case .session(let id):
      return hasShellRows(id) ? .shells(id) : .none
    case .fileAgent(let place):
      guard let owner = fileAgentOwner(of: place) else { return .none }
      return hasShellRows(owner) ? .shells(owner) : .none
    case .viewer, .file:
      return item.agentFileKey.map { .fileAgent($0) } ?? .none
    default:
      guard let key = Self.disclosureKey(item.kind) else { return .none }
      return .folder(key)
    }
  }

  /// The triangle opened or closed: kept as the sidebar keeps it, so both agree. `deep`
  /// (⌥-click) opens or closes every level inside it, which the outline can't do itself
  /// for a collapsed row whose children it hasn't loaded.
  func setListExpanded(_ item: SidebarItem, _ expanded: Bool, deep: Bool = false) {
    switch listDisclosure(of: item) {
    case .none: break
    case .folder(let key): setExpanded(deep ? subtreeKeys(key) : [key], expanded)
    case .shells(let owner): setShellsExpanded(owner, expanded)
    case .fileAgent(let fileKey): setFileAgentExpanded(fileKey, expanded)
    }
  }

  /// How the row's Name cell looks.
  func listRowLook(of item: SidebarItem) -> ListRowLook {
    var look = rowLook(of: item.kind)
    if item.isHidden || item.note != nil { look.isQuiet = true }
    if let note = item.note { look.help += "\n" + note }
    return look
  }

  /// The row's progress (`set-progress`; item 074815): the Name cell draws its bar, the
  /// Progress column its words. An agent's own, or its unwatched run's; a file's agent's
  /// row shows its live attached agent's (103935). Nil for every other row.
  func listProgress(of kind: SidebarItem.Kind) -> HarnessAgentProgress? {
    let session: Session?
    switch kind {
    case .session(let id): session = store.session(id)
    case .fileAgent(let place): session = liveAgent(of: place)
    default: return nil
    }
    return session.flatMap { $0.progress ?? $0.harnessRun?.progress }
  }

  /// How a row of `kind` looks, before its hidden or noted state: the path bar's names too.
  func rowLook(of kind: SidebarItem.Kind) -> ListRowLook {
    switch kind {
    case .folder(let node), .directory(let node):
      return ListRowLook(
        name: node.name, iconURL: sidebarURL(of: node), symbol: SidebarSymbols.folder,
        help: node.path)
    case .microspace(let id, let node):
      // A plain folder keeps the sidebar's folder; a microspace's cube is its roll-up: the
      // highest state of what's under it.
      let name = store.microspace(id)?.name ?? node.name
      guard let state = navState(of: kind) else {
        return ListRowLook(name: name, symbol: SidebarSymbols.plainFolder, help: node.path)
      }
      return ListRowLook(
        name: name, outline: .symbol(SidebarSymbols.microspace),
        filled: .symbol(SidebarSymbols.microspaceFill), state: state, help: node.path)
    case .notes:
      return ListRowLook(
        name: "Notes", symbol: SidebarSymbols.notesFill, help: Self.scratchNotesHelp, tint: .blue)
    case .session(let id):
      guard let session = store.session(id) else { break }
      let presentation = SessionRowPresentation(session)
      let kept = staysListedReasons(of: session)
      let help = [presentation.titleHelp, Self.staysListedNote(kept, state: session.agentState.name)]
        .compactMap { $0 }.joined(separator: "\n")
      var look = ListRowLook(
        name: session.title, symbol: SessionRowPresentation.kindSymbol(session.kind),
        help: help, rowIcon: rowIcon(presentation.rowIcon, of: session),
        kick: session.state.isLive ? SessionRowPresentation.cogKick(store.lastActivity(id)) : nil)
      look.marks = ListNameMarks(
        starred: session.showsStar ? ListNameMarks.starHelp : nil,
        staysAwake: presentation.staysAwake ? ListNameMarks.staysAwakeHelp : nil,
        recipient: mailRecipientMark(session),
        mailWaiting: mail.isMarked(session.id) ? ListNameMarks.sessionMailHelp : nil)
      look.progress = presentation.progress
      look.agentColor = agentColor(of: id)
      return look
    case .viewer(let id):
      guard let viewer = viewer(id) else { break }
      // The file's view: its agent is the row under it (084222).
      let title = scratchNoteTitle(viewer)
      return ListRowLook(
        name: title ?? viewer.name, iconURL: viewer.fileURL,
        symbol: ViewerPresentation.symbol(viewer.format), isQuiet: viewer.isMissing,
        help: title == nil ? viewer.path : viewer.name)
    case .fileAgent(let place):
      // Its sparkle and marks: the live attached agent's (103935), else the inactive
      // outline.
      let session = liveAgent(of: place)
      let presentation = session.map { SessionRowPresentation($0) }
      var look = ListRowLook(
        name: Self.fileAgentName(place), symbol: SidebarSymbols.agent,
        help: place.conversation ?? place.path,
        rowIcon: presentation?.rowIcon ?? AgentStatus.inactive.look(sessionRuns: false),
        kick: session.flatMap { SessionRowPresentation.cogKick(store.lastActivity($0.id)) })
      if let session, let presentation {
        look.marks = ListNameMarks(
          starred: session.showsStar ? ListNameMarks.starHelp : nil,
          staysAwake: presentation.staysAwake ? ListNameMarks.staysAwakeHelp : nil,
          recipient: mailRecipientMark(session),
          mailWaiting: mail.isMarked(session.id) ? ListNameMarks.sessionMailHelp : nil)
        look.progress = presentation.progress
      }
      return look
    case .file(let file):
      let note = fileNote(file)
      var look = ListRowLook(
        name: file.title ?? file.name, iconURL: file.url,
        symbol: ViewerPresentation.symbol(ViewerFormat(fileName: file.name)),
        isQuiet: note != nil, help: file.url.path + (note.map { "\n" + $0 } ?? ""))
      // A link's arrow, and where it leads on the tooltip's next line (macs-22).
      if let link = file.link {
        look.linkIcon = Self.linkIcon(link)
        look.help += "\n" + Self.linkLine(link)
      }
      return look
    case .orphan(let orphan):
      return ListRowLook(
        name: orphan.title, symbol: FileConversationMark.orphanSymbol(orphan), isQuiet: true,
        help: orphan.path)
    case .shell(let place):
      let folderShells = shells(of: place.owner)
      let shell = folderShells?.shell(place.name)
      let unsandboxed = shell.map { !$0.sandboxed } ?? (place.name == HarnessShell.unsandboxedName)
      // The cog says what it is, its colour and motion its state; the triangle, a kind of
      // shell, follows the name as an agent's envelope does (101631).
      var look = ListRowLook(
        name: ShellLabelView.shown(place.name, label: shell?.label), symbol: SidebarSymbols.shell,
        help: ShellLabelView.words(place.name, label: shell?.label),
        rowIcon: Self.shellIcon(shell),
        kick: Self.shellKick(shell, outputAt: folderShells?.outputAt[place.name]))
      if unsandboxed { look.marks = ListNameMarks(unsandboxed: ListNameMarks.unsandboxedHelp) }
      return look
    case .reminder(let place):
      // Due is the alarm clock green and filled, Waiting blue and filled; one gone since
      // (the row outlives it until the next list) keeps the outline.
      let prompt = reminder(ofKey: place.key)
      var look = navRowLook(
        kind, name: prompt?.shownLabel ?? place.id, outline: SidebarSymbols.reminder,
        filled: SidebarSymbols.reminderFill, help: prompt.map(Self.reminderHelp) ?? place.id)
      // Off draws dimmed, as an Off agent's row does (140744).
      if let state = reminderState(key: place.key), state != .on { look.isQuiet = true }
      return look
    case .root:
      // The "(no macrospace)" window's root keeps its own symbol; a macrospace's cubes are
      // its roll-up: its microspaces, Macromail and Resuming.
      guard let state = navState(of: kind) else {
        return ListRowLook(name: displayName, icon: macrospaceIcon, help: displayName)
      }
      return ListRowLook(
        name: displayName, outline: .macrospace(.outline), filled: .macrospace(.fill),
        state: state, help: displayName)
    // The suite's rows (backlog 20261129233505): the shared ones above the macrospace's,
    // its own under it (backlog 20261130124538); column 0's favourites each have a place in
    // the tree. Each is always there, its icon its state's look (the navigation states
    // design): off is a grey outline, never a faded icon.
    case .macromail:
      // The tray alone shows its state: no dot after the name.
      return navRowLook(
        kind, name: GoPlace.macromail.title, outline: MacromailRow.symbol,
        filled: MacromailRow.filledSymbol, help: GoPlace.macromail.title)
    case .mailNotMoved:
      return ListRowLook(
        name: "Mail isn't moved", symbol: SidebarSymbols.mailNotMoved, isQuiet: true,
        help: Self.mailNotMovedNote)
    case .pacer:
      // The gauge has no filled form: filled is a disc with the dots and needle cut out.
      let state = navState(of: kind) ?? NavState(StateLevel2.unknown.name, .unknown)
      return ListRowLook(
        name: GoPlace.pacer.title, outline: .symbol(PacerSidebarRow.symbol), filled: .pacerDisc,
        state: state, help: GoPlace.pacer.title)
    case .audit:
      // Altered is the same shield, red and filled.
      return navRowLook(
        kind, name: GoPlace.audit.title, outline: SidebarSymbols.audit,
        filled: SidebarSymbols.auditFill, help: GoPlace.audit.title)
    case .providers:
      // The row reads Inference (item 082749, scki-9); the Go menu and the pane keep Providers.
      return navRowLook(
        kind, name: ProvidersRow.rowTitle, outline: SidebarSymbols.providers,
        filled: SidebarSymbols.providersFill, help: ProvidersRow.rowTitle)
    case .mcpServers:
      return navRowLook(
        kind, name: GoPlace.mcpServers.title, outline: SidebarSymbols.mcpServers,
        filled: SidebarSymbols.mcpServersFill, help: McpServersRow.help)
    case .resuming:
      // Its help is the resumer's rule, empty queue or not, after its note while there is
      // nothing to resume (item 085833).
      return navRowLook(
        kind, name: ResumingSidebarRow.title, outline: ResumingSidebarRow.symbol,
        filled: ResumingSidebarRow.filledSymbol, help: resumingRowHelp)
    case .location:
      return locationRowLook
    case .defaultProvider:
      return navRowLook(
        kind, name: DefaultProviderRow.title, outline: SidebarSymbols.defaultProvider,
        filled: SidebarSymbols.defaultProviderFill, help: DefaultProviderRow.help)
    case .process(let place):
      // Its cogs in its state's colour; one the harness has since dropped reads Unknown.
      return navRowLook(
        kind, name: processLabel(place), outline: SidebarSymbols.process,
        filled: SidebarSymbols.processFill, help: processHelp(place))
    case .services(let scope):
      // Its stack is its services' roll-up, as a microspace's cube is its agents': no
      // badge, never faded.
      return navRowLook(
        kind, name: ServicesGroupID.title(scope), outline: ServicesGroupID.symbol,
        filled: ServicesGroupID.filledSymbol, help: ServicesGroupID.title(scope))
    case .favourites, .favourite:
      // Column 0's alone.
      break
    case .more(let count):
      return ListRowLook(
        name: Self.moreRowName(count), symbol: SidebarSymbols.more, isQuiet: true,
        help: Self.moreRowHelp)
    }
    return ListRowLook(name: "", symbol: SidebarSymbols.folder, isQuiet: true, help: "")
  }

  /// A navigation row's look: its symbol, outline or filled, in its state's colour.
  private func navRowLook(
    _ kind: SidebarItem.Kind, name: String, outline: String, filled: String, help: String
  ) -> ListRowLook {
    let state = navState(of: kind) ?? NavState(StateLevel2.unknown.name, .unknown)
    return ListRowLook(
      name: name, outline: .symbol(outline), filled: .symbol(filled), state: state, help: help)
  }

  /// A harness shell's cog: its `WorkerStatus`'s look (maha's `status`, else the fallback
  /// from `busy`; the agent and worker states design, macs-1); Unknown while the harness
  /// hasn't reported it. A running one pulses, and spins on its output (`shellKick`). The
  /// unsandboxed one's triangle is a mark after its name, never on the cog (101631).
  static func shellIcon(_ shell: HarnessShell?) -> RowIconLook {
    (shell?.workerStatus ?? .unknown).look
  }

  /// A running shell's kick, from its last output (tour finding 91; its worker's output
  /// ticks, macs-1): each piece of text spins its cog up, and the spin decays while it is
  /// silent. None unless it is running.
  static func shellKick(_ shell: HarnessShell?, outputAt: Date?) -> Double? {
    shell?.workerStatus == .running ? SessionRowPresentation.cogKick(outputAt) : nil
  }

  /// The file or folder a row stands for on the disk: what a drag out of the list carries
  /// (Finder's file URL); nil for a row with none (an agent, a shell, a microspace).
  func listFileURL(of item: SidebarItem) -> URL? {
    switch item.kind {
    case .file(let file): file.url
    case .viewer(let id): viewer(id)?.fileURL
    case .folder(let node), .directory(let node): sidebarURL(of: node)
    case .microspace(_, let node): sidebarURL(of: node)
    default: nil
    }
  }
}

/// A list row's Name cell: what `AppModel.listRowLook` says of it.
struct ListRowLook: Equatable {
  var name: String
  /// The file or folder whose Finder icon the row shows; nil shows `icon`.
  var iconURL: URL?
  /// The symbol or the macrospace's icon, when there's no file icon (or while it loads).
  var icon: ListIcon
  /// Greyed: hidden, missing, an orphan, or a row with a note. An outline icon
  /// (an inactive agent's) is quiet enough as it is, so it isn't faded too.
  var isQuiet = false
  var help: String
  /// `icon`'s colour: the sidebar's, the folders' blue, the active green or red.
  var tint = ListIconTint.plain
  /// How `icon` moves: still, spinning or pulsing (tour finding 80).
  var motion = ListIconMotion.still
  /// An agent's sparkle or a shell's cog, drawn in place of `icon` (item 232958).
  var rowIcon: RowIconLook?
  /// The icon's last kick (its last output, `SessionRowPresentation.cogKick`): it spins.
  var kick: Double?
  /// The envelopes right after the name (item 135233).
  var marks = ListNameMarks()
  /// The agent's progress: its bar is the last thing in the Name cell, after the marks
  /// (item 074815); nil, or one without a fraction, draws none.
  var progress: HarnessAgentProgress?
  /// The agent's own background colour (item 073538): its row's swatch; nil for any other row.
  var agentColor: WindowColor.Name?
  /// A navigation row's state (the navigation states design): what its icon's look and the
  /// State column's words come from; nil for an agent's, a worker's, a file's or a folder's.
  var state: NavState?
  /// A link's or an alias's icon, with the Finder's arrow (macs-22): drawn in place of
  /// `iconURL`'s, which is the link's own.
  var linkIcon: LinkIcon?

  /// The icon is faded: a quiet row, unless its icon is an outline.
  var fadesIcon: Bool { isQuiet && rowIcon?.fill != .outline }
}

extension ListRowLook {
  /// A row whose icon is an SF symbol: every row but the macrospace's.
  init(
    name: String, iconURL: URL? = nil, symbol: String, isQuiet: Bool = false,
    help: String, tint: ListIconTint = .plain,
    motion: ListIconMotion = .still, rowIcon: RowIconLook? = nil, kick: Double? = nil
  ) {
    self.init(
      name: name, iconURL: iconURL, icon: .symbol(symbol), isQuiet: isQuiet,
      help: help, tint: tint, motion: motion, rowIcon: rowIcon, kick: kick)
  }

  /// A navigation row: `filled` or `outline` by its state, in the state's colour, pulsing
  /// while it has the halo (Macromail's, after a delivery) or its look pulses (starting or
  /// shutting down, item 112312). Never quiet: off is the outline.
  init(name: String, outline: ListIcon, filled: ListIcon, state: NavState, help: String) {
    self.init(
      name: name, icon: state.look.filled ? filled : outline, help: help,
      tint: .tone(state.look.tone), motion: (state.look.halo || state.look.pulses) ? .pulse : .still,
      state: state)
  }
}

/// The marks right after a row's name, drawn in this order (item 135233, tour findings 84
/// and 87): the stay-awake cup (013528), the recipient's envelope, the waiting-mail
/// envelope, then the star last (item 104831); an agent may show any of them. A shell's is
/// the unsandboxed one's yellow triangle (101631). The fields keep their old order, which
/// is the initialiser's.
struct ListNameMarks: Equatable {
  /// The human starred the agent (`/star`; item 230508): a small yellow star, the last of the
  /// marks (first until item 104831), with this tooltip. The navigation's rows only;
  /// Favourites stay plain links.
  var starred: String?
  /// The agent stays awake (`/stay-awake-on`; item 013528): a small quiet cup, first after
  /// the name, with this tooltip. An agent's row only.
  var staysAwake: String?
  /// Its microspace's mail recipient: an unfilled envelope, nominated or followed (the
  /// tooltip says which).
  var recipient: MailRecipientMark?
  /// Mail waiting for its agent: a filled envelope, with this tooltip.
  var mailWaiting: String?
  /// The shell runs outside the sandbox: the yellow triangle, with this tooltip.
  var unsandboxed: String?

  static let starSymbol = SessionRowPresentation.starSymbol
  static let starHelp = SessionRowPresentation.starHelp
  static let staysAwakeSymbol = SessionRowPresentation.staysAwakeSymbol
  static let staysAwakeHelp = SessionRowPresentation.staysAwakeHelp
  static let recipientSymbol = "envelope"
  static let mailWaitingSymbol = "envelope.fill"
  static let unsandboxedSymbol = UnsandboxedMark.symbol
  /// A folder agent's waiting mail, as its sidebar row says it.
  static let sessionMailHelp = "Has mail it hasn't been told about"
  /// The unsandboxed shell's triangle.
  static let unsandboxedHelp = UnsandboxedMark.help

  var isEmpty: Bool { count == 0 }

  /// How many marks are shown.
  var count: Int {
    [starred != nil, staysAwake != nil, recipient != nil, mailWaiting != nil, unsandboxed != nil]
      .filter { $0 }.count
  }
}

/// A symbol icon's colour in column 1.
enum ListIconTint: Equatable {
  /// The sidebar's own grey, or white on a selected row.
  case plain
  /// The folders' blue (`RowIconPalette.folderBlue`): a microspace, the macrospace, Notes and
  /// the suite's rows.
  case blue
  /// The active green (the working tone's): something is there or under way.
  case green
  /// Something is wrong.
  case red
  /// A navigation row's state colour (the navigation states design): the agents' palette,
  /// `RowIconPalette`.
  case tone(StatusTone)
}

/// How a symbol icon moves in column 1 (tour finding 80); held still for the screenshot
/// tests (`ListNameCell.iconsStill`).
enum ListIconMotion: Equatable {
  case still
  /// Turning round.
  case spin
  /// Fading in and out: a row's halo, such as Macromail's tray for a moment after a
  /// delivery, or a row starting or shutting down (item 112312).
  case pulse
}

/// One of column 1's rows, nested under its parent: NSOutlineView's item, a class because
/// the outline holds its items by identity.
@MainActor
final class ListNode {
  /// Replaced in place when the rows keep their shape, so the outline keeps its items.
  var item: AppModel.SidebarItem
  var children: [ListNode] = []

  init(_ item: AppModel.SidebarItem) {
    self.item = item
  }

  /// Nests the flat rows by depth: each row's parent is the nearest row above it that is
  /// shallower. A row under the same parents as in `old` keeps its node (its item and
  /// children replaced), so the outline can apply the change as a diff rather than a reload
  /// (arch/reviewer's macs-3 review, item 2).
  static func tree(_ items: [AppModel.SidebarItem], reusing old: [ListNode] = []) -> [ListNode] {
    var kept: [[AnyHashable]: ListNode] = [:]
    func index(_ nodes: [ListNode], under path: [AnyHashable]) {
      for node in nodes {
        let own = path + [AnyHashable(node.item.id)]
        kept[own] = node
        index(node.children, under: own)
      }
    }
    index(old, under: [])
    var roots: [ListNode] = []
    var stack: [(node: ListNode, path: [AnyHashable])] = []
    for item in items {
      while let last = stack.last, last.node.item.depth >= item.depth { stack.removeLast() }
      let path = (stack.last?.path ?? []) + [AnyHashable(item.id)]
      let node: ListNode
      if let reused = kept.removeValue(forKey: path) {
        reused.item = item
        reused.children = []
        node = reused
      } else {
        node = ListNode(item)
      }
      if let parent = stack.last?.node {
        parent.children.append(node)
      } else {
        roots.append(node)
      }
      stack.append((node, path))
    }
    return roots
  }
}

/// Column 1's columns (the design: Name, then row slots as columns). Every one is shown;
/// all but Name can be dragged to a new place, and their widths and order are saved per
/// macrospace (item 135233, tour finding 89). Close, Started By and Mail are gone (findings
/// 84, 85 and 87): the close X and the envelopes follow the name (`ListNameMarks`), and a
/// saved column the list no longer has is dropped when it opens. Workers (`commands`) is
/// gone too (item 111936): an agent's workers are rows beneath it. Kind (the navigation
/// columns design, step 1) is last, as Finder puts it, and a saved order without it gets it
/// last. State (the agent and worker states design, macs-3) follows Name: a saved order
/// without it gets it there, once (`ListNavigatorController.settleColumns`). Working In
/// (item 102545) comes before Last Active; a saved order without it gets it last. Model (item
/// 023218) follows Working In, and a saved order without it gets it last too. Provider
/// (item 110823) is just before Model, and a saved order without it gets it there, once
/// (`ListNavigatorController.settleColumns`). Role (item 133221) is last, after Kind: an agent's
/// role name, and a saved order without it gets it last.
enum ListColumn: String, CaseIterable {
  case name, state, progress, workingIn, provider, model, time, kind, role

  /// The header's title. The raw values stay as they were, since they are the saved
  /// columns' ids: `time` reads "Last Active" (tour finding 88); headings are title style.
  var title: String {
    switch self {
    case .name: "Name"
    case .state: "State"
    case .progress: "Progress"
    case .workingIn: "Working In"
    case .provider: "Provider"
    case .model: "Model"
    case .time: "Last Active"
    case .kind: "Kind"
    case .role: "Role"
    }
  }

  /// The row slot the column draws; nil for Name, State, Progress, Working In and Kind,
  /// which draw text cells (Progress its words since item 074815: its bar is in Name).
  var slot: RowSlot? {
    switch self {
    case .name, .state, .progress, .workingIn, .provider, .model: nil
    case .time: .time
    case .kind, .role: nil
    }
  }

  /// The column's first width. Every column but Name has a floor: the list opens it wide
  /// enough for its words (`ListNavigatorController.openingWidth(of:)`).
  var width: CGFloat {
    switch self {
    case .name: 240
    case .state, .progress, .workingIn, .provider, .model, .time, .kind, .role: 72
    }
  }
}
