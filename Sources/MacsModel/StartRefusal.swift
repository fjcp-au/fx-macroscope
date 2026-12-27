import Foundation

/// A MICA that refuses to start (ae-macs-1, fx-agents-arch's every-asset design): it exits
/// non-zero before it announces a conversation, its reasons on stderr, which reach the
/// pane as diagnostics. A name defined at two levels, an MCP server nothing OKs, or a
/// secret allow with no OK refuses so (fx-microharness 3.42.0), as does a broken config.
/// This keeps the diagnostics until the session announces itself, and at its exit says
/// whether that was a refused start, and in what words.
package struct StartRefusal: Equatable, Sendable {
  /// The session's diagnostics so far, while it hasn't announced a conversation.
  package private(set) var lines: [String] = []
  /// Whether the session has announced a conversation: it started, so no exit is a refusal.
  package private(set) var started = false

  /// The most lines kept: a refusal is a few, and a flood is not one.
  static let maxLines = 40

  package init() {}

  /// A diagnostic arrived (a line of MICA's stderr).
  package mutating func diagnostic(_ text: String) {
    guard !started else { return }
    let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return }
    lines.append(text)
    if lines.count > Self.maxLines { lines.removeFirst() }
  }

  /// The session announced its conversation: it started.
  package mutating func announced() {
    started = true
    lines = []
  }

  /// What the refusal says, when an exit with `code` is one: a failing code before any
  /// announcement, with something said. Its `error:` lines, without the prefix, else every
  /// line kept; nil for any other exit.
  package func message(exitCode code: Int32?) -> String? {
    guard !started, let code, code != 0, !lines.isEmpty else { return nil }
    let errors = lines.filter { $0.hasPrefix(Self.errorPrefix) }
      .map { String($0.dropFirst(Self.errorPrefix.count)) }
    return (errors.isEmpty ? lines : errors).joined(separator: "\n")
  }

  static let errorPrefix = "error: "

  /// The transcript's note for a refusal `message`.
  package static func note(_ message: String) -> String {
    "MICA refused to start: \(message)"
  }

  /// The notification's body for a refusal `message` by the agent `agent` (nil: unnamed).
  package static func notificationBody(_ message: String, agent: String?) -> String {
    "\(agent.map { "\($0) " } ?? "")couldn't start: \(message)"
  }
}
