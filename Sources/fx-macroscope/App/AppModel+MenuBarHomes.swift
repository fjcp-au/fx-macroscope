import EditorCore
import Foundation
import MacroHarness
import MacsModel
import MacsTerminal

/// The menu bar's homes for the right-click items (macs-14; fx-agents-arch's
/// `docs/2026-11-30-macroscope-agent-menus-design.md`, "Every right-click item in the menu
/// bar"): what each menu bar item acts on, read from the selected row. The menus' owners
/// (`AgentMenuOwner`, `FileMenuOwner`, `ViewMenuOwner`) ask these.
extension AppModel {
  /// Agent › New Agent: an agent in the selected microspace, or with the selected folder as
  /// its home folder (as the rows' own New Agent); one in each of several selected
  /// microspaces (the several-row New Agent, `menuBarPerform`); on any other row, or none,
  /// an agent in the current microspace, as before. Returns the one agent started, if one
  /// was.
  @discardableResult
  func newAgentOnSelection() -> Session.ID? {
    if hasMultiSelection {
      menuBarPerform(SelectionAction.newSession)
      return nil
    }
    switch selectedSidebarItem?.kind {
    case .microspace(let id, _)?: return newSession(in: id)
    case .directory(let node)?: return newAgentSession(on: node)
    default: return newSessionInCurrentMicroSpace()
    }
  }

  /// Agent › New Agent is enabled where `newAgentOnSelection` would start one. Several rows
  /// go by the several-row New Agent (every row a microspace); a microspace row always can;
  /// a folder row needs its folder on this Mac (a remote microspace's has none); otherwise
  /// a current microspace
  /// (as `menuState`'s `hasMicroSpace`, read afresh).
  func canNewAgentOnSelection() -> Bool {
    if hasMultiSelection { return menuBarCan(SelectionAction.newSession) }
    switch selectedSidebarItem?.kind {
    case .microspace?: return true
    case .directory(let node)?: return sidebarURL(of: node) != nil
    default: break
    }
    return currentMicroSpaceID != nil
  }

  /// Agent › Attach Agent: the selected file row's file (a file with nothing open on
  /// it), the one row its right-click menu offered it on. Nil for any other row, for
  /// several.
  func adoptableFile() -> URL? {
    guard !hasMultiSelection,
      case .file(let file)? = selectedSidebarItem?.kind
    else { return nil }
    return file.url
  }

  // MARK: The one selected row

  /// A greyed one-row item's note, while several rows are selected.
  nonisolated static let selectOneRowNote = "Select one row"

  /// The one selected row, as column 1 or the sidebar lists it; nil for none, and for
  /// several (the items that act on one row grey out).
  var selectedSingleItem: SidebarItem? {
    guard !hasMultiSelection, let selection = sidebarSelection else { return nil }
    return selectableItems.first { $0.id == selection }
  }

  /// The selected shell row, alone.
  var selectedShellPlace: ShellPlace? {
    hasMultiSelection ? nil : macroWindow.panels.selectedShell
  }

  /// The selected shell row's shell, while the harness lists it.
  private var selectedShell: HarnessShell? {
    guard let place = selectedShellPlace else { return nil }
    return shells(of: place.owner)?.shell(place.name)
  }

  /// Edit › Copy on a selected shell row: its command's text, as its row's Copy Command;
  /// nil when no shell row is selected, or its shell runs nothing.
  var selectedShellCommand: String? {
    ShellCommandLook.copyText(selectedShell)
  }

  // MARK: File › Open in Content Panel (macs-7; the menus redesign, 153440)

  /// The File menu's title, and the rows' own for the same act. It replaces Open in Content
  /// Column and Open in New Column.
  nonisolated static let openInContentPanelTitle = "Open in Content Panel"
  /// Its greyed note while several rows are selected, one of which can't show there.
  nonisolated static let openInContentPanelNote = "Some of these rows can't open in the content panel"
  /// Its greyed note with one row or none selected.
  nonisolated static let openInContentPanelOneRowNote = "For an agent, a file or a shell"

