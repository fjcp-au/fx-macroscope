import AppKit
import MicroProtocol
import Observation

/// The text views showing one editor's document (v1.98.0; fx-agents-arch's
/// `editor-sessions-design.md`, "Open in New Window"): the main pane's and a session
/// window's. The document tells one view of the process's changes (`onChanges`,
/// `onReplaced`); this tells every view. The Mac's client keeps one watch and one role,
/// so the views are one writer (or one reader) between them: typing in one, once the
/// document takes it, lands in the others in place, as a change from elsewhere does.
/// They share one undo history, so ⌘Z in either window undoes the last edit made in
/// either. Kept on the `ViewerSession`; a coordinator made without one gets its own.
@MainActor
package final class EditorPeers {
  package init() {}

  private struct Member {
    weak var coordinator: EditorTextComponent.Coordinator?
  }

  private var members: [Member] = []
  private weak var document: EditorDocument?

  /// The history every view uses: the first view's own (STTextView's, which groups
  /// typing), handed to the others through the delegate's `undoManager(for:)`.
  package private(set) var undo: UndoManager?

  /// The views showing the document now.
  package var coordinators: [EditorTextComponent.Coordinator] {
    members.compactMap(\.coordinator)
  }

  /// A view shows the document from now on: it hears the process's changes, and the
  /// history is shared with it.
  package func join(_ coordinator: EditorTextComponent.Coordinator) {
    members.removeAll { $0.coordinator == nil || $0.coordinator === coordinator }
    members.append(Member(coordinator: coordinator))
    let document = coordinator.document
    if self.document !== document {
      self.document = document
      document.onChanges = { [weak self] changes in
        for member in self?.coordinators ?? [] { member.apply(changes) }
      }
      document.onReplaced = { [weak self] text in
        for member in self?.coordinators ?? [] { member.replace(with: text) }
      }
      document.onConversationChanges = { [weak self, weak document] changes in
        self?.conversationChanged(changes, writer: document?.isWriter ?? false)
      }
      document.onConversationSelection = { [weak self] span in
        let members = self?.coordinators ?? []
        (members.first { $0.isFocused } ?? members.first)?.selectFromConversation(span)
      }
    }
    if undo == nil { undo = coordinator.textView?.undoManager }
  }

  /// A view goes (its window closed, its pane dismantled). Its edits' undo steps act on
  /// it, so with others left the history starts afresh; with none left, the document
  /// tells no one.
  package func leave(_ coordinator: EditorTextComponent.Coordinator) {
    members.removeAll { $0.coordinator == nil || $0.coordinator === coordinator }
    if members.isEmpty {
      if let document, document.onChanges != nil {
        document.onChanges = nil
        document.onReplaced = nil
        document.onConversationChanges = nil
        document.onConversationSelection = nil
      }
      document = nil
      undo = nil
    } else {
      undo?.removeAllActions()
    }
  }

  /// The file's agent's changes (v1.104.0). To a writer, one undo group in the shared
  /// history, "Conversation Edit": made in the first view, echoed in the others, as
  /// typing is. To a reader, as any change from elsewhere.
  package func conversationChanged(_ changes: [EditorChange], writer: Bool) {
    let members = coordinators
    guard writer, let first = members.first else {
      for member in members { member.apply(changes) }
      return
    }
    first.applyConversation(changes)
    for member in members.dropFirst() { member.apply(changes, echo: true) }
  }

  /// One view's typing (or undo, a paste, a replacement), taken by the document: the
  /// other views make the same change in place. During an undo or a redo, a view
  /// focused in the key window (where ⌘Z was pressed) selects the changed text.
  package func typed(_ changes: [EditorChange], by source: EditorTextComponent.Coordinator) {
    let undoing = undo?.isUndoing == true || undo?.isRedoing == true
    for member in coordinators where member !== source {
      member.apply(changes, echo: true, select: undoing && member.isFocused)
    }
  }
}
