import EditorCore
import AppKit
import Foundation
import MacroHarness
import MacsSharedCore
import MicroProtocol
import MacsEditor
import MacsModel
import MacsTerminal

/// Viewer sessions (fx-agents-arch's `viewer-sessions-design.md`, phase 1): a read-only
/// view of one file, for the human. The window's harness runs each one (a process that
/// reads the file under its microspace's rules, watches it, and sends it again when it
/// changes); this window gives it a row in the tree at the file's folder, and draws the
/// file in the detail column when the row is selected.
///
/// - **Opened from here:** a file dropped on the sidebar, File › Open…, a file path
///   clicked in a transcript. Each starts a viewer through the harness and selects it;
///   a file already open is revealed instead.
/// - **Opened by an agent** (MICA's `/open-file`): the harness starts it, and it shows
///   up in the harness's registry. It gets a row (a tab, when its file is open already), and never the selection; the
///   transcript's "Opened a viewer: …" line reveals it when clicked.
/// - **Closed only by the human:** the ✕ on its row stops the session, for every watcher.
///
/// Offered only when the harness lists the `viewer` kind (`offersViewers`).
extension AppModel {
  /// The viewer or editor shown in the detail column, if a file is selected: of a file
  /// open in both, the one whose tab is in front (`AppModel+FileTabs`).
  var selectedViewer: ViewerSession? {
    macroWindow.selectedViewerID.flatMap { id in viewers.first { $0.id == id } }.map(frontViewer(of:))
  }

  func viewer(_ id: ViewerSession.ID) -> ViewerSession? { viewers.first { $0.id == id } }

  /// The viewers whose rows sit directly under a microspace's node (`folder` nil) or a
  /// directory's, by file name in Finder's natural order: one row a file, whatever it
  /// is open in. The starred agents' files come first, each group in that order.
  func sidebarViewers(in id: MicroSpace.ID, folder: String?) -> [ViewerSession] {
    // A scratch note's row is under Notes (macs-6).
    if isScratchNotes(in: id, folder: folder) { return [] }
    let sorted = rowViewers.filter { $0.microspaceID == id && $0.folder == folder && !isColumnOnly($0) }
      .sorted { a, b in
        switch a.name.localizedStandardCompare(b.name) {
        case .orderedAscending: true
        case .orderedDescending: false
        case .orderedSame: a.id.uuidString < b.id.uuidString
        }
      }
    // A file's star is its live attached agent's (103935).
    let starred = starredFiles()
    return HarnessStarred.starredFirst(sorted) { starred.contains($0.place) }
  }

  /// A file's place, for its viewers' rows: its microspace, its folder (nil directly under
  /// the microspace) and its name.
  struct ViewerFileKey: Hashable {
    let microspace: MicroSpace.ID
    let folder: String?
    let name: String
  }

  /// `sidebarViewers(in:folder:)` for every file at once, by file (item 144653): one pass
  /// over the rows' viewers a build, where each file node sorted its microspace's every
  /// viewer. Each file's are in the same order: by id (their names are the same). A file's
  /// sessions share its one star, its attached agent's (103935), so none sorts ahead of
  /// another for it.
  func sidebarViewersByFile() -> [ViewerFileKey: [ViewerSession]] {
    var byFile: [ViewerFileKey: [ViewerSession]] = [:]
    for viewer in rowViewers where !isColumnOnly(viewer) && !isScratchNote(viewer) {
      let key = ViewerFileKey(microspace: viewer.microspaceID, folder: viewer.folder, name: viewer.name)
      byFile[key, default: []].append(viewer)
    }
    return byFile.mapValues { group in group.sorted { $0.id.uuidString < $1.id.uuidString } }
  }

  /// Where a viewer's file is, relative to the macrospace: the window's subtitle.
  func viewerSubtitle(_ viewer: ViewerSession) -> String {
    guard let microspace = store.microspace(viewer.microspaceID) else { return "" }
    let location: String
    if let base = relativePath(of: microspace) {
      location = base.isEmpty ? displayName : base
    } else {
      location = microspace.displayPath
    }
    return viewer.folder.map { location + "/" + $0 } ?? location
  }

