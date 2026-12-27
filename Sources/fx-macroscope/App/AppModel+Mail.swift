import Foundation
import MacroHarness
import MacsSharedCore
import MamaProtocol
import MacsModel

/// Mail beside the harness's routing (`AppModel+HarnessMail.swift`): what the mover
/// reports of each microbox's recipient, and the human's Receive Mail.
extension AppModel {
  /// The conversations the app has a row for, in the shape scopekit's `MailAddressDisplay`
  /// resolves a message's `to-conversation` and `from-conversation` against: each one's
  /// current directory name (so a renamed one reads at its new slug), in its microspace's
  /// directory (scopekit documents `location` as relative to the macrospace root; this is an
  /// absolute path, and none for a remote microspace, and it only feeds the tie-break).
  /// The full list, every microspace's, as scopekit's resolver wants it: asked for one
  /// microspace's, a recipient in another would show as `CODE/<stamp>`. A running one has a
  /// `session` (the row's id: scopekit's `MailRecipients` reads it only as "live").
  ///
  /// File conversations on disk count too (macs-4), listed without a session, so
  /// `MailRecipients` shows each only while mail waits for it. A running agent attached to
  /// a file is a folder session (103935), listed with the rest.
  ///
  /// Each is named by its display name (backlog 025747), never its stamp: the mail table's
  /// rows and the log's lines read `short`.
  func mailConversations() -> [HarnessConversation] {
    let folders = store.sessions.compactMap { session -> HarnessConversation? in
      // Its full name, not `conversationID`: a running agent's is the bare stamp, and its
      // short name would read as the stamp's time (item 20261124083336).
      // A package agent's id is its path: its stamp, short id and slug are the listed ones.
      guard session.isConversationRow, let id = session.conversationName else { return nil }
      let short = Self.mailDisplayName(slug: session.conversationSlug, package: session.package)
      return HarnessConversation(
        location: store.microspace(session.microspaceID)?.url?.path ?? "",
        id: id,
        stamp: session.stamp ?? Conversation.stamp(of: id),
        short: short, slug: session.conversationSlug,
        session: session.state.isLive ? "\(session.id)" : nil)
    }
    // A live attached agent is a session and a listed file conversation too: list it once.
    let listed = Set(folders.map(\.stamp))
    let files = store.microspaces.flatMap { microspace in
      Self.fileMailConversations(
        onDisk: fileConversations[microspace.id] ?? [], location: microspace.url?.path ?? "",
        except: listed)
    }
    return folders + files
  }

  /// The folder agent's row with this stamp in the microspace at `path` (as the mover
  /// gives it), for Macromail's Unread to select; nil when the window has no such row.
  func mailAgentSession(stamp: String, microspace path: String) -> Session.ID? {
    store.sessions.first { session in
      guard session.isConversationRow, let id = session.conversationName,
        let location = store.microspace(session.microspaceID)?.url?.path
      else { return false }
      return (session.stamp ?? Conversation.stamp(of: id)) == stamp
        && MacromailPresentation.isLocation(location, of: path)
    }?.id
  }

  /// What a folder agent is called in mail (the agents-without-stamps design's display
  /// name): its name, else its package's name (`new-agent.agent` is `new-agent`), else
  /// "Agent"; never its stamp or the stamp's time.
  nonisolated static func mailDisplayName(slug: String?, package: String?) -> String {
    if let slug = nonEmpty(slug) { return slug }
    return package.flatMap(Conversation.packageName(of:)) ?? unnamedAgent
  }

  /// What an agent with no name the app can find reads as, as on the phone.
  nonisolated static let unnamedAgent = "Agent"

  /// `text`, or nil when it is nil or empty: an empty name falls through to the next one.
  nonisolated private static func nonEmpty(_ text: String?) -> String? {
    guard let text, !text.isEmpty else { return nil }
    return text
  }

  /// One microspace's file conversations on disk, as mail recipients, none of them live,
  /// leaving out the stamps in `listed` (those a session lists already). Each is named by
  /// its display name: its slug, else its file's path; never its stamp.
  nonisolated static func fileMailConversations(
    onDisk: [Conversation], location: String, except listed: Set<String> = []
  ) -> [HarnessConversation] {
    onDisk.filter { !listed.contains($0.stamp) }.map { conversation -> HarnessConversation in
      // Named by its slug, else its file (not the listed short id, which is the stamp's
      // time when it has no slug).
      let short =
        nonEmpty(conversation.slug) ?? nonEmpty(conversation.about?.path) ?? unnamedAgent
      return HarnessConversation(
        location: location, id: conversation.id, stamp: conversation.stamp,
        short: short, slug: conversation.slug, session: nil)
    }
  }

  /// A mail notification was clicked: the microspace's marked row, else the microspace.
  func showMail(in id: MicroSpace.ID) {
    guard store.microspace(id) != nil else { return }
    if let row = mail.markedRows(in: id).first {
      select(row)
    } else {
      selectMicroSpace(id)
    }
  }

  /// The microspace's mail recipient (its microbox's `recipient`, nominated or followed),
  /// as the mover last reported it.
  func mailRecipient(in id: MicroSpace.ID) -> String? { reportedRecipients[id] }

  /// The row's recipient mark (MacsSharedCore's, the phone's too): the session's
  /// conversation is its microspace's mail recipient, nominated when the microbox's
  /// nomination names it too (Receive Mail: it stays the recipient until the human
  /// nominates another or stops its session), else followed. Nil when it isn't.
  func mailRecipientMark(_ session: Session) -> MailRecipientMark? {
    mailRecipientMark(conversation: session.conversationID, in: session.microspaceID)
  }

