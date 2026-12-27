import Foundation
import MacsModel

/// Move Agent to Bin… (fx-macroharness's `delete-conversation`; was Delete Agent… until
/// 084233): asks first, then the harness stops a running session on it and moves the
/// agent's package to the Bin (maha 1.178.0), so the Finder's Put Back brings it back. One
/// that went but not to the Bin (no `bin` in its answer, 093940) is reported as removed for
/// good.
extension AppModel {
  /// A conversation row's Move Agent to Bin…: asks first, naming it.
  func askDeleteConversation(_ id: Session.ID) {
    guard let session = store.session(id), session.conversationID != nil else { return }
    deleteQuestion = DeleteConversationQuestion(subject: .session(id), title: session.title)
  }

  /// Move Agents to Bin… on several rows at once (a multiple selection): one question,
  /// naming how many and which.
  func askDeleteConversations(_ ids: [Session.ID]) {
    askDelete(ids.map { .session($0) })
  }

  /// Move Agents to Bin… on several rows at once, folder and file agents mixed: one
  /// question, each file's agent named as the file's, so none reads as binning the file.
  ///
  /// - **`binning`** (105349): files and folders chosen with the agents go to the Bin on the
  ///   same answer, and are named in the same question.
  func askDelete(_ targets: [SidebarTarget], binning: [SidebarTarget] = []) {
    let items = targets.compactMap(deleteItem(for:))
    guard !items.isEmpty else { return }
    var question = DeleteConversationQuestion(items: items)
    question.binning = binning
    question.binningNames = binning.map(name(of:))
    deleteQuestion = question
  }

  /// What binning `target`'s agent moves, if it has one.
  func deleteItem(for target: SidebarTarget) -> DeleteConversationQuestion.Item? {
    switch target {
    case .session(let id):
      guard let session = store.session(id), session.conversationID != nil else { return nil }
      return .init(subject: .session(id), title: session.title)
    // An open file's agent: the live one attached to it, else its inactive one (103935).
    case .viewer(let id):
      guard let viewer = viewer(id) else { return nil }
      if let agent = attachedAgents(ofFile: viewer.path, in: viewer.microspaceID).first {
        return .init(subject: .session(agent.id), title: viewer.name, kind: .file)
      }
      guard let conversation = fileConversation(path: viewer.path, in: viewer.microspaceID) else {
        return nil
      }
      return .init(
        subject: .stored(microspace: viewer.microspaceID, conversation: conversation.id),
        title: viewer.name, kind: .file)
    case .file(let file):
      guard let conversation = file.conversation, let place = viewerPlace(of: file.url) else {
        return nil
      }
      return .init(
        subject: .stored(microspace: place.microspace, conversation: conversation),
        title: file.name, kind: .file)
    // A document's agent with no live agent: its stored conversation (105349).
    case .dormant(let place):
      guard let conversation = conversation(of: place), conversation.lock == .free else { return nil }
      return .init(
        subject: .stored(microspace: place.microspaceID, conversation: conversation.id),
        title: (place.path as NSString).lastPathComponent, kind: .file)
    case .microspace, .folder, .other:
      return nil
    }
  }

  /// A closed file's row's Move Agent to Bin… (the human, 21 Nov): its agent goes, the file
  /// stays.
  func askDeleteFileAgent(_ file: SidebarFile) {
    guard let item = deleteItem(for: .file(file)) else { return }
    deleteQuestion = DeleteConversationQuestion(items: [item])
  }

  /// An orphan's Move Agent to Bin… (the human, 21 Nov): the agent whose file is gone.
  func askDeleteOrphan(_ orphan: FileOrphan) {
    deleteQuestion = DeleteConversationQuestion(items: [
      .init(
        subject: .stored(microspace: orphan.microspaceID, conversation: orphan.conversation),
        title: orphan.path, kind: .orphan)
    ])
  }

  /// The answer to `deleteQuestion`: Move to Bin, or Cancel.
  func answerDelete(confirmed: Bool) {
    guard let question = deleteQuestion else { return }
    deleteQuestion = nil
    guard confirmed else { return }
    // Files and folders chosen with the agents go on the same answer, all or nothing.
    if !question.binning.isEmpty, !binSelection(question.binning) { return }
    sendDelete(question)
  }

