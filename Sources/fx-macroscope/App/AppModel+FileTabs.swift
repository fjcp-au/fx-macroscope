import Foundation
import MacsModel

/// One file, one row (the human, 16 Nov; arch backlog 20261116062716): a file open in both a
/// viewer and an editor is one file session in the window, not two. Underneath they stay
/// two harness sessions (`ViewerSession`, each its own view process), neither running an
/// agent (103935).
///
/// - **The first session** of a file (the earliest in `viewers`) is the file's: its row,
///   the attached agent's place beside it, its selection id. Those that join it, of the
///   other kind, are its fellows: no row of their own, only a tab.
/// - **The side panel** shows the file's viewer, or its editor after Edit (122511: Edit
///   flips the panel in place, as it flips a strip column), then the shells.
///   `ViewerSession.frontKind`, kept on the first session, names the file's tab in
///   front; with the viewer alone there, that is View. An editor with no column that
///   `shownInPanel` marks is the panel's (`isPanelEditor`); any other editor is shown in a
///   column (`AppModel+ColumnStrip`), or hidden.
/// - **Opening** the other kind of an open file, from a menu, a link or an agent's
///   `/open-file-viewer` and `/open-file-editor`, joins it instead of adding a row.
extension AppModel {
  /// The sessions of `viewer`'s file, View first, then Edit.
  func fileGroup(of viewer: ViewerSession) -> [ViewerSession] {
    viewers.filter { $0.microspaceID == viewer.microspaceID && $0.path == viewer.path }
      .sorted { ($0.kind == .viewer ? 0 : 1) < ($1.kind == .viewer ? 0 : 1) }
  }

  /// The file's first session: the one with its row and its agent.
  func primaryViewer(of viewer: ViewerSession) -> ViewerSession {
    viewers.first { $0.microspaceID == viewer.microspaceID && $0.path == viewer.path } ?? viewer
  }

  /// Whether `viewer` joined an earlier session of its file: a tab, not a row.
  func isFellow(_ viewer: ViewerSession) -> Bool { primaryViewer(of: viewer) !== viewer }

  /// The sessions with rows: each file's first.
  var rowViewers: [ViewerSession] { viewers.filter { !isFellow($0) } }

  /// The file's viewer, or its first session while it has no viewer (one opening, or a
  /// scratch note's editor, which has a column of its own). The selection's session; the
  /// side panel's own is `frontSession(of:)`.
  func frontViewer(of viewer: ViewerSession) -> ViewerSession {
    let first = primaryViewer(of: viewer)
    return fileSession(.viewer, of: first) ?? first
  }

  /// The session the side panel shows for `viewer`'s file: its editor while that is the
  /// panel's (`isPanelEditor`, 122511), else `frontViewer(of:)`.
  func frontSession(of viewer: ViewerSession) -> ViewerSession {
    if let editor = fileSession(.editor, of: viewer), isPanelEditor(editor) { return editor }
    return frontViewer(of: viewer)
  }

  /// Whether `editor` is its file's editor in the side panel (122511): open, with no place
  /// in any window (no column, no agent's column), and Edit flipped the panel to it
  /// (`shownInPanel`, set only by `flipPanelToEditor`). A selection, a tab click or a lost
  /// last place never make one. A scratch note's editor has a column of its own.
  func isPanelEditor(_ editor: ViewerSession) -> Bool {
    guard editor.kind == .editor, !isScratchNote(editor) else { return false }
    return editor.shownInPanel
      && placements.places(of: .editor(microspace: editor.microspaceID, path: editor.path)).isEmpty
  }

  /// An editor that gains any place (a column, an agent's place, a detached view) is no
  /// longer the panel's (`shownInPanel`), so losing that place later leaves it hidden, not
  /// back in the panel. Run on every change of `placements`, so no path can miss it.
  func releasePanelEditorsWithAPlace() {
    for editor in viewers where editor.shownInPanel
    && !placements.places(of: .editor(microspace: editor.microspaceID, path: editor.path)).isEmpty
    {
      editor.shownInPanel = false
    }
  }

  /// Whether `editor` is hidden (macs-29): open, with no place in any window, its column
  /// closed or never given, and no attached agent's column showing it, and not the side
  /// panel's (`isPanelEditor`).
  func isHidden(_ editor: ViewerSession) -> Bool {
    editor.kind == .editor
      && placements.places(of: .editor(microspace: editor.microspaceID, path: editor.path)).isEmpty
      && !isPanelEditor(editor)
  }

  /// The file's session of `kind`, if it has one.
  func fileSession(_ kind: ViewerSession.Kind, of viewer: ViewerSession) -> ViewerSession? {
    fileGroup(of: viewer).first { $0.kind == kind }
  }

  /// Brings the tab of `kind` in front, when the file has one.
  func showFileTab(_ kind: ViewerSession.Kind, of viewer: ViewerSession) {
    let first = primaryViewer(of: viewer)
    guard fileSession(kind, of: first) != nil else { return }
    first.frontKind = kind
  }

  /// The side panel shows a file's viewer, or the editor Edit flipped it to
  /// (`isPanelEditor`, 122511): a viewer opens now, unselected, when the file has none, and
  /// comes in front unless the panel's editor is. A scratch note's editor has a column of
  /// its own, which the side panel points to instead.
  func giveSidePanelViewer(_ viewer: ViewerSession) {
    let first = primaryViewer(of: viewer)
    guard !isScratchNote(first) else { return }
    if let editor = fileSession(.editor, of: first), isPanelEditor(editor) { return }
    if fileSession(.viewer, of: first) == nil,
      openViewer(path: first.path, in: first.microspaceID, selecting: false) == nil
    {
      return
    }
    showFileTab(.viewer, of: first)
  }

  /// Each window's selected file gets its viewer for the side panel (`giveSidePanelViewer`):
  /// once the harness offers viewers, after a relaunch.
  func giveSidePanelViewers() {
    for window in macroWindows {
      if let id = window.selectedViewerID, let selected = viewer(id) { giveSidePanelViewer(selected) }
    }
  }

  /// Closes every session of a file: its fellows first, so the agent isn't handed on to
  /// one that is closing too. An editor saves at once first (macs-11).
  func closeFileSessions(_ group: [ViewerSession]) {
    guard let any = group.first else { return }
    let first = primaryViewer(of: any)
    for member in group.filter({ $0 !== first }) + [first] {
      saveNow(member)
      member.handle.onEnded = nil
      AppModel.log.info(
        "viewer row \(member.path): close requested (session \(member.handle.session ?? "none"))")
      member.handle.close()
      removeViewer(member.id)
    }
  }
}
