import AppKit
import Foundation
import MacroHarness
import MacsModel
import MacsSharedCore
import MacsTerminal
import MamaProtocol

/// How the Mailer row and pane word a mover's state: plain values, so they're
/// testable without a view.
struct MacromailPresentation: Equatable {
  enum Tone: Equatable { case off, starting, watching, holding, ended, failed }

  let label: String
  let tone: Tone

  init(_ phase: MacromailMonitor.Phase) {
    switch phase {
    case .off: (label, tone) = ("Off", .off)
    case .starting: (label, tone) = ("Starting", .starting)
    case .watching: (label, tone) = ("Watching", .watching)
    case .holding: (label, tone) = ("Holding", .holding)
    case .ended: (label, tone) = ("Ended", .ended)
    case .exited(let code): (label, tone) = ("Exited (\(code.map(String.init) ?? "signal"))", .failed)
    case .failedToStart: (label, tone) = ("Couldn't start", .failed)
    case .incompatible(let version): (label, tone) = ("Protocol \(version) unsupported", .failed)
    }
  }

  /// What the sidebar row says after "Mailer" (the human, 21 Nov: a count, not just
  /// "Watching"): while the mover runs and has reported, the total of the messages in
  /// every microbox's inbox, live with each report; otherwise the state's word.
  static func rowLabel(_ phase: MacromailMonitor.Phase, boxes: [Microbox]) -> String {
    switch phase {
    case .watching, .holding:
      let total = boxes.reduce(0) { $0 + $1.inbox }
      return total == 1 ? "1 message" : "\(total) messages"
    default:
      return MacromailPresentation(phase).label
    }
  }

  /// The row's number in its time slot (backlog 20261124114954): while the mover runs, the
  /// messages in every microbox's inbox; nil otherwise (the dot and its help say the state).
  static func inboxTotal(_ phase: MacromailMonitor.Phase, boxes: [Microbox]) -> Int? {
    switch phase {
    case .watching, .holding: boxes.reduce(0) { $0 + $1.inbox }
    default: nil
    }
  }

  /// A microbox's directory as the table shows it: relative to the root when it's
  /// inside (`microagent/fx-microharness`), else the whole path; the root itself is `.`.
  static func displayPath(_ path: String, root: URL?) -> String {
    guard let root else { return path }
    let base = root.standardizedFileURL.path
    if path == base { return "." }
    let prefix = base.hasSuffix("/") ? base : base + "/"
    return path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : path
  }

  /// One row of the microbox table: a microbox, or one of its agents under it (scopekit
  /// 6.22.0's `MailRecipients`: every live agent with its unread count, the receiver
  /// first and marked with the navigation column's envelope (backlog 20261124083335: not
  /// a star, which is a starred agent's), and an inactive one only while mail waits for
  /// it, greyed).
  struct TableRow: Identifiable, Equatable {
    let box: Microbox
    /// Nil for the microbox's own row, whose Inbox stays the box's total.
    let agent: MailRecipientRow?

    var id: String { agent.map { "\(box.path)#\($0.id)" } ?? box.path }

    /// The agent row's words: `arch/comms`; the receiver's envelope is drawn after them
    /// (`receiverSymbol`).
    var agentText: String? { agent?.display.text }

    /// The agent is its microbox's receiver: mail naming no conversation goes to it.
    var isReceiver: Bool { agent?.isReceiver == true }
  }

  /// The receiver's mark in the table: the envelope the navigation column puts on a
  /// microspace's mail recipient (`MailRecipientMark`).
  static let receiverSymbol = MailRecipientMark.followed.symbol

  /// The table's rows: each microbox, then its agents.
  static func tableRows(_ boxes: [Microbox], conversations: [HarnessConversation])
    -> [TableRow]
  {
    boxes.flatMap { box in
      [TableRow(box: box, agent: nil)]
        + MailRecipients.rows(for: box, conversations: conversations).map {
          TableRow(box: box, agent: $0)
        }
    }
  }

  /// A microbox's state for the table: the wire word, and the mover's detail after it.
  static func stateText(_ box: Microbox) -> String {
    box.detail.map { "\(box.state.wire): \($0)" } ?? box.state.wire
  }