  /// Bins every item, each by its own harness request, and reports the refusals and those
  /// removed for good together once the last has answered.
  private func sendDelete(_ question: DeleteConversationQuestion) {
    let batch = DeleteBatch(pending: question.items.count)
    for item in question.items {
      deleteOne(item) { [weak self] outcome in
        guard let self else { return }
        switch outcome {
        case .binned: break
        case .removedForGood: batch.forGood.append(item)
        case .refused(let failure): batch.failures.append(failure)
        }
        batch.pending -= 1
        if batch.pending == 0 { self.reportDelete(of: question.items.count, batch) }
      }
    }
  }

  /// The one alert after a Move to Bin: the refusals, with those removed for good added;
  /// else those removed for good alone; else none.
  private func reportDelete(of count: Int, _ batch: DeleteBatch) {
    guard batch.failures.isEmpty else {
      reportFailures("move", of: count, batch.failures, to: " to the Bin")
      if !batch.forGood.isEmpty, let refused = alert {
        alert = AppAlert(
          title: refused.title,
          message: refused.message + "\n\n" + DeleteConversationQuestion.forGoodNote(batch.forGood))
      }
      return
    }
    if let forGood = DeleteConversationQuestion.forGoodAlert(batch.forGood) { alert = forGood }
  }

  /// What one agent's Move to Bin came to.
  private enum DeleteOneOutcome {
    case binned
    case removedForGood
    case refused(SelectionFailure)
  }

  /// One agent's Move to Bin request; `done` hears whether it went to the Bin, went for
  /// good, or why not.
  private func deleteOne(
    _ item: DeleteConversationQuestion.Item, done: @escaping (DeleteOneOutcome) -> Void
  ) {
    let target: (microspace: MicroSpace.ID, stamp: String)?
    switch item.subject {
    case .session(let id):
      target = store.session(id).flatMap { session in
        session.conversationID.map { (session.microspaceID, Conversation.stamp(of: $0)) }
      }
    case .stored(let microspace, let conversation):
      target = (microspace, Conversation.stamp(of: conversation))
    }
    guard let target else { return done(.binned) }
    guard let harness = windowHarness, let root = store.microspace(target.microspace)?.url,
      let location = harness.location(of: root)
    else {
      return done(
        .refused(
          SelectionFailure(
            name: item.title,
            reason: "Moving it to the Bin needs the window's harness, and this window has none.")))
    }
    harness.deleteConversation(conversation: target.stamp, location: location) { [weak self] outcome in
      guard let self else { return }
      if case .refused(let refusal) = outcome {
        return done(.refused(SelectionFailure(name: item.title, reason: refusal)))
      }
      switch item.subject {
      case .session(let id):
        // The row goes as it does when the session's own MICA bins it; the running
        // session's end, which the harness announces, finds it gone.
        self.conversationDeleted(id)
      case .stored(let microspace, let conversation):
        // A closed file's or an orphan's: its row's mark (or the orphan's row and pane)
        // goes when the microspace's conversations are read again.
        let selected = self.macroWindows.compactMap(\.selectedOrphan)
        let gone = Set(self.orphanPanes.keys).union(selected)
          .filter { $0.conversation == conversation }
        for orphan in gone { self.forget(orphan) }
        self.refreshConversations(in: [microspace])
      }
      done(outcome == .removedForGood ? .removedForGood : .binned)
    }
  }
}

/// The answers still awaited from moving one or more agents to the Bin, and the refusals so
/// far.
@MainActor private final class DeleteBatch {
  var pending: Int
  var failures: [SelectionFailure] = []
  /// Those that went, but not to the Bin.
  var forGood: [DeleteConversationQuestion.Item] = []

  init(pending: Int) { self.pending = pending }
}

/// One or more agents' Move to Bin waiting on the human's yes.
struct DeleteConversationQuestion: Equatable {
  /// Whose conversation: an agent's row, or one known only on disk (a closed file's, an
  /// orphan's, an open file's inactive agent's).
  enum Subject: Equatable {
    case session(Session.ID)
    case stored(microspace: MicroSpace.ID, conversation: String)
  }

  /// Whose agent it is, for the wording: a folder agent's is named by its title; a
  /// file's as the file's agent, so it never reads as binning the file.
  enum Kind: Equatable {
    case folder
    case file
    /// A file's agent whose file is gone; the title is the path it was at.
    case orphan
  }

