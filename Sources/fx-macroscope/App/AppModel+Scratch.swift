import Foundation
import MacroHarness
import MacsModel

/// Scratch microspaces (fx-agents-arch's stream F; mitp `docs/scratch.md`, served by
/// fx-macroharness 1.92.0): ad hoc conversations, in the scratch macrospace
/// (`ScratchSpace`). The scratch macrospace is a macrospace like any other with a window of
/// its own (`WindowManager.openScratchMacroSpace`), the one window that lists scratch
/// microspaces; File › New Scratch Agent opens or raises that window and starts an agent
/// there, in the shared microspace `scratch` (fx-macroharness 1.125.0). fx-macroharness
/// 1.175.0 merges the older dated scratch folders into it; one it skipped (an agent held by
/// another session) shows by its folder's name, with no items of its own (003808).
extension AppModel {
  /// Whether this is the scratch window: the one whose macrospace is the scratch
  /// macrospace.
  var isScratchWindow: Bool {
    guard let scratchFolder, let root = macrospace?.root else { return false }
    return ScratchSpace.standard(root) == ScratchSpace.standard(scratchFolder)
  }

  /// The walk's microspaces, in the scratch window each scratch one marked, and the shared
  /// one marked shared; as they are in any other window.
  func decoratingScratch(_ walked: [MicroSpace]) -> [MicroSpace] {
    guard isScratchWindow, let scratchFolder else { return walked }
    return walked.map { microspace in
      guard let url = microspace.url, ScratchSpace.isScratch(url, in: scratchFolder) else {
        return microspace
      }
      var decorated = microspace
      decorated.isScratch = true
      decorated.isSharedScratch = ScratchSpace.isShared(url, in: scratchFolder)
      return decorated
    }
  }

  /// New Scratch Agent and New Scratch Note apply: this window has its harness and is the
  /// scratch window.
  var canMakeScratch: Bool { windowHarness != nil && isScratchWindow }

  // MARK: New Scratch Agent (⌥⌘N)

  /// Asks the harness for a scratch agent (`scratch-new`), started in the shared scratch
  /// microspace; made, its row is selected, its session shown and its composer focused. A
  /// refusal (a bad name, or one an agent there has: `exists`) alerts with its message.
  /// This window must be the scratch window: `WindowManager.newScratchConversation` opens
  /// it first.
  func newScratchConversation(name: String? = nil) {
    guard canMakeScratch, let harness = windowHarness else { return }
    harness.scratch(.scratchNew(name: name)) { [weak self, weak harness] outcome in
      guard let self, let harness, harness === self.windowHarness else { return }
      switch outcome {
      case .made(let location, let session): self.openScratch(at: location, session: session)
      case .refused(let message):
        self.alert = AppAlert(title: "Couldn't start a scratch agent", message: message)
      }
    }
  }

  /// The made scratch agent (`scratch-made`'s `session`, in the microspace at its
  /// `location`): its row, made and attached to the harness's session as another client's
  /// would be (`attachUnwatchedHarnessSessions`) unless that has happened already,
  /// selected, its composer focused. Returns the row. The microspace is the shared one,
  /// with other agents in it: the agent is found by its session alone, never as the
  /// microspace's live agent (the panes watching the session wait for `scratch-made`, as
  /// `WindowHarness.unwatched` holds back while a `scratch-new` is out).
  @discardableResult
  func openScratch(at location: String, session: HarnessSessionID) -> Session.ID? {
    guard let harness = windowHarness else { return nil }
    refresh()
    let id = MicroSpace(url: harness.directory(ofLocation: location)).id
    guard let microspace = store.microspace(id) else { return nil }
    let existing = store.sessions(in: id).first { $0.harnessRun?.session == session }
    let row: Session.ID
    if let existing {
      row = existing.id
    } else {
      autoAttachedHarnessSessions.insert(session)
      guard let added = store.addSession(to: id, kind: .microAgent, selecting: false) else {
        return nil
      }
      store.attachHarnessRun(added.id, Session.HarnessRun(session: session, status: .starting))
      guard let ready = store.session(added.id) else { return nil }
      attachPane(to: ready, in: microspace)
      row = added.id
    }
    select(row)
    (pane(for: row) as? ProtocolPane)?.transcript.requestFocus()
    return row
  }

  // MARK: New Scratch Note (⇧⌥⌘N)

  /// Asks the harness for a scratch note (`scratch-note-new`, macs-6): an empty markdown
  /// file in the shared scratch microspace's `notes/`, with an editor session open on it;
  /// made, its row (under Notes) is selected and the editor's text takes the keyboard. A
  /// refusal (the disk full, the folder unwritable) alerts with the harness's words. This
  /// window must be the scratch window: `WindowManager.newScratchNote` opens it first. Not
  /// gated on `offersEditors`, which a window just opened learns only from the harness's
  /// first frame: a harness with `scratch-note-new` offers editors; an older one refuses.
  func newScratchNote() {
    guard canMakeScratch, let harness = windowHarness else { return }
    harness.scratchNote { [weak self, weak harness] outcome in
      guard let self, let harness, harness === self.windowHarness else { return }
      switch outcome {
      case .made(let path, _, let session): self.openScratchNote(at: path, session: session)
      case .refused(let message):
        self.alert = AppAlert(title: "Couldn't make a scratch note", message: message)
      }
    }
  }

  /// How long `openScratchNote` waits for the window's store to know the note's microspace
  /// (145555): the click that opens the scratch window makes the note before the window's
  /// list has it. A test sets it short.
  static var scratchNoteRetry: (delay: Duration, attempts: Int) = (.milliseconds(250), 20)

  /// The made note (`scratch-note-made`'s absolute `path`, its editor `session` this
  /// client's already): an editor joined to that session, unless one is open on the file,
  /// selected, in its own column at the end of the strip (`selectViewer`, macs-30), its
  /// text focused. Returns the editor. When the store doesn't know the note's microspace
  /// yet it returns nil and tries again (`scratchNoteRetry`), then alerts: the note is
  /// never dropped without a word (145555).
  @discardableResult
  func openScratchNote(at path: String, session: HarnessSessionID) -> ViewerSession? {
    if let editor = openScratchNoteNow(at: path, session: session) { return editor }
    guard windowHarness != nil else { return nil }
    let retry = Self.scratchNoteRetry
    Task { @MainActor [weak self] in
      for _ in 0..<retry.attempts {
        try? await Task.sleep(for: retry.delay)
        guard let self, self.windowHarness != nil else { return }
        if self.openScratchNoteNow(at: path, session: session) != nil { return }
      }
      self?.alert = AppAlert(
        title: "Couldn't open the scratch note",
        message: "The note was made at \(path), but this window never listed it.")
    }
    return nil
  }

  private func openScratchNoteNow(at path: String, session: HarnessSessionID) -> ViewerSession? {
    guard let harness = windowHarness else { return nil }
    refresh()
    guard let place = viewerPlace(of: URL(fileURLWithPath: path)),
      let microspace = store.microspace(place.microspace), let url = microspace.url,
      let location = harness.location(of: url)
    else { return nil }
    let editor: ViewerSession
    if let open = viewers.first(where: {
      $0.microspaceID == place.microspace && $0.path == place.path && $0.kind == .editor
    }) {
      editor = open
    } else {
      autoAttachedHarnessSessions.insert(session)
      editor = addViewer(
        harness.editor(location: location, path: place.path, attachingTo: session),
        path: place.path, in: microspace, alertsOnFailure: true)
    }
    selectViewer(editor.id)
    editor.requestTextFocus()
    return editor
  }
}
