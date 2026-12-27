import Foundation
import MacroHarness
import MacsModel
import MacsSharedCore
import MamaProtocol

/// The Macromail screen's pure parts (fx-agents-arch's
/// `docs/2026-11-30-macroscope-macromail-screen-design.md`): what Needs attention lists,
/// the Unread table's rows, and the Recent mail log's title and line texts. The pane only
/// draws them.
extension MacromailPresentation {
  // MARK: Needs attention

  /// One line of Needs attention.
  struct AttentionLine: Equatable {
    enum Kind: Equatable {
      /// The mover isn't running, so no mail moves.
      case stopped
      /// A message the mover won't deliver.
      case held
      /// A microbox not `ok`.
      case mailbox
      /// The "Not covered" heading, then one `uncovered` line per microspace.
      case uncoveredHeading
      case uncovered
    }

    let kind: Kind
    /// What leads the line: the stopped sentence, a held message's sender, a microbox's
    /// address (else its folder), the heading, or an uncovered microspace's name and path.
    let lead: String
    /// A held message's subject (its id when the envelope can't be read); nil otherwise.
    let subject: String?
    /// The rest: the state's words, the hold's explanation or the microbox's state text.
    let detail: String?
    /// The file a click on the subject opens: a held message's outbox copy.
    let path: String?

    init(
      _ kind: Kind, _ lead: String, subject: String? = nil, detail: String? = nil,
      path: String? = nil
    ) {
      self.kind = kind
      self.lead = lead
      self.subject = subject
      self.detail = detail
      self.path = path
    }
  }

  static let stoppedText = "Macromail isn't running: no mail is moving"

  /// Needs attention's lines, in order: a stopped mover, the held messages (oldest
  /// first), the microboxes not `ok`, then the microspaces the mover can't see under
  /// today's "Not covered" heading. Empty when nothing is wrong, and the strip hides.
  /// The pane calls it only with a root, so `ended` counts as stopped.
  static func attention(
    phase: MacromailMonitor.Phase, held: [String: Hold], boxes: [Microbox],
    uncovered: [MicroSpace], root: URL
  ) -> [AttentionLine] {
    var lines: [AttentionLine] = []
    if let words = stoppedWords(phase) {
      lines.append(AttentionLine(.stopped, stoppedText, detail: words))
    }
    for hold in held.values.sorted(by: { $0.id < $1.id }) {
      lines.append(
        AttentionLine(
          .held, sender(of: hold, boxes: boxes, root: root), subject: hold.subject ?? hold.id,
          detail: hold.explanation, path: hold.path))
    }
    for box in boxes where box.state != .ok {
      lines.append(
        AttentionLine(.mailbox, name(box, among: boxes, root: root), detail: stateText(box)))
    }
    if !uncovered.isEmpty {
      lines.append(
        AttentionLine(
          .uncoveredHeading,
          "Not covered: outside \(root.lastPathComponent), so Macromail doesn't move their mail"))
      lines += uncovered.map { AttentionLine(.uncovered, "\($0.title) — \($0.displayPath)") }
    }
    return lines
  }

  /// The state's own words when the mover isn't running; nil while it runs, is off or
  /// starting.
  static func stoppedWords(_ phase: MacromailMonitor.Phase) -> String? {
    switch phase {
    case .exited, .incompatible, .ended: MacromailPresentation(phase).label
    case .failedToStart(let reason): "\(MacromailPresentation(phase).label): \(reason)"
    case .off, .starting, .watching, .holding: nil
    }
  }

  /// A microbox as Needs attention names it: its address, unless it has none or shares
  /// it (`duplicate-address`), when its folder tells them apart.
  static func name(_ box: Microbox, among boxes: [Microbox], root: URL?) -> String {
    if let address = box.address, !address.isEmpty, box.state != .duplicateAddress,
      boxes.filter({ $0.address == address }).count == 1
    {
      return address
    }
    return displayPath(box.path, root: root)
  }

  /// A held message's sender: the microbox of the microspace its outbox copy is in (the
  /// folder holding its `.microspace/`, never a microspace above it), else that folder.
  static func sender(of hold: Hold, boxes: [Microbox], root: URL?) -> String {
    let folder =
      hold.path.range(of: "/.microspace/", options: .backwards)
      .map { String(hold.path[..<$0.lowerBound]) }
      ?? (hold.path as NSString).deletingLastPathComponent
    func trimmed(_ path: String) -> String {
      path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }
    if let owner = boxes.first(where: { trimmed($0.path) == folder }) {
      return name(owner, among: boxes, root: root)
    }
    return displayPath(folder, root: root)
  }

  // MARK: Unread

  /// From this age a message has waited too long: its Waited shows orange.
  static let staleAfter: TimeInterval = 60 * 60

