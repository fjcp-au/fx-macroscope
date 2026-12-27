import AppKit
import Foundation
import MacsModel
import MacsSharedCore
import MacsTerminal

/// Several sidebar rows selected together (the human, 16 Nov, fx-agents-arch backlog
/// `20261116051946`): ⌘-click, ⇧-click, ⇧-arrows and ⌘A select as Finder's list view does,
/// and a right-click on the selection offers the actions common to every row in it. Every
/// action loops the single-row calls; none needs a hub call.
///
/// The right pane keeps showing the `primary` row, the one selected first, so the model's
/// single selection (`sidebarSelection`) is still the primary; `MultiSelection` is the
/// rest, valid only while that primary is still the selection.
struct MultiSelection: Equatable {
  var ids: Set<AnyHashable>
  var primary: AnyHashable
}

/// What a selected row stands for, to the actions: its kind, and what the single-row calls
/// need.
enum SidebarTarget: Equatable {
  case microspace(MicroSpace.ID)
  /// A folder row (a macrospace folder, or a directory inside a microspace).
  case folder(MacroSpaceTree.Node)
  case file(AppModel.SidebarFile)
  /// A session's row, live or inactive; a microspace sharing it counts as the session.
  case session(Session.ID)
  case viewer(ViewerSession.ID)
  /// A document's agent row with no live agent: its stored conversation (105349).
  case dormant(AppModel.FileAgentPlace)
  /// A row with no multiple action: the macrospace's root, Macromail, an orphaned
  /// conversation, the scratch heading.
  case other
}

/// An action of the multiple selection's menu. Its menu item, and so its group and place,
/// is its `RowCommand` (`command(for:)`, in `AppModel+RowMenuPlan.swift`).
enum SelectionAction: CaseIterable {
  case newSession, start, restart, pause
  /// A file's Open in Content Panel (macs-16; was Open).
  case open, openInDefaultApp, openInFinder
  case stop, removeFromWindow
  /// Move to Bin: a file's, a folder's or an agent's (`moveToBin`; an agent's asks first); one
  /// title, File › Move to Bin's (the menus redesign, macs-15). `delete` is a file agent's.
  case moveToBin, delete
  /// The agent items that are a plain call on one agent (105349, D3), and Duplicate and
  /// Favourite. Keep Awake is a tick that flips each agent, so it stays single-row.
  case wake, stopAfterTurn, carryOn, archive, duplicate, favourite

  /// The items added for several rows (the cases on the `case wake, ...` line above); a
  /// single row's menu has them from its own entries.
  var isAddedItem: Bool {
    [.wake, .stopAfterTurn, .carryOn, .archive, .duplicate, .favourite].contains(self)
  }

  /// The item's title, as the single-row menus' (a microspace's Sleep is its Sleep Idle
  /// Agents, Sessions: the title says so when every row is a microspace).
  func title(for targets: [SidebarTarget]) -> String {
    switch self {
    case .newSession: "New Agent"
    case .start: "Start"
    case .restart: "Restart"
    case .pause:
      targets.allSatisfy { if case .microspace = $0 { true } else { false } }
        ? AgentMenuOwner.pauseIdleTitle : AppModel.title(of: .putToSleep)
    case .open: AppModel.openInContentPanelTitle
    // Open With ▸ (macs-6): its items are the apps; the action itself opens the default.
    case .openInDefaultApp: AppModel.openWithTitle
    case .openInFinder: RevealItems.showInFinderTitle
    case .stop: "Stop Now"
    case .removeFromWindow: "Remove from Window"
    case .moveToBin, .delete: AppModel.moveToBinTitle
    case .wake: AppModel.title(of: .wake)
    case .stopAfterTurn: AppModel.title(of: .stopAfterTurn)
    case .carryOn: AppModel.title(of: .carryOn)
    case .archive: AppModel.title(of: .archive)
    case .duplicate: NavbarView.duplicateTitle
    case .favourite: NavbarView.addFavouriteTitle
    }
  }
}

/// One row an action couldn't do, and why: reported together, once the rest are done.
struct SelectionFailure: Equatable {
  let name: String
  let reason: String
}

