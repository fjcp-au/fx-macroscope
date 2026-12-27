import Foundation
import MacroHarness

/// The Audit trail's detail as sections, worked out without AppKit (fx-agents-arch
/// `docs/2026-11-30-macroscope-audit-trail-design.md`, "The detail"): What, Who and where,
/// Folded entries, and a collapsed Chain; each field under a plain label.
extension AuditDetail {
  struct Field: Equatable {
    var label: String
    var value: String
    /// A long value (a command, a path, a hash), drawn monospaced.
    var isMonospaced = false
  }

  /// A grid of fields, under its own heading when the section holds several (a folded entry).
  struct Group: Equatable {
    var heading: String?
    var fields: [Field]
  }

  struct Section: Equatable {
    var title: String
    var groups: [Group]
    /// Drawn closed under a disclosure button: the Chain, which only a check of the chain reads.
    var isCollapsed = false
  }

  /// Plain labels for the log's keys; a key not here shows as it is.
  static let labels: [String: String] = [
    "tool": "Tool", "args.command": "Command", "args.path": "Path", "args.url": "URL",
    "args.address": "Address", "args.message": "Message", "args.name": "Name",
    "outcome": "Outcome", "exit_code": "Exit code", "duration_ms": "Took",
    "sandboxed": "Sandboxed", "category": "Category", "call_id": "Call",
    "truncated": "Truncated", "subject": "Subject", "answer": "Answer", "via": "How",
    "grants": "Opened", "pass_host": "Pass for", "client": "Client", "client_id": "Client number",
    "remote": "Remote", "ask": "Ask", "ask_kind": "Ask kind", "script": "Script",
    "event": "Event", "by": "By", "role": "Role", "model": "Model", "reason": "Reason",
    "from": "From", "to": "To", "id": "Message", "urgent": "Urgent", "text": "Text",
    "agent": "Agent", "conversation": "Conversation", "microspace": "Microspace",
    "host": "Host", "at": "Time", "seq": "Seq", "hash": "Hash", "prev": "Previous hash",
  ]

  static func label(of key: String) -> String { labels[key] ?? key }

  /// The keys each kind shows first in What, the most telling first; the rest follow sorted.
  private static let leading: [String: [String]] = [
    AuditKind.toolCall: [
      "tool", "args.command", "outcome", "exit_code", "duration_ms", "sandboxed", "category",
    ],
    AuditKind.approval: ["via", "grants", "client", "subject", "answer"],
    AuditKind.mail: ["from", "to", "subject", "id", "urgent"],
    AuditKind.agent: ["event", "by", "role", "model", "reason", "from", "to"],
    AuditKind.scriptRun: ["script"],
  ]

  /// The detail's sections, in order; one with no fields is left out, save the Chain.
  static func sections(of row: AuditTrailRow) -> [Section] {
    let entry = row.entry
    var sections: [Section] = []
    let what = whatFields(of: row)
    if !what.isEmpty { sections.append(Section(title: "What", groups: [Group(fields: what)])) }
    let who = whoAndWhere(entry)
    if !who.isEmpty {
      sections.append(Section(title: "Who and where", groups: [Group(fields: who)]))
    }
    let folded = foldedGroups(of: row)
    if !folded.isEmpty { sections.append(Section(title: "Folded entries", groups: folded)) }
    var chain = [Field(label: label(of: "seq"), value: String(entry.seq))]
    for (key, value) in [("hash", entry.hash), ("prev", entry.prev)] {
      guard let value else { continue }
      chain.append(Field(label: label(of: key), value: value, isMonospaced: true))
    }
    sections.append(Section(title: "Chain", groups: [Group(fields: chain)], isCollapsed: true))
    return sections
  }

  /// What: a notification's delivery notes first, then the kind's own fields.
  static func whatFields(of row: AuditTrailRow) -> [Field] {
    var fields: [Field] = []
    if let notification = row.notification {
      fields += notification.deliveries.map { Field(label: "Shown", value: $0) }
    }
    return fields + kindFields(of: row.entry)
  }