  /// The rows Open in Content Panel acts on: the selected shell alone, else every selected
  /// row, top to bottom.
  private var contentPanelRows: [SidebarItem.Kind] {
    if let place = selectedShellPlace { return [.shell(place)] }
    let ids = selectedRowIDs
    return selectableItems.filter { ids.contains($0.id) }.map(\.kind)
  }

  /// Whether a row can show in the content panel: a shell still listed, a file that opens,
  /// an agent or an open file. Greyed for the rest (folders, microspaces). A link's is its
  /// original file's (`linkOriginalFileURL`).
  func canOpenInContentPanel(_ kind: SidebarItem.Kind) -> Bool {
    switch kind {
    case .shell(let place): return shells(of: place.owner)?.shell(place.name) != nil
    case .file(let file):
      if let link = file.link { return linkOriginalFileURL(link) != nil }
      return canOpenInSideColumn(url: file.url)
    default: return columnItem(for: kind) != nil
    }
  }

  /// Open in Content Panel can act: rows are selected, and every one of them can.
  var canOpenSelectionInContentPanel: Bool {
    let rows = contentPanelRows
    return !rows.isEmpty && rows.allSatisfy(canOpenInContentPanel)
  }

  /// Open in Content Panel: each selected row in a column of its own, at the far right of
  /// the window in front's strip; a shell in a slot.
  func openSelectionInContentPanel() {
    guard canOpenSelectionInContentPanel else { return }
    for kind in contentPanelRows { openInContentPanel(kind) }
  }

  /// One row's Open in Content Panel. A shell goes to its slot (one already showing it
  /// comes to the front, `openInNewColumn`); a file opens for a column (`openFileInContentPanel`);
  /// an agent or an open file gets a column (`openInContentPanel(_:)`). A link opens its
  /// original file, never its own path (macs-22).
  func openInContentPanel(_ kind: SidebarItem.Kind) {
    switch kind {
    case .shell(let place): openInNewColumn(place)
    case .file(let file):
      if let link = file.link {
        if let url = linkOriginalFileURL(link) { openFileInContentPanel(url: url) }
      } else {
        openFileInContentPanel(url: file.url)
      }
    default: if let item = columnItem(for: kind) { openInContentPanel(item) }
    }
  }

  /// An item in a new column at the far right of this window's strip; a column here
  /// already showing it comes forward instead, a file's viewer included (it got a new view
  /// each time before, macs-28).
  func openInContentPanel(_ item: Placed) {
    showAttachedFile(ofAgentIn: item)
    if let column = columnShowingContent(of: item) {
      macroWindow.bringColumnForward(column.id)
      return
    }
    openInColumn(item)
  }

  /// A file's Open in Content Panel: its column here comes forward while one shows it,
  /// else it opens for a new column (`openFileInColumn`).
  func openFileInContentPanel(url: URL) {
    if let place = viewerPlace(of: url),
      let column = columnShowingFile(microspace: place.microspace, path: place.path)
    {
      macroWindow.bringColumnForward(column.id)
      return
    }
    openFileInColumn(url: url)
  }

  /// The column here that already shows `item`'s content: the item's own, or for a file,
  /// any column showing that file, as its viewer or its editor.
  private func columnShowingContent(of item: Placed) -> Showing? {
    switch item {
    case .item(.viewer(let microspace, let path)), .editor(let microspace, let path):
      columnShowingFile(microspace: microspace, path: path)
    default:
      columnShowing(item)
    }
  }

  /// A column of this window's strip showing the file, in any form: its viewer (any view of
  /// it) or its editor.
  private func columnShowingFile(microspace: String, path: String) -> Showing? {
    stripColumns.first { column in
      switch column.item {
      case .item(.viewer(let m, let p)), .editor(let m, let p): m == microspace && p == path
      default: false
      }
    }
  }

  // MARK: File › Open in Navigation Panel (073438; the menus redesign, 153440)

  /// Today's Open (⌘↓), renamed by the menus redesign.
  nonisolated static let openInNavigationPanelTitle = "Open in Navigation Panel"
  /// Why it is greyed with one row or none selected (several have "Select one row").
  nonisolated static let openInNavigationPanelNote = "For a folder or microspace, or a link to one"
  /// Why File › Remove from Window is greyed outside the anonymous window.
  nonisolated static let removeFromWindowNote = "Only in the (no macrospace) window"

