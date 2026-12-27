import Foundation
import MacsModel
import MacsTerminal

// The column strip (macs-25, 084224; fx-agents-arch's `docs/2026-12-02-windows-and-columns-design.md`,
// "The column strip"): the selected item's row columns, each an agent or a file (the strip's
// views are gone since 153923; this is its store), placed through `placements`. Open in
// Content Panel adds one at the end; its ✕ takes it out of the strip, and an agent or a file's viewer it showed stays open.
//
// - **An agent** has one place in each window (macs-18): opened in a column, it leaves that
//   window's side panel, and the window's deck gives its pane up to the column
//   (`deckHolds`). Another window may show it too, in a view of its own.
// - **A file's viewer** has any number of views (macs-28): each open is a new column, each
//   one a view of the file's one viewer session, and the side panel keeps its own.
// - **A file's editor** has one place (macs-29), a column or, after Edit on the side
//   panel's viewer, the side panel itself (122511, `isPanelEditor`); an open from a menu
//   or link puts it in a new column at the end of the strip, and a second reveals it. The
//   side panel shows the file's viewer or that editor (`sidePanelFiles`), opening a viewer
//   when the file has none (`giveSidePanelViewer`). Its column's ✕ saves and closes it
//   (`closeEditorColumn`), unless it holds its file's row and agent (`keepsEditor`): then
//   it is hidden (`hideEditor`), open with no place (`isHidden`), and Edit shows it again
//   in a new column. A hidden editor whose attached agent stops closes (`closeHiddenEditors`).
// - **An editor an agent opens** has no place of its own: it is the agent's view in the
//   agent's column, where the agent is shown, else hidden. A scratch note's editor gets a
//   column at the end of the strip, and a click on its row reveals it.
// - **A file opened from the list** has its row, which holds its session: a column's ✕
//   never lets it go; Close on the row does.
// - **A file opened only for a column** (Open in Content Panel on a file not open) has no open
//   row (`columnOnly`). Its last view closed (its last column's ✕, or its window closed),
//   macs lets go of it (`letGoOfUnshownFile`): its sessions stop, or detach while another
//   client (the phone) watches them (`WindowHarness.close`). A click on its row gives it one.
// - **An attached agent's column** (macs-30) shows its transcript beside one view of its
//   file (`fileAgentView`), which counts as the file's view: the file opens for it, only
//   for columns if it wasn't open (`openColumnFiles`), and the column's ✕ lets it go when
//   nothing else shows it, in any window. The side panel then shows the file without the
//   agent. Each window may have a column for it (macs-20), each with its own file view.

/// What a column shows, looked up from its item.
enum ColumnContent {
  /// An agent, with its pane while it runs.
  case agent(Session, SessionPane?)
  /// An attached agent while it runs, with its pane, beside the view of its file its place
  /// shows (macs-30): the file's viewer, or its editor.
  case fileAgent(Session, ProtocolPane, ViewerSession)
  /// A file, by its session of the item's kind: its viewer's, or its editor's.
  case file(ViewerSession)
  /// A file put back at launch whose viewer, or editor, opens once the harness offers
  /// them (macs-26, macs-33, `openColumnFiles`): its path in its microspace.
  case opening(String)
  /// A new agent saved before it had a stamp (macs-33): its microspace and its folder,
  /// relative to the root. A placeholder whose Start starts an agent there
  /// (`startFreshAgent`).
  case freshAgent(MicroSpace.ID, String)
  /// The item has gone (an agent archived, a file closed elsewhere): the ✕ clears it.
  case gone

  /// Whether its file's pane offers Edit: not an attached agent's column, where Edit would
  /// flip the side panel's file and not this column's (the lead's 115330, option 3).
  var offersEdit: Bool {
    switch self {
    case .fileAgent: false
    case .agent, .file, .opening, .freshAgent, .gone: true
    }
  }
}

extension AppModel {
  /// The active window's columns, left to right.
  var stripColumns: [Showing] { placements.window(macroWindow.id).columns }

