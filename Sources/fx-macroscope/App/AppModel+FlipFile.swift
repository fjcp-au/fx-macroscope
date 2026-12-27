import EditorCore
import Foundation
import MacsModel
import MicroProtocol

// View › Viewer and Editor (macs-10; fx-agents-arch's `docs/2026-12-06-menus-redesign-design.md`,
// "The View menu"): they act on the file in front, the active column or the front tab.
//
// - **Choosing the other one flips it in place:** a strip column's viewer becomes the file's
//   editor in the same column, or back (`flipFileInFront(to:)`); a file agent's column flips
//   the view of its file beside the transcript.
// - **The side panel flips in place** (122511): Editor on its viewer makes the panel show
//   the editor, and Viewer on that editor flips it back, saving first (`flipPanelToEditor`,
//   `flipPanelToViewer`). A slot's file is only ever a viewer: there, Editor opens the
//   editor in a new column, or brings its column forward, as ⌥ does. Editor is ticked for
//   the panel's editor, an editor's column, or a file agent's showing its editor.
// - **With ⌥ held** (`openFileInFront(as:)`): Open in Viewer and Open in Editor open that
//   mode in a new column, or bring forward a column already showing it.
// - **Leaving an editor saves at once:** a flip to its viewer saves first (`saveNow`).
// - **Greyed, with no tick,** when no file is in front; Viewer is greyed too while a merge
//   waits on the writer, which needs the editor's merge view.

/// The file View › Viewer and Editor act on.
@MainActor
enum FileInFront {
  /// A strip column showing the file: its viewer or editor (`item`), or a file agent's
  /// column, whose view of its file beside the transcript is `item`.
  case column(Showing, item: Placed)
  /// The session the side panel shows (its viewer, or its editor after Edit, 122511), or
  /// the viewer in one of its slots.
  case side(ViewerSession)

  /// The file's view in front: an editor for a column's, or the panel's.
  var kind: ViewerSession.Kind {
    switch self {
    case .column(_, .editor): .editor
    case .column: .viewer
    case .side(let session): session.kind
    }
  }

  /// The file's place.
  var file: FilePlace? {
    switch self {
    case .column(_, let item): AppModel.fileKey(of: item)
    case .side(let viewer): FilePlace(microspaceID: viewer.microspaceID, path: viewer.path)
    }
  }
}

extension AppModel {
  nonisolated static let viewerTitle = "Viewer"
  nonisolated static let editorTitle = "Editor"
  nonisolated static let openInEditorTitle = "Open in Editor"

  /// The active window's file in front: its active strip column's file (macs-8's
  /// `activeStripColumn`), a file agent's column's included; else, in tab view, the front
  /// tab's viewer; else the active side slot's viewer; else the side panel's file. Nil when
  /// none of them shows a file.
  var fileInFront: FileInFront? {
    // The selected row's active column (153923): a `.viewer` column's session, or an `.item`
    // column's file (an editor's, an attached agent's) through its strip column.
    if let index = activeRowColumn, let column = selectedRow?.columns[index].content {
      switch column {
      case .viewer:
        if let session = rowViewer(column) { return .side(session) }
      case .item(let placed):
        if let showing = stripColumns.first(where: { $0.item == placed }) {
          return fileView(ofColumn: showing).map { FileInFront.column(showing, item: $0) }
        }
      default: break
      }
    }
    if let column = activeStripColumn {
      return fileView(ofColumn: column).map { FileInFront.column(column, item: $0) }
    }
    if let panels = selectedPanels, panels.arrangement == .tabs {
      switch panels.front {
      case .row: return panels.content(of: panels.front).flatMap(rowViewer).map(FileInFront.side)
      case .file: return sidePanelViewer.map(FileInFront.side)
      default: return nil
      }
    }
    if let index = activeSideSlot { return slotViewer(index).map(FileInFront.side) }
    return sidePanelViewer.map(FileInFront.side)
  }