  // MARK: Selecting and revealing

  /// Shows a viewer in the detail column, opening the rows above its own and scrolling
  /// it into view. A file's second session has no row: its file's is selected, with the
  /// second's tab in front. Opening a file brings the tab of the kind opened to the front;
  /// a click on its row (`keepingTab`) leaves the tab as it was. The side panel shows the
  /// file's viewer, opened now when it has none (`giveSidePanelViewer`, macs-30); a scratch
  /// note's editor is shown in its own column at the end of the strip, or revealed there.
  func selectViewer(_ id: ViewerSession.ID, keepingTab: Bool = false) {
    guard let viewer = viewer(id) else { return }
    let first = primaryViewer(of: viewer)
    // Selected, the file has a row, which holds its session (macs-28).
    for member in fileGroup(of: first) { member.columnOnly = false }
    if !keepingTab { showFileTab(viewer.kind, of: first) }
    giveSidePanelViewer(first)
    setSelectedViewer(first.id)
    setExpanded(treeKeys(down: viewer.microspaceID, workdir: viewer.folder), true)
    revealCount += 1
    if isScratchNote(first), fileSession(.viewer, of: first) == nil,
      fileSession(.editor, of: first) != nil
    {
      openInColumn(.editor(microspace: first.microspaceID, path: first.path))
    }
  }

  /// A click on an open viewer's row (a file already open, in the explorer): its viewer is
  /// selected, so the click always shows something (fx-agents-arch, 15 Nov: "clicking the
  /// file does nothing" -- the row was selected already, so the list sent no change).
  func clickViewerRow(_ id: ViewerSession.ID) {
    guard viewer(id) != nil else { return }
    selectViewer(id, keepingTab: true)
  }

  // MARK: Opening

  /// The local microspace of this window that holds `file`, and the file's path
  /// relative to its root; nil for a file outside every one of them. With one
  /// microspace inside another it is the outer one, as fx-macroharness has it (the
  /// outermost folder with a `.microspace/` on the way down to the file), so a viewer
  /// started here and the same one listed by the harness are placed alike.
  func viewerPlace(of file: URL) -> (microspace: MicroSpace.ID, path: String)? {
    let path = file.standardizedFileURL.resolvingSymlinksInPath().path
    var best: (id: MicroSpace.ID, root: String)?
    for microspace in store.microspaces {
      guard let url = microspace.url else { continue }
      let root = url.standardizedFileURL.resolvingSymlinksInPath().path
      guard path.hasPrefix(root == "/" ? "/" : root + "/") else { continue }
      if best.map({ root.count < $0.root.count }) ?? true { best = (microspace.id, root) }
    }
    guard let best else { return nil }
    let relative = String(path.dropFirst(best.root == "/" ? 1 : best.root.count + 1))
    return relative.isEmpty ? nil : (best.id, relative)
  }

  /// The folders whose files a link may be drawn red for when missing (085313): this window's
  /// local microspaces and the home folder.
  func missingLinkRoots() -> [URL] {
    store.microspaces.compactMap(\.url) + [FileManager.default.homeDirectoryForCurrentUser]
  }

  /// Whether `file` is one a viewer can open here: a file (not a folder) inside one of
  /// this window's local microspaces, with a harness that starts viewers.
  func canOpenViewer(of file: URL) -> Bool {
    guard offersViewers, viewerPlace(of: file) != nil else { return false }
    var isDirectory: ObjCBool = false
    return FileManager.default.fileExists(atPath: file.path, isDirectory: &isDirectory)
      && !isDirectory.boolValue
  }

  /// Opens a viewer of `file` and selects it (a drop, File › Open…); one already open
  /// is revealed. False when it isn't one a viewer can open here.
  @discardableResult
  func openViewer(of file: URL) -> Bool {
    guard canOpenViewer(of: file), let place = viewerPlace(of: file) else { return false }
    return openViewer(path: place.path, in: place.microspace) != nil
  }