  /// File › Open in Navigation Panel (⌘↓) can act: one folder or microspace row that isn't
  /// the shown root already (`canOpenListRow`), or a link to one, as Finder's ⌘↓ opens an
  /// alias to a folder. Greyed for every other row, and for several.
  var canOpenSelectionInNavigationPanel: Bool {
    selectedSingleItem.flatMap(navigationPanelKey(of:)) != nil
  }

  /// The tree key Open in Navigation Panel makes the list's root for `item`: a folder's or
  /// a microspace's, or a link's original folder's; nil for every other row, and for the
  /// root already shown. The File menu's item and the row's (macs-16) both ask it.
  func navigationPanelKey(of item: SidebarItem) -> String? {
    guard canOpenListRow(item) else { return nil }
    switch item.kind {
    case .folder(let node), .directory(let node), .microspace(_, let node): return node.path
    case .file(let file):
      guard let link = file.link, case .folder(let key)? = linkOriginalItem(link) else { return nil }
      return key
    default: return nil
    }
  }

  /// File › Open in Navigation Panel (⌘↓): the folder or microspace (a link's original
  /// one too) becomes the list's root, as its double-click (which is unchanged, and still
  /// opens every other row).
  func openSelectionInNavigationPanel() {
    guard canOpenSelectionInNavigationPanel, let item = selectedSingleItem else { return }
    openListRow(item)
  }

  // MARK: File › Show Original (macs-22's, given a menu bar home by 153440)

  /// The one selected row's link, when it is a link's row.
  var selectedLink: NavLink? {
    guard case .file(let file)? = selectedSingleItem?.kind else { return nil }
    return file.link
  }

  /// Show Original can act: the selected link's original is in the macrospace.
  var canShowSelectedOriginal: Bool {
    selectedLink.map { Self.treeKey(ofOriginal: $0) != nil } ?? false
  }

  /// Why Show Original is greyed on a selected link's row; nil on any other row.
  var showSelectedOriginalNote: String? {
    guard let link = selectedLink, !canShowSelectedOriginal else { return nil }
    return Self.noOriginalReason(link)
  }

  /// Shows the selected link's original's row, as the row's Show Original.
  func showSelectedOriginal() {
    guard let link = selectedLink else { return }
    showOriginal(of: link)
  }

  // MARK: File › Archive (was Agent › Archive Agent; 153440)

  nonisolated static let archiveTitle = "Archive"

  /// The agent File › Archive acts on: a live one, or a closed file's.
  private enum ArchiveTarget {
    case live(AgentSubject)
    case dormant(DormantAgent)
  }

  /// A row's agent, as its right-click's Archive Agent has it: a folder agent's row, a
  /// file's agent's row with a live agent attached (`rowAgentSubject`), or a closed file's
  /// agent (`dormantAgent`); nil for any other row.
  private func archiveTarget(of kind: SidebarItem.Kind) -> ArchiveTarget? {
    if let subject = rowAgentSubject(of: kind) { return .live(subject) }
    if let agent = Self.dormantAgent(of: kind), case .closedFile = agent { return .dormant(agent) }
    return nil
  }

  /// File › Archive can act on a row: wherever its right-click offers Archive Agent.
  func canArchiveRow(_ kind: SidebarItem.Kind) -> Bool {
    switch archiveTarget(of: kind) {
    case .live(let subject)?: offers(.archive, for: subject) && canDo(.archive, on: subject)
    case .dormant(let agent)?: canDo(.archive, onDormant: agent)
    case nil: false
    }
  }

  /// Archives a row's agent, as its right-click's Archive Agent.
  func archiveRow(_ kind: SidebarItem.Kind) {
    guard canArchiveRow(kind) else { return }
    switch archiveTarget(of: kind) {
    case .live(let subject)?: perform(.archive, on: subject)
    case .dormant(let agent)?: perform(.archive, onDormant: agent)
    case nil: break
    }
  }

