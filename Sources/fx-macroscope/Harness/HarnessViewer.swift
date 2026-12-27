import Foundation
import MacroHarness
import MicroProtocol

/// A viewer reached through the window's harness (kind `viewer`, fx-microprotocol
/// 1.74.0's `docs/viewer-protocol.md`): a read-only view of one file. The harness runs
/// the process that reads the file under the microspace's rules, and relays its frames
/// here; this hands them to the viewer's `ViewerDocument`, and carries the document's
/// own frames (a refresh, a linked file's request) up.
///
/// The harness keeps no copy of the content, so a watcher that joins a viewer already
/// running asks for it (`viewer-refresh`). One that started it is sent it unasked, and
/// asks only if nothing has come after `refreshDelay`.
///
/// Closing stops the session for every watcher: a viewer has no other end, and only a
/// front end may end one (the ✕ on its row).
@MainActor
final class HarnessViewer: HarnessFileSession {
  let document: ViewerDocument
  /// How long the starter waits for the first `viewer-state` before asking for it.
  var refreshDelay: Duration = .seconds(1)

  init(
    harness: WindowHarness, location: String, path: String,
    attachingTo session: HarnessSessionID? = nil, document: ViewerDocument = ViewerDocument()
  ) {
    self.document = document
    super.init(
      harness: harness, kind: HarnessKind.viewer, location: location, path: path,
      payload: Viewer.startPayload(path: path), attachingTo: session)
    document.send = { [weak self] input in
      self?.send(input.wireLine) { [weak self] message in
        // A refused link request is "unanswered" (an older harness), never a failed document.
        self?.document.refused(
          input, message: "fx-macroharness refused the viewer's request: \(message)")
      }
    }
  }

  override var instanceName: String { "viewer" }

  override var startFailure: String? { document.state == nil ? document.failure : nil }

  override func began(attached: Bool) {
    super.began(attached: attached)
    if attached {
      document.refresh()
      return
    }
    Task { @MainActor [weak self] in
      try? await Task.sleep(for: self?.refreshDelay ?? .zero)
      guard let self, !self.isClosed, !self.isFinished, self.document.state == nil else { return }
      self.document.refresh()
    }
  }

  override func receivedViewFrame(_ frame: SessionFrame) {
    if case .viewer(let event) = frame { document.take(event) }
  }

  override func failed(_ text: String) { document.fail(text) }

  override func ended(code: Int32?) {
    document.send = nil
    super.ended(code: code)
  }
}