/// A question asked once for a whole selection (Stop Session, Restart, Remove from Window).
struct SelectionQuestion: Equatable, ConfirmableQuestion {
  var title: String
  var message: String
  var confirmButton: String

  /// How many names a question lists before it says "and n more".
  static let listed = 8

  /// The names as bullet lines, the surplus counted.
  static func bullets(_ names: [String]) -> String {
    let lines = names.prefix(listed).map { "\u{2022} \($0)" }
    let more = names.count > listed ? ["and \(names.count - listed) more"] : []
    return (lines + more).joined(separator: "\n")
  }

  static func stopping(_ names: [String]) -> Self {
    Self(
      title: "Stop \(names.count) active agents?",
      message: "Stopping makes the agents inactive. They stay in the navigation column, to resume "
        + "later.\n\n" + bullets(names),
      confirmButton: "Stop")
  }

  static func restarting(_ names: [String]) -> Self {
    Self(
      title: "Restart \(names.count) active agents?",
      message: "Each agent stops, then resumes its conversation.\n\n"
        + bullets(names),
      confirmButton: "Restart")
  }

  static func removing(_ names: [String], liveCount: Int) -> Self {
    Self(
      title: "Remove \(names.count) microspaces from the window?",
      message: "\(liveCount) active agent\(liveCount == 1 ? "" : "s") end"
        + "\(liveCount == 1 ? "s" : ""). Their conversations stay on disk, and come back when "
        + "they're opened again.\n\n" + bullets(names),
      confirmButton: "Remove")
  }
}

extension AppModel {
  // MARK: The selection

  /// Every selected row's id: the several of a live multiple selection, else the one row.
  var selectedRowIDs: Set<AnyHashable> {
    if let multi = macroWindow.multiSelection, multi.primary == sidebarSelection { return multi.ids }
    return sidebarSelection.map { [$0] } ?? []
  }

  /// More than one row is selected.
  var hasMultiSelection: Bool { selectedRowIDs.count > 1 }

  /// Several rows hold only while the first is still the selection: any other way of
  /// selecting (a click, a session started) ends them. Whether it ended them.
  @discardableResult
  func dropStaleMultiSelection() -> Bool {
    guard let multi = macroWindow.multiSelection, multi.primary != sidebarSelection else {
      return false
    }
    macroWindow.multiSelection = nil
    return true
  }

  /// The List's selection changed to `ids`: one row is selected as a click does; several
  /// keep the row selected first as the primary (the right pane's), or, when it has left
  /// the selection, the first of them in the sidebar's order.
  func setSidebarSelection(_ ids: Set<AnyHashable>) {
    guard ids != selectedRowIDs else { return }
    switch ids.count {
    case 0:
      // A selection this tab doesn't show stays (its stand-in is outlined): the list
      // letting go of a row it hasn't got isn't the human deselecting.
      if let current = sidebarSelection,
        !selectableItems.contains(where: { $0.id == current })
      {
        return
      }
      macroWindow.multiSelection = nil
      select(nil)
    case 1:
      macroWindow.multiSelection = nil
      selectSidebarRow(ids.first!)
    default:
      let primary: AnyHashable
      if let current = sidebarSelection, ids.contains(current) {
        primary = current
      } else {
        primary = selectableItems.first { ids.contains($0.id) }?.id ?? ids.first!
        selectSidebarRow(primary)
      }
      macroWindow.multiSelection = MultiSelection(ids: ids, primary: primary)
    }
  }