  /// A file's place, for a file's viewer or its editor; nil for anything else.
  static func fileKey(of item: Placed) -> FilePlace? {
    switch item {
    case .item(.viewer(let microspace, let path)), .editor(let microspace, let path):
      FilePlace(microspaceID: microspace, path: path)
    default: nil
    }
  }

  /// Whether the agent is shown in a column of the active window: each window has its own
  /// place for an attached agent (macs-20).
  func isInColumn(_ id: Session.ID) -> Bool {
    guard let place = placed(id).flatMap({ placements.place(of: $0, in: macroWindow.id) }),
      case .column = place.slot
    else {
      return false
    }
    return true
  }

  /// The active window's first column showing `item`, if one does.
  func columnShowing(_ item: Placed) -> Showing? {
    stripColumns.first { $0.item == item }
  }

  /// The column the side panel points to instead of showing `item` itself: the item's own
  /// column, for an item with one place; for a file with an editor in a column but no
  /// viewer (a scratch note), its editor's column, as the side panel draws no scratch note
  /// (`sidePanelFiles`). A file with a viewer keeps it in the side panel; a viewer's
  /// columns are views of their own.
  func columnInsteadOfSidePanel(_ item: Placed) -> Showing? {
    if case .item(.viewer(let microspace, let path)) = item {
      let hasViewer = viewers.contains {
        $0.microspaceID == microspace && $0.path == path && $0.kind == .viewer
      }
      return hasViewer ? nil : columnShowing(.editor(microspace: microspace, path: path))
    }
    return item.hasOnePlace ? columnShowing(item) : nil
  }

  /// The file's session the side panel shows: its viewer, or its editor while that is the
  /// panel's (`isPanelEditor`, 122511); any other editor is shown in a column or hidden.
  /// Empty while the viewer opens (`giveSidePanelViewer`), or for a scratch note, whose
  /// editor has a column.
  func sidePanelFiles(of viewer: ViewerSession) -> [ViewerSession] {
    let group = fileGroup(of: viewer)
    if let editor = group.first(where: isPanelEditor) { return [editor] }
    return group.filter { $0.kind == .viewer }
  }

  /// The column showing what the side panel would show: the side panel then shows a
  /// placeholder that points to it.
  var sidePanelColumn: Showing? { sidePanelItem.flatMap(columnInsteadOfSidePanel) }

  /// The session an agent's item stands for.
  func session(placed item: Placed) -> Session? {
    switch item {
    case .item(.agent), .item(.newAgent): store.sessions.first { placed($0.id) == item }
    default: nil
    }
  }

  /// The file's session of the item's kind: its viewer's for a viewer, its editor's for an
  /// editor.
  func viewer(placed item: Placed) -> ViewerSession? {
    guard let file = Self.fileKey(of: item) else { return nil }
    let kind: ViewerSession.Kind = if case .editor = item { .editor } else { .viewer }
    return viewers.first {
      $0.microspaceID == file.microspaceID && $0.path == file.path && $0.kind == kind
    }
  }

  /// What a column shows, in `window` (the active one when nil): an attached agent's place
  /// there names the view of its file beside it (macs-20).
  func columnContent(_ item: Placed, in window: UUID? = nil) -> ColumnContent {
    if let session = session(placed: item) {
      let pane = pane(for: session.id)
      if let running = pane as? ProtocolPane, let view = fileAgentView(item, in: window) {
        return .fileAgent(session, running, view)
      }
      return .agent(session, pane)
    }
    if let viewer = viewer(placed: item) { return .file(viewer) }
    if !offersViewers, let file = Self.fileKey(of: item) { return .opening(file.path) }
    if case .item(.freshAgent(let microspace, let folder)) = item,
      store.microspace(microspace) != nil
    {
      return .freshAgent(microspace, folder)
    }
    return .gone
  }