  /// The file a strip column shows: its viewer or editor, or a file agent's view of its
  /// file (`Placements.fileView(at:)`); nil for any other column.
  func fileView(ofColumn column: Showing) -> Placed? {
    if Self.fileKey(of: column.item) != nil { return column.item }
    return placements.place(ofShowing: column.id).flatMap(placements.fileView(at:))
  }

  /// The viewer in the active window's side slot `index`, if it holds one.
  private func slotViewer(_ index: Int) -> ViewerSession? {
    let slots = macroWindow.panels.slots
    guard slots.indices.contains(index) else { return nil }
    return slots[index]?.viewer?.session
  }

  /// The side panel's file: the selected file's session the side panel shows, its viewer
  /// or the editor it flipped to (`frontSession(of:)`); nil for a scratch note's editor.
  private var sidePanelViewer: ViewerSession? {
    selectedViewer.map(frontSession(of:)).flatMap { isScratchNote($0) ? nil : $0 }
  }

  // MARK: Enabled and ticked

  /// Whether View › Viewer or Editor (`kind`) can act now: a file is in front, the harness
  /// starts that kind, an editor only for a text file, and a flip to the viewer not while
  /// a merge waits on the writer.
  func canShowFileInFront(as kind: ViewerSession.Kind) -> Bool {
    guard let front = fileInFront, let file = front.file else { return false }
    switch kind {
    case .viewer:
      guard offersViewers else { return false }
      return front.kind == .viewer || !mergeWaits(onEditorOf: file)
    case .editor:
      return offersEditors && EditorRouting.isText(fileName: (file.path as NSString).lastPathComponent)
    }
  }

  /// Whether ⌥'s Open in Viewer or Open in Editor (`kind`) can act now: as the plain item,
  /// and only for the other kind than the one in front.
  func canOpenFileInFront(as kind: ViewerSession.Kind) -> Bool {
    guard let front = fileInFront, front.kind != kind else { return false }
    return canShowFileInFront(as: kind)
  }

  /// Whether a merge waits on the writer of `file`'s editor.
  private func mergeWaits(onEditorOf file: FilePlace) -> Bool {
    guard let editor = viewer(placed: .editor(microspace: file.microspaceID, path: file.path))?.editor
    else { return false }
    return editor.merge != nil && editor.isWriter
  }

  // MARK: Acting

  /// View › Viewer or Editor: the file in front shown as `kind`. A row column and the
  /// side panel flip in place; a slot's viewer gets its editor in a column, as ⌥ does.
  func flipFileInFront(to kind: ViewerSession.Kind) {
    guard canShowFileInFront(as: kind), let front = fileInFront, front.kind != kind else { return }
    // A file's column of the selected row flips in place there (153923).
    if let index = rowIndex(of: front) {
      flipRowColumn(at: index, to: kind)
      return
    }
    switch front {
    case .side(let session):
      if session.kind == .editor {
        flipPanelToViewer(session)
      } else if isSidePanelSession(session) {
        flipPanelToEditor(session)
      } else {
        openFileInFront(as: kind)
      }
    case .column(let column, _):
      // A file agent's column: its item is the agent, not a file (`agentKey` gives any
      // item's key, a viewer's too).
      if Self.fileKey(of: column.item) == nil {
        flipFileAgent(column, to: kind)
      } else if kind == .editor {
        flipToEditor(column)
      } else {
        flipToViewer(column)
      }
    }
  }

  /// The selected row's column showing the file in front: a viewer's `.viewer` column (not
  /// the side panel's), or an editor's `.item(.editor)` column; nil for any other.
  private func rowIndex(of front: FileInFront) -> Int? {
    guard let row = selectedRow else { return nil }
    switch front {
    case .side(let session):
      guard session.kind == .viewer, !isSidePanelSession(session) else { return nil }
      return row.index(of: .viewer(microspace: session.microspaceID, path: session.path))
    case .column(let column, _):
      guard case .editor = column.item else { return nil }
      return row.index(of: .item(column.item))
    }
  }