  /// Selects one row by its id, as a click on it does.
  func selectSidebarRow(_ id: AnyHashable) {
    // The note that mail isn't moved is a row, not a place; nor is a quiet Pacer or Audit
    // row, which is always listed (tour finding 50) but has nothing to show.
    if id == AnyHashable(Self.mailNotMovedRowID) { return }
    if id == AnyHashable(Self.pacerRowID), !canGo(.pacer) { return }
    if id == AnyHashable(Self.auditRowID), !canGo(.audit) { return }
    // A saved place still waiting for the harness gives way to the click (item 133304),
    // even one whose row shows no place (a folder's).
    if macroWindow.pendingPlace != nil { macroWindow.pendingPlace = nil }
    macroWindow.pendingShell = nil
    // The human's click wins over a record still waiting for the listing (macs-3, 142505).
    dropHeldRecord(of: macroWindow)
    // A declared process has no pane: its row opens its log (item 074504).
    if let process = id.base as? ProcessPlace {
      openProcessLog(process, byClick: selectingByClick)
      return
    }
    if let orphan = id.base as? FileOrphan {
      selectOrphan(orphan)
    } else if let shell = id.base as? ShellPlace {
      selectShell(shell)
    } else if let group = id.base as? ServicesGroupID {
      selectServicesGroup(group.scope)
    } else if let row = id.base as? FileAgentRowID {
      clickFileAgentRow(row)
    } else if let key = id.base as? String {
      clickTreeRow(key)
    } else if let uuid = id.base as? UUID {
      if uuid == Self.macromailRowID {
        selectMacromail()
      } else if uuid == Self.auditRowID {
        selectAudit()
      } else if uuid == Self.resumingRowID {
        selectResuming()
      } else if uuid == Self.pacerRowID {
        selectPacer()
      } else if uuid == Self.providersRowID {
        selectProviders()
      } else if uuid == Self.mcpServersRowID {
        selectMcpServers()
      } else if uuid == Self.locationRowID {
        selectLocation()
      } else if uuid == Self.defaultProviderRowID {
        selectDefaultProvider()
      } else if viewer(uuid) != nil {
        selectViewer(uuid, keepingTab: true)
      } else {
        select(uuid, fronting: true)
      }
    }
  }

  /// What the selected rows stand for, in the sidebar's order (top to bottom).
  var selectedTargets: [SidebarTarget] {
    let ids = selectedRowIDs
    return selectableItems.filter { ids.contains($0.id) }.map(target(of:))
  }

  /// Every row a selection can hold, in the order the human sees them: column 1's list (macs-3)
  /// first, then the sidebar's rows it doesn't show (the suite's rows, a tree the list's
  /// root leaves out, rows under a collapsed root).
  var selectableItems: [SidebarItem] {
    let list = listItems
    let listed = Set(list.map(\.id))
    return list + sidebarItems.filter { !listed.contains($0.id) }
  }

  /// What a row stands for to the multiple actions.
  func target(of item: SidebarItem) -> SidebarTarget {
    switch item.kind {
    case .microspace(let id, _): .microspace(id)
    case .folder(let node), .directory(let node): .folder(node)
    case .file(let file): .file(file)
    case .session(let id): .session(id)
    case .viewer(let id): .viewer(id)
    // A file's agent row is the live agent attached to its file, an agent like any other,
    // else its stored conversation (105349).
    case .fileAgent(let place):
      attachedAgents(ofFile: place.path, in: place.microspaceID).first.map { .session($0.id) }
        ?? .dormant(place)
    case .root, .audit, .resuming, .favourites, .favourite, .macromail, .mailNotMoved, .orphan,
      .shell, .reminder, .notes, .pacer, .providers, .mcpServers, .location, .defaultProvider, .services,
      .process, .more:
      .other
    }
  }

  /// A row of a multiple selection is a right-click's: the menu for the whole selection
  /// when the row is in it (as the List draws it), else the row's own.
  func isInMultiSelection(_ rowID: AnyHashable) -> Bool {
    hasMultiSelection && selectedRowIDs.contains(rowID)
  }

  // MARK: Which actions

  /// The action is in the row's menu, whatever the row's state (the table in the
  /// functional design).
  func applies(_ action: SelectionAction, to target: SidebarTarget) -> Bool {
    switch target {
    case .microspace:
      return [.newSession, .pause, .openInDefaultApp, .openInFinder, .removeFromWindow].contains(action)
    case .folder:
      return [.openInDefaultApp, .openInFinder, .moveToBin, .duplicate, .favourite].contains(action)
    case .file(let file):
      // A closed file with an agent offers Move Agent to Bin… (the human, 21 Nov).
      return [.open, .openInDefaultApp, .openInFinder, .moveToBin, .duplicate, .favourite]
        .contains(action) || (action == .delete && file.conversation != nil)
    case .session(let id):
      guard let session = store.session(id) else { return false }
      // A live and an inactive agent are one type (D5): the same items, greyed by state.
      let items: [SelectionAction] = [
        .start, .restart, .pause, .wake, .stopAfterTurn, .carryOn, .stop, .archive, .duplicate,
        .openInDefaultApp, .openInFinder, .moveToBin,
      ]
      return items.contains(action)
        && (action != .moveToBin || session.isConversationRow)
    case .dormant:
      return [.start, .archive, .moveToBin].contains(action)
    case .viewer:
      return [.openInDefaultApp, .openInFinder, .moveToBin, .delete, .favourite].contains(action)
    case .other:
      return false
    }
  }