  /// The file's session an attached agent's place shows beside its transcript
  /// (`Placements.fileView(at:)`), of the kind the place names: its place in `window` (the
  /// active one when nil), else its first; nil for an agent with no file, or while that
  /// kind isn't open (`openColumnFiles` opens it: an open viewer is never taken for an
  /// editor's place). Each window has its own place for the agent (macs-20).
  func fileAgentView(_ item: Placed, in window: UUID? = nil) -> ViewerSession? {
    guard
      let place = placements.place(of: item, in: window ?? macroWindow.id) ?? placements.place(of: item),
      let view = placements.fileView(at: place)
    else {
      return nil
    }
    return viewer(placed: view)
  }

  /// A file's item, for its row's Open in Content Panel: its viewer's, as the side panel shows
  /// (macs-30); its editor's while it has no viewer (a scratch note's).
  func fileItem(of viewer: ViewerSession) -> Placed {
    let front = frontViewer(of: viewer)
    if front.kind == .editor { return .editor(microspace: front.microspaceID, path: front.path) }
    return .item(.viewer(microspace: front.microspaceID, path: front.path))
  }

  /// An editor took a column: its file's View tab is the one in front, and it is no
  /// longer the side panel's (`shownInPanel`).
  func editorTookColumn(_ item: Placed) {
    guard case .editor = item, let editor = viewer(placed: item),
      placements.place(of: item) != nil
    else { return }
    editor.shownInPanel = false
    showFileTab(.viewer, of: editor)
  }

  /// The item a row opens in a new column: an agent's, or an open file's row. Nil for every
  /// other row (a shell's opens in a slot, as before).
  func columnItem(for kind: SidebarItem.Kind) -> Placed? {
    switch kind {
    case .session(let id):
      return placed(id)
    case .viewer(let id):
      return viewer(id).map(fileItem(of:))
    default: return nil
    }
  }

  // MARK: Opening and closing

  /// The item in a new column at the end of the active window's strip. Open in Content
  /// Panel (`openInContentPanel(_:)`, macs-7) calls it when no column here shows the item.
  ///
  /// - **A file's viewer** gets a new view each time (macs-28).
  /// - **An item with one place:** a column here showing it scrolls into view instead.
  ///   Shown in this window's side panel, it moves to the column, keeping its view.
  /// - **An item placed in another window** gets a column of its own here (macs-18), a
  ///   file's editor too (macs-22); one whose view has one host (`hasOneHost`) moves here
  ///   instead.
  ///
  /// Since the strip folded into the rows (153923) the column is the selected item's: a
  /// column of its row, at the end, brought to the front if the row has it. A viewer or a
  /// shell is the row's own column (`showInRow`). Nothing with no item selected, for the
  /// item itself, or for a new agent with no stamp yet.
  func openInColumn(_ item: Placed) {
    guard let selected = selectedItemKey, item != .item(selected) else { return }
    if case .item(.newAgent) = item { return }
    // A selection whose swap hasn't run yet (`syncFocus` comes later) swaps now, so the
    // strip is the selected item's.
    if macroWindow.panels.owner != slotOwner || macroWindow.stripItem != selected { syncItemLayout() }
    switch RowColumn.Content(placed: item) {
    case .item: break
    case let content:
      showInRow(content)
      return
    }
    let id = macroWindow.id
    if item.hasOnePlace, let column = columnShowing(item) {
      macroWindow.bringColumnForward(column.id)
      stripColumnForward(column.id, in: macroWindow)
      return
    }
    var next = placements
    let outcome: Placements.Outcome
    if item.hasOnePlace, next.shown(at: .sidePanel(id)) == item {
      outcome = next.move(from: .sidePanel(id), to: .newColumn(id, at: nil)) ?? .revealed(.sidePanel(id))
    } else {
      outcome = next.show(item, at: .newColumn(id, at: nil), oneHost: hasOneHost(item))
    }
    placements = next
    editorTookColumn(item)
    // An attached agent's column shows its file (macs-30): the file opens for it.
    if let key = Self.agentKey(item), placements.attached[key] != nil { openColumnFiles() }
    let place = outcome.place
    let showing = placements.showing(at: place)
    if place.window == id {
      placeSidePanel()
      if case .column = place.slot, let showing {
        macroWindow.bringColumnForward(showing.id)
        stripColumnForward(showing.id, in: macroWindow)
      }
    } else if let other = macroWindows.first(where: { $0.id == place.window }) {
      if case .column = place.slot, let showing {
        other.bringColumnForward(showing.id)
        stripColumnForward(showing.id, in: other)
      }
      cancelPendingReveal()
      activate(other)
      bringWindowForward(other)
    }
  }

