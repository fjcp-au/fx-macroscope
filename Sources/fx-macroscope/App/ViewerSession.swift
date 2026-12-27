import EditorCore
import Foundation
import MacroHarness
import MacsSharedCore
import MicroProtocol
import Observation
import SwiftUI
import MacsEditor
import MacsModel

/// One open file session of the window: a viewer (a read-only view of one file of a
/// microspace, fx-agents-arch's `viewer-sessions-design.md`) or an editor (a text
/// editor on one, `editor-sessions-design.md`), a session of the window's harness. Not
/// a `Session`: it has no status of its own, only a row at its file's folder and the
/// file in the detail column. Viewers and editors share the rows, the selection and the
/// closing; what draws the file differs.
///
/// Since 103935 it runs no agent of its own: the agent attached to its file sits beside
/// the view (`AppModel.attachedAgent(beside:)`) while its "agent shown" switch is on, else
/// the view fills the pane alone.
@MainActor
@Observable
final class ViewerSession: Identifiable {
  enum Kind: Hashable, Sendable {
    case viewer
    case editor
  }

  nonisolated let id = UUID()
  let microspaceID: MicroSpace.ID
  /// The file, relative to its microspace's root, `/`-separated. A move changes it
  /// (`moved(to:)`), keeping everything else.
  private(set) var path: String
  /// The microspace's root on this Mac; nil for a remote microspace.
  let rootURL: URL?
  /// The file on this Mac, for Open with Default App; nil for a remote microspace.
  var fileURL: URL? { rootURL?.appendingPathComponent(path) }
  /// The file, by its microspace and path.
  var place: FilePlace { FilePlace(microspaceID: microspaceID, path: path) }
  /// The view column shows the attached agent's terminal, not the file (084222's "switch to
  /// the terminal"); kept on the file's first session, and cleared by a file's tab.
  var showsTerminal = false
  /// Opened only for a column (Open in Content Panel on a file not open, macs-28): no open
  /// row, so the file's plain row stays, and its last column's ✕ lets it go. A click on
  /// its row (selecting it) clears it, and the row then holds the session.
  var columnOnly = false
  /// The harness's last word about the session (the view refused a frame): shown quietly
  /// in the view, until `diagnosticShownUntil`.
  var diagnostic: String?
  var diagnosticShownUntil: Date?

  // MARK: A pending Start (113212, 103935)

  /// A Start on the file was pressed and no agent is attached yet: the file's strip shows
  /// "Starting…". Cleared by an attached agent going live, by the harness's
  /// refusal, or by the timeout.
  private(set) var startPending = false
  /// The hub's words for the last Start it refused (or the timeout's): in the file's strip;
  /// the next Start clears it.
  private(set) var startRefusal: String?
  @ObservationIgnored private var startTimeout: Task<Void, Never>?
  /// The timeout's words: the hub never answered, or it accepted the Start and the agent
  /// still isn't awake (only refusals are answered), so they don't blame the hub.
  nonisolated static let noAnswerNote = "The agent didn't start. Try again."

  /// A Start went to the hub: pending until it answers, or `timeout` passes.
  func beginStart(timeout: Duration) {
    startRefusal = nil
    startPending = true
    startTimeout?.cancel()
    startTimeout = Task { [weak self] in
      try? await Task.sleep(for: timeout)
      guard !Task.isCancelled, let self, self.startPending else { return }
      self.refuseStart(Self.noAnswerNote)
    }
  }

  /// The hub refused the Start (or never answered): its words go under Start.
  func refuseStart(_ words: String) {
    startTimeout?.cancel()
    startTimeout = nil
    startPending = false
    startRefusal = words
  }

  /// An agent attached to the file: the strip goes, and with it what a Start left behind.
  func startDone() {
    startTimeout?.cancel()
    startTimeout = nil
    if startPending { startPending = false }
    if startRefusal != nil { startRefusal = nil }
  }

  @ObservationIgnored private(set) var handle: HarnessFileSession
  /// The handle this one replaced while its session was gone (092143): its last reading
  /// shows until the new session's first one comes.
  @ObservationIgnored private var previousHandle: HarnessFileSession?
  /// When the panel lost its session and none is feeding it yet; nil while it is live.
  private(set) var notLiveSince: Date?
  /// Counts handle swaps, so what reads `document` is told when the document changes.
  private(set) var handleGeneration = 0
  /// The file's state as the harness's summary last gave it: all there is to go on
  /// before the session's own first frame. A viewer's is the viewer protocol's; an
  /// editor's the editor protocol's, read as a viewer state only for `missing`.
  var summaryState: String?
  /// An editor's summary says edits wait to be saved.
  var summaryUnsaved = false
  /// A place to show in an editor (a link's line, v1.96.0): its pane takes it once the
  /// text shows, selecting, centring and flashing it.
  var placeRequest: EditorPlaceRequest?
  /// An editor's text should take the keyboard once it shows (a new scratch note, macs-6):
  /// its pane does, and clears this.
  var wantsTextFocus = false

