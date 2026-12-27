import Foundation
import MacroHarness

/// The window's audit session (kind `audit`, at the macrospace root; fx-microprotocol
/// `docs/audit-log.md`, maha's step D): open whenever the harness serves the log, as a
/// light watch (no follow: the chain alone, for the badge) while the Audit trail is closed,
/// and with the trail's follow while it is open. Its events go to the model's
/// `AuditSession` (scopekit), which holds the chain, the entries, the seen mark and the
/// anchor; this handle only carries the frames.
///
/// Closing detaches: the session is the harness's, and another client may follow the log
/// too.
@MainActor
final class HarnessAudit: HarnessSessionHandle {
  /// The session's start (`began`) and end (`ended`, `failed`), for the model.
  struct Callbacks {
    var began: @MainActor () -> Void
    var event: @MainActor (String) -> Void
    var ended: @MainActor (String?) -> Void
  }

  private let callbacks: Callbacks

  init(harness: WindowHarness, callbacks: Callbacks) {
    self.callbacks = callbacks
    super.init(harness: harness, kind: HarnessKind.audit, location: HarnessKind.auditLocation, payload: nil)
  }

  override var instanceName: String { "audit log" }

  override func began(attached: Bool) { callbacks.began() }

  override func received(_ message: HarnessMessage) {
    guard case .event(_, let payload) = message else { return }
    callbacks.event(payload)
  }

  override func failed(_ text: String) {
    guard !isFinished else { return }
    callbacks.ended(text)
  }

  override func ended(code: Int32?) { callbacks.ended(nil) }
}
