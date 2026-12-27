import Foundation
import MacroHarness
import MacsSharedCore

/// The cells of one Audit trail row, worked out without AppKit: the new-row dot, the icon and
/// its tone, then Time, Agent, Action, Result and Seq, each cell's tooltip, and what VoiceOver
/// reads. The table draws them (fx-agents-arch `docs/2026-11-30-macroscope-audit-trail-design.md`,
/// "The columns", "The Action text, by kind" and "The Result text").
struct AuditRowPresentation: Equatable {
  /// A cell's colour, named rather than drawn, so the model stays free of AppKit.
  enum Tone: Equatable {
    case secondary
    case red
    case orange
  }

  /// One piece of the Result cell: the outcome, or a flag after it.
  struct Part: Equatable {
    var text: String
    var tone: Tone
    /// A symbol drawn before the text, always in the caution yellow (`StatusTone.caution`):
    /// the unsandboxed flag's triangle.
    var mark: String?

    init(_ text: String, _ tone: Tone = .secondary, mark: String? = nil) {
      self.text = text
      self.tone = tone
      self.mark = mark
    }
  }

  /// The unsandboxed flag: the shell's yellow triangle before the word (the human, 2 Dec, item
  /// 091434; it was the word in orange).
  static let unsandboxedPart = Part("unsandboxed", mark: SidebarSymbols.unsandboxedShell)

  /// What the cells depend on besides the row: the clock, the Mac's zone and the home folder.
  struct Context {
    var now: Date
    var timeZone: TimeZone
    var home: String

    static var current: Context {
      Context(now: Date(), timeZone: .current, home: NSHomeDirectory())
    }
  }

  /// The Agent cell when the entry names no agent.
  static let noAgent = "—"

  var isNew: Bool
  var symbol: String
  var iconTone: Tone
  var time: String
  /// The time as written, with its offset.
  var timeTip: String
  var agent: String
  var agentTip: String?
  var action: String
  var actionTip: String
  var result: [Part]
  var seq: String

  init(row: AuditTrailRow, isNew: Bool, context: Context = .current) {
    let entry = row.entry
    self.isNew = isNew
    symbol = Self.symbol(of: row)
    iconTone = Self.iconTone(of: row)
    time = Self.time(of: entry, context: context)
    timeTip = entry.at
    agent = Self.agent(of: entry)
    agentTip = Self.agentTip(of: entry)
    action = Self.action(of: row, context: context)
    actionTip = Self.actionTip(of: row, action: action)
    result = Self.result(of: row)
    seq = String(entry.seq)
  }

  /// The Result cell's text: the outcome, then the flags, joined by ` · `.
  var resultText: String { result.map(\.text).joined(separator: " · ") }

  /// The Result cell's tooltip: every part, one a line; nil when the cell is blank.
  var resultTip: String? { result.isEmpty ? nil : result.map(\.text).joined(separator: "\n") }

  /// What VoiceOver reads: "New" when the dot shows, then the cells in order.
  var accessibilityLabel: String {
    var cells = isNew ? ["New"] : []
    cells.append(time)
    if agent != Self.noAgent { cells.append(agent) }
    cells.append(action)
    if !result.isEmpty { cells.append(resultText) }
    cells.append("seq \(seq)")
    return cells.joined(separator: ", ")
  }

  // MARK: The icon

  static func symbol(of row: AuditTrailRow) -> String {
    if row.notification != nil { return "bell" }
    if row.nanoAnswer != nil { return "iphone" }
    if row.nanoDropped != nil { return "exclamationmark.triangle" }
    if row.resumeQueue != nil { return "arrow.clockwise.circle" }
    switch row.entry.kind {
    case AuditKind.toolCall: return "wrench.and.screwdriver"
    case AuditKind.approval: return "hand.raised"
    case AuditKind.scriptRun: return "scroll"
    case AuditKind.agent: return "person"
    case AuditKind.mail: return "envelope"
    case AuditKind.notification: return "bell"
    case AuditKind.harness: return "gearshape"
    case AuditKind.nano: return "iphone"
    case AuditKind.place: return "location"
    default: return "doc.text"
    }
  }