  /// Open in Content Panel on a file's row in the explorer: a `.viewer` column of the
  /// selected item's row, its own side viewer (`showInRow`); no list session opens for it
  /// (153923). A file whose editor is in front gets the editor's column, as before.
  /// Nothing with no item selected.
  func openFileInColumn(url: URL) {
    guard selectedItemKey != nil, let place = viewerPlace(of: url) else { return }
    let open = viewers.first { $0.microspaceID == place.microspace && $0.path == place.path }
    if let open, case .editor = fileItem(of: primaryViewer(of: open)) {
      openInColumn(fileItem(of: primaryViewer(of: open)))
      return
    }
    openInColumn(.item(.viewer(microspace: place.microspace, path: place.path)))
  }

  /// Whether `viewer`'s file is open only for columns: none of its sessions has a row.
  func isColumnOnly(_ viewer: ViewerSession) -> Bool {
    fileGroup(of: viewer).allSatisfy(\.columnOnly)
  }

  /// A column's ✕: the column leaves the strip.
  ///
  /// - **An agent** keeps running.
  /// - **A file's viewer** stays open.
  /// - **A file's editor** saves and closes (macs-29, `closeEditorColumn`); with a merge
  ///   waiting, the closing question first (`closingEditorID`). One that holds its file's
  ///   row and agent is hidden instead (`keepsEditor`, `hideEditor`).
  /// - **A file's editor with another view left** (another window's column, or an attached
  ///   agent's place; macs-22): only this column goes, and its edits are saved at once
  ///   (`closeEditorView`). The document, its undo and its other views stay; a merge
  ///   waiting stays for them.
  /// - **A file opened only for columns, shown nowhere else after that:** macs lets go of
  ///   it (macs-28), an attached agent's file too, which its column showed (macs-30).
  func closeColumn(_ showing: Showing) {
    guard placements.place(ofShowing: showing.id) != nil else { return }
    closeColumnHere(showing)
  }

  /// `closeColumn`'s work, the front tab left alone.
  private func closeColumnHere(_ showing: Showing) {
    guard let place = placements.place(ofShowing: showing.id) else { return }
    if case .editor = showing.item, let editor = viewer(placed: showing.item) {
      if editorHasOtherView(than: showing) {
        closeEditorView(showing, editor: editor)
      } else if keepsEditor(editor) {
        hideEditor(showing, editor: editor)
      } else if editor.editor?.merge != nil, editor.editor?.isWriter == true {
        closingEditorColumn = showing
        closingEditorID = editor.id
      } else {
        closeEditorColumn(showing, editor: editor)
      }
      return
    }
    let fileView = placements.fileView(at: place)
    var next = placements
    next.close(at: place)
    placements = next
    placeSidePanel()
    letGoOfUnshownFile(showing.item)
    if let fileView { letGoOfUnshownFile(fileView) }
  }

  /// Whether an editor's view isn't its last (macs-22): with its column gone, another place
  /// still shows the editor (another window's column, or an attached agent's place).
  func editorHasOtherView(than showing: Showing) -> Bool {
    guard let place = placements.place(ofShowing: showing.id) else { return false }
    var next = placements
    next.close(at: place)
    return !next.places(of: showing.item).isEmpty
  }

  /// Closes one view of an editor that has others (macs-22): its column goes, and its
  /// edits are saved at once (`saveNow`), not a second after the last. The document stays
  /// open for its other views, with its undo.
  func closeEditorView(_ showing: Showing, editor: ViewerSession) {
    if let place = placements.place(ofShowing: showing.id) {
      var next = placements
      next.close(at: place)
      placements = next
    }
    saveNow(editor)
    placeSidePanel()
  }

