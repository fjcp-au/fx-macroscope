import Foundation
import MacsModel
import MacsSharedCore

/// What the list's Model column says for each row (item 023218): the model a live agent runs
/// on, in the short form the composer's chain uses (`StatusChain.modelName`: `opus-5-5`), with
/// the whole id as the cell's help. Every other row is blank: files, folders, microspaces,
/// shells, and an agent that isn't running or has no model known.
extension AppModel {
  struct ModelCell: Equatable {
    let words: String
    let id: String
  }

  /// The row's Model, or nil for a blank cell. The model is the agent's summary's, so it
  /// follows a switch (`/model`, `/tier`) within a turn; an agent that isn't running (nor run
  /// by the harness for mail) is blank, since its last model is not what it runs on.
  func listModel(of kind: SidebarItem.Kind) -> ModelCell? {
    guard let session = listedAgent(of: kind), let model = session.model,
      let words = TranscriptStatus.tierModelText(
        provider: session.provider, tier: session.tier, model: model)
    else { return nil }
    return ModelCell(words: words, id: model)
  }

  /// The row's Provider (110823): the composer's provider text, `claude-code (anthropic2)`,
  /// the label as the cell's help; blank on the same rows as the Model.
  func listProvider(of kind: SidebarItem.Kind) -> ModelCell? {
    guard let session = listedAgent(of: kind), let label = session.provider,
      let words = TranscriptStatus.providerText(provider: label, account: session.account)
    else { return nil }
    return ModelCell(words: words, id: TranscriptStatus.labelHelp(label) ?? label)
  }

  /// The row's agent when it is a live MICA session (or one the harness runs).
  private func listedAgent(of kind: SidebarItem.Kind) -> Session? {
    guard case .session(let id) = kind, let session = store.session(id), session.kind == .microAgent,
      session.state.isLive || session.harnessRun != nil
    else { return nil }
    return session
  }
}