  /// Opens a viewer of the file at `path` (relative to the microspace's root) and
  /// selects it; one already open is revealed instead. Nil when the window's harness
  /// starts no viewers, or the microspace isn't one of its own. A start the harness
  /// refuses (a file outside every microspace) alerts, and its row goes. `selecting` false
  /// (a viewer's window put back at launch, M1) leaves the selection be.
  @discardableResult
  func openViewer(path: String, in id: MicroSpace.ID, selecting: Bool = true) -> ViewerSession? {
    guard let place = filePlace(path: path, in: id) else { return nil }
    let (id, path) = (place.microspaceID, place.path)
    if let open = viewers.first(where: {
      $0.microspaceID == id && $0.path == path && $0.kind == .viewer
    }) {
      if selecting { selectViewer(open.id) }
      return open
    }
    guard offersViewers, let harness = windowHarness, let microspace = store.microspace(id),
      let url = microspace.url, let location = harness.location(of: url)
    else { return nil }
    let viewer = addViewer(
      harness.viewer(location: location, path: path), path: path, in: microspace,
      alertsOnFailure: true)
    if selecting { selectViewer(viewer.id) }
    return viewer
  }

  /// Where the file at `path` (relative to the root of microspace `id`) lives, as a viewer
  /// is kept: the path in its normal form (`WorkdirForm.normalise`), and a file of a
  /// microspace inside another the outer one's. Nil for no file (the root, or a path that
  /// leaves it). Every way of opening a file by path goes through it, so one file is one
  /// place and an open viewer is found again (074108 review).
  func filePlace(path: String, in id: MicroSpace.ID) -> FilePlace? {
    guard var path = WorkdirForm.normalise(path), path != WorkdirForm.root else { return nil }
    var id = id
    if let url = store.microspace(id)?.url,
      let place = viewerPlace(of: url.appendingPathComponent(path))
    {
      (id, path) = place
    }
    return FilePlace(microspaceID: id, path: path)
  }

  /// The transcript's "Opened a viewer: …" line was clicked in a session of `id`: the file
  /// shows in a side slot beside the transcript (044225), the selection staying on the
  /// agent; where no slot can take it, its viewer is revealed as the selection, as before.
  func revealViewer(path: String, in id: MicroSpace.ID) {
    guard let place = filePlace(path: path, in: id) else { return }
    if canOpenInSideColumn(place) {
      showBesideTranscript(place)
    } else {
      openViewer(path: path, in: id)
    }
  }

  /// A viewer the harness runs that this window doesn't watch (an agent's `/open-file`,
  /// another client's, or one the harness reopened): it gets a row (a tab, when its file is open already), never the
  /// selection. False when it can't be placed yet (no path in its summary, or a
  /// microspace this window doesn't list): it is tried again as the registry changes.
  func attachViewer(_ info: HarnessSessionInfo, in harness: WindowHarness) -> Bool {
    // A viewer's location is its file's folder; its summary names its microspace.
    guard let place = info.summary?.microspace,
      let id = microspaceID(atHarnessLocation: place, in: harness),
      let microspace = store.microspace(id),
      let path = info.summary?.path.flatMap(WorkdirForm.normalise), path != WorkdirForm.root
    else { return false }
    let kind: ViewerSession.Kind = info.kind == HarnessKind.editor ? .editor : .viewer
    // One this window is starting right now: its `started` is on the way.
    // A row or slot with no live session behind it gives way to the running one (092143):
    // it would otherwise block the adoption for good and show an old picture.
    emptyStaleSideSlots(for: FilePlace(microspaceID: id, path: path), in: harness)
    for stale in viewers where stale.microspaceID == id && stale.path == path && stale.kind == kind
      && harness.isStale(stale.handle)
    {
      AppModel.log.info(
        "viewer row \(path) is stale (session \(stale.handle.session ?? "none")): replaced by \(info.session)"
      )
      stale.handle.onEnded = nil
      removeViewer(stale.id)
    }
    if viewers.contains(where: { $0.microspaceID == id && $0.path == path && $0.kind == kind }) {
      return false
    }
    // A side slot's viewer, starting or running: it has no row.
    if isSideColumnSession(FilePlace(microspaceID: id, path: path), kind: kind, session: info.session) {
      return false
    }
    let joins = viewers.contains { $0.microspaceID == id && $0.path == path }
    let handle: HarnessFileSession =
      kind == .editor
      ? harness.editor(location: info.location, path: path, attachingTo: info.session)
      : harness.viewer(location: info.location, path: path, attachingTo: info.session)
    let viewer = addViewer(handle, path: path, in: microspace, alertsOnFailure: false)
    AppModel.log.info("viewer row \(path): attached to session \(info.session)")
    viewer.summaryState = info.summary?.state
    viewer.summaryUnsaved = info.summary?.unsaved ?? false
    // An agent's `/open-file-viewer` on a file already open: its tab comes to the front
    // (a row of its own, never the selection, when the file wasn't). An editor never joins
    // the side panel (macs-30): an attached agent's column shows it (`syncAttachedFiles`),
    // else it is hidden until Edit shows it.
    if joins, kind == .viewer { showFileTab(kind, of: viewer) }
    // The file a folder session was just turned into: its session is the selection.
    if adoptedFile == FilePlace(microspaceID: id, path: path) {
      adoptedFile = nil
      selectViewer(viewer.id)
    }
    // An agent asked for it in a window of its own, before its row came (095948).
    takeWaitingViewerWindow(viewer, session: info.session)
    return true
  }