  static func iconTone(of row: AuditTrailRow) -> Tone {
    if let notification = row.notification {
      switch notification.outcome.state {
      case .waiting: return .orange
      case .notAnswered: return .red
      case .answered, .none: return .secondary
      }
    }
    if let answer = row.nanoAnswer { return answer.isProblem ? .red : .secondary }
    if row.nanoDropped != nil { return .orange }
    if let queue = row.resumeQueue { return queue.hasProblems ? .orange : .secondary }
    if row.isAlert { return .red }
    return tone(of: row.entry.outcome ?? row.entry.answer)
  }

  /// Red for an error or a decline, orange for an interruption, else secondary.
  static func tone(of outcome: String?) -> Tone {
    switch outcome {
    case "error", "declined": .red
    case "interrupted": .orange
    default: .secondary
    }
  }

  // MARK: Time

  private static let weekdays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
  private static let months = [
    "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec",
  ]

  /// The clock time in the Mac's zone: `14:05:12` today, `Mon 14:05` in the six days before,
  /// `28 Nov 14:05` before that (or for a time after today); the text as written when it
  /// doesn't read as a date-time.
  static func time(of entry: AuditEntry, context: Context) -> String {
    guard let date = entry.date else { return entry.at }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = context.timeZone
    let parts = calendar.dateComponents(
      [.year, .month, .day, .weekday, .hour, .minute, .second], from: date)
    let days =
      calendar.dateComponents(
        [.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: context.now)
      ).day ?? 0
    let hour = parts.hour ?? 0
    let minute = parts.minute ?? 0
    let clock = String(format: "%02d:%02d", hour, minute)
    if days == 0 { return clock + String(format: ":%02d", parts.second ?? 0) }
    if (1..<7).contains(days) {
      return "\(weekdays[((parts.weekday ?? 1) - 1) % 7]) \(clock)"
    }
    return "\(parts.day ?? 1) \(months[((parts.month ?? 1) - 1) % 12]) \(clock)"
  }

  // MARK: Agent

  /// `code/name` as logged; for a mail, its sender; else a dash.
  static func agent(of entry: AuditEntry) -> String {
    let name = entry.kind == AuditKind.mail ? entry.fields["from"]?.string : entry.agent
    guard let name, !name.isEmpty else { return noAgent }
    return name
  }

  static func agentTip(of entry: AuditEntry) -> String? {
    let name = agent(of: entry)
    guard name != noAgent else { return nil }
    guard let conversation = entry.conversation, !conversation.isEmpty else { return name }
    return "\(name)\nConversation \(conversation)"
  }

  // MARK: Action

  /// What happened, in plain words.
  static func action(of row: AuditTrailRow, context: Context) -> String {
    if let notification = row.notification { return notified(notification) }
    if let answer = row.nanoAnswer { return answer.headline }
    if let dropped = row.nanoDropped { return dropped.headline }
    if let queue = row.resumeQueue { return queue.headline }
    let entry = row.entry
    switch entry.kind {
    case AuditKind.toolCall:
      return gist(of: entry, context: context)
    case AuditKind.approval:
      guard let subject = entry.subject, !subject.isEmpty else { return "Asked" }
      return "Asked: \(subject)"
    case AuditKind.scriptRun:
      return entry.script.map { "Script \($0)" } ?? AuditDetail.summary(of: entry)
    case AuditKind.agent:
      return agentEvent(entry) ?? AuditDetail.summary(of: entry)
    case AuditKind.mail:
      let to = entry.fields["to"]?.string ?? "?"
      guard let subject = entry.subject, !subject.isEmpty else { return "To \(to)" }
      return "To \(to): \(subject)"
    default:
      return AuditDetail.summary(of: entry)
    }
  }