  /// The mark for `conversation` in microspace `id`: the mover's recipient, nominated when
  /// the microbox's nomination names it too.
  func mailRecipientMark(conversation: String?, in id: MicroSpace.ID) -> MailRecipientMark? {
    var nominated = false
    if let conversation, let nominee = nominatedRecipients[id] {
      nominated = MailRecipientMark.sameConversation(conversation, nominee)
    }
    return MailRecipientMark(
      conversation: conversation, recipient: mailRecipient(in: id), nominated: nominated)
  }

  /// The session's conversation is its microspace's mail recipient.
  func isMailRecipient(_ session: Session) -> Bool { mailRecipientMark(session) != nil }

  /// The session's conversation is its microspace's recipient by the human's nomination.
  func isNominatedRecipient(_ session: Session) -> Bool {
    mailRecipientMark(session) == .nominated
  }

  /// Reads each reported microbox's nomination again, and takes the mover's report of
  /// each one's recipient and which microspaces have one. Each is set only when it
  /// differs: the monitor's own `microboxes` is set at every report, and a body reading it
  /// would be drawn again at each (and `MicroSpace(url:)` resolves links on the disk).
  func refreshNominations() {
    var now: [MicroSpace.ID: String] = [:]
    var recipients: [MicroSpace.ID: String] = [:]
    var boxes: Set<MicroSpace.ID> = []
    for box in macromail.monitor.microboxes {
      let url = URL(fileURLWithPath: box.path)
      let id = MicroSpace(url: url).id
      boxes.insert(id)
      if let recipient = box.recipient, recipients[id] == nil { recipients[id] = recipient }
      if let nominated = readNomination(url) { now[id] = nominated }
    }
    if now != nominatedRecipients { nominatedRecipients = now }
    if recipients != reportedRecipients { reportedRecipients = recipients }
    if boxes != microboxIDs { microboxIDs = boxes }
  }

  /// The nominated recipient in the `[mail]` section of a microspace's
  /// `.microspace/config.local.toml`, as fx-macromail 2.0.0 writes it (`recipient = "…"`,
  /// `nominated = true`; a bare stamp, matched on its stamp); nil when it's followed, or
  /// there's no file or no `[mail]`.
  nonisolated static func nomination(in microspace: URL) -> String? {
    let file = microspace.appending(path: ".microspace/config.local.toml")
    guard let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
    let mail = TopLevelTOML(text, table: "mail")
    guard mail.bool("nominated") == true else { return nil }
    return mail.string("recipient")
  }

  /// Whether `microspace` has a mailbox: `.microspace/mail/` is a directory (fx-macromail
  /// 2.0.0; `.microbox/` before).
  nonisolated static func hasMailbox(_ microspace: URL) -> Bool {
    var isDirectory: ObjCBool = false
    return FileManager.default.fileExists(
      atPath: microspace.appending(path: ".microspace/mail").path, isDirectory: &isDirectory)
      && isDirectory.boolValue
  }

  /// The microspace has a microbox, so a conversation in it can be made the recipient.
  func hasMicrobox(_ id: MicroSpace.ID) -> Bool { microboxIDs.contains(id) }

  /// Agent › Receive Mail: `fx-macromail recipient --set` in the session's
  /// microspace, which nominates it (it owns the file; MACS never writes it), then the
  /// mover walks again so its report, and the icon, follow.
  func makeMailRecipient(_ id: Session.ID) {
    guard let session = store.session(id), let conversation = session.conversationID,
      let url = store.microspace(session.microspaceID)?.url
    else { return }
    runRecipient(conversation, microbox: url)
  }

  /// Unticking Receive Mail on the nominated recipient: `fx-macromail recipient
  /// --release`, as a Stop of its session does. It stays the recipient by default (the
  /// dash) until the next follow.
  func releaseMailRecipient(_ id: Session.ID) {
    guard let session = store.session(id), let conversation = session.conversationID,
      let url = store.microspace(session.microspaceID)?.url
    else { return }
    runRecipient(conversation, microbox: url, release: true)
  }

  /// `fx-macromail recipient --set` (0.6.0), or `--release` when `release`, after any
  /// still running, then the mover walks again so its report follows (a stopped one is
  /// started). A failure alerts.
  private func runRecipient(_ conversation: String, microbox url: URL, release: Bool = false) {
    let runner = commandRunner
    let previous = recipientTask
    recipientTask = Task { [weak self] in
      await previous?.value
      let result = await runner.run(
        "/bin/zsh",
        Self.recipientArguments(microbox: url, conversation: conversation, release: release))
      guard let self else { return }
      if result.status == 0 {
        self.refreshNominations()
        self.macromail.reload()
      } else {
        self.alert = AppAlert(
          title: release ? "Couldn't release the recipient" : "Couldn't make the recipient",
          message: result.stderr.isEmpty ? "fx-macromail exited \(result.status)." : result.stderr)
      }
    }
  }

  /// Through a login zsh, as the mover runs, so `fx-macromail` is on the same `PATH`; the
  /// paths are zsh's `$1` and `$2`, never in the script text. `--set` nominates the
  /// conversation; `--release` (when `release`) drops its nomination.
  nonisolated static func recipientArguments(
    microbox: URL, conversation: String, release: Bool = false
  ) -> [String] {
    let flag = release ? "--release" : "--set"
    return [
      "-l", "-c",
      #"exec \#(LaunchCommand.macromailCommand) recipient --microbox "$1" \#(flag) "$2""#,
      "zsh", microbox.path, conversation,
    ]
  }
}
