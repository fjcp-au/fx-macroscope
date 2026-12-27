import Foundation
import MacsModel

/// The attention log's lines (083017, macs-1): each names what a banner was about, so the
/// log alone says which agent asked and what the human was shown.
enum AttentionLogLine {
  /// The agent a line is about: its name, its microspace's, and maha's session id where
  /// the pane runs in the harness.
  struct Agent: Equatable {
    var name: String
    var microspace: String?
    var harnessSession: String?
  }

  /// `alertIfUnseen`'s decision, at the moment of the ask: the session, the agent, the
  /// banner's title, and why it was or wasn't shown.
  static func ask(
    _ id: UUID, agent: Agent?, title: String, onScreen: Bool, elsewhere: Bool, duplicate: Bool
  ) -> String {
    var parts = ["ask \(id.uuidString)"]
    if let agent {
      parts.append("agent \(quoted(agent.name))")
      if let microspace = agent.microspace { parts.append("microspace \(quoted(microspace))") }
      if let session = agent.harnessSession { parts.append("session \(session)") }
    }
    parts.append("title \(quoted(title))")
    parts.append("onScreen \(onScreen) elsewhere \(elsewhere) duplicate \(duplicate)")
    return parts.joined(separator: " ")
  }

  /// A banner `alertIfUnseen` did not post, and why (110830).
  static func skipped(_ id: UUID, why: String) -> String {
    "ask \(id.uuidString) no banner: \(why)"
  }

  /// The system took a banner: its identifier and the title it was shown with.
  static func accepted(_ identifier: String, title: String) -> String {
    "notify \(identifier): accepted by the system, title \(quoted(title))"
  }

  /// A name in double quotes, its own quotes and every control character escaped (a line
  /// or paragraph separator too), so a line stays one line and its fields stay apart.
  static func quoted(_ text: String) -> String {
    var escaped = ""
    for scalar in text.unicodeScalars {
      switch scalar {
      case "\\": escaped += "\\\\"
      case "\"": escaped += "\\\""
      case "\n": escaped += "\\n"
      case "\r": escaped += "\\r"
      case "\t": escaped += "\\t"
      case "\u{00}"..."\u{1F}", "\u{7F}", "\u{2028}", "\u{2029}":
        escaped += "\\u{\(String(scalar.value, radix: 16))}"
      default: escaped.unicodeScalars.append(scalar)
      }
    }
    return "\"\(escaped)\""
  }
}

extension AppModel {
  /// The agent the attention log names for session `id`: nil when the session has gone.
  func attentionLogAgent(_ id: Session.ID) -> AttentionLogLine.Agent? {
    guard let session = store.session(id) else { return nil }
    return AttentionLogLine.Agent(
      name: session.title, microspace: store.microspace(session.microspaceID)?.title,
      harnessSession: harnessSessionID(of: session))
  }
}