  /// A panel (a row's, or a side or parked slot's) whose session is gone, with no running
  /// session for its file to join, opens itself again (092143): nobody closed it, so nobody
  /// meant to stop it. It keeps its row and its last reading, shown as not live until the
  /// new session begins. A start that fails leaves it not live, and it is tried again at the
  /// next registry change.
  func reopenStaleViewers(in harness: WindowHarness) {
    guard harness.offersViewers else { return }
    let slots = macroWindows.flatMap { $0.panels.slots + $0.panels.parked.values.flatMap(\.slots) }
      .compactMap { $0?.viewer?.session }
    for panel in viewers.filter({ $0.kind == .viewer }) + slots
    where harness.isStale(panel.handle) && !runsViewer(for: panel.place, in: harness) {
      reopen(panel, in: harness)
    }
  }

  private func reopen(_ panel: ViewerSession, in harness: WindowHarness) {
    guard let microspace = store.microspace(panel.microspaceID), let url = microspace.url,
      let location = harness.location(of: url)
    else { return }
    AppModel.log.info(
      "panel \(panel.path) is stale (session \(panel.handle.session ?? "none")): reopening")
    // Never `close()` the old handle: another handle may watch its session.
    panel.handle.onEnded = nil
    let new = harness.viewer(location: location, path: panel.path)
    panel.replaceHandle(with: new)
    new.onBegan = { [weak panel] in panel?.markLive() }
    wire(new, to: panel)
    new.onEnded = { [weak panel] in panel?.markNotLive() }
    do {
      try new.open()
    } catch {
      new.failed(error.localizedDescription)
      new.close()
    }
  }

  /// Whether the harness lists a running viewer session of `place`.
  private func runsViewer(for place: FilePlace, in harness: WindowHarness) -> Bool {
    harness.registry.sessions.contains { info in
      guard info.kind == HarnessKind.viewer, let location = info.summary?.microspace,
        let id = microspaceID(atHarnessLocation: location, in: harness),
        let path = info.summary?.path.flatMap(WorkdirForm.normalise)
      else { return false }
      return id == place.microspaceID && path == place.path
    }
  }

  /// Carries a handle's summary, moves and diagnostics to its panel; a row and a reopened
  /// panel are wired the same way.
  private func wire(_ handle: HarnessFileSession, to viewer: ViewerSession) {
    // A view's summary has no agent fields (103935): its file's state alone.
    handle.onSummary = { [weak viewer] summary in
      viewer?.summaryState = summary?.state
      viewer?.summaryUnsaved = summary?.unsaved ?? false
    }
    handle.onMoved = { [weak self, weak viewer] path in
      viewer?.moved(to: path)
      self?.refreshConversations(in: viewer.map { [$0.microspaceID] })
    }
    handle.onDiagnostic = { [weak viewer] text in viewer?.show(diagnostic: text) }
  }

