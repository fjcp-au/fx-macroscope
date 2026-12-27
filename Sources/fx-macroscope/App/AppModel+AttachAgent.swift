import AppKit
import Foundation
import MacsModel

/// Attach and Detach (fx-agents-arch's `2026-12-02-one-kind-of-agent-design.md`, macs-15):
/// every agent is a folder agent, and an attached one has its package beside its file.
///
/// - **Attach:** Attach to File… on an agent (a closed file's and a lost one's rows too,
///   `AppModel+DormantAgents.swift`), Attach Agent ▸ on a file, and Attach… on a lost
///   agent's pane all send `attach-agent`; a harness without it gets the old `relink`
///   (`sendAdopt`, `sendRelink`), which only a folder agent or a lost one can take.
/// - **Detach:** on an attached agent, and on a lost one, sends `detach-agent`: the agent stays,
///   as a folder agent named `Untitled N`. Greyed out before a harness that offers it.
/// - **A refusal changes nothing:** its message is shown. A file that has an agent already
///   (`file-has-agent`) offers Detach It and Attach (`AttachRetry`); a mid-turn agent
///   (`agent-busy`, decision D4) is refused until it is idle, and nothing retries it.
extension AppModel {
  // MARK: Which agent

  /// The agent Attach and Detach act on: an agent with a conversation; nil otherwise.
  func attachSubject(_ subject: AgentSubject) -> AttachSubject? {
    guard case .session(let id) = subject, let session = store.session(id),
      session.kind == .microAgent, let stamp = session.stamp
    else { return nil }
    return AttachSubject(
      microspaceID: session.microspaceID, stamp: stamp, title: session.title,
      isRunning: session.state.isLive)
  }

  /// The window's harness offers `attach-agent` and `detach-agent`.
  var offersAttach: Bool { windowHarness?.canAttach == true }

  /// Attach to File… can act: a folder agent as Turn into File Agent… could (the old
  /// `relink` takes it), or any agent with a conversation on a harness that offers attach.
  func canAttachToFile(_ subject: AgentSubject) -> Bool {
    guard case .session(let id) = subject, let session = store.session(id), !session.activeElsewhere
    else { return false }
    return canTurnIntoFileSession(id) || (offersAttach && attachSubject(subject) != nil)
  }

  /// Detach can act: an agent attached to a file, on a harness that offers it.
  func canDetach(_ subject: AgentSubject) -> Bool {
    if case .session(let id) = subject, store.session(id)?.attachedFile == nil { return false }
    return offersAttach && attachSubject(subject) != nil
  }

  /// Why Attach to File… or Detach is greyed out.
  func attachNote(for item: AgentItem, on subject: AgentSubject) -> String {
    if case .session(let id) = subject, let session = store.session(id) {
      if item == .detach && session.attachedFile == nil { return Self.notAttachedNote }
      if session.activeElsewhere { return Self.attachElsewhereNote }
    }
    if windowHarness == nil { return Self.attachNoHarnessNote }
    if !offersAttach { return Self.needsAttachHarnessNote }
    return ""
  }

  static let notAttachedNote = "Not attached to a file"
  static let needsAttachHarnessNote = "Needs an fx-macroharness that offers attach-agent"
  static let attachNoHarnessNote = "Needs the window’s harness"
  static let attachElsewhereNote = "Another MICA has this agent"

  // MARK: Attach to File…

  /// An agent's Attach to File…: a file picker rooted at its microspace, files only; the file
  /// picked becomes the agent's.
  func chooseFileToAttach(_ subject: AgentSubject) {
    if case .session(let id) = subject, !offersAttach {
      turnIntoFileSession(id)
      return
    }
    guard let agent = attachSubject(subject) else { return }
    chooseFileToAttach(agent)
  }

  /// Attach to File…'s file picker for `agent`: a closed file's agent's too (macs-41).
  func chooseFileToAttach(_ agent: AttachSubject) {
    guard let root = store.microspace(agent.microspaceID)?.url else { return }
    let panel = NSOpenPanel()
    panel.canChooseFiles = true
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = false
    panel.directoryURL = root
    panel.message = "Choose the file “\(agent.title)” is about now"
    panel.prompt = Self.attachPrompt
    guard FolderPanel.run(panel) == .OK, let url = panel.url else { return }
    attach(agent, to: url)
  }

  static let attachPrompt = "Attach"

  /// Attaches `agent` to `file`, a file of its microspace.
  func attach(_ agent: AttachSubject, to file: URL) {
    let title = Self.attachFailureTitle(agent.title)
    guard let place = viewerPlace(of: file), place.microspace == agent.microspaceID else {
      alert = AppAlert(title: title, message: "An agent attaches to a file of its own microspace.")
      return
    }
    sendAttach(agent, to: FilePlace(microspaceID: place.microspace, path: place.path))
  }

  nonisolated static func attachFailureTitle(_ name: String) -> String { "Couldn’t attach “\(name)”" }