  /// ⌥'s Open in Viewer or Open in Editor: the file in front in `kind`, in a new column at
  /// the end of the strip; a column showing it already comes forward instead.
  func openFileInFront(as kind: ViewerSession.Kind) {
    guard canShowFileInFront(as: kind), let front = fileInFront, let file = front.file else { return }
    let columnOnly = viewers.filter { $0.microspaceID == file.microspaceID && $0.path == file.path }
      .allSatisfy(\.columnOnly)
    switch kind {
    case .editor:
      if case .column(_, .editor) = front { return }
      editFile(path: file.path, in: file.microspaceID)
    case .viewer:
      if case .column(let column, .editor) = front, let editor = viewer(placed: column.item) {
        saveLeftEditor(editor)
      }
      let item = Placed.item(.viewer(microspace: file.microspaceID, path: file.path))
      let frontID: UUID? = if case .column(let column, _) = front { column.id } else { nil }
      if let shown = stripColumns.first(where: { $0.item == item && $0.id != frontID }) {
        macroWindow.bringColumnForward(shown.id)
        return
      }
      guard let viewer = openViewer(path: file.path, in: file.microspaceID, selecting: false) else { return }
      if columnOnly { viewer.columnOnly = true }
      openInColumn(item)
    }
  }

  /// Whether `session` is what the active window's side panel shows (not a slot's file).
  private func isSidePanelSession(_ session: ViewerSession) -> Bool {
    guard let selected = selectedViewer else { return false }
    return primaryViewer(of: selected) === primaryViewer(of: session)
  }

  /// Edit on the side panel's viewer (122511): the panel shows the file's editor in the
  /// same place, and no column opens. The editor opens unselected, the file's first
  /// session names it the tab in front (`frontKind`), it is marked `shownInPanel`, and the
  /// viewer stays open behind it.
  /// An editor with a place already (a column in this window, or in another, or a file
  /// agent's) is revealed or opened in a column as before (`openEditor`, macs-22): the
  /// file has one editor, not one in the panel and one in a column. A scratch note's
  /// editor has a column of its own.
  func flipPanelToEditor(_ viewer: ViewerSession) {
    let first = primaryViewer(of: viewer)
    let item = Placed.editor(microspace: first.microspaceID, path: first.path)
    if isScratchNote(first) || !placements.places(of: item).isEmpty {
      openEditor(path: first.path, in: first.microspaceID)
      return
    }
    guard offersEditors,
      openEditor(path: first.path, in: first.microspaceID, selecting: false) != nil
    else { return }
    fileSession(.editor, of: first)?.shownInPanel = true
    showFileTab(.editor, of: first)
  }

  /// Viewer on the side panel's editor (122511): the panel shows the file's viewer again.
  /// The editor saves first and keeps its text; a waiting merge on the writer stops the flip
  /// (`canShowFileInFront`). The editor, shown nowhere now, is hidden while it holds its
  /// file's row or agent (`keepsEditor`), else closed (`closeHiddenEditors`).
  func flipPanelToViewer(_ editor: ViewerSession) {
    guard editor.kind == .editor, isPanelEditor(editor) else { return }
    // A merge waiting on the writer needs the editor's merge view: not left from here.
    guard !(editor.editor?.merge != nil && editor.editor?.isWriter == true) else { return }
    let first = primaryViewer(of: editor)
    if fileSession(.viewer, of: first) == nil,
      openViewer(path: first.path, in: first.microspaceID, selecting: false) == nil
    {
      return
    }
    editor.shownInPanel = false
    // One that stays (hidden) saves here; one that closes saves as it closes.
    if keepsEditor(editor) { saveNow(editor) }
    showFileTab(.viewer, of: first)
    closeHiddenEditors(of: first)
  }