  /// An editor's selection (UTF-16; empty: the cursor), as its text view last had it
  /// while it held the keyboard in its window, moved by the text's changes since: what a
  /// message's editor context sends (`EditorFocus`, `currentSelection`). Nil until the
  /// text view has had one.
  private(set) var selection: NSRange?
  /// The text's revision when `selection` was taken (the document's `expectedRev`, which
  /// its own edits' confirmations leave alone).
  private(set) var selectionRev: Int?
  /// The view that told `selection`: only its moves follow a change to the text.
  @ObservationIgnored private weak var selectionSource: AnyObject?

  /// The text view `source` has the keyboard, with `range` selected.
  func noteSelection(_ range: NSRange, from source: AnyObject? = nil) {
    selectionSource = source
    selection = range
    selectionRev = editor?.expectedRev
  }

  /// A change to the text moved `source`'s selection to `range`, without the keyboard:
  /// the stored selection follows, if it came from that view.
  func noteSelectionMoved(_ range: NSRange, by source: AnyObject) {
    guard selection != nil, source === selectionSource else { return }
    selection = range
    selectionRev = editor?.expectedRev
  }

  /// `selection`, if the text hasn't changed under it since (no view followed the
  /// change: the editor wasn't showing); nil otherwise, or with none.
  var currentSelection: NSRange? {
    guard let selection, selectionRev == editor?.expectedRev else { return nil }
    return selection
  }

  /// Which of the file's tabs is in front, View (`.viewer`) or Edit (`.editor`), when the
  /// file is open in both: kept on the file's first session, whose row and agent the
  /// others join (`AppModel+FileTabs`). Nil: its own kind.
  var frontKind: Kind?

  /// An editor Edit flipped the side panel to (122511, `AppModel.flipPanelToEditor`): set
  /// only there, cleared when the editor gains any place (a column, an attached agent's
  /// column; `releasePanelEditorsWithAPlace`) or the panel flips back. Not a
  /// consequence of `frontKind`, which a selection or a tab click also sets.
  var shownInPanel = false

  /// Which tab is in front in Tabs while the file has no agent's pane to keep it (S9 part
  /// B): the window's side tab, or the file's own.
  let panelFront = PanelFront()

  /// Whether an editor's text wraps its lines (View › Wrap Lines): off at first (the
  /// editor scrolls sideways). Kept for this session only: it was kept by the file's own
  /// agent's conversation, which is gone (103935).
  @ObservationIgnored let lineWrap = LineWrapChoice(.editor)
  var wrapsLines: Bool {
    get { lineWrap.wraps(key: nil) }
    set { lineWrap.set(newValue, key: nil) }
  }

  /// Shows `place` in this editor, now or once its text arrives.
  func reveal(_ place: EditorPlace) { placeRequest = EditorPlaceRequest(place: place) }

  /// Gives this editor's text the keyboard, now or once its text arrives.
  func requestTextFocus() { wantsTextFocus = true }

  /// An editor's text views (one per window showing it), kept in step with one
  /// undo history (v1.98.0).
  @ObservationIgnored let editorPeers = EditorPeers()
  /// An editor's merge choices, shared by the windows showing the merge (v1.98.0).
  @ObservationIgnored let mergeChoices = EditorMergeChoices()

  init(microspaceID: MicroSpace.ID, path: String, rootURL: URL?, handle: HarnessFileSession) {
    self.microspaceID = microspaceID
    self.path = path
    self.rootURL = rootURL
    self.handle = handle
  }

  /// The panel's session is gone (092143): it keeps its last reading, shown as not live.
  func markNotLive(now: Date = .now) {
    if notLiveSince == nil { notLiveSince = now }
    let time = (notLiveSince ?? now).formatted(date: .omitted, time: .shortened)
    diagnostic = "Not live: last read at \(time)"
    diagnosticShownUntil = .distantFuture
  }

  /// A session feeds the panel again.
  func markLive() {
    guard notLiveSince != nil else { return }
    notLiveSince = nil
    diagnostic = nil
    diagnosticShownUntil = nil
  }

