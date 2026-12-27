import EditorCore
import AppKit
import Foundation
import MacroHarness
import MacsSharedCore
import MicroProtocol
import UniformTypeIdentifiers
import MacsEditor
import MacsModel

/// Editor sessions (fx-agents-arch's `editor-sessions-design.md`): a text editor on one
/// file, for the human. The window's harness runs each one (a process that holds the text,
/// saves it a second after the last edit, and watches the file); this window gives it a
/// row in the tree at the file's folder, as a viewer's, and draws the editor in the
/// detail column when the row is selected. Viewers and editors share `viewers`, the
/// selection and the closing (`ViewerSession.kind` tells them apart).
///
/// - **Opened from here:** a viewer's Edit button, Edit in a file's menu, File › Open for
///   Editing…, a text file's link in a transcript (⌥-click opens the other kind), the
///   Finder service Edit in FXMacroscope. Each starts an editor through the harness and
///   selects it; a file open in an editor already is revealed instead.
/// - **One editor per file** (macs-29, 084224), **one view of it in each window** (macs-22):
///   every window's view is a peer on the one document, with shared text and undo, and its
///   own cursor and scroll (`EditorPeers`). Edit on a viewer in a column opens it in a new
///   column right of that viewer; Edit in a file's menu, in a new column at the end. Once
///   it has a column in a window, every open there reveals that column; another window
///   gets a column of its own. Edit on the side panel's viewer flips the panel to the
///   editor in place (122511, `isPanelEditor`), which then has no column in any window;
///   `sidePanelFiles` says what the panel shows.
/// - **Its column's ✕** saves at once; with another view left (another window's, or an
///   attached agent's), only that column goes. The last view's ✕ closes the editor
///   (`closeColumn`); the file's viewer, if it has one, stays.
/// - **Opened by an agent** (MICA's `/open-file-editor`): it gets a row (a tab, when its
///   file is open already: AppModel+FileTabs), never the selection, and no place of its
///   own: it is the agent's view in the agent's column where the agent is shown, else
///   hidden (macs-30); the transcript's "Opened an editor: …" line reveals it, in a column.
/// - **Closed only by the human:** the ✕ on its row, or on its column, stops the session (the
///   harness saves first); with a merge waiting, a question first (`closingEditorID`).
///
/// Offered only when the harness lists the `editor` kind (`offersEditors`).
extension AppModel {
  /// The editor shown in the detail column, if one is selected.
  var selectedEditor: ViewerSession? {
    selectedViewer.flatMap { $0.kind == .editor ? $0 : nil }
  }

  /// Whether `file` is one an editor can open here: a file inside one of this window's
  /// local microspaces, with a harness that starts editors. Whether it's text is the
  /// editor process's to say (it refuses, offering a viewer).
  func canOpenEditor(of file: URL) -> Bool {
    guard offersEditors, viewerPlace(of: file) != nil else { return false }
    var isDirectory: ObjCBool = false
    return FileManager.default.fileExists(atPath: file.path, isDirectory: &isDirectory)
      && !isDirectory.boolValue
  }

  /// Opens an editor of `file` in a column (the Finder service, a pending file); one open
  /// already is revealed. False when it isn't one an editor can open here.
  @discardableResult
  func openEditor(of file: URL) -> Bool {
    guard canOpenEditor(of: file), let place = viewerPlace(of: file) else { return false }
    return openEditor(path: place.path, in: place.microspace) != nil
  }

  /// Opens an editor of the file at `path` (relative to the microspace's root) in a new
  /// column at the end of the strip; one open already is revealed in its column in this
  /// window, else gets a column here (`showOpenEditor`, macs-22). An editor never goes in a side panel (macs-29). Nil when the
  /// window's harness starts no editors, or the microspace isn't one of its own.
  ///
  /// - **Not `selecting`:** the editor opens, or is found, and nothing else changes: the
  ///   selection and the file's tab in front stay (its caller places it in a column).
  @discardableResult
  func openEditor(path: String, in id: MicroSpace.ID, selecting: Bool = true) -> ViewerSession? {
    guard var path = WorkdirForm.normalise(path), path != WorkdirForm.root else { return nil }
    var id = id
    if let url = store.microspace(id)?.url,
      let place = viewerPlace(of: url.appendingPathComponent(path))
    {
      (id, path) = place
    }
    if let open = viewers.first(where: {
      $0.microspaceID == id && $0.path == path && $0.kind == .editor
    }) {
      if selecting { showOpenEditor(open) }
      return open
    }
    guard offersEditors, let harness = windowHarness, let microspace = store.microspace(id),
      let url = microspace.url, let location = harness.location(of: url)
    else { return nil }
    let editor = addViewer(
      harness.editor(location: location, path: path), path: path, in: microspace,
      alertsOnFailure: true)
    if selecting { showOpenEditor(editor) }
    return editor
  }