  /// An entry's own fields, an object spread one level (`args.command`), the kind's telling
  /// ones first, then the rest by key.
  static func kindFields(of entry: AuditEntry) -> [Field] {
    var values: [String: AuditValue] = [:]
    for (name, value) in entry.fields {
      if case .object(let inner) = value, redactedLength(value) == nil, !inner.isEmpty {
        for (key, innerValue) in inner { values["\(name).\(key)"] = innerValue }
      } else {
        values[name] = value
      }
    }
    var first = leading[entry.kind] ?? ["event"]
    if entry.kind == AuditKind.toolCall {
      // The call's other args follow its command, before the outcome.
      let args = values.keys.filter { $0.hasPrefix("args.") && $0 != "args.command" }.sorted()
      first.insert(contentsOf: args, at: 2)
    }
    let firstKeys = first.filter { values[$0] != nil }
    let rest = values.keys.filter { !first.contains($0) }.sorted()
    return (firstKeys + rest).map { key in
      Field(
        label: label(of: key), value: shown(key, values[key] ?? .null),
        isMonospaced: key.hasPrefix("args."))
    }
  }

  /// A value as the detail shows it: a duration in seconds, else as `text(_:)` gives it.
  static func shown(_ key: String, _ value: AuditValue) -> String {
    if key == "duration_ms", let ms = value.int { return duration(ms) }
    return text(value)
  }

  /// `450 ms`, `1.2 s`, `2 min 5 s`; rounded before the unit is chosen, so 59 950 ms is
  /// `1 min 0 s`, not `60.0 s`.
  static func duration(_ ms: Int) -> String {
    if ms < 1000 { return "\(ms) ms" }
    let tenths = (ms + 50) / 100
    if tenths < 600 { return String(format: "%.1f s", Double(tenths) / 10) }
    let seconds = (ms + 500) / 1000
    return "\(seconds / 60) min \(seconds % 60) s"
  }

  /// Who and where: the agent, its conversation, the microspace, the host and the full time.
  static func whoAndWhere(_ entry: AuditEntry) -> [Field] {
    let pairs: [(String, String?, Bool)] = [
      ("agent", entry.agent, false), ("conversation", entry.conversation, false),
      ("microspace", entry.microspace, true), ("host", entry.host, false),
      ("at", entry.at, false),
    ]
    return pairs.compactMap { key, value, isMonospaced in
      guard let value, !value.isEmpty else { return nil }
      return Field(label: label(of: key), value: value, isMonospaced: isMonospaced)
    }
  }

  /// One group per folded entry, under its own heading: a notification's and a nanoagent
  /// answer's other entries, approvals, script runs, sandbox denials and alerts, each with its
  /// time and seq. The row's own entry, and an entry folded twice, show once.
  static func foldedGroups(of row: AuditTrailRow) -> [Group] {
    let folded: [(String, [AuditEntry])] = [
      ("Notification", row.notification?.entries ?? []), ("Approval", row.approvals),
      ("Script run", row.scriptRuns), ("Nanoagent", row.nanoAnswer?.entries ?? []),
      ("Sandbox denial", row.sandboxDenials), ("Alert", row.alerts),
    ]
    var seen: Set<Int> = [row.entry.seq]
    return folded.flatMap { heading, entries in
      entries.filter { seen.insert($0.seq).inserted }.map { entry in
        var fields = kindFields(of: entry)
        if !entry.at.isEmpty { fields.append(Field(label: label(of: "at"), value: entry.at)) }
        fields.append(Field(label: label(of: "seq"), value: String(entry.seq)))
        return Group(heading: heading, fields: fields)
      }
    }
  }
}

extension AuditDetail.Group {
  init(fields: [AuditDetail.Field]) { self.init(heading: nil, fields: fields) }
}