  /// Gives a viewer's or an editor's handle its row, and starts (or joins) its session.
  func addViewer(
    _ handle: HarnessFileSession, path: String, in microspace: MicroSpace, alertsOnFailure: Bool
  ) -> ViewerSession {
    let viewer = ViewerSession(
      microspaceID: microspace.id, path: path, rootURL: microspace.url, handle: handle)
    viewers.append(viewer)
    AppModel.log.info("viewer row \(path): created")
    // An editor opened is its attached agent's view (macs-30, `attachedKind`).
    if viewer.kind == .editor { syncAttachedFiles() }
    wire(handle, to: viewer)
    handle.onEnded = { [weak self, weak viewer, weak handle] in
      guard let self, let viewer else { return }
      // A start the harness refused never showed anything: say why.
      if alertsOnFailure, let why = handle?.startFailure, self.viewer(viewer.id) != nil {
        self.alert = AppAlert(title: "Couldn’t open “\(viewer.name)”", message: why)
      }
      self.removeViewer(viewer.id)
    }
    do {
      try handle.open()
    } catch {
      handle.failed(error.localizedDescription)
      handle.onEnded?()
    }
    return viewer
  }

  /// What a transcript of a session in `id` does with a file path and with MICA's
  /// "Opened a viewer: …" and "Opened an editor: …" lines.
  func viewerLinks(in id: MicroSpace.ID) -> ViewerLinks {
    var links = ViewerLinks(
      offered: { [weak self] in (self?.offersViewers ?? false) || (self?.offersEditors ?? false) },
      editorsOffered: { [weak self] in self?.offersEditors ?? false },
      open: { [weak self] file, click, line in self?.openLinkedFile(file, click: click, at: line) },
      reveal: { [weak self] path in self?.revealViewer(path: path, in: id) },
      revealEditor: { [weak self] path in self?.revealEditor(path: path, in: id) })
    links.isViewerFile = { [weak self] file in self?.viewerPlace(of: file) != nil }
    links.linkRoots = { [weak self] in self?.missingLinkRoots() ?? [] }
    links.macrospaceRoot = macrospace?.root
    links.model = self
    return links
  }

  /// The hover pop-up for a link of a viewer's document (085434), by the same reading
  /// `openViewerLink` gives it: a web address is the browser's (the other-app hints); a path
  /// relative to the document is a file of the window (the content-area hints) when a
  /// viewer can open it. Nothing else has a pop-up: a click on any other scheme, on a
  /// relative file no viewer opens (it alerts), or on an `#anchor` (the page's own) shows
  /// no target. A remote viewer's link opens in place whatever the click, so it has the
  /// path and no hints.
  func viewerLinkHover(_ link: String, from viewer: ViewerSession) -> LinkHoverContent? {
    if let wiki = wikiHover(link, from: viewer) { return wiki }
    if let url = URL(string: link), let scheme = url.scheme?.lowercased() {
      guard LinkPolicy.webSchemes.contains(scheme) else { return nil }
      return LinkHoverContent(
        target: link, hints: LinkClick.hints(for: url, opensInApp: false), status: nil)
    }
    let bare = link.split(separator: "#", omittingEmptySubsequences: false).first.map(String.init)
    guard let relative = (bare ?? link).removingPercentEncoding, !relative.isEmpty else { return nil }
    if let file = viewer.fileURL {
      let target = file.deletingLastPathComponent().appendingPathComponent(relative)
        .standardizedFileURL
      if viewerLinkIsMissing(link, from: viewer) {
        return LinkHoverContent(
          target: target.path, hints: nil, status: MissingLink.hoverStatus)
      }
      guard canOpenViewer(of: target) else { return nil }
      return LinkHoverContent(
        target: target.path, hints: LinkClick.hints(for: target, opensInApp: true), status: nil)
    }
    let folder = (viewer.path as NSString).deletingLastPathComponent
    let path = folder.isEmpty ? relative : folder + "/" + relative
    return LinkHoverContent(target: path, hints: nil, status: nil)
  }