  /// Brings an editor into view: its column in this window, else a new column at the end
  /// of this window's strip, beside any other window's view of it (macs-22).
  private func showOpenEditor(_ editor: ViewerSession) {
    openInColumn(.editor(microspace: editor.microspaceID, path: editor.path))
  }

  /// The files handed over before the harness offered editors, each in an editor now.
  func openPendingEditors() {
    let files = pendingEditorFiles
    pendingEditorFiles = []
    for file in files { openEditor(of: file) }
  }

  /// Saves every editor with unsaved edits, as the app quits (macs-33): the autosave waits a
  /// second after the last edit, so the latest ones would be lost when the sessions go.
  /// Also as the app or its windows go back (macs-11, `syncFocus`).
  func saveEditors() {
    for viewer in viewers { saveNow(viewer) }
  }

  /// A viewer's Edit button: the file's one editor, opened or revealed (macs-29).
  ///
  /// - **Its editor has a column in this window:** that column is revealed. Another
  ///   window's column doesn't count: this one gets a view of its own (macs-22).
  /// - **Else:** the side panel flips to the editor in place, no column opens (122511,
  ///   `flipPanelToEditor`). The strip's Edit beside a viewer's column went with the
  ///   strip (153923); an attached agent's column offers no Edit (`ColumnContent.offersEdit`).
  func editViewer(_ id: ViewerSession.ID) {
    guard let viewer = viewer(id), viewer.kind == .viewer else { return }
    let item = Placed.editor(microspace: viewer.microspaceID, path: viewer.path)
    if placements.place(of: item, in: macroWindow.id) != nil {
      openInColumn(item)
      return
    }
    flipPanelToEditor(viewer)
  }

  /// Edit in a file's menu (macs-29): its editor in a column, revealed where it has one in
  /// this window, else in a new column at the end of the strip (macs-22); the side panel keeps what it shows. A
  /// file not open before, or open only for columns, stays without a row (`columnOnly`).
  /// With `line`, the editor scrolls there.
  func editFile(_ file: URL, at line: EditorPlace? = nil) {
    guard canOpenEditor(of: file), let place = viewerPlace(of: file) else { return }
    editFile(path: place.path, in: place.microspace, at: line)
  }

  /// Edit on a file known by its place (File › Edit on the selected row, its caller
  /// checking that an editor can open it): as `editFile(_:at:)`.
  func editFile(path: String, in id: MicroSpace.ID, at line: EditorPlace? = nil) {
    let columnOnly = viewers.filter { $0.microspaceID == id && $0.path == path }
      .allSatisfy(\.columnOnly)
    guard let editor = openEditor(path: path, in: id, selecting: false) else { return }
    if columnOnly { editor.columnOnly = true }
    if let line { editor.reveal(line) }
    openInColumn(.editor(microspace: editor.microspaceID, path: editor.path))
  }

  /// An editor that can't show its file (not text, too large): a viewer of it instead.
  /// The side panel's editor flips back to its viewer in place (`flipPanelToViewer`).
  func viewEditor(_ id: ViewerSession.ID) {
    guard let editor = viewer(id), editor.kind == .editor else { return }
    if isPanelEditor(editor) {
      flipPanelToViewer(editor)
      return
    }
    openViewer(path: editor.path, in: editor.microspaceID)
  }

  /// Whether a viewer of `name` offers Edit: a text file (`EditorRouting`).
  func offersEdit(of viewer: ViewerSession) -> Bool {
    offersEditors && viewer.kind == .viewer && EditorRouting.isText(fileName: viewer.name)
  }

  /// The transcript's "Opened an editor: …" line was clicked: its editor is revealed,
  /// or opened again when the human has closed it since.
  func revealEditor(path: String, in id: MicroSpace.ID) {
    openEditor(path: path, in: id)
  }

  /// A file link clicked in a transcript, or a file's row: a viewer, whatever the file
  /// (macs-9: every file opens in a viewer first); `other` (⌥-click) a text file's editor,
  /// as Edit is offered (a file that isn't text stays in a viewer). Falls back to whichever
  /// kind the harness offers. A link with a line (`path:42`, `path#L42-L50`; v1.96.0) opens
  /// a text file's editor there, and ⌥ its viewer.
  func openLinkedFile(_ file: URL, other: Bool, at line: EditorPlace? = nil) {
    openLinkedFile(file, click: .here(otherKind: other), at: line)
  }

