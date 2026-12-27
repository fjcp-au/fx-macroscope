import EditorCore
import MacroHarness
import MacsSharedSwiftUI
import MacsSharedCore
import SwiftUI
import MacsModel

/// An open viewer's row: its file's name (greyed while the file is missing), then the
/// editor's mark in the time slot (`RowSlot`, backlog 20261126223429). A file runs no agent
/// of its own (103935): its attached agent's state is on the agent's row under it. No ✕: a
/// file has no open or closed state any more (084222); its tab closes it.
struct ViewerRow: View {
  let viewer: ViewerSession
  /// The file's editor, when it has one (the viewer, for a file open as both).
  var editor: ViewerSession?
  /// Shown in place of the file's name: a scratch note's title (macs-6).
  var title: String?
  /// Draws this slot alone: a cell of the list view's slot columns (macs-3); nil draws
  /// the whole row.
  var only: RowSlot?

  var body: some View {
    if let only {
      slot(only)
    } else {
      HStack(spacing: RowSlot.spacing) {
        Text(title ?? viewer.name).foregroundStyle(viewer.isMissing ? .tertiary : .primary)
          .lineLimit(1)
          .truncationMode(.middle)
          // A scratch note's tooltip is its file's name, under its title (review N1).
          .help((title == nil ? viewer.path : viewer.name) + (viewer.isMissing ? "\nFile removed" : ""))
        Spacer(minLength: 4)
        slot(.time)
      }
    }
  }

  /// One slot's mark, at its width: the editor's mark in the time slot; the others blank.
  @ViewBuilder private func slot(_ slot: RowSlot) -> some View {
    switch slot {
    case .time:
      Group {
        if let mark = (editor ?? viewer).editorMark {
          Image(systemName: mark.symbol)
            .font(.system(size: mark == .unsaved ? 6 : 10))
            .foregroundStyle(
              mark == .unsaved ? AnyShapeStyle(.secondary) : AnyShapeStyle(mark.tint))
            .help(mark.help)
            .accessibilityLabel(mark.help)
        }
      }
      .rowSlot(.time)
    default:
      BlankRowSlots(slot, through: slot)
    }
  }
}

/// The small star after a starred agent's title (`/star`, backlog `20261124063355`). No
/// menu item stars one; the agent's `/star` does.
struct StarMark: View {
  var body: some View {
    Image(systemName: SessionRowPresentation.starSymbol)
      .font(.system(size: 8))
      .foregroundStyle(.yellow)
      .help(SessionRowPresentation.starHelp)
      .accessibilityLabel("Starred")
  }
}

/// The small cup after the title of an agent set to stay awake (`/stay-awake-on`, item
/// 013528), after its star. No menu item sets it here but the agent menu's Keep Awake.
struct StaysAwakeMark: View {
  var body: some View {
    Image(systemName: SessionRowPresentation.staysAwakeSymbol)
      .font(.system(size: 8))
      .foregroundStyle(.secondary)
      .help(SessionRowPresentation.staysAwakeHelp)
      .accessibilityLabel(SessionRowPresentation.staysAwakeHelp)
  }
}

/// The red `emergency` badge after the title of an agent on the emergency provider
/// (em-macs-1, fx-agents-arch `docs/2026-11-28-accounts-and-limits-design.md`); the provider
/// is in the help.
struct EmergencyBadge: View {
  let provider: String

  var body: some View {
    Text(EmergencyStatus.badge)
      .font(.caption2.weight(.semibold))
      .foregroundStyle(.white)
      .padding(.horizontal, 4)
      .background(Capsule().fill(Color.red))
      .lineLimit(1)
      .fixedSize()
      .help(EmergencyStatus.badgeHelp(provider: provider))
      .accessibilityLabel(EmergencyStatus.spoken)
  }
}