  /// A delivery's log line after its id: "miha/coder → macs/comms: Backlog summary" (the
  /// subject is the message's first H1, fx-macromail 0.1.2). Each end is `CODE/NAME` through
  /// scopekit's `MailAddressDisplay`, the conversation at its current name: a recipient
  /// reads `macs/(recipient)` when the message names no conversation, and a sender with none
  /// is its bare code. An end the app can't name takes the message's `from-agent` or
  /// `to-agent` header (`CODE/NAME`, backlog 025747), so only old mail with neither shows a
  /// stamp. `conversations` are the ones the app knows (`AppModel.mailConversations`).
  static func deliveryText(_ delivery: Delivery, conversations: [HarnessConversation] = [])
    -> String
  {
    let from = MailAddressDisplay.sender(
      code: delivery.from, conversation: delivery.fromConversation, conversations: conversations)
    let to = MailAddressDisplay.recipient(
      code: delivery.to, conversation: delivery.toConversation, conversations: conversations,
      microspace: delivery.toMicrobox)
    let fromText = MailAddressDisplay.text(agentHeader: delivery.fromAgent, fallback: from)
    let toText = MailAddressDisplay.text(agentHeader: delivery.toAgent, fallback: to)
    return "\(fromText) → \(toText)" + (delivery.subject.map { ": \($0)" } ?? "")
  }

  /// An urgent message's badge (`urgent: true`, scki 6.24.0): a red mark and the word,
  /// which is also its VoiceOver label.
  static let urgentSymbol = "exclamationmark.circle.fill"
  static let urgentWord = "Urgent"

  /// The log line carries an urgent message: only a delivery says (a hold doesn't).
  static func isUrgent(_ kind: MacromailMonitor.Entry.Kind) -> Bool {
    if case .delivered(let delivery) = kind { return delivery.isUrgent }
    return false
  }

  /// A hold's log line after its id: the subject, then why it's held.
  static func holdText(_ hold: Hold) -> String {
    hold.subject.map { "\($0) (\(hold.explanation))" } ?? hold.explanation
  }

  /// The line under a reply, naming what it answers.
  static func replyText(_ inReplyTo: String) -> String { "↳ re \(inReplyTo)" }

  /// Where each message the log mentions was last seen, by id: a delivery's recipient
  /// copy, a hold's outbox copy. A reply links to what it answers through this.
  static func messagePaths(_ entries: [MacromailMonitor.Entry]) -> [String: String] {
    var paths: [String: String] = [:]
    for entry in entries {
      switch entry.kind {
      case .delivered(let delivery): paths[delivery.id] = delivery.toPath
      case .held(let hold): paths[hold.id] = hold.path
      case .withdrawn, .error, .note: break
      }
    }
    return paths
  }

  /// The file to open for a logged message: `path` while it's there, else the same
  /// mailbox's `archive/` copy (a recipient files what it has read; a held message that
  /// went may have been sent after all), else nil. The mailbox is `.microspace/mail/`
  /// (fx-macromail 2.0.0).
  static func openableFile(
    _ path: String, exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
  ) -> URL? {
    if exists(path) { return URL(fileURLWithPath: path) }
    for folder in ["/.microspace/mail/inbox/", "/.microspace/mail/outbox/"]
    where path.contains(folder) {
      let archived = path.replacingOccurrences(of: folder, with: "/.microspace/mail/archive/")
      if exists(archived) { return URL(fileURLWithPath: archived) }
    }
    return nil
  }

  /// Opens a logged message's file in its default app, behind FXMacroscope for a ⌘-click
  /// (`LinkClick`, 045514); a beep when it's gone. The file goes through `LinkPolicy`
  /// (205003): one that isn't a document is shown in Finder, whatever the keys.
  @MainActor
  static func open(_ path: String, click: LinkClick = .plain, opener: LinkOpener = .system) {
    guard let url = openableFile(path) else {
      opener.refuse()
      return
    }
    click.perform(LinkPolicy.action(for: url), with: opener)
  }

  /// The hover pop-up for a link of the Mailer's text (085434): the file a click opens
  /// and what the click does. A click here opens the file in its default app, or shows it
  /// in Finder (`open`): never in the content area, so the hints are the other kind's.
  /// Nil for a link that isn't a file, or one whose file is gone (a click beeps).
  static func hover(_ link: Any) -> LinkHoverContent? {
    guard let url = link as? URL, url.isFileURL, let file = openableFile(url.path) else { return nil }
    // A folder or a file that isn't a document is shown in Finder, whatever the keys.
    if case .reveal = LinkPolicy.action(for: file) {
      return LinkHoverContent(target: file.path, hints: "click shows it in Finder", status: nil)
    }
    return LinkHoverContent(
      target: file.path, hints: LinkClick.hints(for: file, opensInApp: false), status: nil)
  }
}
