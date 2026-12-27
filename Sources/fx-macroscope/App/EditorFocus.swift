import Foundation
import MicroProtocol
import Observation

/// The editor (or viewer) the human last focused in one microspace (fx-agents-arch's
/// `editor-context-design.md`): what an agent session of that microspace sends with a
/// message as its `editor_context`, behind the composer's chip. One per microspace of
/// the window, shared by its sessions' panes (`ProtocolPane.editorFocus`); kept in
/// memory only, so after a launch there's none until he focuses one.
///
/// - **Focused:** an editor or viewer comes in front, in a window's detail column
///   (`AppModel.noteFrontFile`)
/// - **The selection** is the editor's own, as its text view last had it
///   (`ViewerSession.selection`); the context is made from it when the message goes
/// - **Each focus is new** (`generation`): a chip the human dismissed comes back with it
@MainActor
@Observable
final class EditorFocus {
  /// The focused file session; nil before any, or once it closes.
  private(set) var file: ViewerSession?
  /// Counts the focuses, so a dismissed chip knows when to come back.
  private(set) var generation = 0
  /// The microspace's open file sessions, for `also_open`.
  @ObservationIgnored var openFiles: @MainActor () -> [ViewerSession] = { [] }

  init(openFiles: @escaping @MainActor () -> [ViewerSession] = { [] }) {
    self.openFiles = openFiles
  }

  /// The human brought `file` in front.
  func focus(_ file: ViewerSession) {
    self.file = file
    generation += 1
  }

  /// The file session `id` closed: it's no longer anything to send.
  func forget(_ id: ViewerSession.ID) {
    if file?.id == id { file = nil }
  }

  /// What the focused file shows now, as a message's `editor_context`; nil with none.
  /// An editor without its text yet, a selection outside it, or one the text has changed
  /// under unseen (`ViewerSession.currentSelection`) gives the file alone.
  var context: EditorContext? {
    guard let file else { return nil }
    var alsoOpen: [String] = []
    for other in openFiles()
    where other.kind == .editor && other.id != file.id && other.path != file.path
      && !alsoOpen.contains(other.path)
    {
      alsoOpen.append(other.path)
    }
    guard file.kind == .editor else { return .viewer(path: file.path, alsoOpen: alsoOpen) }
    guard let editor = file.editor, editor.hasText else {
      return EditorContext(path: file.path, alsoOpen: alsoOpen)
    }
    let fileAlone = EditorContext(path: file.path, alsoOpen: alsoOpen, rev: editor.rev)
    guard let selection = file.selection == nil ? NSRange() : file.currentSelection else {
      return fileAlone
    }
    return maker.context(of: file, selection: selection, alsoOpen: alsoOpen) ?? fileAlone
  }

  @ObservationIgnored private let maker = EditorContextMaker()
}

/// Makes an editor's `editor_context` from its text and its stored selection, with its
/// `rev`. The composer asks at every keystroke, so a long file's lines are counted again
/// only when the selection, the text or the also-open list has moved on (`Key`).
@MainActor
final class EditorContextMaker {
  /// What a context is made from: the same key, the same context.
  private struct Key: Equatable {
    let file: ViewerSession.ID
    let selection: NSRange
    let rev: Int
    let alsoOpen: [String]
  }

  /// The last context made, and what it was made from.
  private var made: (key: Key, context: EditorContext?)?

  /// The context of the editor `file` at `selection`; nil for a viewer, an editor without
  /// its text yet, or a selection outside the text.
  func context(
    of file: ViewerSession, selection: NSRange, alsoOpen: [String] = []
  ) -> EditorContext? {
    guard file.kind == .editor, let editor = file.editor, editor.hasText else { return nil }
    let key = Key(file: file.id, selection: selection, rev: editor.rev, alsoOpen: alsoOpen)
    if let made, made.key == key { return made.context }
    let context = EditorContext.editor(
      path: file.path, text: editor.storage, selected: selection, alsoOpen: alsoOpen,
      rev: editor.rev)
    made = (key, context)
    return context
  }
}