  /// Archive can act on the one selected row. Greyed for every other row, and for several.
  var canArchiveSelection: Bool { selectedSingleItem.map { canArchiveRow($0.kind) } ?? false }

  /// Why Archive is greyed on a selected folder agent's row (`archiveNote`); nil on any
  /// other row.
  var archiveSelectionNote: String? {
    guard let kind = selectedSingleItem?.kind, case .live(.session(let id))? = archiveTarget(of: kind),
      !canArchiveRow(kind)
    else { return nil }
    let note = archiveNote(forSession: id)
    return note.isEmpty ? nil : note
  }

  /// Archives the selected agent, as its row's Archive Agent.
  func archiveSelection() {
    guard let kind = selectedSingleItem?.kind else { return }
    archiveRow(kind)
  }

  // MARK: Open in Viewer and Edit (073438)

  /// File › Open in Viewer's title (its editor's is File › Edit).
  nonisolated static let openInViewerTitle = "Open in Viewer"

  /// The one selected row's file, for Open in Viewer and Edit: a file row's (when
  /// it opens here), or a viewer's or editor's row's.
  private var selectedOpenFile: (microspace: MicroSpace.ID, path: String, name: String)? {
    switch selectedSingleItem?.kind {
    case .file(let file)?:
      guard file.opens, let place = viewerPlace(of: file.url) else { return nil }
      return (place.microspace, place.path, file.url.lastPathComponent)
    case .viewer(let id)?:
      guard let viewer = viewer(id) else { return nil }
      return (viewer.microspaceID, viewer.path, viewer.name)
    case .fileAgent(let place)?:
      // A file's agent's row (084222) opens its file, as the file's row does.
      return (place.microspaceID, place.path, (place.path as NSString).lastPathComponent)
    default:
      return nil
    }
  }

  /// Open in Viewer or Edit can act: the window's harness offers that kind, and an
  /// editor needs a text file (as a viewer's Edit, `EditorRouting.isText`).
  func canOpenSelection(as kind: ViewerSession.Kind) -> Bool {
    guard let file = selectedOpenFile else { return false }
    switch kind {
    case .viewer: return offersViewers
    case .editor: return offersEditors && EditorRouting.isText(fileName: file.name)
    }
  }

  /// Open in Viewer or Edit on the selected row's file, whatever kind its click opens. Edit
  /// is the row's (`editFile`): the file's editor revealed in its column, or opened in a
  /// new one (macs-29); a viewer already open comes to the front.
  func openSelection(as kind: ViewerSession.Kind) {
    guard canOpenSelection(as: kind), let file = selectedOpenFile else { return }
    switch kind {
    case .viewer: openViewer(path: file.path, in: file.microspace)
    case .editor: editFile(path: file.path, in: file.microspace)
    }
  }

  // MARK: File › Duplicate, Rename…

  /// Duplicate: the one selected row's plain file or folder, or folder agent (its row's
  /// Duplicate).
  var selectedDuplicateURL: URL? {
    selectedSingleItem.flatMap { duplicableURL(for: $0.kind) }
  }

  /// Rename…: the one selected row, when it can be renamed in place (a folder agent's too,
  /// macs-38).
  var selectedRenameItem: SidebarItem? {
    guard let item = selectedSingleItem, renameStartName(for: item) != nil else { return nil }
    return item
  }

  /// Why File › Rename… is greyed for the one selected agent row (`renameNote`); nil for
  /// any other row, or one it renames.
  var selectedRenameNote: String? {
    guard case .session(let id)? = selectedSingleItem?.kind else { return nil }
    let note = renameNote(forSession: id)
    return note.isEmpty ? nil : note
  }
}

/// Close Shell's question from the menu bar's Close Column (`closeSideSlot`), while a
/// command runs in the shell (`FolderShells.closeNeedsAsking`): the shell header's and
/// row's words.
struct ShellCloseQuestion: ConfirmableQuestion, Equatable {
  var title: String
  var message: String
  var confirmButton: String

  @MainActor static func shell(_ name: String) -> Self {
    Self(
      title: ShellCommandLook.closeQuestion(name), message: ShellCommandLook.closeMessage,
      confirmButton: SlotHeader.closeShellTitle)
  }
}
