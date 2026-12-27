import MacsModel
import MacsSharedCore
import MicroProtocol
import SwiftUI

/// The Pacer row under the root, after Macromail (macs-5; arch's
/// `docs/2026-11-29-pacer-entity-design.md`, "The Pacer row"): scopekit's `rowText`
/// (`Pacer · On course`), greyed while there is nothing live (no event, an older harness), orange
/// only for Stopped. Its context menu is the Pace menu (`PaceMenuItems`).
/// The pane it opens is `PacerPaneView`, in its own file.
struct PacerSidebarRow: View {
  let pane: PacerPane

  static let symbol = "gauge.with.dots.needle.33percent"

  var body: some View {
    HStack(spacing: RowSlot.spacing) {
      Text(pane.rowText)
        .fontWeight(.medium)
        .lineLimit(1)
        .truncationMode(.tail)
        .foregroundStyle(Self.style(pane))
        .layoutPriority(1)
        .help(pane.emptyText ?? pane.headline ?? pane.rowText)
      Spacer(minLength: 4)
      BlankRowSlots(.background, through: .state)
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(pane.rowText)
  }

  /// Orange for Stopped (it wins over Off), the tertiary grey when greyed, else the row's own.
  static func style(_ pane: PacerPane) -> AnyShapeStyle {
    if pane.isStopped { return AnyShapeStyle(Color.orange) }
    return pane.isGreyed ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.primary)
  }
}

/// The Pace menu's items (moved here from the bar's old Pace line): a checkmark on the policy
/// chosen and on the override standing; a choice is sent as `pacing-set`.
enum PaceMenuItems {
  @ViewBuilder
  static func items(_ menu: PaceMenu, change: @escaping @MainActor (PacingChange) -> Void) -> some View {
    ForEach(Array(menu.policies.enumerated()), id: \.offset) { _, item in
      // A button with a checkmark, not a Toggle: a Binding's closures are @Sendable, and
      // `change` is main-actor (macs/reviewer-2's F1).
      Button { change(item.change) } label: {
        if item.isCurrent { Label(item.title, systemImage: "checkmark") } else { Text(item.title) }
      }
    }
    Divider()
    Menu(PaceMenu.overrideTitle) { overrides(menu, change: change) }
    if let back = menu.back {
      Button(back.title) { change(back.change) }
    }
  }

  /// The Override submenu's groups, each a menu of its lengths.
  @ViewBuilder
  static func overrides(_ menu: PaceMenu, change: @escaping @MainActor (PacingChange) -> Void) -> some View {
    ForEach(Array(menu.overrides.enumerated()), id: \.offset) { _, group in
      Menu {
        ForEach(Array(group.items.enumerated()), id: \.offset) { _, item in
          Button(item.title) { change(item.change) }
        }
      } label: {
        if group.isCurrent { Label(group.title, systemImage: "checkmark") } else { Text(group.title) }
      }
    }
  }
}
