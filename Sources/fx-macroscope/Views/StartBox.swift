import SwiftUI

/// The box an inactive agent's conversation column shows (113212): its name, when it was
/// last active, what it will start with, and Start, with the reason under Start when it
/// is greyed. A folder agent's (`InactiveConversationView`, Return starts it) and a file
/// agent's (`FileSessionPaneView`, no Return: it belongs to the editor beside it) are one
/// view.
struct StartBox<Lines: View, Actions: View>: View {
  let title: String
  let systemImage: String
  /// Start's action; nil: the box has no Start.
  var start: (() -> Void)?
  var startEnabled = true
  /// Under Start: why it is greyed, or the hub's words for the last Start.
  var note: String?
  /// Return presses Start.
  var returnStarts = false
  @ViewBuilder let lines: () -> Lines
  /// Buttons after Start (a folder agent's repairs).
  @ViewBuilder let actions: () -> Actions

  var body: some View {
    ContentUnavailableView {
      Label(title, systemImage: systemImage)
    } description: {
      lines()
    } actions: {
      if let start {
        if let note, !note.isEmpty {
          VStack(spacing: 6) {
            startButton(start)
            Text(note).font(.callout).foregroundStyle(.secondary)
          }
        } else {
          startButton(start)
        }
      }
      actions()
    }
  }

  private func startButton(_ start: @escaping () -> Void) -> some View {
    Button("Start", action: start)
      .keyboardShortcut(returnStarts ? KeyboardShortcut.defaultAction : nil)
      .disabled(!startEnabled)
  }
}

extension StartBox where Actions == EmptyView {
  init(
    title: String, systemImage: String, start: (() -> Void)?, startEnabled: Bool = true,
    note: String? = nil, returnStarts: Bool = false, @ViewBuilder lines: @escaping () -> Lines
  ) {
    self.init(
      title: title, systemImage: systemImage, start: start, startEnabled: startEnabled,
      note: note, returnStarts: returnStarts, lines: lines, actions: { EmptyView() })
  }
}

/// The Start box's words, shared by the folder agent's box and the file agent's.
enum StartBoxWords {
  /// "Last active …. Start it to resume.", or "Start it to resume." with no date.
  static func lastActive(_ date: Date?) -> String {
    guard let date else { return "Start it to resume." }
    return "Last active \(date.formatted(date: .abbreviated, time: .shortened)). Start it to resume."
  }
}