  /// `Notified: subject`, the subject being what the ask was about, or what was shown.
  static func notified(_ notification: AuditNotification) -> String {
    let about =
      notification.asked?.subject ?? notification.asked?.fields["text"]?.string
      ?? notification.shown.first?.fields["title"]?.string ?? ""
    return about.isEmpty ? "Notified" : "Notified: \(about)"
  }

  /// The tool's name without the MCP prefix or the unsandboxed suffix, as the gist matches it.
  static func plainTool(_ tool: String) -> String {
    var name = tool
    if let range = name.range(of: "__", options: .backwards), name.hasPrefix("mcp__") {
      name = String(name[range.upperBound...])
    }
    if name.hasSuffix("-unsandboxed") { name = String(name.dropLast("-unsandboxed".count)) }
    return name
  }

  private static let fileTools: Set<String> = ["read-file", "edit-file", "write-file", "read-binary"]

  /// A tool call's gist, from its `args`; the tool's name when the args don't give one.
  static func gist(of entry: AuditEntry, context: Context) -> String {
    let tool = entry.tool ?? entry.kind
    guard case .object(let args)? = entry.args else { return tool }
    func arg(_ name: String) -> String? {
      guard let text = args[name]?.string, !text.isEmpty else { return nil }
      return text
    }
    let name = plainTool(tool)
    let gist: String? =
      switch name {
      case "run-shell":
        arg("command").map { command in
          String(command.split(separator: "\n", omittingEmptySubsequences: true).first ?? "")
        }
      case _ where fileTools.contains(name):
        arg("path").map { shortPath($0, microspace: entry.microspace, home: context.home) }
      case "fetch-url":
        arg("url").map { URL(string: $0)?.host ?? $0 }
      case "mail-send":
        arg("address").map { "Mail to \($0)" }
      case "mail-reply":
        arg("message").map { "Reply to \($0.hasSuffix(".md") ? String($0.dropLast(3)) : $0)" }
      default:
        nil
      }
    guard let gist, !gist.isEmpty else { return tool }
    return gist
  }

  /// A path as `$/…` under the microspace, else `~/…` under the home folder, else as logged.
  static func shortPath(_ path: String, microspace: String?, home: String) -> String {
    func under(_ root: String) -> String? {
      let base = root.hasSuffix("/") ? String(root.dropLast()) : root
      guard !base.isEmpty else { return nil }
      if path == base { return "" }
      guard path.hasPrefix(base + "/") else { return nil }
      return String(path.dropFirst(base.count + 1))
    }
    if let microspace, let rest = under(microspace) { return "$/" + rest }
    if let rest = under(home) { return "~/" + rest }
    return path
  }

  /// An agent entry's event in words, with its details; nil for an event this app doesn't know.
  static func agentEvent(_ entry: AuditEntry) -> String? {
    func field(_ name: String) -> String? {
      guard let text = entry.fields[name]?.string, !text.isEmpty else { return nil }
      return text
    }
    let by = field("by").map { " by \($0)" } ?? ""
    switch field("event") {
    case "started"?: return "Started" + by + (field("role").map { " as \($0)" } ?? "")
    case "first-message"?: return "First message"
    case "resumed"?: return "Resumed"
    case "stopped"?: return "Stopped"
    case "restarted"?: return "Restarted"
    case "ended"?: return "Ended" + (field("reason").map { " (\($0))" } ?? "")
    case "renamed"?: return field("to").map { "Renamed to \(slug(of: $0))" } ?? "Renamed"
    case "deleted"?: return "Deleted" + by
    case "archived"?: return "Archived" + by
    default: return nil
    }
  }

  /// An agent's directory name without its start stamp (`2026-11-30-221534+0800-designer`).
  static func slug(of directory: String) -> String {
    let stamp = #"^\d{4}-\d{2}-\d{2}-\d{6}[+-]\d{4}-"#
    guard let range = directory.range(of: stamp, options: .regularExpression),
      range.upperBound < directory.endIndex
    else { return directory }
    return String(directory[range.upperBound...])
  }