  /// The path a viewer document's link names, relative to the document: nil for a link with
  /// a scheme, an `#anchor` alone, or nothing; its `#fragment` dropped and `%20`s decoded.
  nonisolated static func viewerLinkRelativePath(_ link: String) -> String? {
    if let url = URL(string: link), url.scheme != nil { return nil }
    let bare = link.split(separator: "#", omittingEmptySubsequences: false).first.map(String.init)
    guard let relative = (bare ?? link).removingPercentEncoding, !relative.isEmpty else { return nil }
    return relative
  }

  /// The file a viewer document's link leads to, as a click resolves it (`openViewerLink`):
  /// against the folder of the document's `file`; nil for a web link, an anchor, and a remote
  /// viewer (`file` nil). The missing-link check (085313) asks it too.
  nonisolated static func viewerLinkFile(_ link: String, documentFile file: URL?) -> URL? {
    guard let file, let relative = viewerLinkRelativePath(link) else { return nil }
    return file.deletingLastPathComponent().appendingPathComponent(relative).standardizedFileURL
  }

  /// Whether a link of a viewer's document leads to a file that is missing (085313).
  func viewerLinkIsMissing(_ link: String, from viewer: ViewerSession) -> Bool {
    if let wiki = wikiTarget(link, from: viewer) {
      switch wiki {
      case .pending: return false
      case .problem: return true
      case .path(let path):
        guard let url = wikiFileURL(path, from: viewer) else { return false }
        return MissingLink.isMissing(
          url, roots: missingLinkRoots(), exists: { FileManager.default.fileExists(atPath: $0) })
      }
    }
    guard let file = Self.viewerLinkFile(link, documentFile: viewer.fileURL) else { return false }
    return MissingLink.isMissing(
      file, roots: missingLinkRoots(), exists: { FileManager.default.fileExists(atPath: $0) })
  }

  /// A link clicked in a viewer's document: a web address goes to the default browser
  /// (behind FXMacroscope for a ⌘-click, 045514); a path relative to the document opens
  /// that file in another viewer (and selects it), when it is a file of one of the window's
  /// microspaces, or where `click` says (`openLinkedFile(_:click:at:)`).
  func openViewerLink(_ link: String, from viewer: ViewerSession, click: LinkClick = .plain) {
    if openWikiLink(link, from: viewer, click: click) { return }
    if let url = URL(string: link), let scheme = url.scheme?.lowercased() {
      if LinkPolicy.webSchemes.contains(scheme) { click.perform(.web(url), with: linkOpener) }
      return
    }
    guard let relative = Self.viewerLinkRelativePath(link) else { return }
    let name = (relative as NSString).lastPathComponent
    let folder = (viewer.path as NSString).deletingLastPathComponent
    openViewerFile(
      viewer.fileURL.map { $0.deletingLastPathComponent().appendingPathComponent(relative) },
      remotePath: folder.isEmpty ? relative : folder + "/" + relative,
      name: name, from: viewer, click: click)
  }

  /// Opens a file a viewer's link names: `target` on this Mac (nil for a remote
  /// microspace, which opens `remotePath` in place), where `click` says; else an alert.
  /// A link and a wiki link end alike.
  func openViewerFile(
    _ target: URL?, remotePath: String, name: String, from viewer: ViewerSession,
    click: LinkClick
  ) {
    if let target {
      if click != .plain, canOpenViewer(of: target) {
        openLinkedFile(target.standardizedFileURL, click: click)
        return
      }
      if openViewer(of: target) { return }
    } else if openViewer(path: remotePath, in: viewer.microspaceID) != nil {
      // A remote microspace: only its own files, by path.
      return
    }
    alert = AppAlert(
      title: "Couldn't open “\(name)”",
      message: "A viewer opens a file of one of this window's microspaces.")
  }

  // MARK: Closing

