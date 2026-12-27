import Foundation
import MacroHarness

/// How the detail and the list show an entry's values.
enum AuditDetail {
  /// The length of a redacted value (`{"redacted":true,"len":N}`), nil for any other.
  static func redactedLength(_ value: AuditValue?) -> Int? {
    guard case .object(let fields) = value, fields["redacted"]?.bool == true else { return nil }
    return fields["len"]?.int ?? 0
  }

  /// A value as the detail shows it: "redacted, N bytes" for a redacted one, else its text.
  static func text(_ value: AuditValue) -> String {
    if let length = redactedLength(value) { return "redacted, \(length) bytes" }
    return value.text
  }

  /// The entry's fields for the detail, by name: the common ones first, then the kind's
  /// own, sorted; an object of fields (`args`) is spread one level, as `args.command`.
  static func fields(of entry: AuditEntry) -> [(name: String, value: String)] {
    var rows: [(String, String)] = [
      ("seq", String(entry.seq)), ("at", entry.at), ("kind", entry.kind),
    ]
    if let agent = entry.agent { rows.append(("agent", agent)) }
    if let conversation = entry.conversation { rows.append(("conversation", conversation)) }
    if let microspace = entry.microspace { rows.append(("microspace", microspace)) }
    if let host = entry.host { rows.append(("host", host)) }
    for name in entry.fields.keys.sorted() {
      let value = entry.fields[name] ?? .null
      if case .object(let inner) = value, redactedLength(value) == nil, !inner.isEmpty {
        for key in inner.keys.sorted() {
          rows.append(("\(name).\(key)", text(inner[key] ?? .null)))
        }
      } else {
        rows.append((name, text(value)))
      }
    }
    if let hash = entry.hash { rows.append(("hash", hash)) }
    if let prev = entry.prev { rows.append(("prev", prev)) }
    return rows
  }

  /// One line for the list: the tool, the subject or the script, else the kind.
  static func summary(of entry: AuditEntry) -> String {
    switch entry.kind {
    case AuditKind.toolCall: return entry.tool ?? entry.kind
    case AuditKind.approval:
      return [entry.answer, entry.subject].compactMap { $0 }.joined(separator: " ")
    case AuditKind.scriptRun: return entry.fields["script"]?.string ?? entry.kind
    default:
      return entry.subject ?? entry.fields["event"]?.string ?? entry.kind
    }
  }
}

/// The filter bar's choices: what the entries held name, beside the kinds and outcomes the
/// log's spec lists, so a filter can be set before an entry of it has arrived. The harness
/// serves no index of its own (fx-microprotocol `docs/audit-log.md` leaves it to the server),
/// so the lists grow as entries arrive; a value already in the filter stays listed.
struct AuditFilterOptions: Equatable {
  static let knownKinds = AuditKind.known
  static let knownOutcomes = ["ok", "error", "declined", "interrupted"]

  var agents: [String] = []
  var microspaces: [String] = []
  var kinds: [String] = []
  var categories: [String] = []
  var outcomes: [String] = []

  init(entries: [AuditEntry], filter: AuditFilter = AuditFilter()) {
    func list(_ values: [String?], _ more: [String]) -> [String] {
      Array(Set(values.compactMap { $0 }.filter { !$0.isEmpty } + more)).sorted()
    }
    agents = list(entries.map(\.agent), filter.agents)
    microspaces = list(entries.map(\.microspace), filter.microspaces)
    kinds = list(entries.map(\.kind), Self.knownKinds + filter.kinds)
    categories = list(entries.map(\.category), filter.categories)
    outcomes = list(entries.map(\.outcome), Self.knownOutcomes + filter.outcomes)
  }
}
