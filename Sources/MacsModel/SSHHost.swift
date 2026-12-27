import Foundation

/// A machine the human has registered for remote microspaces. Authentication is whatever
/// `~/.ssh` already does (agent, keys, config); the app stores no credentials.
package struct SSHHost: Identifiable, Hashable, Codable, Sendable {
  package typealias ID = UUID

  package var id: ID
  /// What the sidebar shows, e.g. "home laptop".
  package var name: String
  /// What `ssh` connects to: `user@hostname`, a hostname, or a `Host` alias from
  /// `~/.ssh/config`.
  package var destination: String
  package var port: Int?

  package init(id: ID = UUID(), name: String, destination: String, port: Int? = nil) {
    self.id = id
    self.name = name
    self.destination = destination
    self.port = port
  }

  private enum CodingKeys: String, CodingKey {
    case id, name, destination, port
  }

  /// Options placed before the destination on every `ssh` command line.
  package var connectionOptions: [String] {
    port.map { ["-p", String($0)] } ?? []
  }

  /// Why a host as entered can't be saved, worded for the user; nil when it's fine.
  /// Destinations starting with `-` are refused: `ssh` would read them as options.
  package var problem: String? {
    let dest = destination.trimmingCharacters(in: .whitespaces)
    if name.trimmingCharacters(in: .whitespaces).isEmpty { return "Give the host a name." }
    if dest.isEmpty { return "Enter a destination, such as user@laptop.local." }
    if dest.hasPrefix("-") || dest.contains(where: \.isWhitespace) {
      return "The destination can't start with “-” or contain spaces."
    }
    if let port, !(1...65535).contains(port) { return "The port must be 1–65535." }
    return nil
  }
}

/// POSIX shell quoting: wraps `text` in single quotes so any shell reads it back verbatim.
package enum ShellQuote {
  package static func quote(_ text: String) -> String {
    "'" + text.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
  }
}
