import Foundation
import MacsModel

/// Rename… on a folder agent's row (fx-agents-arch's
/// `docs/plans/2026-11-22-rename-agent-design.md`; inline since macs-38, item 101959).
///
/// - **In place:** Return on the row, Rename… in its menu or the Agent menu edits the
///   row's name in the list, as for a file (`AppModel+ListRename`); no sheet. The field
///   holds the slug alone. Return commits, Escape leaves it as it was.
/// - **Through the harness:** `rename-conversation` (scki 6.29.0) renames it, live or
///   inactive, and keeps its stamp. Rows and the selection are keyed by the row's own id
///   and matched to conversations by stamp (`MicroSpaceStore.reconcile`), so a renamed
///   row stays the same row.
/// - **What the human sees after:** a refusal is an alert, as the harness said it, and the old
///   name stays; a mid-turn rename is an alert with `renamePendingNote`; an agent other
///   agents mail by name gets an alert that its old address stops working.
extension AppModel {
  /// What a mid-turn rename tells the human.
  nonisolated static let renamePendingNote = "Renames at its next prompt"

  /// Why Rename… is greyed out for a folder agent's row; empty when it applies.
  func renameNote(forSession id: Session.ID) -> String {
    guard let session = store.session(id) else { return "" }
    if session.kind != .microAgent { return "Not for a shell" }
    if session.conversationID == nil { return "No conversation yet" }
    if session.activeElsewhere { return "Active in another app" }
    if session.attachedFile != nil { return Self.renameFileNote }
    if windowHarness?.offersRename != true { return Self.renameNote }
    return ""
  }

  /// Rename… applies: a folder agent's row with a conversation, live or inactive, not held
  /// by another app, when the window's harness offers `rename-conversation`. Not one
  /// attached to a file: its package is a file agent's, which the harness won't rename.
  func canRenameSession(_ id: Session.ID) -> Bool {
    guard let session = store.session(id) else { return false }
    return session.isConversationRow && !session.activeElsewhere && session.attachedFile == nil
      && windowHarness?.offersRename == true
  }

  /// Rename… from a menu: starts the field on the agent's row in the list, opening the
  /// rows above it first, so a row in a collapsed folder gets its field too.
  func askRename(_ id: Session.ID) {
    guard canRenameSession(id), let session = store.session(id) else { return }
    reveal(session)
    renamingRowID = AnyHashable(id)
  }

  /// The name an agent row's field starts with: its slug alone; nil when it can't be
  /// renamed.
  func renameStartName(forSession id: Session.ID) -> String? {
    guard canRenameSession(id), let session = store.session(id) else { return nil }
    return session.conversationSlug ?? ""
  }

  /// The field's Return on an agent row: the window's harness renames it to `typed`. An
  /// empty field or the same slug changes nothing; a name with nothing to make a slug of
  /// is refused here, as MICA would.
  func renameAgent(_ id: Session.ID, to typed: String) {
    renamingRowID = nil
    let name = typed.trimmingCharacters(in: .whitespacesAndNewlines)
    guard canRenameSession(id), let session = store.session(id),
      let conversation = session.conversationID, !name.isEmpty
    else { return }
    let slug = AgentName.slug(name)
    guard slug != session.conversationSlug else { return }
    let title = session.title
    let refused = "\u{201C}\(title)\u{201D} wasn\u{2019}t renamed"
    guard !slug.isEmpty else {
      alert = AppAlert(
        title: refused, message: "A name needs a letter or a digit: \u{201C}\(name)\u{201D} has none.")
      return
    }
    guard let harness = windowHarness, let root = store.microspace(session.microspaceID)?.url,
      let location = harness.location(of: root)
    else {
      alert = AppAlert(title: refused, message: "Renaming needs the window's harness, and this window has none.")
      return
    }
    let stamp = Conversation.stamp(of: conversation)
    let addressNote = addressedAs(session, root: root, stamp: stamp, conversation: conversation).map {
      "Other agents mailed it as \($0); that address no longer works."
    }
    let microspace = session.microspaceID
    harness.renameConversation(conversation: stamp, location: location, name: name) {
      [weak self] outcome in
      guard let self else { return }
      switch outcome {
      case .renamed:
        self.refreshConversations(in: [microspace])
        if let addressNote {
          self.alert = AppAlert(title: "\u{201C}\(title)\u{201D} is now \(slug)", message: addressNote)
        }
      case .pending:
        let message = "\u{201C}\(title)\u{201D} is mid-turn: it takes the name \(slug) when the turn ends."
        self.alert = AppAlert(
          title: Self.renamePendingNote, message: [message, addressNote].compactMap { $0 }.joined(separator: " "))
      case .refused(let message):
        self.alert = AppAlert(title: refused, message: message)
      }
    }
  }

  /// The address other agents mail the agent at now (`CODE/SLUG`), when it has a role or
  /// a starter and its microspace a mail address; nil otherwise.
  private func addressedAs(_ session: Session, root: URL, stamp: String, conversation: String) -> String? {
    guard readNaming(root, stamp).isAddressed, let code = readMailAddress(root) else { return nil }
    return "\(code)/\(session.conversationSlug ?? session.conversationShortID ?? Conversation.shortID(of: conversation))"
  }

  /// A microspace's macromail address: `address` in the `[mail]` table of its
  /// `.microspace/config.toml` (fx-macromail's `init`); nil when it has none.
  nonisolated static func mailAddress(of microspace: URL) -> String? {
    let file = microspace.appending(path: ".microspace/config.toml")
    guard let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
    return TopLevelTOML(text, table: "mail").string("address")
  }
}
