import Foundation
import MacroHarness
import MacsSharedCore
import MicroProtocol
import MacsTerminal

/// A session of the window's harness on one file, for the human: a viewer's or an editor's.
/// Both start, belong and close alike (fx-macroharness's "Viewer sessions" and "Editor
/// sessions"): a row at the file's folder, the file in the detail column. macs lets go of
/// it when the file's last macs view closes (macs-28): it stops the session only when no
/// other client watches it, else detaches, so the phone's view stays (`closesUnlessWatched`).
///
/// It runs no agent of its own (103935): an agent beside the file is a folder session
/// attached to it (`Session.attachedFile`). `received` hands the view's frames
/// (`editor-*`, `viewer-*`) to the subclass and the harness's diagnostics to the view.
@MainActor
class HarnessFileSession: HarnessSessionHandle {
  /// The file, relative to its microspace's root. A move updates it (an editor's
  /// `editor-retargeted`, the summary's path).
  private(set) var path: String
  /// Told the session's summary each time the harness gives one.
  var onSummary: (@MainActor (HarnessSessionSummary?) -> Void)?
  /// Told once when the session is over, however it ended.
  var onEnded: (@MainActor () -> Void)?
  /// Told when the session is this handle's (`started` or `attached`), so input can be
  /// sent; a start the harness refuses never tells it. Subclasses call `super.began`.
  var onBegan: (@MainActor () -> Void)?
  /// Whether the session has begun.
  var hasBegun: Bool { session != nil }
  /// Told the harness's `diagnostic`s for the session: the view refused a frame. The view
  /// shows them quietly.
  var onDiagnostic: (@MainActor (String) -> Void)?
  /// Told the file's new path when it moves.
  var onMoved: (@MainActor (String) -> Void)?

  init(
    harness: WindowHarness, kind: String, location: String, path: String, payload: String,
    attachingTo session: HarnessSessionID?
  ) {
    self.path = path
    super.init(
      harness: harness, kind: kind, location: location, payload: payload,
      attachingTo: session)
  }

  override var closesUnlessWatched: Bool { true }

  override func began(attached: Bool) {
    let action = onBegan
    onBegan = nil
    action?()
  }

  /// Why a start the harness refused failed, when it never showed anything: the
  /// alert's message. Nil once the session has said anything of its own.
  var startFailure: String? { nil }

  override func summaryChanged(_ summary: HarnessSessionSummary?) {
    // `file-moved`: the summary's path follows the file.
    if let newPath = summary?.path.flatMap(WorkdirForm.normalise), newPath != path,
      newPath != WorkdirForm.root
    {
      moved(to: newPath)
    }
    onSummary?(summary)
  }

  /// The file moved: its path follows, and the window's row and title with it.
  func moved(to newPath: String) {
    guard newPath != path else { return }
    path = newPath
    onMoved?(newPath)
  }

  /// The view's frames are the subclass's; a diagnostic is shown quietly in the view.
  override func received(_ message: HarnessMessage) {
    switch message {
    case .event(_, let payload):
      let frame = SessionFrame(payload: payload)
      if frame.isViewFrame { receivedViewFrame(frame) }
    case .diagnostic(_, let text):
      AppModel.log.info(
        "file session \(self.path): \(text)")
      onDiagnostic?(text)
    default: break
    }
  }

  /// A frame of the view's: the subclass hands it to its document.
  func receivedViewFrame(_ frame: SessionFrame) {}

  override func ended(code: Int32?) {
    onEnded?()
    onEnded = nil
  }
}