  /// The ✕ on a viewer's row: the file's sessions close and its row goes. Each session
  /// stops, unless another client (the phone) watches it too: macs then detaches, and that
  /// client's view goes on (macs-28, `WindowHarness.close`).
  func closeViewer(_ id: ViewerSession.ID) {
    guard let viewer = viewer(id) else { return }
    // The file's every session closes with its row. An editor with a merge waiting asks
    // first (Keep Mine and Close, Take Disk's and Close, Cancel): closing would otherwise
    // leave the merge to nobody.
    let group = fileGroup(of: viewer)
    if let waiting = group.first(where: { $0.editor?.merge != nil && $0.editor?.isWriter == true }) {
      closingEditorColumn = nil
      closingEditorID = waiting.id
      return
    }
    closeFileSessions(group)
  }

  func removeViewer(_ id: ViewerSession.ID) {
    // The file's first session going hands its row and its selection on to the next.
    let heir = viewer(id).flatMap { gone in
      primaryViewer(of: gone) === gone ? fileGroup(of: gone).first { $0 !== gone } : nil
    }
    let front = viewer(id)?.frontKind
    let file = viewer(id)?.place
    let gone = viewer(id)
    if let gone {
      AppModel.log.info("viewer row \(gone.path): torn down (session \(gone.handle.session ?? "none"))")
    }
    viewers.removeAll { $0.id == id }
    forgetFocus(of: id)
    ViewerCopies.remove(for: id)
    // The file's last session gone: its columns go too (macs-25).
    if let file { forgetFileColumns(microspace: file.microspaceID, path: file.path) }
    // An editor gone: its attached agent shows the file's default view again (macs-30).
    if gone?.kind == .editor { syncAttachedFiles() }
    if let heir {
      heir.frontKind = front
      if macroWindow.selectedViewerID == id { setSelectedViewer(heir.id) }
    } else if macroWindow.selectedViewerID == id {
      setSelectedViewer(nil)
    }
  }

  /// The window's harness was replaced: its viewers went with it.
  func forgetViewers() {
    for viewer in viewers {
      viewer.handle.onEnded = nil
      ViewerCopies.remove(for: viewer.id)
      forgetFocus(of: viewer.id)
    }
    viewers = []
    forgetSideViewers()
    setSelectedViewer(nil)
    offersViewers = false
    offersEditors = false
    closingEditorID = nil
  }

  // MARK: Open with Default App

  /// Opens the original file in its default app: the human's own click, the one time the
  /// app touches the file itself.
  func openViewerInDefaultApp(_ id: ViewerSession.ID) {
    guard let url = viewer(id)?.fileURL else { return }
    openInDefaultApp(url)
  }
}

/// How a transcript reaches the window's viewers (`AppModel.viewerLinks`).
@MainActor
struct ViewerLinks {
  /// Whether the window's harness starts viewers or editors now: no links otherwise.
  let offered: () -> Bool
  /// Whether it starts editors: the "Opened an editor: …" line is a link only then.
  let editorsOffered: () -> Bool
  /// Opens a file of one of the window's microspaces where the click says (`LinkClick`,
  /// 045514): a plain click selects it, in a viewer whatever the file (macs-9); ⌥ in an
  /// editor; with a line, an editor there.
  let open: (_ file: URL, _ click: LinkClick, _ line: EditorPlace?) -> Void
  /// Shows the viewer of the file at a path relative to the session's microspace.
  let reveal: (String) -> Void
  /// Shows the editor of the file at a path relative to the session's microspace.
  let revealEditor: (String) -> Void
  /// Whether a file is one of the window's microspaces', which `open` shows in a viewer
  /// (`LinkPolicy`'s `.viewer`); a link to any other file goes through the policy.
  var isViewerFile: (URL) -> Bool = { _ in false }
  /// The folders a missing file's link is drawn red in (085313); none: no link is red.
  var linkRoots: () -> [URL] = { [] }
  /// The window's macrospace root: a link may name a file of another microspace under it
  /// (`../OTHER/…`, `$(macrospace)/…`, 213649); nil in the "(no macrospace)" window.
  var macrospaceRoot: URL?
  /// The window, whose link menus are its rows' (`AppModel.linkMenuPlan`, 021502); with
  /// none, a link's menu has Copy Link alone.
  weak var model: AppModel?
}