  /// A file link clicked with modifier keys (045514, `LinkClick`): a plain or ⌥-click as
  /// above; ⌘ in a column of this window's content panel, which takes the focus only with
  /// ⇧ too (an editor with a line, scrolled there); ⌥⌘ alone in a new window, as the
  /// link's Open in New Window (a file with no row in a viewer, as a plain click).
  func openLinkedFile(_ file: URL, click: LinkClick, at line: EditorPlace? = nil) {
    switch click {
    case .here(let other): openLinkedFileHere(file, other: other, at: line)
    case .contentPanel(let focus): openLinkedFileInContentPanel(file, at: line, focus: focus)
    case .newWindow:
      guard let row = linkRow(for: file), let item = newWindowItem(for: row.kind) else {
        openLinkedFileHere(file, other: false, at: line)
        return
      }
      openInNewMacroWindow(item, from: macroWindow)
    }
  }

  /// ⌘-click: the file in a column here, its editor at a line when the link has one; the
  /// column takes the focus when `focus` says (⇧⌘), else the focus stays. The column is
  /// the selected row's (153923): a file's `.viewer` column, or its editor's `.item` one.
  private func openLinkedFileInContentPanel(_ file: URL, at line: EditorPlace?, focus: Bool) {
    guard let place = viewerPlace(of: file) else { return }
    if let line, EditorRouting.isText(fileName: file.lastPathComponent), offersEditors {
      // As a plain click on a line's link: the editor's column (`showOpenEditor`).
      let editor = openEditor(path: place.path, in: place.microspace)
      editor?.reveal(line)
    } else {
      openFileInContentPanel(url: file)
    }
    // Every click replaces an older request: a ⇧⌘-click names the column it opened (none
    // when it opened none), and a plain ⌘-click names none, so the focus stays.
    macroWindow.columnToFocus = focus ? rowColumn(showingFile: place) : nil
  }

  /// The selected row's column showing the file at `place`: the active one when it does
  /// (an open makes its column active), else the file's viewer column, else its editor's.
  private func rowColumn(showingFile place: (microspace: MicroSpace.ID, path: String)) -> RowColumn.Content? {
    guard let row = selectedRow else { return nil }
    let viewer = RowColumn.Content.viewer(microspace: place.microspace, path: place.path)
    let editor = RowColumn.Content.item(.editor(microspace: place.microspace, path: place.path))
    if case .row(_, let active)? = macroWindow.activeColumn, active == viewer || active == editor,
      row.index(of: active) != nil
    {
      return active
    }
    return [viewer, editor].first { row.index(of: $0) != nil }
  }

  private func openLinkedFileHere(_ file: URL, other: Bool, at line: EditorPlace?) {
    guard let place = viewerPlace(of: file) else { return }
    let wantsEditor = EditorRouting.isText(fileName: file.lastPathComponent) && (line != nil) != other
    if wantsEditor, offersEditors {
      let editor = openEditor(path: place.path, in: place.microspace)
      if let line { editor?.reveal(line) }
    } else if offersViewers {
      openViewer(path: place.path, in: place.microspace)
    } else if offersEditors {
      let editor = openEditor(path: place.path, in: place.microspace)
      if let line { editor?.reveal(line) }
    }
  }

  // MARK: Closing with a merge waiting

  /// The answer to the closing question for editor `id`: resolve the merge with every
  /// difference from one side, then close; nil (Cancel) leaves it open. Asked from its
  /// column's ✕ (`closingEditorColumn`), only the editor and its column close; from its
  /// row's, the whole file.
  func finishClosingEditor(_ id: ViewerSession.ID, with choice: EditorMerge.Choice?) {
    let column = closingEditorColumn
    closingEditorColumn = nil
    if closingEditorID == id { closingEditorID = nil }
    guard let choice, let viewer = viewer(id), let editor = viewer.editor else { return }
    editor.resolveAll(choice)
    // The resolve goes up before the stop, on the same connection, so the process has
    // the merged text before the harness's save and the stop.
    if let column, column.item == .editor(microspace: viewer.microspaceID, path: viewer.path) {
      closeEditorColumn(column, editor: viewer)
    } else {
      closeFileSessions(fileGroup(of: viewer))
    }
  }
}
