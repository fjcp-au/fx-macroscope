import AppKit
import Foundation
import MacsModel

/// Turning a folder session into a file session (fx-agents-arch's `file-sessions-design.md`,
/// "Turning a folder session into a file session (adopt a file)"; the wire is fx-microprotocol's
/// `docs/file-sessions.md`, "Relinking a folder conversation"): the human starts a conversation in a
/// folder session, then wants it to be about one file, with that file's view beside it and its
/// history kept.
///
/// - **Two ways in:** a folder session's row menu, Turn into File Session…, picks the file; a
///   file's row menu, Adopt into Session ▸, picks the session. Both send the one `relink`, with
///   no `replace` (a folder conversation never replaces a file's own).
/// - **The harness does the rest:** it stops the folder session as Stop does, relinks the
///   conversation and opens the file's session with the old session's watchers; its agent
///   sleeps until the human's next message. This window selects that session when it shows up
///   (`adoptedFile`, `attachViewer`).
/// - **A refusal changes nothing:** its message is shown; for a file that has a conversation
///   already the alert offers Open Its Session.
extension AppModel {
  // MARK: Who can adopt, and what

  /// The microspace's open folder sessions, the ones a file can be adopted into: a MICA session
  /// running on a conversation (one MICA hasn't named yet has nothing to relink).
  func adoptableSessions(in id: MicroSpace.ID) -> [Session] {
    store.sessions(in: id).filter {
      $0.kind == .microAgent && $0.state.isLive && $0.conversationID != nil
    }
  }

  /// The sessions the file's row offers under Adopt into Session: those of the microspace that
  /// holds the file. None when this window has no harness (nothing could relink), or the file
  /// is outside every microspace here.
  func adoptTargets(for file: URL) -> [Session] {
    guard windowHarness != nil, let place = viewerPlace(of: file) else { return [] }
    return adoptableSessions(in: place.microspace)
  }

  /// Whether the folder session's row offers Turn into File Session…: it is a conversation of
  /// a local microspace, running or stopped (a stopped one is linked at once, and its file's
  /// session opened here), and this window's harness can relink it.
  func canTurnIntoFileSession(_ id: Session.ID) -> Bool {
    guard windowHarness != nil, let session = store.session(id), session.kind == .microAgent,
      session.conversationID != nil
    else { return false }
    return store.microspace(session.microspaceID)?.url != nil
  }

  // MARK: Turn into File Session…

  /// A folder session's row menu: a file picker rooted at the session's microspace, files only;
  /// the file picked becomes the session's.
  func turnIntoFileSession(_ id: Session.ID) {
    guard canTurnIntoFileSession(id), let session = store.session(id),
      let root = store.microspace(session.microspaceID)?.url
    else { return }
    let panel = NSOpenPanel()
    panel.canChooseFiles = true
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = false
    panel.directoryURL = root
    panel.message = "Choose the file “\(session.title)” is about now"
    panel.prompt = Self.attachPrompt
    guard FolderPanel.run(panel) == .OK, let url = panel.url else { return }
    adopt(url, into: id)
  }

  /// Turns the folder session `id` into the session of `file`, a file of its microspace (the
  /// picker's choice, or a file row's Attach Agent). A harness that offers `attach-agent`
  /// gets that (`attach(_:to:)`, macs-15). Before one, a file that has a conversation
  /// already is refused here, before anything is sent, with Open Its Session; the harness's
  /// own refusal (`file-has-conversation`, for a conversation made since) reads the same.
  func adopt(_ file: URL, into id: Session.ID) {
    guard let session = store.session(id) else { return }
    if offersAttach, let agent = attachSubject(.session(id)) {
      attach(agent, to: file)
      return
    }
    let title = Self.attachFailureTitle(session.title)
    guard let place = viewerPlace(of: file), place.microspace == session.microspaceID else {
      alert = AppAlert(title: title, message: "An agent attaches to a file of its own microspace.")
      return
    }
    guard let conversation = session.conversationID else {
      alert = AppAlert(
        title: title, message: "This agent has no conversation yet: send it a message first.")
      return
    }
    let target = FilePlace(microspaceID: place.microspace, path: place.path)
    if fileConversation(path: place.path, in: place.microspace) != nil {
      showAdoptRefusal(
        RelinkRefusal(
          message: "“\(place.path)” has an agent already.",
          reason: RelinkReason.fileHasConversation.rawValue),
        title: title, file: target)
      return
    }
    sendAdopt(
      conversation: conversation, file: target, title: title, wasRunning: session.state.isLive)
  }