  /// Sends `attach-agent` for `agent` and `file`. Attached, `then` runs (a lost agent's pane
  /// goes); without one, the file's agent is the selection (`adopted`), or for an agent that
  /// wasn't running, the file is opened here (`linkedWhileStopped`).
  func sendAttach(_ agent: AttachSubject, to file: FilePlace, then: (@MainActor () -> Void)? = nil) {
    let title = Self.attachFailureTitle(agent.title)
    guard let harness = windowHarness, let root = store.microspace(file.microspaceID)?.url,
      let location = harness.location(of: root)
    else {
      alert = AppAlert(
        title: title, message: "Attaching an agent needs the window's harness, and this window has none.")
      return
    }
    // The window that asked, not whichever is active when the harness answers (103321).
    let asking = macroWindow
    harness.attach(agent: agent.stamp, location: location, path: file.path) { [weak self] refusal in
      guard let self else { return }
      // The whole answer is the asking window's: the refusal, the switch and the selection.
      self.within(asking) {
        if let refusal {
          self.showAttachRefusal(refusal, agent: agent, file: file)
          return
        }
        self.setAgentShown(true, for: file)
        if let then {
          then()
        } else if agent.isRunning {
          self.adopted(file)
        } else {
          self.linkedWhileStopped(file)
        }
      }
    }
  }

  /// The harness refused an attach: its message, and for a file that has an agent already,
  /// Detach It and Attach. Nothing has changed.
  func showAttachRefusal(_ refusal: AttachRefusal, agent: AttachSubject, file: FilePlace) {
    let title = Self.attachFailureTitle(agent.title)
    if refusal.known == .fileHasAgent, let other = refusal.fileAgent, other != agent.stamp {
      alert = AppAlert(
        title: title, message: refusal.message,
        detachesFirst: AttachRetry(agent: agent, file: file, fileAgent: other))
    } else {
      alert = AppAlert(title: title, message: refusal.message)
    }
  }

  /// The alert's Detach It and Attach: detaches the file's agent, then attaches this one.
  func detachThenAttach(_ retry: AttachRetry) {
    let other = AttachSubject(
      microspaceID: retry.file.microspaceID, stamp: retry.fileAgent,
      title: (retry.file.path as NSString).lastPathComponent, isRunning: false)
    sendDetach(other) { [weak self] in
      self?.sendAttach(retry.agent, to: retry.file)
    }
  }

  // MARK: Detach

  /// An attached agent's Detach: the agent stays, as a folder agent named `Untitled N`.
  func detach(_ subject: AgentSubject) {
    guard canDetach(subject), let agent = attachSubject(subject) else { return }
    sendDetach(agent)
  }

  /// Sends `detach-agent` for `agent`; the conversations are read again once it is detached,
  /// and `then` runs.
  func sendDetach(_ agent: AttachSubject, then: (@MainActor () -> Void)? = nil) {
    let title = "Couldn’t detach “\(agent.title)”"
    guard let harness = windowHarness, let root = store.microspace(agent.microspaceID)?.url,
      let location = harness.location(of: root)
    else {
      alert = AppAlert(
        title: title, message: "Detaching an agent needs the window's harness, and this window has none.")
      return
    }
    harness.detach(agent: agent.stamp, location: location) { [weak self] refusal in
      guard let self else { return }
      if let refusal {
        self.alert = AppAlert(title: title, message: refusal.message)
        return
      }
      self.refreshConversations(in: [agent.microspaceID])
      then?()
    }
  }

  // MARK: A lost agent

  /// A lost agent's pane: the agent Attach… and Detach act on.
  func attachSubject(of orphan: FileOrphan) -> AttachSubject {
    AttachSubject(
      microspaceID: orphan.microspaceID, stamp: orphan.stamp, title: orphan.name, isRunning: false)
  }

  /// A lost agent's Detach: it becomes a folder agent, and its pane goes.
  func detach(_ orphan: FileOrphan) {
    sendDetach(attachSubject(of: orphan)) { [weak self] in self?.forget(orphan) }
  }
}

/// The agent Attach and Detach act on: its microspace, its stamp (what the requests go by),
/// its name for the alerts, and whether it runs (an attached running agent's file is
/// selected when it shows up; a stopped one's is opened here).
struct AttachSubject: Hashable, Sendable {
  let microspaceID: MicroSpace.ID
  let stamp: String
  let title: String
  let isRunning: Bool
}

/// An attach refused because the file has an agent: what Detach It and Attach needs.
struct AttachRetry: Hashable, Sendable {
  let agent: AttachSubject
  let file: FilePlace
  /// The stamp of the agent the file has.
  let fileAgent: String
}

/// Why a harness refuses `attach-agent` or `detach-agent` (the `error` frame's `reason`,
/// fx-microprotocol 8.7.0).
enum AttachReason: String, CaseIterable, Sendable {
  case fileHasAgent = "file-has-agent"
  case agentBusy = "agent-busy"
  case outsideMicrospace = "outside-microspace"
  case notAFile = "not-a-file"
  case heldElsewhere = "held-elsewhere"
  case notFound = "not-found"
  case notAttached = "not-attached"
}

/// A harness's refusal of an attach or a detach: its `message`, always shown; the optional
/// `reason`, only read to choose a button; and with `file-has-agent`, the file's agent.
struct AttachRefusal: Equatable, Sendable {
  let message: String
  let reason: String?
  let fileAgent: String?

  init(message: String, reason: String? = nil, fileAgent: String? = nil) {
    self.message = message
    self.reason = reason
    self.fileAgent = fileAgent
  }

  /// The reason, when it is one this app knows.
  var known: AttachReason? { reason.flatMap(AttachReason.init(rawValue:)) }
}