  /// Saves an editor's edits at once, when it writes and has any unsaved: leaving an
  /// editor in any way saves at once (macs-11; fx-agents-arch's
  /// `2026-12-06-menus-redesign-design.md`), not a second after the last edit. The ways:
  /// closing or hiding its column (`closeColumn`), closing its file (`closeFileSessions`),
  /// its window closing (`removeWindow`), its row column going behind another or off
  /// screen (`leaveRowFrontEditor`), and the app or its windows going back (`syncFocus`).
  ///
  /// Never for a file gone from disk: a plain save there is Save Again, which writes it
  /// back, and that is the human's choice. The harness's own save on stop (`if_present`)
  /// still covers a column's ✕.
  func saveNow(_ editor: ViewerSession) {
    guard let document = editor.editor, document.isWriter, document.isUnsaved,
      document.state != .missing
    else { return }
    document.save()
  }

  /// An agent's item's key, for `Placements.attached`.
  static func agentKey(_ item: Placed) -> ItemKey? {
    if case .item(let key) = item { key } else { nil }
  }

  /// Hides an editor its column's ✕ keeps (macs-29): the column goes, and the editor stays
  /// open and watched, shown nowhere (`isHidden`), so its row and agent stay. Its edits are
  /// saved at once (macs-11). Each window with the file selected shows its viewer, opened
  /// now when the file has none.
  func hideEditor(_ showing: Showing, editor: ViewerSession) {
    if let place = placements.place(ofShowing: showing.id) {
      var next = placements
      next.close(at: place)
      placements = next
    }
    saveNow(editor)
    let first = primaryViewer(of: editor)
    showFileTab(.viewer, of: first)
    if macroWindows.contains(where: { $0.selectedViewerID == first.id }) {
      giveSidePanelViewer(first)
    }
    placeSidePanel()
  }

  /// Whether an editor's column ✕ leaves the editor open: it is its file's first session,
  /// holding the file's row (it was opened before the viewer, or alone). A file open only
  /// for columns, with no live agent attached, has nothing to keep: its editor closes.
  func keepsEditor(_ editor: ViewerSession) -> Bool {
    guard !isFellow(editor) else { return false }
    let group = fileGroup(of: editor)
    return !group.allSatisfy(\.columnOnly) || isAgentLive(group)
  }

  /// Whether a live agent is attached to the group's file (103935: the store says; a file
  /// runs no agent of its own).
  func isAgentLive(_ group: [ViewerSession]) -> Bool {
    group.first.map(isLiveFileAgent) ?? false
  }

  /// Closes an editor's column and the editor with it (one editor per file, macs-29): its
  /// edits are saved at once (macs-11), the save sent ahead of the stop. The file's viewer,
  /// if it has one, stays, unless it was open only for columns and is shown nowhere now.
  func closeEditorColumn(_ showing: Showing, editor: ViewerSession) {
    if let place = placements.place(ofShowing: showing.id) {
      var next = placements
      next.close(at: place)
      placements = next
    }
    saveNow(editor)
    editor.handle.onEnded = nil
    editor.handle.close()
    removeViewer(editor.id)
    placeSidePanel()
    letGoOfUnshownFile(.item(.viewer(microspace: editor.microspaceID, path: editor.path)))
  }

  /// Closes each hidden editor of `viewer`'s file once its agent sleeps (macs-30; the
  /// review's L4), as its column's ✕ would, and the file's viewer with it when nothing
  /// shows it.
  ///
  /// - **Closes:** a fellow (an agent's editor beside the file's first session), or a
  ///   column-only file's editor whose agent isn't live; `keepsEditor` keeps neither.
  /// - **Stays:** an editor holding its file's row, as its row does, until Close on the
  ///   row; and a writer with a merge waiting, which needs the closing question.
  func closeHiddenEditors(of viewer: ViewerSession) {
    let editors = fileGroup(of: viewer).filter {
      isHidden($0) && !keepsEditor($0) && !($0.editor?.merge != nil && $0.editor?.isWriter == true)
    }
    for editor in editors where self.viewer(editor.id) != nil {
      saveNow(editor)
      editor.handle.onEnded = nil
      editor.handle.close()
      removeViewer(editor.id)
    }
    guard !editors.isEmpty else { return }
    placeSidePanel()
    letGoOfUnshownFile(.item(.viewer(microspace: viewer.microspaceID, path: viewer.path)))
  }