  /// One row of the Unread table: a message in a microbox's inbox, not yet archived.
  struct UnreadRow: Equatable, Identifiable {
    /// The message's file name, its id on the wire.
    let message: String
    /// The inbox copy, which a click on the subject opens.
    let path: String
    /// The microspace whose microbox holds it, as the mover gives its path.
    let box: String
    /// When it was sent, from the id's leading UTC stamp; nil when the id has none.
    let sent: Date?
    /// "now", "12 min", "2 h", "3 d"; empty without a stamp.
    let waited: String
    let stale: Bool
    /// `CODE/NAME`; `CODE/(recipient)` when nothing names an agent.
    let to: String
    /// The agent it routes to, for selecting it; nil when none is known.
    let toStamp: String?
    /// Whether that agent has a session; nil when no agent is known (not greyed).
    let toRunning: Bool?
    /// `CODE/NAME` or the bare code; nil when the message names no sender.
    let from: String?
    /// The subject; nil shows "(no subject)" in grey.
    let subject: String?
    let urgent: Bool

    var id: String { path }
  }

  /// Every message in every microbox's `inboxMessages`, oldest first. Routing follows
  /// scopekit's `MailRecipients`: the message's `toConversation`, else the box's
  /// receiver. A message whose envelope couldn't be read has only its id: To and From
  /// fall back to the box's code, the Subject to the id.
  static func unread(
    boxes: [Microbox], conversations: [HarnessConversation], now: Date
  ) -> [UnreadRow] {
    let rows = boxes.flatMap { box in
      box.inboxMessages.map {
        unreadRow($0, in: box, boxes: boxes, conversations: conversations, now: now)
      }
    }
    return rows.sorted {
      switch ($0.sent, $1.sent) {
      case let (a?, b?) where a != b: a < b
      case (_?, nil): true
      case (nil, _?): false
      default: $0.message < $1.message
      }
    }
  }

  /// The messages counted but not listed: a mover older than fx-macromail 0.3.0 sends no
  /// `inboxMessages`, and an unreadable one may be dropped. Zero when every one is listed.
  static func unlisted(_ boxes: [Microbox]) -> Int {
    max(0, boxes.reduce(0) { $0 + $1.inbox - $1.inboxMessages.count })
  }

  /// The grey line under the Unread rows: what a stopped mover can't say, an empty inbox,
  /// or the messages counted but not listed; nil when the rows say it all.
  static func unreadNote(running: Bool, rows: Int, unlisted: Int) -> String? {
    if !running { return "Not known while Macromail isn't running" }
    if unlisted > 0 { return "\(unlisted) more not listed" }
    return rows == 0 ? "No unread mail" : nil
  }

  /// The Unread section's title: "Unread", with the sidebar row's count (`inboxTotal`)
  /// when it has one.
  static func unreadTitle(_ count: Int?) -> String {
    guard let count, count > 0 else { return "Unread" }
    return "Unread  \(count)"
  }

  private static func unreadRow(
    _ message: InboxMessage, in box: Microbox, boxes: [Microbox],
    conversations: [HarnessConversation], now: Date
  ) -> UnreadRow {
    let code = box.address ?? ""
    let path = box.path + "/.microspace/mail/inbox/" + message.id
    let sent = sentDate(message.id)
    let age = sent.map { now.timeIntervalSince($0) }
    let waited = age.map(waitedText) ?? ""
    let stale = age.map { $0 >= staleAfter } ?? false
    let unreadable =
      message.fromConversation == nil && message.toConversation == nil
      && message.subject == nil && message.urgent == nil && message.fromAgent == nil
      && message.toAgent == nil
    if unreadable {
      return UnreadRow(
        message: message.id, path: path, box: box.path, sent: sent, waited: waited,
        stale: stale, to: code,
        toStamp: nil, toRunning: nil, from: code, subject: message.id, urgent: false)
    }
    let own = conversations.filter { isLocation($0.location, of: box.path) }
    let routed = find(message.toConversation, in: own) ?? find(box.recipient, in: own)
    let display = MailAddressDisplay.recipient(
      code: code, conversation: message.toConversation, conversations: conversations,
      microspace: box.path)
    var to = MailAddressDisplay.text(agentHeader: message.toAgent, fallback: display)
    if to == display.text, !display.isResolved, let routed {
      // No header, and the conversation it names (if any) is unknown: the receiver's.
      to = MailAddressDisplay(code: code, name: .conversation(routed.short)).text
    }
    return UnreadRow(
      message: message.id, path: path, box: box.path, sent: sent, waited: waited,
      stale: stale, to: to,
      toStamp: routed?.stamp, toRunning: routed.map { $0.session != nil },
      from: from(message, boxes: boxes, conversations: conversations),
      subject: message.subject, urgent: message.isUrgent)
  }

