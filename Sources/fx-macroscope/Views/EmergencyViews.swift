import MicroProtocol
import SwiftUI
import MacsModel

/// Under the gauge in the Pacer's pane (since fl-macs-4; em-macs-1, fx-agents-arch
/// `docs/2026-11-28-accounts-and-limits-design.md`): one line per Claude account but the
/// active one (054843), orange while one of its windows is limited; then the emergency
/// provider's line, red with its count (`3 on fireworks`) while agents are switched, whose
/// menu holds Emergency Provider for All and Emergency Off for All, and under it "Claude has
/// quota again" while agents are switched and the active account is free. Nothing until the
/// harness's `claude-accounts` line names an account or a provider, so an older harness
/// shows nothing new. Redrawn each minute, so a reset window says so.
struct EmergencyFooterView: View {
  let accounts: MicroProtocol.ClaudeAccounts?
  let status: EmergencyStatus
  /// The macro harness is connected, so a switch can be sent.
  let canSend: Bool
  let send: (Bool) -> Void
  /// The other accounts' lines show: false where the pane's Accounts section lists them.
  var listsAccounts = true

  var body: some View {
    if (listsAccounts && accounts?.accounts.contains(where: { !$0.active }) == true) || status.shows {
      TimelineView(.everyMinute) { context in
        VStack(alignment: .leading, spacing: 2) {
          ForEach(listsAccounts ? EmergencyStatus.accountLines(accounts, now: context.date) : [], id: \.name) { line in
            Text(line.text)
              .lineLimit(2)
              .foregroundStyle(line.limited ? AnyShapeStyle(Color.orange) : AnyShapeStyle(.secondary))
              .accessibilityIdentifier("account-line:" + line.name)
          }
          if status.shows, let line = status.line {
            EmergencyLineView(line: line, status: status, canSend: canSend, send: send)
          }
          // Agents are switched and Claude is free again: said, never acted on by itself.
          if status.offersOff, EmergencyStatus.claudeHasQuota(accounts, now: context.date) {
            Text(EmergencyStatus.quotaAgain)
              .foregroundStyle(.green)
              .accessibilityIdentifier("emergency-quota-again")
          }
        }
        .font(.caption2)
      }
    }
  }
}

/// The emergency provider's line and its menu, as on the phone's gauge.
struct EmergencyLineView: View {
  let line: String
  let status: EmergencyStatus
  let canSend: Bool
  let send: (Bool) -> Void

  var body: some View {
    Menu {
      EmergencyForAllItems(status: status, canSend: canSend, send: send)
    } label: {
      Text(line)
        .lineLimit(1)
        .fontWeight(status.count != nil ? .semibold : .regular)
        .foregroundStyle(status.count != nil ? AnyShapeStyle(Color.red) : AnyShapeStyle(.secondary))
    }
    .menuStyle(.button)
    .buttonStyle(.plain)
    .menuIndicator(.hidden)
    .fixedSize()
    .help(canSend ? "The emergency provider" : EmergencyStatus.notSent)
    .accessibilityLabel("Emergency provider")
    .accessibilityValue(line)
    .accessibilityIdentifier("emergency-line")
  }
}

/// Emergency Provider for All, while a provider is named, and Emergency Off for All, while
/// agents are switched; greyed out while the macro harness isn't connected (grey out,
/// don't hide). The gauge's menu and the resume strip share them.
struct EmergencyForAllItems: View {
  let status: EmergencyStatus
  let canSend: Bool
  let send: (Bool) -> Void

  var body: some View {
    if status.offersOn {
      Button(EmergencyStatus.onForAllTitle, systemImage: "exclamationmark.triangle") { send(true) }
        .disabled(!canSend)
    }
    if status.offersOff {
      Button(EmergencyStatus.offForAllTitle, systemImage: "arrow.uturn.backward.circle") {
        send(false)
      }
      .disabled(!canSend)
    }
  }
}
