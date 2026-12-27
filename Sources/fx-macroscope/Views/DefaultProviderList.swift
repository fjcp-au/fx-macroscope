import MacsModel
import SwiftUI

/// The Providers pane's default provider as a radio list (macs-50; fx-agents-arch's
/// `docs/2026-11-30-macroscope-providers-screen-design.md`, "The default provider"): one row
/// per choice (`ProviderChoices.rows`), MICA's providers, a thin divider, then the
/// shorthands. A click on an unchosen row sets it; the chosen row runs nothing. While a set
/// runs, that row's mark is a spinner and every row is disabled; the pane reads the choices
/// again when it ends. A caption under it says what the default is for.
///
/// One list per level (150511): the global one ticks the user's default, the macrospace's
/// opens with "Global default (NAME)" and ticks the macrospace's own.
struct DefaultProviderList: View {
  let choices: ProviderChoices
  /// Which default the list sets.
  var level: ProviderChoices.Level = .global
  /// The harness can set the default.
  let canSet: Bool
  /// A set runs that this list didn't start (the Provider menu's owner is shared).
  let isSettingElsewhere: Bool
  /// Sets or clears the default, then re-reads the choices.
  let set: @MainActor (ProviderChoices.Action) async -> Void
  /// The row a set from this list runs to.
  @State private var settingTo: String?

  static let caption = "New agents start on it. Running agents keep theirs."

  /// The row's title: a provider's, or the macrospace list's own first row.
  func title(_ row: ProviderChoices.Row) -> String {
    guard row.isFollowGlobal else { return ProviderDisplayName.titled(row.name) }
    return "Global default (\(choices.globalName.map(ProviderDisplayName.titled) ?? "none"))"
  }
  /// The rows at the gauge's width, so a click needs no long reach.
  static var rowWidth: CGFloat { ProvidersPaneView.usageWidth }

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      if choices.rows(level).isEmpty {
        Text(ProviderMenuOwner.noneTitle).foregroundStyle(.secondary)
      } else {
        ForEach(choices.rows(level), id: \.name) { row in
          if row.followsDivider { Divider().frame(maxWidth: Self.rowWidth).padding(.vertical, 2) }
          rowView(row)
        }
        Text(canSet ? Self.caption : ProviderMenuOwner.needsNewerHarness)
          .font(.caption)
          .foregroundStyle(.secondary)
          .padding(.top, 2)
      }
    }
  }

  private func rowView(_ row: ProviderChoices.Row) -> some View {
    Button {
      guard let action = choices.action(row, level) else { return }
      Task {
        settingTo = row.name
        await set(action)
        settingTo = nil
      }
    } label: {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        mark(row)
        Text(title(row)).fontWeight(.medium)
        Spacer(minLength: 0)
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .frame(maxWidth: Self.rowWidth, alignment: .leading)
    .disabled(!canSet || settingTo != nil || isSettingElsewhere)
    .textSelection(.disabled)
    .help(help(row))
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(title(row))
    .accessibilityAddTraits(row.isChosen ? [.isButton, .isSelected] : .isButton)
    .accessibilityIdentifier("default-provider:" + (row.isFollowGlobal ? "global" : row.name))
  }

  /// The radio rows' marks, as the Locator pane's Source (`LocationSourceRowView`): filled in
  /// the tint when chosen, a spinner while its set runs.
  @ViewBuilder
  private func mark(_ row: ProviderChoices.Row) -> some View {
    if settingTo == row.name {
      ProgressView().controlSize(.mini).frame(width: 16, height: 16)
    } else {
      Image(
        systemName: row.isChosen ? LocationSourceRowView.chosenSymbol : LocationSourceRowView.otherSymbol)
        .foregroundStyle(row.isChosen ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
        .frame(width: 16, height: 16)
    }
  }

  private func help(_ row: ProviderChoices.Row) -> String {
    if !canSet { return ProviderMenuOwner.needsNewerHarness }
    if row.isFollowGlobal {
      return row.isChosen ? "This macrospace follows the global default" : "Clear this macrospace's own default"
    }
    let title = ProviderDisplayName.titled(row.name)
    let scope = level == .global ? "the global default provider" : "this macrospace's default provider"
    return row.isChosen ? "New agents start on \(title)" : "Make \(title) \(scope)"
  }
}