  /// The actions every selected row offers, in the menu's order; none when a row offers
  /// none.
  func commonActions(for targets: [SidebarTarget]) -> [SelectionAction] {
    guard !targets.isEmpty else { return [] }
    // Rows of one kind share their kind's menu; mixed kinds share only Show in Finder
    // and Move to Bin where every row allows them (105349, D1).
    let mixed = Set(targets.map(Self.kind(of:))).count > 1
    return SelectionAction.allCases.filter { action in
      (!mixed || Self.mixedActions.contains(action))
        && targets.allSatisfy { applies(action, to: $0) }
    }
  }

  /// What a mixed selection may offer (105349, D1).
  private static let mixedActions: [SelectionAction] = [.openInFinder, .moveToBin]

  /// A row's kind for "one type": a live and an inactive agent, and a document's agent
  /// row, are one (D5).
  private static func kind(of target: SidebarTarget) -> Int {
    switch target {
    case .microspace: 0
    case .folder: 1
    case .file: 2
    case .session, .dormant: 3
    case .viewer: 4
    case .other: 5
    }
  }

  /// The action would do something for this row now (its single-row item isn't greyed
  /// out); a row it can't act on is skipped.
  func canPerform(_ action: SelectionAction, on target: SidebarTarget) -> Bool {
    guard applies(action, to: target) else { return false }
    switch (action, target) {
    case (.newSession, .microspace(let id)): return store.microspace(id) != nil
    case (.start, .session(let id)): return store.session(id)?.state == .inactive
    case (.restart, .session(let id)): return canDo(.restart, on: .session(id))
    case (.pause, .session(let id)): return canDo(.putToSleep, on: .session(id))
    case (.wake, .session(let id)): return canDo(.wake, on: .session(id))
    case (.stopAfterTurn, .session(let id)): return canDo(.stopAfterTurn, on: .session(id))
    case (.carryOn, .session(let id)): return canDo(.carryOn, on: .session(id))
    case (.archive, .session(let id)): return canDo(.archive, on: .session(id))
    case (.start, .dormant(let place)): return canDo(.start, onDormant: .closedFile(place))
    case (.archive, .dormant(let place)): return canDo(.archive, onDormant: .closedFile(place))
    case (.moveToBin, .dormant(let place)): return canDo(.delete, onDormant: .closedFile(place))
    case (.duplicate, _): return duplicableURL(of: target) != nil
    case (.favourite, _): return favouriteURL(of: target) != nil
    case (.pause, .microspace(let id)): return !inactiveSessionIDs(in: id).isEmpty
    // As File › Open in Content Panel: a file the column can show, or a link's original
    // file; a link to a folder has Open in Navigation Panel instead (macs-16).
    case (.open, .file(let file)):
      guard let link = file.link else { return file.opens && canOpenInSideColumn(url: file.url) }
      return linkOriginalFileURL(link) != nil
    case (.openInDefaultApp, .file), (.openInFinder, .file): return true
    case (.openInDefaultApp, .microspace(let id)), (.openInFinder, .microspace(let id)):
      return store.microspace(id)?.url != nil
    case (.openInDefaultApp, .folder(let node)), (.openInFinder, .folder(let node)):
      return sidebarURL(of: node) != nil
    case (.openInDefaultApp, .session(let id)): return finderTarget(for: id) != nil
    case (.openInFinder, .session(let id)): return revealTarget(for: id) != nil
    case (.openInDefaultApp, .viewer(let id)), (.openInFinder, .viewer(let id)):
      return viewer(id)?.fileURL != nil
    case (.stop, .session(let id)): return canDo(.stop, on: .session(id))
    case (.removeFromWindow, .microspace(let id)): return canRemoveFromWindow(id)
    case (.delete, .session(let id)), (.moveToBin, .session(let id)):
      return store.session(id).map { !$0.activeElsewhere && $0.conversationID != nil } ?? false
    case (.delete, .viewer), (.delete, .file): return deleteItem(for: target) != nil
    case (.moveToBin, _): return binnableURL(of: target) != nil
    default: return false
    }
  }