  /// A viewer's column becomes its file's editor, in place, as a new view. The editor
  /// opens, unselected, a file open only for columns staying so (`columnOnly`). One with a
  /// place in this window already (its own column, or a file agent's) comes forward there
  /// instead.
  private func flipToEditor(_ column: Showing) {
    guard case .item(.viewer(let microspace, let path)) = column.item,
      let viewer = viewer(placed: column.item)
    else { return }
    let item = Placed.editor(microspace: microspace, path: path)
    let wasColumnOnly = isColumnOnly(viewer)
    guard let editor = openEditor(path: path, in: microspace, selecting: false) else { return }
    if wasColumnOnly { editor.columnOnly = true }
    var next = placements
    let id = UUID()
    guard next.replace(showing: column.id, with: item, id: id) else {
      revealPlace(of: item)
      return
    }
    placements = next
    editorTookColumn(item)
    macroWindow.bringColumnForward(id)
    placeSidePanel()
  }

  /// An editor's column becomes its file's viewer, in place, as a new view: the editor
  /// saves first. The editor, shown nowhere now, is hidden while it holds its file's row
  /// or agent (`keepsEditor`), else closed.
  private func flipToViewer(_ column: Showing) {
    guard case .editor(let microspace, let path) = column.item, let editor = viewer(placed: column.item)
    else { return }
    saveLeftEditor(editor)
    let wasColumnOnly = isColumnOnly(editor)
    guard let viewer = openViewer(path: path, in: microspace, selecting: false) else { return }
    if wasColumnOnly { viewer.columnOnly = true }
    var next = placements
    let id = UUID()
    guard next.replace(showing: column.id, with: .item(.viewer(microspace: microspace, path: path)), id: id)
    else { return }
    placements = next
    macroWindow.bringColumnForward(id)
    if isHidden(editor) {
      if keepsEditor(editor) {
        showFileTab(.viewer, of: editor)
      } else {
        editor.handle.onEnded = nil
        editor.handle.close()
        removeViewer(editor.id)
      }
    }
    placeSidePanel()
  }

  /// A file agent's column flips the view of its file beside the transcript: the agent's
  /// attached kind (`syncAttachedFiles`), kept as the viewer while the human chose it
  /// (`fileAgentViewers`). To the editor: it opens, and where it has its own column in
  /// this window, that column comes forward. To the viewer: the editor saves, and closes
  /// when nothing keeps it (`closeHiddenEditors`); one kept open stays hidden, the column
  /// on the viewer until Editor again.
  private func flipFileAgent(_ column: Showing, to kind: ViewerSession.Kind) {
    guard let key = Self.agentKey(column.item), let file = placements.attached[key],
      case .agent(let microspace, _) = key
    else { return }
    let editorItem = Placed.editor(microspace: microspace, path: file.path)
    switch kind {
    case .editor:
      let columnOnly = viewers.filter { $0.microspaceID == microspace && $0.path == file.path }
        .allSatisfy(\.columnOnly)
      guard let editor = openEditor(path: file.path, in: microspace, selecting: false) else { return }
      if columnOnly { editor.columnOnly = true }
      fileAgentViewers[key] = nil
      syncAttachedFiles()
      if fileView(ofColumn: column) != editorItem { revealPlace(of: editorItem) }
    case .viewer:
      guard let editor = viewer(placed: editorItem) else { return }
      saveLeftEditor(editor)
      fileAgentViewers[key] = file.path
      syncAttachedFiles()
      // The mark goes with the editor (`syncAttachedFiles`): one opened later shows.
      closeHiddenEditors(of: editor)
    }
    macroWindow.bringColumnForward(column.id)
  }

  /// Brings forward the item's place in the active window: its column, or the file
  /// agent's column showing it.
  private func revealPlace(of item: Placed) {
    guard let place = placements.place(of: item, in: macroWindow.id), case .column = place.slot,
      let showing = placements.showing(at: place)
    else { return }
    macroWindow.bringColumnForward(showing.id)
  }
}
