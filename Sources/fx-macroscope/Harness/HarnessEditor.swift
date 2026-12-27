import Foundation
import MacroHarness
import MacsSharedCore
import MicroProtocol

/// An editor reached through the window's harness (kind `editor`, fx-microprotocol
/// 1.84.0's `docs/editor-protocol.md`): a text editor on one file. The harness runs the
/// process that holds the text, and relays its frames here, with its own `editor-role`;
/// this hands them to the editor's `EditorDocument`, and carries the document's frames
/// (the writer's edits, saves, a resolve, a refresh, a Take Over) up.
///
/// The harness keeps no copy of the text: a watcher that joins an editor already
/// running (`attached`) asks for it (`editor-refresh`). One that started it is sent it
/// unasked, and asks only if nothing has come after `refreshDelay`.
///
/// Closing stops the session for every watcher, as a viewer's: the harness saves
/// first. Only the ✕ on its row closes one.
@MainActor
final class HarnessEditor: HarnessFileSession {
  let document: EditorDocument
  /// How long the starter waits for the first `editor-state` before asking for it.
  var refreshDelay: Duration = .seconds(1)

  init(
    harness: WindowHarness, location: String, path: String,
    attachingTo session: HarnessSessionID? = nil, document: EditorDocument = EditorDocument()
  ) {
    self.document = document
    super.init(
      harness: harness, kind: HarnessKind.editor, location: location, path: path,
      payload: Editor.startPayload(path: path), attachingTo: session)
    document.send = { [weak self] input in
      self?.send(input.wireLine) { [weak self] message in
        self?.document.fail("fx-macroharness refused the editor's request: \(message)")
      }
    }
    // The file moved, and the editor with it (`editor-retargeted`): the buffer, the
    // selection and the undo stay; only the path changes.
    document.onRetargeted = { [weak self] path in
      guard let path = WorkdirForm.normalise(path) else { return }
      self?.moved(to: path)
    }
  }

  override var instanceName: String { "editor" }

  override var startFailure: String? { document.state == nil ? document.failure : nil }

  override func began(attached: Bool) {
    super.began(attached: attached)
    // An `attached` (a later watcher, or a start for a file open already) brings no
    // text: ask for it.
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
    if case .editor(let event) = frame {
      document.take(event)
    }
  }

  override func failed(_ text: String) { document.fail(text) }

  override func ended(code: Int32?) {
    document.send = nil
    super.ended(code: code)
  }
}