  /// The file or folder (or agent's package) Duplicate copies for a row, if it has one.
  func duplicableURL(of target: SidebarTarget) -> URL? {
    switch target {
    case .file(let file): duplicableURL(for: .file(file))
    case .folder(let node): duplicableURL(for: .folder(node))
    case .session(let id): duplicableURL(for: .session(id))
    default: nil
    }
  }

  /// The folder or file a row's Add to Favourites pins, if it has one.
  func favouriteURL(of target: SidebarTarget) -> URL? {
    switch target {
    case .file(let file): favouriteURL(for: .file(file))
    case .folder(let node): favouriteURL(for: .folder(node))
    case .viewer(let id): favouriteURL(for: .viewer(id))
    default: nil
    }
  }

  /// Favourite's title for these rows: Remove when every row is a favourite, else Add.
  func favouriteTitle(for targets: [SidebarTarget]) -> String {
    allFavourites(targets) ? NavbarView.removeFavouriteTitle : NavbarView.addFavouriteTitle
  }

  private func allFavourites(_ targets: [SidebarTarget]) -> Bool {
    let entries = targets.compactMap(favouriteURL(of:)).map(FavouriteFolders.entry)
    return !entries.isEmpty && entries.allSatisfy { favourites.contains($0) }
  }

  /// The menu item is enabled: every selected row can take the action (105349), so it
  /// acts on all of them. 103850's copy and move use it too.
  func isSelectionActionEnabled(_ action: SelectionAction, on targets: [SidebarTarget]) -> Bool {
    !targets.isEmpty && targets.allSatisfy { canPerform(action, on: $0) }
  }

  /// A right-click's actions, in the menu's order. For one row, those it can take now (a
  /// single-row menu hides what doesn't apply, the agent-menus design, decision 2). For
  /// several rows, every common action: one some row can't take is greyed in the menu
  /// (`isSelectionActionEnabled`), never skipping rows quietly (105349).
  ///
  /// - **A viewer's or an editor's row has no Move to Bin** (the menus redesign, macs-15):
  ///   File › Move to Bin still bins its file, its agent with it.
  func rowMenuActions(for targets: [SidebarTarget]) -> [SelectionAction] {
    let open = targets.contains { if case .viewer = $0 { true } else { false } }
    let common = commonActions(for: targets)
    return common.filter { action in
      // Move to Bin and an agent's `delete` are one menu item: the Bin's is kept.
      !(action == .delete && common.contains(.moveToBin))
        && (targets.count > 1 || isSelectionActionEnabled(action, on: targets))
        && !(open && [.moveToBin, .delete].contains(action))
    }
  }

  // MARK: Doing them

  /// A row's name in a question or a failure.
  func name(of target: SidebarTarget) -> String {
    switch target {
    case .microspace(let id): store.microspace(id)?.title ?? "A microspace"
    case .folder(let node): node.name
    case .file(let file): file.name
    case .session(let id): store.session(id)?.title ?? "An agent"
    case .viewer(let id): viewer(id)?.name ?? "A file"
    case .dormant(let place): (place.path as NSString).lastPathComponent
    case .other: "A row"
    }
  }