  /// One agent to bin: its row's subject, the title the question names, and
  /// whose agent it is.
  struct Item: Equatable {
    let subject: Subject
    let title: String
    var kind: Kind = .folder

    /// How the headline names it: “manager”, or the agent for “plan.md” (a file's, or an
    /// orphan's, whose message says its file is gone).
    var name: String {
      kind == .folder ? "\u{201C}\(title)\u{201D}" : "the agent for \u{201C}\(title)\u{201D}"
    }

    /// How a list of several names it: as `name`, an orphan's with “(its file is gone)”.
    var phrase: String { kind == .orphan ? "\(name) (its file is gone)" : name }

    /// `name` to start a sentence: “manager”, or The agent for “plan.md”.
    var sentenceName: String {
      kind == .folder ? name : "The agent for \u{201C}\(title)\u{201D}"
    }

    /// How a list of several names it, by title: a folder agent's bare, a file's as `phrase`.
    var listed: String { kind == .folder ? title : phrase }
  }

  let items: [Item]
  /// Files and folders that go to the Bin on the same answer, and their names (105349).
  var binning: [SidebarTarget] = []
  var binningNames: [String] = []

  init(subject: Subject, title: String) { items = [Item(subject: subject, title: title)] }

  init(items: [Item]) { self.items = items }

  /// The first (for a single agent, the only) conversation's subject.
  var subject: Subject { items[0].subject }

  /// The first (for a single agent, the only) conversation's title.
  var title: String { items[0].title }

  /// The dialog's headline: the conversation's name (a file's as the file's agent), or
  /// how many.
  var headline: String {
    if !binningNames.isEmpty { return "Move \(items.count + binningNames.count) items to the Bin?" }
    return items.count == 1
      ? "Move \(items[0].name) to the Bin?" : "Move \(items.count) agents to the Bin?"
  }

  /// A file's agent goes, never the file (the human, 21 Nov); the Finder can usually put it
  /// back (084233): not promised, since a harness may not reach the Bin.
  var message: String {
    if !binningNames.isEmpty {
      return "Those that are active stop, and the agents go to the Bin with their conversations. "
        + "The files and folders listed go too. \(Self.putBackSeveral)\n\n"
        + SelectionQuestion.bullets(items.map(\.listed) + binningNames)
    }
    let files = items.contains { $0.kind != .folder }
    guard items.count > 1 else {
      switch items[0].kind {
      case .folder:
        return "It stops if it is active, and goes to the Bin with its conversation and files. \(Self.putBack)"
      case .file:
        return "It stops if it is active, and goes to the Bin with its conversation. The file stays. \(Self.putBack)"
      case .orphan:
        return "Its file is gone. It goes to the Bin with its conversation. \(Self.putBack)"
      }
    }
    let lead =
      files
      ? "Those that are active stop, and the agents go to the Bin with their conversations. Every file stays: only the agents go. \(Self.putBackSeveral)"
      : "Those that are active stop, and they go to the Bin with their conversations and files. \(Self.putBackSeveral)"
    return lead + "\n\n" + SelectionQuestion.bullets(items.map(\.listed))
  }

  /// The alert after a Move to Bin when some went for good, not to the Bin (093940: an
  /// older MICA, or one that couldn't reach the Bin); nil when none did.
  static func forGoodAlert(_ forGood: [Item]) -> AppAlert? {
    guard let first = forGood.first else { return nil }
    guard forGood.count > 1 else {
      return AppAlert(
        title: "\(first.sentenceName) was removed for good",
        message: "It didn\u{2019}t go to the Bin, so the Finder\u{2019}s Put Back can\u{2019}t bring it back.")
    }
    return AppAlert(
      title: "\(forGood.count) agents were removed for good",
      message: "They didn\u{2019}t go to the Bin, so the Finder\u{2019}s Put Back can\u{2019}t bring them back.\n\n"
        + SelectionQuestion.bullets(forGood.map(\.listed)))
  }

  /// The line a refusals alert adds for those that went for good.
  static func forGoodNote(_ forGood: [Item]) -> String {
    "Removed for good, not to the Bin:\n" + SelectionQuestion.bullets(forGood.map(\.listed))
  }

  /// How one agent comes back from the Bin.
  static let putBack = "The Finder\u{2019}s Put Back can usually bring it back."

  /// How several come back from the Bin.
  static let putBackSeveral = "The Finder\u{2019}s Put Back can usually bring them back."
}