  /// The one `relink` of both entry points: the conversation's stamp, the microspace's location
  /// in this window's harness, the file's path, and no `replace`. `wasRunning` is whether the
  /// folder session was running when it was sent: the harness opens the file's session for a
  /// running one, and opens nothing for a stopped one.
  func sendAdopt(conversation: String, file: FilePlace, title: String, wasRunning: Bool = true) {
    guard let harness = windowHarness, let root = store.microspace(file.microspaceID)?.url,
      let location = harness.location(of: root)
    else {
      alert = AppAlert(
        title: title,
        message: "Turning an agent into a file agent needs the window's harness, and this window has none."
      )
      return
    }
    harness.relink(
      conversation: Conversation.stamp(of: conversation), location: location,
      path: file.path, replace: false
    ) { [weak self] refusal in
      guard let self else { return }
      if let refusal {
        self.showAdoptRefusal(refusal, title: title, file: file)
      } else if wasRunning {
        self.adopted(file)
      } else {
        self.linkedWhileStopped(file)
      }
    }
  }

  /// The harness refused: its message in an alert (never a reason code, which only picks the
  /// button), and for a file that has a conversation already, Open Its Session. Nothing has
  /// changed, so the folder session carries on.
  func showAdoptRefusal(_ refusal: RelinkRefusal, title: String, file: FilePlace) {
    let offers = refusal.known == .fileHasConversation
    alert = AppAlert(
      title: title, message: refusal.message, opensSession: offers ? file : nil)
  }

  /// `relinked` came back: the file's session is the selection, now if it is here already (the
  /// registry's update can come first), else when it shows up (`attachViewer`).
  func adopted(_ file: FilePlace) {
    adoptedFile = file
    if let viewer = viewers.first(where: {
      $0.microspaceID == file.microspaceID && $0.path == file.path
    }) {
      adoptedFile = nil
      selectViewer(viewer.id)
    } else {
      // A session that never shows up must not claim a later one of the same file.
      Task { @MainActor [weak self] in
        try? await Task.sleep(for: .seconds(10))
        if self?.adoptedFile == file { self?.adoptedFile = nil }
      }
    }
    refreshConversations(in: [file.microspaceID])
  }

  /// `relinked` came back for a stopped conversation: the harness linked it and opened nothing,
  /// so the file's session is opened here, as a click on the file would (it finds the
  /// conversation through the index, so the conversations are read again first), and the
  /// stopped folder row is gone.
  func linkedWhileStopped(_ file: FilePlace) {
    refreshConversations(in: [file.microspaceID])
    openFileSession(file)
  }

  /// The alert's Open Its Session: the file's session, as a click on the file opens it (a
  /// viewer, whatever the file; one open already is selected).
  func openFileSession(_ file: FilePlace) {
    guard let root = store.microspace(file.microspaceID)?.url else {
      openViewer(path: file.path, in: file.microspaceID)
      return
    }
    openLinkedFile(root.appendingPathComponent(file.path), other: false)
  }
}

/// A file of a microspace: its path relative to the microspace's root.
struct FilePlace: Hashable, Sendable {
  let microspaceID: MicroSpace.ID
  let path: String
}

/// Why a harness refuses a `relink` (the `error` frame's optional `reason`, fx-microprotocol's
/// `docs/file-sessions.md`).
enum RelinkReason: String, CaseIterable, Sendable {
  case fileHasConversation = "file-has-conversation"
  case replaceNotForFolder = "replace-not-for-folder"
  case outsideMicrospace = "outside-microspace"
  case notAFile = "not-a-file"
  case heldElsewhere = "held-elsewhere"
  case alreadyAFileConversation = "already-a-file-conversation"
  case notFound = "not-found"
}

/// A harness's refusal of a `relink`: its `message`, always shown, and the frame's optional
/// `reason`, only ever read to choose a button. An unknown code, and none (an older harness
/// sends words only), read as no known reason.
///
/// The reason comes from scopekit's `HarnessCallFailure.reason` (6.0.0). The pre-check in
/// `adopt` refuses a file that has a conversation before anything is sent; the harness's
/// own `file-has-conversation` (a race: the file's session started between the check and
/// the relink) is shown the same way, with Open Its Session.
struct RelinkRefusal: Equatable, Sendable {
  let message: String
  let reason: String?

  init(message: String, reason: String? = nil) {
    self.message = message
    self.reason = reason
  }

  /// The reason, when it is one this app knows.
  var known: RelinkReason? { reason.flatMap(RelinkReason.init(rawValue:)) }
}
