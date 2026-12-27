import Foundation
import MacsModel

/// The agent items of a row whose agent no session holds here (macs-41): a file's inactive
/// agent, an open file with no agent, and a lost agent (its file gone).
///
/// - **A file's inactive agent** (a `.fileAgent` row with no live agent attached, macs-2):
///   a folder agent's items that make sense with no session here. The store holds no
///   inactive session for it (`reconcile` leaves file conversations out), so:
///   - **Start** opens the file if it isn't, then resumes its agent as the view's Start box
///     does (103935, `startAgent(onFile:)`), while no other app holds it
/// - **An open file with no live agent** (its `.viewer` row): Start, as its box offers
///   - **No Rename…:** a file's agent is named by its file, and the harness refuses it
///   - **Attach to File… and Detach**, while the harness offers `attach-agent`
///   - **Move Agent to Bin…** asks first; **Archive Agent** while the harness offers it;
///     both, like Start, only while no other app holds it
/// - **A lost agent** (an `.orphan` row with a package): Attach to File…, Detach and Move
///   Agent to Bin…, the items of its pane. Nothing that needs the file (no Reveal, no Open).
/// - **An old-store orphan** keeps its pane's repairs, and gets none of these.
/// - **The titles are the Agent menu's** (`title(of:)`), so each has its menu-bar home.
extension AppModel {
  /// An agent no session holds here, as its row stands for it.
  enum DormantAgent: Hashable {
    case closedFile(FileAgentPlace)
    case openFile(ViewerSession.ID)
    case lost(FileOrphan)
  }

  /// The dormant agent a row stands for, if it is one. A file's agent row with a live
  /// agent, or an open file's row with one, is that agent's row (`rowAgentSubject`), never
  /// asked here.
  static func dormantAgent(of kind: SidebarItem.Kind) -> DormantAgent? {
    switch kind {
    case .fileAgent(let place): .closedFile(place)
    case .viewer(let id): .openFile(id)
    case .orphan(let orphan) where orphan.package != nil: .lost(orphan)
    default: nil
    }
  }

  /// A dormant agent's row's agent items, each only where it can act.
  func dormantEntries(for kind: SidebarItem.Kind) -> [RowMenuEntry] {
    // A live agent attached to the file is a folder agent's row (`rowAgentSubject`).
    guard rowAgentSubject(of: kind) == nil, let agent = Self.dormantAgent(of: kind) else { return [] }
    return AgentItem.allCases.filter { canDo($0, onDormant: agent) }.map { item in
      RowMenuEntry(command: item.command, title: Self.title(of: item), run: .dormantAgent(item, agent))
    }
  }

  /// A dormant agent's item can act.
  func canDo(_ item: AgentItem, onDormant agent: DormantAgent) -> Bool {
    switch (item, agent) {
    case (.attachToFile, .closedFile), (.detach, .closedFile):
      offersAttach && attachSubject(of: agent) != nil
    case (.start, .closedFile(let place)):
      liveAgent(of: place) == nil && canStartOnFile(in: place.microspaceID)
        && (place.viewer != nil || offersViewers) && freeConversation(of: place) != nil
    case (.start, .openFile(let id)):
      viewer(id).map { fileStartBox(of: $0).startEnabled && !isLiveFileAgent($0) } ?? false
    case (.delete, .closedFile(let place)): freeConversation(of: place) != nil
    case (.archive, .closedFile(let place)):
      windowHarness?.offersArchive == true && freeConversation(of: place) != nil
    case (.attachToFile, .lost), (.delete, .lost): true
    case (.detach, .lost): offersAttach
    default: false
    }
  }

  /// Runs a dormant agent's item.
  func perform(_ item: AgentItem, onDormant agent: DormantAgent) {
    guard canDo(item, onDormant: agent) else { return }
    switch (item, agent) {
    case (.attachToFile, .closedFile):
      if let subject = attachSubject(of: agent) { chooseFileToAttach(subject) }
    case (.detach, .closedFile):
      if let subject = attachSubject(of: agent) { sendDetach(subject) }
    case (.start, .closedFile(let place)): startClosedFileAgent(place)
    case (.start, .openFile(let id)): if let viewer = viewer(id) { startAgent(onFile: viewer) }
    case (.delete, .closedFile(let place)):
      if let conversation = freeConversation(of: place) {
        deleteQuestion = DeleteConversationQuestion(items: [
          .init(
            subject: .stored(microspace: place.microspaceID, conversation: conversation.id),
            title: (place.path as NSString).lastPathComponent, kind: .file)
        ])
      }
    case (.archive, .closedFile(let place)): archiveClosedFileAgent(place)
    case (.attachToFile, .lost(let orphan)): chooseRelinkTarget(for: orphan)
    case (.detach, .lost(let orphan)): detach(orphan)
    case (.delete, .lost(let orphan)): askDeleteOrphan(orphan)
    default: break
    }
  }

  /// The agent Attach and Detach act on: a closed file's, by its listed conversation's stamp
  /// (it isn't running here); a lost one's, as its pane has it.
  func attachSubject(of agent: DormantAgent) -> AttachSubject? {
    switch agent {
    case .closedFile(let place):
      guard let conversation = fileConversation(path: place.path, in: place.microspaceID) else {
        return nil
      }
      return AttachSubject(
        microspaceID: place.microspaceID, stamp: conversation.stamp,
        title: (place.path as NSString).lastPathComponent, isRunning: false)
    case .openFile: return nil
    case .lost(let orphan): return attachSubject(of: orphan)
    }
  }

  // MARK: A closed file's agent (macs-2)

  /// A closed file's agent's listed conversation.
  func conversation(of place: FileAgentPlace) -> Conversation? {
    fileConversation(path: place.path, in: place.microspaceID)
  }

  /// Its conversation when no app holds it: what Start, Move to Bin and Archive need.
  private func freeConversation(of place: FileAgentPlace) -> Conversation? {
    conversation(of: place).flatMap { $0.lock == .free ? $0 : nil }
  }

  /// Archive Agent on a closed file's agent: no question, as a folder agent's; the row goes
  /// once the conversations are read again.
  private func archiveClosedFileAgent(_ place: FileAgentPlace) {
    guard let conversation = freeConversation(of: place) else { return }
    let title = (place.path as NSString).lastPathComponent
    guard let harness = windowHarness, let root = store.microspace(place.microspaceID)?.url,
      let location = harness.location(of: root)
    else {
      let reason = "Archiving needs the window's harness, and this window has none."
      reportFailures("archive", of: 1, [SelectionFailure(name: title, reason: reason)])
      return
    }
    let microspace = place.microspaceID
    harness.archiveConversation(conversation: conversation.stamp, location: location) {
      [weak self] refusal in
      guard let self else { return }
      if let refusal {
        self.reportFailures("archive", of: 1, [SelectionFailure(name: title, reason: refusal)])
        return
      }
      self.refreshConversations(in: [microspace])
    }
  }
}