  /// The Action cell's tooltip: the tool's name and its whole command for a call, the message
  /// id for a mail, the ask's headline for a notification; else the action.
  static func actionTip(of row: AuditTrailRow, action: String) -> String {
    if let notification = row.notification {
      return [notification.headline, notification.detail].compactMap { $0 }.joined(separator: "\n")
    }
    let entry = row.entry
    switch entry.kind {
    case AuditKind.toolCall:
      guard let tool = entry.tool else { return action }
      if case .object(let args)? = entry.args, let command = args["command"]?.string,
        !command.isEmpty
      {
        return "\(tool)\n\(command)"
      }
      return action == tool ? tool : "\(tool)\n\(action)"
    case AuditKind.mail:
      guard let id = entry.fields["id"]?.string, !id.isEmpty else { return action }
      return "\(action)\nMessage \(id)"
    default:
      return action
    }
  }

  // MARK: Result

  /// The outcome, then the flags: unsandboxed, the folded approvals and the passes they opened,
  /// a folded script run, a mismatch, a mail's urgency, and the bell raised for the call.
  static func result(of row: AuditTrailRow) -> [Part] {
    if let notification = row.notification {
      let text = notification.outcome.text
      guard !text.isEmpty else { return [] }
      let tone: Tone =
        switch notification.outcome.state {
        case .waiting: .orange
        case .notAnswered: .red
        case .answered, .none: .secondary
        }
      return [Part(text, tone)]
    }
    if let answer = row.nanoAnswer {
      guard let status = answer.status, !status.isEmpty else { return [] }
      return [Part(status, answer.isProblem ? .red : .secondary)]
    }
    if row.nanoDropped != nil || row.resumeQueue != nil { return [] }
    let entry = row.entry
    var parts: [Part] = []
    if entry.kind == AuditKind.approval {
      parts += approvalParts(entry)
    } else if let outcome = entry.outcome, !outcome.isEmpty {
      parts.append(Part(outcome, tone(of: outcome)))
    }
    if entry.sandboxed == false { parts.append(Self.unsandboxedPart) }
    for approval in row.approvals { parts += approvalParts(approval) }
    if !row.scriptRuns.isEmpty { parts.append(Part("script")) }
    if row.mismatch != nil { parts.append(Part("mismatch", .red)) }
    if entry.isUrgent { parts.append(Part("urgent", .orange)) }
    if row.notifiedBy != nil { parts.append(Part("notified")) }
    return parts
  }

  /// An approval in words: its answer and how it was given, then the pass it opened. At a
  /// gate with choices the answer is the choice's label ("No on the Mac"), since `approved`
  /// alone would read a No as a yes; its tone is still the answer's.
  static func approvalParts(_ approval: AuditEntry) -> [Part] {
    let answer = approval.answer.flatMap { $0.isEmpty ? nil : $0 } ?? "answered"
    let said = approval.choice.flatMap { $0.isEmpty ? nil : $0 }.map(ApprovalChoices.label(forID:)) ?? answer
    let how = approval.via.map(viaWords).map { " \($0)" } ?? ""
    var parts = [Part(said + how, tone(of: answer))]
    if let grants = approval.fields["grants"]?.string, !grants.isEmpty {
      parts.append(Part(passWords(grants)))
    }
    return parts
  }

  /// How an approval was given, from its `via`; one this app doesn't know, as logged.
  static func viaWords(_ via: String) -> String {
    switch via {
    case "pass": "by a five-minute pass"
    // `notification` is how an answer by ask id was logged before fx-microprotocol 6.22.1.
    case "decide", "notification": "from a notification"
    case "mac-transcript": "on the Mac"
    case "phone", "watch": "on the phone"
    case "terminal": "in the terminal"
    default: "via \(via)"
    }
  }

  static func passWords(_ grants: String) -> String {
    switch grants {
    case "five-minutes": "five-minute pass opened"
    case "read-pass": "read pass opened"
    default: "\(grants) opened"
    }
  }
}