  /// Closes a file no window shows any more (macs-28; the design's "a viewer nobody shows
  /// closes"): no view of its viewer or its editor in any window's side panel or columns,
  /// an attached agent's place in any window included (macs-20). Its sessions
  /// close, each stopped, or detached while another client watches it (the phone's view
  /// goes on).
  ///
  /// - **Left open while its row holds it:** a file opened from the list; Close on the row
  ///   lets it go.
  /// - **Closed though an agent is attached** (103935): a file runs no agent of its own, and
  ///   its attached agents run on without its view.
  /// - **An editor opened only for columns closes too** (macs-30: an attached agent's code
  ///   file), saving as its column's ✕ does; left open while it has a merge waiting, which
  ///   needs the closing question.
  /// - **Left open while an attached agent's place shows it** (macs-30): `places(of:)`
  ///   counts that place as the file's view.
  func letGoOfUnshownFile(_ item: Placed) {
    guard let file = Self.fileKey(of: item),
      placements.places(of: .item(.viewer(microspace: file.microspaceID, path: file.path))).isEmpty,
      placements.places(of: .editor(microspace: file.microspaceID, path: file.path)).isEmpty
    else { return }
    let group = viewers.filter { $0.microspaceID == file.microspaceID && $0.path == file.path }
    guard !group.isEmpty, group.allSatisfy(\.columnOnly),
      !group.contains(where: { $0.editor?.merge != nil && $0.editor?.isWriter == true })
    else { return }
    closeFileSessions(group)
  }

  // MARK: Saved with the window (macs-26)

  /// The active window's columns as its record keeps them, left to right, each by a
  /// lasting name (`savedItem`), the strip's front tab marked (macs-33).
  var columnsToSave: [WindowRecord.Column] {
    let front = macroWindow.stripFront
    return stripColumns.compactMap { showing in
      savedItem(showing.item).map {
        WindowRecord.Column(item: $0, front: showing.id == front ? true : nil)
      }
    }
  }

  /// A column's item by a name that outlives a relaunch: a new agent with no stamp yet is
  /// saved as a fresh agent in the folder it was started in (macs-33), and one whose
  /// session has gone is left out. Anything else, as it is.
  func savedItem(_ item: Placed) -> Placed? {
    guard case .item(.newAgent(let session)) = item else { return item }
    guard let id = UUID(uuidString: session), let found = store.session(id) else { return nil }
    if let key = layoutKey(of: id) { return .item(key.item) }
    let folder = Self.relativeFolder(
      found.savedDirectory, under: store.microspace(found.microspaceID)?.url)
    return .item(.freshAgent(microspace: found.microspaceID, folder: folder))
  }

  /// `directory` relative to `root`, `""` for the root itself, or for a directory that is
  /// nil or not under the root.
  static func relativeFolder(_ directory: String?, under root: URL?) -> String {
    guard let directory, let root else { return "" }
    let base = root.standardizedFileURL.path
    let path = URL(fileURLWithPath: directory).standardizedFileURL.path
    guard path.hasPrefix(base + "/") else { return "" }
    return String(path.dropFirst(base.count + 1))
  }

  /// A fresh agent's folder as a directory to start in: nil for the root; nil too when the
  /// microspace has no path on this Mac.
  static func freshAgentDirectory(_ folder: String, under root: URL?) -> String? {
    guard !folder.isEmpty, let root else { return nil }
    return root.appendingPathComponent(folder).path
  }

  /// A fresh agent's Start (macs-33): starts an agent in its folder, which takes the
  /// placeholder's column, as a new agent's place, and keeps its view's id.
  func startFreshAgent(in showing: Showing) {
    guard case .item(.freshAgent(let microspace, let folder)) = showing.item,
      let space = store.microspace(microspace)
    else { return }
    let directory = Self.freshAgentDirectory(folder, under: space.url)
    guard let id = newSession(in: microspace, directory: directory), let item = placed(id) else {
      return
    }
    // The placeholder's row gets the new agent in its place, whichever item the new
    // session selected (153923).
    replaceInRows(showing.item, with: item) {
      var next = placements
      next.replace(showing: showing.id, with: item)
      if next != placements { placements = next }
    }
  }

