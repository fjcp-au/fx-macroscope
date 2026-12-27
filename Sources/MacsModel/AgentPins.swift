import Foundation

/// What an agent's `meta.json` pins (fx-microharness's `Meta`: `tier`, `provider`, `model`),
/// as Settings' Agent pane shows them (arch's settings design, macs-b).
///
/// - Each is nil when the agent follows the config.
/// - All are nil when it has no `meta.json` yet.
/// - Read only: nothing here writes.
package struct AgentPins: Equatable, Sendable {
  package var tier: String?
  package var provider: String?
  package var model: String?

  package init(tier: String? = nil, provider: String? = nil, model: String? = nil) {
    self.tier = tier
    self.provider = provider
    self.model = model
  }

  /// `meta.json`'s keys for the pins.
  package static let tierKey = "tier"
  package static let providerKey = "provider"
  package static let modelKey = "model"

  /// The pins in a conversation folder's `meta.json`. A missing or unreadable file, a
  /// missing key, an empty string or a value that isn't a string reads as unpinned.
  package static func read(conversation dir: URL) -> AgentPins {
    let file = dir.appendingPathComponent("meta.json")
    guard let data = try? Data(contentsOf: file),
      let meta = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    else { return AgentPins() }
    func pin(_ key: String) -> String? {
      (meta[key] as? String).flatMap { $0.isEmpty ? nil : $0 }
    }
    return AgentPins(tier: pin(tierKey), provider: pin(providerKey), model: pin(modelKey))
  }

  /// An agent's conversation folder: its package's `conversation/` (`package` is the
  /// package's path from the microspace root), else the old store's folder with the
  /// conversation's stamp. Nil when neither is known, or the old store has no such folder.
  package static func conversationDirectory(
    root: URL, package: String?, conversation: String?, fileManager: FileManager = .default
  ) -> URL? {
    if let package {
      return root.appendingPathComponent(package, isDirectory: true)
        .appendingPathComponent("conversation", isDirectory: true)
    }
    guard let conversation else { return nil }
    return ConversationIndex.directory(
      ofStamp: Conversation.stamp(of: conversation),
      in: AnonymousMacroSpace.conversationsDirectory(of: root, fileManager: fileManager),
      fileManager: fileManager)
  }

  /// The pins of an agent of the microspace at `root`, by its package or its conversation
  /// id; unpinned when its folder isn't found.
  package static func read(root: URL, package: String?, conversation: String?) -> AgentPins {
    conversationDirectory(root: root, package: package, conversation: conversation)
      .map { read(conversation: $0) } ?? AgentPins()
  }
}