  /// Follows a new session for the same file, keeping the last reading on show.
  func replaceHandle(with new: HarnessFileSession) {
    markNotLive()
    frozenRevision = revision
    revisionBase = frozenRevision + 1
    // Keep the handle that holds the latest reading.
    if (handle as? HarnessViewer)?.document.file != nil || previousHandle == nil {
      previousHandle = handle
    }
    handle = new
    handleGeneration += 1
  }

  /// The file moved (an editor's `editor-retargeted`, the summary's `file-moved`): the
  /// row and the title follow; the buffer, the selection and the undo stay.
  func moved(to newPath: String) {
    guard newPath != path else { return }
    path = newPath
  }

  /// Shows the harness's word quietly in the view, for a while.
  func show(diagnostic text: String, for duration: TimeInterval = 8, now: Date = .now) {
    diagnostic = text
    diagnosticShownUntil = now.addingTimeInterval(duration)
  }

  var kind: Kind { handle is HarnessEditor ? .editor : .viewer }

  /// A viewer's document; an editor's is an empty one, never fed.
  var document: ViewerDocument {
    _ = handleGeneration
    return fallbackDocument ?? (handle as? HarnessViewer)?.document ?? Self.none
  }

  /// The replaced handle's document, while the new one has no reading yet.
  private var fallbackDocument: ViewerDocument? {
    guard let current = (handle as? HarnessViewer)?.document, current.file == nil else { return nil }
    return (previousHandle as? HarnessViewer)?.document
  }

  /// The reading's number as the views draw it: it only grows, across a swap of the
  /// handle too, where each document counts its readings from one again (093429).
  var revision: Int {
    _ = handleGeneration
    if fallbackDocument != nil { return frozenRevision }
    return revisionBase + ((handle as? HarnessViewer)?.document.reading ?? 0)
  }
  @ObservationIgnored private var revisionBase = 0
  @ObservationIgnored private var frozenRevision = 0
  /// An editor's document; nil for a viewer.
  var editor: EditorDocument? { (handle as? HarnessEditor)?.document }

  private static let none = ViewerDocument()

  /// The file's name: its row's title.
  var name: String { (path as NSString).lastPathComponent }

  /// The folder its row sits in, in `WorkdirTree`'s form; nil for the microspace's root.
  var folder: String? { WorkdirTree.key((path as NSString).deletingLastPathComponent) }

  /// What draws it: by the content's media type once it has come, by the name before.
  var format: ViewerFormat { document.file?.format ?? ViewerFormat(fileName: name) }

  /// The file is gone (deleted, or never there): its row greys out.
  var isMissing: Bool {
    if let editor { return (editor.state?.rawValue ?? summaryState) == EditorState.missing.rawValue }
    return (document.state ?? summaryState.map { ViewerState(wire: $0) }) == .missing
  }

  /// An editor's quiet mark on its row, if one applies: what waits for the human.
  var editorMark: EditorRowMark? {
    guard let editor else { return nil }
    let state = editor.state ?? summaryState.map { EditorState(wire: $0) }
    return EditorRowMark(
      state: state, unsaved: editor.state == nil ? summaryUnsaved : editor.isUnsaved)
  }
}

/// The mark an editor's row carries (fx-agents-arch's `editor-sessions-design.md`,
/// "What it is"): a merge waiting, a failed save, edits waiting to be saved; `missing`
/// greys the row instead.
enum EditorRowMark: Equatable {
  case merging
  case saveFailed
  case unsaved

  init?(state: EditorState?, unsaved: Bool) {
    switch state {
    case .merging: self = .merging
    case .saveFailed: self = .saveFailed
    default:
      guard unsaved else { return nil }
      self = .unsaved
    }
  }

  /// The SF Symbol drawn after the name.
  var symbol: String {
    switch self {
    case .merging: "arrow.triangle.merge"
    case .saveFailed: "exclamationmark.triangle.fill"
    case .unsaved: "circle.fill"
    }
  }

  /// Its colour: a merge orange, a failed save red (the unsaved dot is grey).
  var tint: Color {
    switch self {
    case .merging: .orange
    case .saveFailed: .red
    case .unsaved: .secondary
    }
  }

  /// An editor row's icon, where a viewer's has its format's.
  static let editorSymbol = "square.and.pencil"

  /// The row's tooltip line.
  var help: String {
    switch self {
    case .merging: "Changed on disk while your edits waited: a merge waits for you"
    case .saveFailed: "The last save failed; your edits are kept"
    case .unsaved: "Edits waiting to be saved"
    }
  }
}

/// One ask to show a place: each is new, so asking for the same line twice shows it twice.
struct EditorPlaceRequest: Equatable {
  let place: EditorPlace
  let id = UUID()
}