  /// Puts a saved window's columns back into the active window's strip, at its end, left
  /// to right (the windows design's "Saving and restoring").
  ///
  /// - **One place per window:** an agent an earlier column of this window has placed
  ///   already is left out; one another window shows comes back here too (macs-18), unless
  ///   its view has one host (`hasOneHost`). A file's viewer has any number of views
  ///   (macs-28), so each of its columns comes back.
  /// - **An item that is gone is left out:** an agent no longer listed, a microspace gone,
  ///   a fresh agent's folder gone.
  /// - **A file** comes back as its viewer, an editor's as its editor (macs-33): opened at
  ///   once when the harness offers them, else once it does (`openColumnFiles`); a file
  ///   that has gone is dropped then.
  /// - **An agent** shows its placeholder (Start) until it runs; launch starts none. A
  ///   fresh agent shows its own (`startFreshAgent`).
  /// - **The strip's front tab** comes back in front (`MacroWindow.stripFront`).
  func restoreColumns(_ columns: [WindowRecord.Column]) {
    let id = macroWindow.id
    var next = placements
    next.addWindow(id)
    var front: UUID?
    for column in columns {
      let item = column.item
      guard restorable(item) else {
        // A held record restores once its microspace is listed (macs-3), so an agent that
        // is still not there is gone: left out, and said.
        if case .item(.agent) = item {
          windowLog.info("window restore: a saved agent column is left out, the agent is no longer listed")
        }
        continue
      }
      let oneHost = hasOneHost(item)
      if item.hasOnePlace, (oneHost ? next.place(of: item) : next.place(of: item, in: id)) != nil {
        continue
      }
      let showing = UUID()
      guard case .placed = next.show(item, at: .newColumn(id, at: nil), id: showing, oneHost: oneHost)
      else {
        continue
      }
      if column.front == true { front = showing }
    }
    if next != placements { placements = next }
    if let front { macroWindow.stripFront = front }
    if offersViewers { openColumnFiles() }
  }

  /// Whether a saved column's item is still there to show: an agent still listed, a file
  /// in a microspace still open (whether the file is, `openColumnFiles` finds out), or a
  /// fresh agent whose folder is still there.
  private func restorable(_ item: Placed) -> Bool {
    switch item {
    case .item(.agent): session(placed: item) != nil
    case .item(.viewer(let microspace, _)), .editor(let microspace, _):
      store.microspace(microspace) != nil
    case .item(.freshAgent(let microspace, let folder)):
      if let space = store.microspace(microspace) {
        Self.freshAgentDirectory(folder, under: space.url).map(Self.isDirectory) ?? true
      } else {
        false
      }
    default: false
    }
  }

  /// Opens the viewer, or the editor (macs-33), of each file column, in every window, that
  /// has none yet, unselected; a column whose file has gone is dropped. Once the harness
  /// offers viewers (`harnessRegistryChanged`), and at a restore while it does. A harness
  /// that starts no editors gets its file's viewer in an editor's column instead.
  ///
  /// A file not open before opens only for its columns (`columnOnly`, macs-28): no open
  /// row, and its last column's ✕ lets it go.
  func openColumnFiles() {
    guard offersViewers else { return }
    var items: [Placed] = []
    for window in macroWindows {
      for (index, showing) in placements.window(window.id).columns.enumerated() {
        // An attached agent's column shows its file: opened for it, never dropped for it.
        if let view = placements.fileView(at: .column(index, in: window.id)) {
          if viewer(placed: view) == nil { openAttachedFile(view) }
          continue
        }
        guard Self.fileKey(of: showing.item) != nil, viewer(placed: showing.item) == nil,
          !items.contains(showing.item)
        else { continue }
        items.append(showing.item)
      }
    }
    // Open before: a file whose sessions all open here is open only for its columns.
    let open = Set(viewers.map { FilePlace(microspaceID: $0.microspaceID, path: $0.path) })
    for item in items {
      guard let file = Self.fileKey(of: item) else { continue }
      let wasOpen = open.contains(file)
      let viewerItem = Placed.item(.viewer(microspace: file.microspaceID, path: file.path))
      // A file that has gone leaves as it is: an editor's column turned into its viewer's
      // first would be the row's own `.viewer` column, kept (engineer-2's 13).
      guard fileExists(file) else {
        dropColumns(of: file)
        continue
      }
      if case .editor = item, !offersEditors {
        var next = placements
        next.rekey(item, to: viewerItem)
        if next != placements { placements = next }
        if viewer(placed: viewerItem) == nil { openColumnFile(viewerItem, file, wasOpen: wasOpen) }
        continue
      }
      openColumnFile(item, file, wasOpen: wasOpen)
    }
  }

