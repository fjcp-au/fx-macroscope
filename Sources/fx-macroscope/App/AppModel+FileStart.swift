import Foundation
import MacsModel

/// Starting an agent on a file (103935, macs-3; fx-agents-arch's
/// `2026-12-06-103935-file-views-without-own-agent-design.md`): a file's view runs no agent
/// of its own, and (103321) it shows only its viewer until its agent is shown. There is
/// no Start box: Start is the file row menu's item.
///
/// - **An inactive attached agent** (`fileConversation`): Start resumes it as any inactive
///   agent (`newSession(in:conversation:)`).
/// - **No agent:** Start makes a new agent with `file` and `view` (`FileStart`,
///   `WindowHarness.agentStartPayload`).
/// - **Once it runs,** the switch is on (`startAgent(onFile:)`) and `attachedAgent(beside:)`
///   finds it.
/// - **Feedback** is a one-line strip at the top of the file pane (`fileStartStatus`): the
///   pending note, a refusal (`ViewerSession.refuseStart`) or the timeout's words.
/// - **No harness for the microspace** (a remote one, or no window harness), or another app
///   holding the agent: Start is not offered (`fileStartBox`'s `note` says why).
/// - **The row menu** offers Start as a dormant agent's item (`AppModel+DormantAgents.swift`).
extension AppModel {
  /// What the strip at the top of `viewer`'s pane says: a Start's pending note, or its
  /// refusal; nil when there is nothing to say.
  func fileStartStatus(of viewer: ViewerSession) -> String? {
    let first = primaryViewer(of: viewer)
    return first.startPending ? FileStartBox.pendingNote : first.startRefusal
  }
  /// Why Start is unavailable with no harness to start it (the row menu leaves it out).
  nonisolated static let startNeedsHarnessNote =
    "Starting an agent on a remote microspace's file isn't supported yet."
  /// Why Start is unavailable while another app holds the file's agent.
  nonisolated static let startHeldElsewhereNote = "Another app has this agent open."
  /// How long a Start waits for the agent to attach before the strip says it didn't.
  nonisolated static let fileStartTimeout = Duration.seconds(30)

  /// Whether Start can act on `viewer`'s file, and why not.
  func fileStartBox(of viewer: ViewerSession) -> FileStartBox {
    let first = primaryViewer(of: viewer)
    let conversation = fileConversation(path: first.path, in: first.microspaceID)
    let note: String? =
      if !canStartOnFile(in: first.microspaceID) {
        Self.startNeedsHarnessNote
      } else if let conversation, conversation.lock != .free {
        Self.startHeldElsewhereNote
      } else if first.startPending {
        FileStartBox.pendingNote
      } else {
        nil
      }
    return FileStartBox(startEnabled: note == nil, note: note ?? first.startRefusal)
  }

  /// A Start can go through the window's harness for this microspace: a local one inside
  /// the macrospace's folder.
  func canStartOnFile(in microspace: MicroSpace.ID) -> Bool {
    guard let harness = windowHarness, let url = store.microspace(microspace)?.url else {
      return false
    }
    return harness.location(of: url) != nil
  }

  /// Start on `viewer`'s file: resumes the file's inactive agent, else starts a new one on
  /// the file. Pending until an agent attaches, or `timeout` passes.
  @discardableResult
  func startAgent(
    onFile viewer: ViewerSession, timeout: Duration = AppModel.fileStartTimeout
  ) -> Bool {
    let first = primaryViewer(of: viewer)
    guard fileStartBox(of: first).startEnabled,
      attachedAgents(ofFile: first.path, in: first.microspaceID).isEmpty
    else { return false }
    let id: Session.ID?
    if let conversation = fileConversation(path: first.path, in: first.microspaceID) {
      id = resumeAgent(conversation, in: first.microspaceID)
    } else {
      let file = FileStart(path: first.path, view: attachedKind(of: first.path, in: first.microspaceID))
      id = newSession(in: first.microspaceID, file: file)
    }
    guard let id else { return false }
    // A resume is attached only once its hello names the file: its first line still
    // carries the file's cursor, as a new start's does.
    (pane(for: id) as? ProtocolPane)?.transcript.takesEditorContextBeforeHello = true
    first.beginStart(timeout: timeout)
    fileStarts[id] = first.id
    setAgentShown(true, for: filePlace(of: first))
    return true
  }

  /// The inactive session the store lists for `conversation`, started; else a new session
  /// on it.
  private func resumeAgent(_ conversation: Conversation, in microspace: MicroSpace.ID) -> Session.ID? {
    let listed = store.sessions(in: microspace).first {
      $0.kind == .microAgent && !$0.state.isLive && $0.conversationID == conversation.id
    }
    if let listed, listed.state == .inactive, startConversation(listed.id, selecting: false) {
      return listed.id
    }
    return newSession(in: microspace, conversation: conversation.id)
  }

  /// Start on a file's agent row with no live agent: opens the file if it isn't, then
  /// starts its agent as the file's Start does.
  func startClosedFileAgent(_ place: FileAgentPlace) {
    let open = place.viewer.flatMap(viewer) ?? openViewer(path: place.path, in: place.microspaceID)
    guard let open else { return }
    startAgent(onFile: open)
  }

  /// An agent a Start began was refused: its words go in the file's strip.
  func fileStartRefused(_ id: Session.ID, message: String) {
    guard let viewerID = fileStarts.removeValue(forKey: id), let viewer = viewer(viewerID) else {
      return
    }
    viewer.refuseStart(message)
  }

  /// After the store changed: a Start whose agent attached is done; and an attached agent
  /// gone inactive closes its file's hidden editors (macs-30), as the file's own agent
  /// going asleep did.
  func closeEditorsOfStoppedAgents() {
    let live = Set(
      store.sessions.compactMap { session -> FilePlace? in
        guard session.kind == .microAgent, session.state.isLive, let path = session.attachedFile
        else { return nil }
        return FilePlace(microspaceID: session.microspaceID, path: path)
      })
    for (session, viewerID) in fileStarts {
      guard let viewer = viewer(viewerID) else {
        fileStarts[session] = nil
        continue
      }
      if live.contains(primaryViewer(of: viewer).place) {
        viewer.startDone()
        fileStarts[session] = nil
      }
    }
    let stopped = liveAttachedFiles.subtracting(live)
    liveAttachedFiles = live
    // An ended agent no longer shows beside its file (103321).
    for window in macroWindows { window.agentShownFiles.subtract(stopped) }
    // A window showing a stopped agent beside its file goes back to the file's own row.
    if !stopped.isEmpty {
      for window in macroWindows {
        within(window) {
          if window.panels.owner != slotOwner { syncItemLayout() }
        }
      }
    }
    for place in stopped {
      if let viewer = viewers.first(where: { $0.place == place }) { closeHiddenEditors(of: viewer) }
    }
  }
}

/// A new agent's file, from the microspace root, with the view its column shows.
struct FileStart: Hashable, Sendable {
  let path: String
  let view: MacsModel.AttachedFile.Kind
}

/// Whether a Start on a file can go (103935): the row menu's item reads `startEnabled`.
struct FileStartBox: Equatable {
  var startEnabled: Bool
  /// Why it is not enabled, or the last Start's refusal.
  var note: String?

  /// The note while a Start waits for its agent.
  nonisolated static let pendingNote = "Starting…"
}