  /// The sender: the conversation it names, at its current name, wins (a rename shows),
  /// with the code of its header or of the microbox it lives in; else the `from-agent`
  /// header; else the stamp it names; else nil.
  private static func from(
    _ message: InboxMessage, boxes: [Microbox], conversations: [HarnessConversation]
  ) -> String? {
    if let found = find(message.fromConversation, in: conversations) {
      let code =
        agentCode(message.fromAgent)
        ?? boxes.first { isLocation(found.location, of: $0.path) }?.address
      return code.map { "\($0)/\(found.short)" } ?? found.short
    }
    if let header = UntrustedText.display(message.fromAgent, max: 64), header.contains("/") {
      return header
    }
    return message.fromConversation.flatMap { $0.isEmpty ? nil : $0 }
  }

  /// When a message was sent: its id's leading `YYYYMMDDHHMMSS`, in UTC (fx-macromail's
  /// ids; opaque by contract, so nil when the id doesn't start so).
  static func sentDate(_ id: String) -> Date? {
    let digits = id.prefix(14)
    guard digits.count == 14, digits.allSatisfy({ ("0"..."9").contains($0) }) else {
      return nil
    }
    let number = { (from: Int, count: Int) -> Int in
      Int(digits.dropFirst(from).prefix(count)) ?? -1
    }
    let (month, day, hour, minute, second) =
      (number(4, 2), number(6, 2), number(8, 2), number(10, 2), number(12, 2))
    guard (1...12).contains(month), (1...31).contains(day), hour < 24, minute < 60,
      second < 60
    else { return nil }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar.date(
      from: DateComponents(
        year: number(0, 4), month: month, day: day, hour: hour, minute: minute, second: second))
  }

  /// How long a message has waited: "now" under a minute (and for a clock running
  /// behind), then whole minutes, hours or days.
  static func waitedText(_ age: TimeInterval) -> String {
    switch age {
    case ..<60: "now"
    case ..<3600: "\(Int(age / 60)) min"
    case ..<86400: "\(Int(age / 3600)) h"
    default: "\(Int(age / 86400)) d"
    }
  }

  private static func find(_ id: String?, in conversations: [HarnessConversation])
    -> HarnessConversation?
  {
    guard let id, !id.isEmpty else { return nil }
    let key = String(id.prefix(stampLength))
    return conversations.first { $0.stamp == id || String($0.stamp.prefix(stampLength)) == key }
  }

  /// A conversation's stamp is the first this many characters of its name (as scopekit's
  /// `MailAddressDisplay`).
  private static let stampLength = 22

  /// Whether `path` is the microspace at `location` (as scopekit's `MailRecipients`, with
  /// no root: the macrospace's own `.` can't be told from a path).
  static func isLocation(_ location: String, of path: String) -> Bool {
    if path == location { return true }
    guard location != ".", !location.isEmpty else { return false }
    return path.hasSuffix("/" + location)
  }

  // MARK: Recent mail

  /// The log's title: "Recent mail, since 21:02", its first entry's time in the Mac's
  /// zone; "Recent mail" while it is empty.
  static func logTitle(_ entries: [MacromailMonitor.Entry], timeZone: TimeZone = .current)
    -> String
  {
    guard let first = entries.first else { return "Recent mail" }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = timeZone
    formatter.dateFormat = "HH:mm"
    return "Recent mail, since \(formatter.string(from: first.time))"
  }

  /// What a log line's subject reads: the subject, else "(no subject)", which is linked
  /// the same.
  static func subjectText(_ subject: String?) -> String {
    guard let subject, !subject.isEmpty else { return noSubject }
    return subject
  }

  static let noSubject = "(no subject)"

  /// A delivery's line before its subject: "macs/engineer → arch/comms" (`deliveryText`
  /// without the subject).
  static func deliveryEnds(_ delivery: Delivery, conversations: [HarnessConversation] = [])
    -> String
  {
    var bare = delivery
    bare.subject = nil
    return deliveryText(bare, conversations: conversations)
  }

  /// The subject of each message the log has seen, by id, so a reply's "↳ re" names what
  /// it answers.
  static func messageSubjects(_ entries: [MacromailMonitor.Entry]) -> [String: String] {
    var subjects: [String: String] = [:]
    for entry in entries {
      switch entry.kind {
      case .delivered(let delivery): subjects[delivery.id] = delivery.subject
      case .held(let hold): subjects[hold.id] = hold.subject
      case .withdrawn, .error, .note: break
      }
    }
    return subjects
  }

  /// The code of a `CODE/NAME` agent header, when it is plain text and has one.
  private static func agentCode(_ header: String?) -> String? {
    guard let header = UntrustedText.display(header, max: 64),
      let slash = header.firstIndex(of: "/"), slash != header.startIndex
    else { return nil }
    return String(header[..<slash])
  }
}