  /// Does `action` on every row of `targets` it applies to, in their order: one single-row
  /// call each, one question for the lot (`confirm`) before anything is ended, and a failure
  /// of one doesn't stop the rest. The failures are reported together in an alert (`alert`)
  /// and returned. Start and Restart on agents other agents stopped warn once for the lot
  /// (`confirmLift`; macs-10), and every stop goes with its request as `lift_stop`.
  @discardableResult
  func performSelection(
    _ action: SelectionAction, on targets: [SidebarTarget],
    confirm: @MainActor (SelectionQuestion) -> Bool = { confirmModal($0) },
    confirmLift: @MainActor (StopLiftQuestion) -> Bool = { confirmModal($0) }
  ) -> [SelectionFailure] {
    // Move to Bin is all or nothing (macs-3): a row that can't go stops the lot.
    // One question and one report for the lot (105349): every row is checked first, and
    // nothing is binned until the one question is answered.
    if action == .moveToBin {
      let agents = targets.filter(isAgentTarget)
      let others = targets.filter { !isAgentTarget($0) }
      if !others.isEmpty, let refusal = binRefusal(of: others) {
        alert = refusal
        return []
      }
      if agents.isEmpty { binSelection(others) } else { askDelete(agents, binning: others) }
      return []
    }
    // A row that can't take the item now (it changed since the menu opened) is reported,
    // never skipped quietly.
    let todo = targets.filter { canPerform(action, on: $0) }
    var failures: [SelectionFailure] = targets.filter { !canPerform(action, on: $0) }.map {
      SelectionFailure(name: name(of: $0), reason: "It can\u{2019}t do this now.")
    }
    guard !todo.isEmpty else {
      reportFailures(verb(of: action), of: targets.count, failures)
      return failures
    }
    var lastStarted: Session.ID?

    switch action {
    case .newSession:
      for target in todo {
        guard case .microspace(let id) = target else { continue }
        if let started = newSession(in: id) {
          lastStarted = started
        } else {
          failures.append(SelectionFailure(name: name(of: target), reason: "It is no longer open."))
        }
      }
    case .start:
      let subjects = todo.compactMap { sessionID($0) }.map { AgentSubject.session($0) }
      guard confirmStopLift(.start, on: subjects, confirm: confirmLift).proceed else { return [] }
      for target in todo {
        if case .dormant(let place) = target {
          perform(.start, onDormant: .closedFile(place))
          continue
        }
        guard case .session(let id) = target else { continue }
        let lift = liftsStop(.session(id))
        if startConversation(id, quietly: true, selecting: false, liftStop: lift) {
          lastStarted = id
        } else {
          let held = store.session(id)?.state == .inactive
          failures.append(
            SelectionFailure(
              name: name(of: target),
              reason: held ? "It is active in another app." : "It is no longer there."))
        }
      }
    case .restart:
      let ids = todo.compactMap { sessionID($0) }
      let subjects = ids.map { AgentSubject.session($0) }
      guard confirmStopLift(.restart, on: subjects, confirm: confirmLift).proceed else { return [] }
      // The warning stands in for the restart question on the rows it named.
      let warned = Set(ids.filter { stopLiftQuestion(.restart, on: [.session($0)]) != nil })
      let live = ids.filter { !warned.contains($0) }.compactMap { store.session($0) }
        .filter(\.state.isLive).map(\.title)
      if !live.isEmpty, !confirm(.restarting(live)) { return [] }
      for target in todo {
        guard let id = sessionID(target) else { continue }
        if restart(id, liftStop: liftsStop(.session(id)), confirm: { _ in true }) != true {
          failures.append(
            SelectionFailure(name: name(of: target), reason: "A restart is already under way."))
        }
      }
    case .pause:
      for target in todo {
        switch target {
        case .session(let id): pauseSession(id)
        case .microspace(let id): pauseInactiveSessions(in: id)
        default: break
        }
      }
    case .open:
      for target in todo {
        guard case .file(let file) = target else { continue }
        // A link opens its original in a column (macs-22, macs-16), never its own path.
        if let link = file.link {
          if let url = linkOriginalFileURL(link) { openFileInContentPanel(url: url) }
        } else if file.opens {
          openFileInContentPanel(url: file.url)
        }
      }
    case .openInDefaultApp:
      for target in todo {
        switch target {
        case .microspace(let id): openMicroSpaceInDefaultApp(id)
        case .folder(let node): if let url = sidebarURL(of: node) { openInDefaultApp(url) }
        case .file(let file): openInDefaultApp(file.url)
        case .session(let id): openSessionInDefaultApp(id)
        case .viewer(let id): openViewerInDefaultApp(id)
        case .dormant, .other: break
        }
      }
    case .openInFinder:
      for target in todo {
        switch target {
        case .microspace(let id): openMicroSpaceInFinder(id)
        case .folder(let node): if let url = sidebarURL(of: node) { Self.revealInFinder(url) }
        case .file(let file): Self.revealInFinder(file.url)
        case .session(let id): openSessionInFinder(id)
        case .viewer(let id): if let url = viewer(id)?.fileURL { Self.revealInFinder(url) }
        case .dormant, .other: break
        }
      }
    case .stop:
      let ids = todo.compactMap { sessionID($0) }
      let live = ids.compactMap { store.session($0) }.filter(\.state.isLive).map(\.title)
      if !live.isEmpty, !confirm(.stopping(live)) { return [] }
      for id in ids { stopSession(id, confirm: { _ in true }) }
    case .removeFromWindow:
      let ids = todo.compactMap { target -> MicroSpace.ID? in
        if case .microspace(let id) = target { id } else { nil }
      }
      let live = ids.reduce(0) { $0 + store.sessions(in: $1).count(where: \.state.isLive) }
      if live > 0, !confirm(.removing(todo.map(name(of:)), liveCount: live)) { return [] }
      for id in ids { removeFromWindow(id, confirm: { _ in true }) }
    case .moveToBin:
      break  // handled above, all or nothing
    case .delete:
      askDelete(todo)
    case .wake, .stopAfterTurn, .carryOn, .archive:
      let item: AgentItem =
        switch action {
        case .wake: .wake
        case .stopAfterTurn: .stopAfterTurn
        case .carryOn: .carryOn
        default: .archive
        }
      // One stop-lift warning for the whole selection, as Start and Restart (macs-10).
      let wakeSubjects = action == .wake ? todo.compactMap { sessionID($0) }.map { AgentSubject.session($0) } : []
      if action == .wake {
        guard confirmStopLift(.wake, on: wakeSubjects, confirm: confirmLift).proceed else { return [] }
      }
      for target in todo {
        switch target {
        case .session(let id) where action == .wake:
          unpauseSession(id, liftStop: liftsStop(.session(id)))
        case .session(let id): perform(item, on: .session(id))
        case .dormant(let place): perform(item, onDormant: .closedFile(place))
        default: break
        }
      }
    case .duplicate:
      for target in todo {
        if let url = duplicableURL(of: target) { duplicateItem(at: url) }
      }
    case .favourite:
      let entries = todo.compactMap(favouriteURL(of:)).map(FavouriteFolders.entry)
      let allIn = entries.allSatisfy { favourites.contains($0) }
      for entry in entries {
        if allIn { favourites.remove(entry) } else if !favourites.contains(entry) { favourites.add(entry) }
      }
    }

    // The last session started is the one selected, which ends the multiple selection.
    if let lastStarted { select(lastStarted) }
    reportFailures(verb(of: action), of: targets.count, failures)
    return failures
  }