  /// Opens one file column's session, of the item's kind, unselected; drops the file's
  /// columns when it has gone.
  private func openColumnFile(_ item: Placed, _ file: FilePlace, wasOpen: Bool) {
    let opened: ViewerSession? =
      if !fileExists(file) {
        nil
      } else if case .editor = item {
        openEditor(path: file.path, in: file.microspaceID, selecting: false)
      } else {
        openViewer(path: file.path, in: file.microspaceID, selecting: false)
      }
    if let opened {
      if !wasOpen { opened.columnOnly = true }
      return
    }
    dropColumns(of: file)
  }

  /// Whether the file is on disk, under its listed microspace.
  private func fileExists(_ file: FilePlace) -> Bool {
    guard let root = store.microspace(file.microspaceID)?.url else { return false }
    return FileManager.default.fileExists(atPath: root.appendingPathComponent(file.path).path)
  }

  /// A gone file's viewer and editor columns leave every window.
  private func dropColumns(of file: FilePlace) {
    var next = placements
    next.remove(.item(.viewer(microspace: file.microspaceID, path: file.path)))
    next.remove(.editor(microspace: file.microspaceID, path: file.path))
    if next != placements { placements = next }
  }

  /// Opens an attached agent's file for its column, unselected, in the view its place
  /// shows (`attachedKind`: the file's default view): only for columns if it wasn't open. A
  /// file that has gone stays closed, and the column shows the agent alone.
  ///
  /// - **A stopped agent's column** opens its file too, on purpose: the column draws the
  ///   agent's Start alone (`columnContent`), and the file is ready beside it once it runs.
  private func openAttachedFile(_ view: Placed) {
    guard let file = Self.fileKey(of: view) else { return }
    let wasOpen = viewers.contains { $0.microspaceID == file.microspaceID && $0.path == file.path }
    guard let root = store.microspace(file.microspaceID)?.url,
      FileManager.default.fileExists(atPath: root.appendingPathComponent(file.path).path)
    else { return }
    let opened =
      if case .editor = view {
        openEditor(path: file.path, in: file.microspaceID, selecting: false)
      } else {
        openViewer(path: file.path, in: file.microspaceID, selecting: false)
      }
    if let opened, !wasOpen { opened.columnOnly = true }
  }

  /// Drops a file's columns whose session has gone: its viewer's once it has no viewer
  /// session, its editor's once it has no editor, so no column shows Gone. Once none of its
  /// sessions is left, its side panel views go too.
  func forgetFileColumns(microspace: MicroSpace.ID, path: String) {
    let group = viewers.filter { $0.microspaceID == microspace && $0.path == path }
    let viewerItem = Placed.item(.viewer(microspace: microspace, path: path))
    let editorItem = Placed.editor(microspace: microspace, path: path)
    var next = placements
    if group.isEmpty {
      next.remove(viewerItem)
      next.remove(editorItem)
    } else {
      if !group.contains(where: { $0.kind == .viewer }) { next.closeColumns(of: viewerItem) }
      if !group.contains(where: { $0.kind == .editor }) { next.closeColumns(of: editorItem) }
    }
    if next != placements { placements = next }
  }
}
