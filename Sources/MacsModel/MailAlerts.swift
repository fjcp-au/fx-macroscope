import Foundation

/// The window's mail marks, from its harness (fx-macroharness 0.8,
/// `AppModel+HarnessMail.swift`): the harness routes each waiting message to a
/// conversation and prompts its session; what it can't post (`mail-waiting`) is marked
/// here, on the conversation's row, or on the microspace's header when it has no row.
package struct MailAlerts: Equatable {
  package init(
    stages: [Key: Stage] = [:],
    waitingCounts: [Key: Int] = [:],
    harnessMailMicrospaces: Set<MicroSpace.ID> = []
  ) {
    self.stages = stages
    self.waitingCounts = waitingCounts
    self.harnessMailMicrospaces = harnessMailMicrospaces
  }

  /// Which conversation of a microspace mail is for.
  package enum Target: Hashable, Sendable {
    /// A listed conversation, by its id as listed.
    case conversation(String)
    /// The microspace has no conversation for it: its mail starts one.
    case newConversation
  }

  /// Mail for one conversation of a microspace (or for its new one, when it has none).
  package struct Key: Hashable {
    package init(microspace: MicroSpace.ID, target: Target) {
      self.microspace = microspace
      self.target = target
    }

    package let microspace: MicroSpace.ID
    package let target: Target
  }

  /// Why the harness couldn't post the key's mail.
  package enum Stage: Equatable {
    /// The conversation is active in another app (`held-elsewhere`): the row carries
    /// the mark and a notification says so, until that session lets go.
    case elsewhere(Session.ID)
    /// No session runs there (`stopped`, `no-agent`), or there's no row for it (nil):
    /// the row, or the microspace's header, carries the mark until a session runs.
    case ended(Session.ID?)

    /// The row the mark shows on; nil for the microspace's header.
    package var markedRow: Session.ID? {
      switch self {
      case .elsewhere(let row): row
      case .ended(let row): row
      }
    }
  }

  /// Every key with mail the harness couldn't post, and why.
  package var stages: [Key: Stage] = [:]
  /// How many messages wait for each key in `stages` (the harness gives counts).
  package var waitingCounts: [Key: Int] = [:]
  /// The microspaces whose agent sessions have mail, posted or waiting (each summary's
  /// `mail`).
  package var harnessMailMicrospaces: Set<MicroSpace.ID> = []

  /// The alerts that couldn't be posted: each has a place in the Dock badge.
  package var markedCount: Int { stages.count }

  /// The rows whose mail is marked, in one microspace: where a click on the
  /// notification lands, and which rows show the mark.
  package func markedRows(in microspace: MicroSpace.ID) -> [Session.ID] {
    stages.compactMap { key, stage in key.microspace == microspace ? stage.markedRow : nil }
  }

  /// Whether the session row carries a mail mark.
  package func isMarked(_ row: Session.ID) -> Bool {
    stages.values.contains { $0.markedRow == row }
  }

  /// Whether the microspace has marked mail with no row to show it on (a new
  /// conversation): its header carries the mark instead.
  package func isMarkedWithoutRow(_ microspace: MicroSpace.ID) -> Bool {
    stages.contains { $0.key.microspace == microspace && $0.value == .ended(nil) }
  }

  /// Whether mail waits for any of the microspace's conversations, told or not: what a
  /// collapsed sidebar folder shows.
  package func hasMail(in microspace: MicroSpace.ID) -> Bool {
    waitingCounts.keys.contains { $0.microspace == microspace }
      || harnessMailMicrospaces.contains(microspace)
  }

  /// Whether mail waits for any conversation of any microspace, told or not.
  package var hasAnyMail: Bool {
    !waitingCounts.isEmpty || !harnessMailMicrospaces.isEmpty
  }

  /// How many messages wait for the key.
  package func count(_ key: Key) -> Int {
    waitingCounts[key] ?? 0
  }

  /// Whether any of the microspace's mail is marked: its notification stays up.
  package func hasMarks(in microspace: MicroSpace.ID) -> Bool {
    stages.keys.contains { $0.microspace == microspace }
  }

  /// The notification's wording: "fx-microharness has mail", and how much, and why it
  /// waits.
  package static func notification(microspace: String, conversation: String?, count: Int)
    -> (title: String, body: String)
  {
    let messages = count == 1 ? "1 message" : "\(count) messages"
    guard let conversation else { return ("\(microspace) has mail", "\(messages) in its inbox") }
    return (
      "\(microspace) has mail",
      "\(messages) for \(conversation), which is active in another app"
    )
  }
}