  /// A row whose Move to Bin is an agent's (it asks first).
  private func isAgentTarget(_ target: SidebarTarget) -> Bool {
    switch target {
    case .session, .dormant: true
    default: false
    }
  }

  private func sessionID(_ target: SidebarTarget) -> Session.ID? {
    if case .session(let id) = target { id } else { nil }
  }

  private func verb(of action: SelectionAction) -> String {
    switch action {
    case .newSession, .start: "start"
    case .restart: "restart"
    default: "do this to"
    }
  }

  /// One alert for everything an action couldn't do: each row, and why. Nothing when all
  /// went. `to` ends the title (" to the Bin": "Couldn’t move “manager” to the Bin").
  func reportFailures(
    _ verb: String, of count: Int, _ failures: [SelectionFailure], to place: String = ""
  ) {
    guard !failures.isEmpty else { return }
    let title =
      count == 1
      ? "Couldn\u{2019}t \(verb) \u{201C}\(failures[0].name)\u{201D}\(place)"
      : "Couldn\u{2019}t \(verb) \(failures.count) of \(count)\(place)"
    alert = AppAlert(
      title: title,
      message: count == 1
        ? failures[0].reason  // the title already names the one row
        : failures.map { "\($0.name): \($0.reason)" }.joined(separator: "\n"))
  }
}
