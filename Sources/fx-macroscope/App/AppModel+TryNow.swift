import Foundation
import MacroHarness
import MacsModel

/// Start on an agent held by a usage limit (macs-7, once Try Now; arch's
/// `docs/2026-11-26-limits-and-cold-resume-design.md`, Part 6, and the agent menus design):
/// such an agent is an entry of the harness's resume queue, `why: limited`, held until the
/// limit lifts. The row's menu (and the Agent menu) starts that entry now, with `resume-go`
/// naming it, as the Resumer's Try now does: after a top-up, or to see whether the
/// window has reset. The harness decides the rest (the cut turn comes back and meets the
/// cold gate).
extension AppModel {
  /// Start's tooltip on an agent held by a usage limit: what it will do.
  nonisolated static let startHeldNote =
    "Held by a usage limit: start it now, after a top-up or once the window resets"

  /// The agent's limited entry in the window's resume queue, when its Try now is on.
  func limitedEntry(for subject: AgentSubject) -> ResumeEntry? {
    guard let harness = windowHarness, let queue = resumeQueue,
      let (place, stamp) = conversationKey(of: subject)
    else { return nil }
    return queue.entries.first { entry in
      entry.why == .limited && queue.controls(for: entry).startNow
        && Conversation.same(entry.stamp, stamp)
        && microspaceID(atHarnessLocation: entry.microspace, in: harness) == place
    }
  }

  /// Start on a held agent: starts its limited entry now. False, doing nothing, when it has
  /// none.
  @discardableResult
  func startHeld(_ subject: AgentSubject) -> Bool {
    guard let entry = limitedEntry(for: subject) else { return false }
    resumeQueue?.start(entry)
    return true
  }

  /// Where the agent's conversation lives and its stamp; nil before it has one.
  private func conversationKey(of subject: AgentSubject) -> (MicroSpace.ID, String)? {
    switch subject {
    case .session(let id):
      guard let session = store.session(id), let stamp = session.conversationID else { return nil }
      return (session.microspaceID, stamp)
    }
  }
}
