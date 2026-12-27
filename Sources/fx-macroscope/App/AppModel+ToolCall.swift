import Foundation
import MacsModel

extension AppModel {
  /// A folder agent's tool call opened or closed (its summary's `tool`, item 140832): the
  /// store keeps when the row first saw it, and the row looks again when the call reaches
  /// the second, so its sparkle ticks then (`ToolCallSeen`).
  func recordToolCall(_ id: Session.ID, open: Bool) {
    let again = store.recordToolCall(id, open: open, now: ToolCallSeen.clock())
    bookToolCallLook(id, at: again)
  }

  /// A click on the State cell of a Tool running agent (item 114833): the agent's Tool Calls
  /// tab opens at the oldest open call, whose output shows there, as the Auditor's "Show in
  /// Tool Calls" does (`showInToolCalls`). False when the row is no live agent, or the
  /// summary names no call.
  @discardableResult
  func revealOpenCall(of kind: SidebarItem.Kind, places: TranscriptPlaces = .shared) -> Bool {
    let id: Session.ID?
    switch kind {
    case .session(let sessionID): id = sessionID
    case .fileAgent(let place): id = liveAgent(of: place)?.id
    default: id = nil
    }
    guard let id, let row = store.session(id), let call = row.toolCall.openCall else {
      return false
    }
    showInToolCalls(call.call, of: row, places: places)
    return true
  }

  /// Looks at a folder agent's tool call again at `at`, on `ToolCallSeen.clock()`; nil books none.
  /// A look that finds the call closed, or past the second, books no more.
  private func bookToolCallLook(_ id: Session.ID, at: Double?) {
    guard let at else { return }
    let delay = max(0, at - ToolCallSeen.clock())
    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
      MainActor.assumeIsolated {
        guard let self else { return }
        let again = self.store.lookAgainAtToolCall(id, now: ToolCallSeen.clock())
        self.bookToolCallLook(id, at: again)
      }
    }
  }
}
