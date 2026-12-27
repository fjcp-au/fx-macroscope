import Foundation
import MacroHarness
import MacsModel
import MacsSharedCore
import MicroProtocol

/// What a `repair` came to: the harness paired the conversation (`relinked`'s `path`), or
/// refused it. A refusal is mostly an outcome (`proposed`, `several-matches`), not a fault:
/// `RepairWords.refusal` puts it in words.
enum RepairResult: Equatable, Sendable {
  case paired(path: String)
  case refused(RelinkRefusal)
}

/// Re-pairing, the app's part (fx-agents-macroscope's `agent-target-repairing-design.md`,
/// step 4, option A): the ladder lives once, in the harness. This app triggers it (Look
/// Again), shows what it left in the conversation's record (an orphan's `candidates`, a
/// folder conversation's `cwd_proposal`), and sends `relink` for a candidate or a Use.
/// It writes nothing into `meta.json`.
extension AppModel {
  // MARK: What the record says

  /// The files the harness found for an orphan on its last search: at most a handful, the
  /// best first, each relative to the microspace's root.
  func candidates(of orphan: FileOrphan) -> [String] {
    fileConversations[orphan.microspaceID]?
      .first { $0.id == orphan.conversation }?.about?.candidates ?? []
  }

  /// A folder conversation's proposed folder, unless the human said Not now to it.
  func proposal(of session: Session) -> String? {
    guard let proposal = session.cwdProposal, let key = Self.proposalKey(of: session, proposal)
    else { return nil }
    return dismissedProposals.contains(key) ? nil : proposal
  }

  /// Whether a folder conversation's folder is gone from this Mac's disk, so Look Again can
  /// say something: never for the root, nor for a microspace this Mac can't see.
  func folderIsMissing(_ session: Session) -> Bool {
    guard let root = store.microspace(session.microspaceID)?.url,
      let workdir = session.workdir.flatMap(Workdir.normalise), workdir != WorkdirForm.root
    else { return false }
    var isDirectory: ObjCBool = false
    let there = FileManager.default.fileExists(
      atPath: root.appendingPathComponent(workdir).path, isDirectory: &isDirectory)
    return !(there && isDirectory.boolValue)
  }

  /// The note for a conversation (an outcome of a Look Again, or of a Use), if any.
  func repairNote(of conversation: String) -> String? {
    repairNotes[Conversation.stamp(of: conversation)]
  }

  /// Whether a Look Again is in flight for a conversation.
  func isRepairing(_ conversation: String) -> Bool {
    repairing.contains(Conversation.stamp(of: conversation))
  }

  private static func proposalKey(of session: Session, _ proposal: String) -> String? {
    session.savedConversation.map { "\(Conversation.stamp(of: $0))|\(proposal)" }
  }

  // MARK: Look Again

  /// The orphan's Look Again: the harness runs its ladder again. It pairs the orphan when
  /// one file stands out; otherwise it leaves its candidates in the record, shown here. A
  /// lost package agent has no Look Again (macs-15): it offers Attach… and Detach.
  func lookAgain(_ orphan: FileOrphan) {
    guard orphan.package == nil else { return }
    runRepair(conversation: orphan.conversation, in: orphan.microspaceID, folder: false) {
      [weak self] in
      guard let self else { return }
      self.forget(orphan)
    } finished: { [weak self] in
      guard let self else { return }
      self.orphanPanes[orphan]?.composerNote =
        RepairWords.orphanComposerNote(candidates: self.candidates(of: orphan).count)
    }
  }

  /// A folder conversation's Look Again: the harness looks for its folder, and proposes
  /// one found only by the names in it.
  func lookAgain(_ session: Session) {
    guard let conversation = session.savedConversation else { return }
    runRepair(conversation: conversation, in: session.microspaceID, folder: true, paired: {}, finished: {})
  }

  /// Sends `repair` and puts its outcome in `repairNotes`; the conversations are read
  /// again whenever the record may have changed. `paired` runs when it paired.
  private func runRepair(
    conversation: String, in id: MicroSpace.ID, folder: Bool,
    paired: @escaping @MainActor () -> Void, finished: @escaping @MainActor () -> Void
  ) {
    let key = Conversation.stamp(of: conversation)
    guard !repairing.contains(key) else { return }
    guard let harness = windowHarness, let root = store.microspace(id)?.url,
      let location = harness.location(of: root)
    else {
      repairNotes[key] = "Looking again needs the window's harness, and this window has none."
      return
    }
    repairNotes[key] = nil
    repairing.insert(key)
    harness.repair(conversation: key, location: location) { [weak self] result in
      guard let self else { return }
      self.repairing.remove(key)
      switch result {
      case .paired(let path):
        // First: an orphan's `paired()` forgets it, and that clears its note.
        paired()
        self.repairNotes[key] = RepairWords.paired(path: path, folder: folder)
        self.refreshConversations(in: [id])
      case .refused(let refusal):
        self.repairNotes[key] = RepairWords.refusal(
          reason: refusal.reason, message: refusal.message, folder: folder)
        if RepairWords.refusalChangesRecord(reason: refusal.reason) {
          self.refreshConversations(in: [id])
        }
      }
      finished()
    }
  }

  // MARK: Choosing

  /// An orphan's candidate chosen: the same relink as a drop on the file's row, which asks
  /// first when the file has an agent of its own.
  func relink(_ orphan: FileOrphan, toCandidate path: String) {
    repairNotes[Conversation.stamp(of: orphan.conversation)] = nil
    relink(orphan, toPath: path)
  }

  /// A folder proposal's Use: `relink` with the proposed directory as its path.
  func useProposal(of session: Session) {
    guard let conversation = session.savedConversation, let proposal = proposal(of: session),
      let harness = windowHarness, let root = store.microspace(session.microspaceID)?.url,
      let location = harness.location(of: root)
    else { return }
    let key = Conversation.stamp(of: conversation)
    let id = session.microspaceID
    repairNotes[key] = nil
    repairing.insert(key)
    harness.relink(conversation: key, location: location, path: proposal, replace: false) {
      [weak self] refusal in
      guard let self else { return }
      self.repairing.remove(key)
      if let refusal {
        self.repairNotes[key] = RepairWords.refusal(
          reason: refusal.reason, message: refusal.message, folder: true)
      } else {
        self.repairNotes[key] = RepairWords.paired(path: proposal, folder: true)
      }
      self.refreshConversations(in: [id])
    }
  }

  /// A folder proposal's Not now: hidden until the app quits, or the harness proposes
  /// another folder. Nothing is written.
  func dismissProposal(of session: Session) {
    guard let proposal = session.cwdProposal, let key = Self.proposalKey(of: session, proposal)
    else { return }
    dismissedProposals.insert(key)
  }

  // MARK: Leaving

  /// An orphan that is one no more (relinked or paired): its pane goes, and its selection
  /// in every window that has it.
  func forget(_ orphan: FileOrphan) {
    for window in macroWindows where window.selectedOrphan == orphan {
      window.selectedOrphan = nil
    }
    orphanPanes[orphan] = nil
    repairNotes[Conversation.stamp(of: orphan.conversation)] = nil
  }
}
