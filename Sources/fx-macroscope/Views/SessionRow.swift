import EditorCore
import MacroHarness
import MacsSharedSwiftUI
import MacsSharedCore
import MicroProtocol
import SwiftUI
import MacsModel
import MacsTerminal

struct SessionRow: View {
  let presentation: SessionRowPresentation
  let lastActivity: Date
  /// The cog's last kick (`SessionRowPresentation.cogKick`): each new value spins a
  /// working cog once; nil for a session that isn't live or hasn't spoken.
  var cogKick: Double?
  let now: Date
  /// Mail waits for this conversation and couldn't be posted (it ended, or is active in
  /// another app).
  var hasMail = false
  /// The conversation is its microspace's mail recipient: nominated (Make Mail
  /// Recipient, so it stays until the human nominates another or stops it) or followed.
  /// MacsSharedCore's, so the phone draws the same mark.
  var recipientMark: MailRecipientMark?
  /// Its shells' background commands (macs-10, S7): the gear and count in their slot.
  var backgroundCommands = 0
  /// Draws this slot alone: a cell of the list view's slot columns (macs-3); nil draws
  /// the whole row.
  var only: RowSlot?
  /// What the icon sits on: the sidebar, or the list's row stripe (review F3).
  var iconBackground: NSColor = RowIconHost.sidebar
  /// The Sidebar icon size: the state icon's frame grows with the row's font.
  @Environment(\.sidebarRowSize) private var rowSize

  /// Mail that couldn't be posted (the human, 6 Nov: no longer the raised hand, which only
  /// ever means "needs approval").
  static let undeliveredMailSymbol = "envelope.badge.fill"

  /// Another agent started this session: the help says who ("started by arch/arch, review").
  static let startedBySymbol = "person.badge.plus"

  /// One line (the human, 6 Nov): the kind's icon in the icon column (v1.30.6, the human:
  /// `sparkles` for an agent, `terminal` for a shell; drawn by `indented`), the title and
  /// its star, then the fixed slots (`RowSlot`, backlog 20261126223429), each blank when
  /// empty, so every mark keeps its column down the list: progress, started by, background
  /// commands, mail, the time and, at the far right, the state icon.
  var body: some View {
    if let only {
      slot(only)
    } else {
      HStack(spacing: RowSlot.spacing) {
        Text(presentation.title).fontWeight(.medium)
          .lineLimit(1)
          .truncationMode(.tail)
          // The directory is no longer on the right (the human, 14 Nov): the tree puts the row
          // under its directory; it stays here for a collapsed or scrolled tree.
          .help(presentation.titleHelp)
          .layoutPriority(1)
        if presentation.staysAwake { StaysAwakeMark() }
        if let provider = presentation.emergencyProvider { EmergencyBadge(provider: provider) }
        // The star last among the marks, as the list draws it (item 104831).
        if presentation.isStarred { StarMark() }
        Spacer(minLength: 4)
        // From the progress slot on: the slots are anchored at the right, so a row draws
        // only from its first slot (an agent's row closes nothing, so no ✕ slot).
        slot(.progress)
        slot(.startedBy)
        slot(.background)
        slot(.mail)
        slot(.time)
        slot(.state)
      }
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(
        presentation.accessibilityLabel(
          recipient: recipientMark?.accessibilityLabel, hasMail: hasMail))
    }
  }

  /// One slot's mark, at its width: the row draws them in order, a list view's column
  /// one alone.
  @ViewBuilder private func slot(_ slot: RowSlot) -> some View {
    switch slot {
    case .close:
      // An agent's row closes nothing.
      Color.clear.frame(width: 0, height: 0).rowSlot(.close)
    case .progress:
      // The agent's own progress (`set-progress`): the still bar alone (M1, the human
      // 23 Nov: no count, no label; the title bar keeps them), the words in the help;
      // a label-only progress draws nothing.
      Group {
        if let progress = presentation.progress, progress.fraction != nil {
          AgentProgressBar(
            fraction: progress.fraction, text: progress.spokenWithStaleness(now: now),
            stale: progress.isStale(now: now), width: RowSlot.progress.width
          )
          .help(progress.help(now: now))
        }
      }
      .font(.caption)
      .foregroundStyle(.secondary)
      .rowSlot(.progress)
    case .startedBy:
      Group {
        if let startedBy = presentation.startedBy {
          Image(systemName: Self.startedBySymbol)
            .help(startedBy)
        }
      }
      .font(.caption)
      .foregroundStyle(.secondary)
      .rowSlot(.startedBy)
    case .background:
      Group {
        if backgroundCommands > 0 { BackgroundCommandsBadge(count: backgroundCommands) }
      }
      .font(.caption)
      .foregroundStyle(.secondary)
      .rowSlot(.background)
    case .mail:
      // One mail slot (the two envelopes merged): mail it hasn't been told about wins,
      // as the one that needs the human; else the recipient's envelope.
      Group {
        if hasMail {
          Image(systemName: Self.undeliveredMailSymbol)
            .foregroundStyle(.orange)
            .help(
              "Has mail it hasn't been told about"
                + (recipientMark.map { "\n" + $0.help } ?? ""))
        } else if let recipientMark {
          Image(systemName: recipientMark.symbol)
            .help(recipientMark.help)
        }
      }
      .font(.caption)
      .foregroundStyle(.secondary)
      .rowSlot(.mail)
    case .time:
      // The idle time; while a limit with a reset time holds it, how soon it lifts, in
      // the hourglass's tone (macs-7's caption, in this slot since 20261126223429). The
      // list's Last Active column (`only`) words it to fit its width, trailing; the
      // sidebar's fixed slot keeps the compact form (the navigation columns design).
      let inList = only == .time
      let time = Group {
        if let liftsAt = presentation.limitLiftsAt {
          RelativeTimeLabel(date: liftsAt, now: now, lift: true, fits: inList)
            .foregroundStyle(color)
            .help(presentation.stateLabel)
        } else {
          RelativeTimeLabel(date: lastActivity, now: now, fits: inList)
            .help(lastActivity.formatted(date: .abbreviated, time: .standard))
        }
      }
      .monospacedDigit()
      .lineLimit(1)
      .font(.caption)
      .foregroundStyle(.secondary)
      if inList {
        time.frame(maxWidth: .infinity, alignment: .trailing)
      } else {
        time.rowSlot(.time)
      }
    case .state:
      stateIcon
        .frame(width: RowSlot.stateFrame(rowSize))
        .help(presentation.stateLabel)
        .accessibilityLabel(presentation.stateLabel)
        .rowSlot(.state)
    }
  }

  /// The row's icon in the cog's place, for inactive, idle and working (macs-11, item
  /// 232958: it spins on each output while working), else the state's SF Symbol in its
  /// tone.
  @ViewBuilder private var stateIcon: some View {
    if presentation.cogLook != nil {
      RowIcon(
        look: presentation.rowIcon, lastKick: cogKick, size: RowSlot.cog(rowSize),
        background: iconBackground, topSpeed: presentation.rowIcon.topSpeed)
    } else {
      Image(systemName: presentation.stateSymbol)
        .foregroundStyle(color)
        .symbolEffect(.pulse, options: .repeating, isActive: presentation.pulses)
    }
  }

  /// The state icon's colour: the shared table (MacsShared's `StatusTone.color`, the human,
  /// 7 Nov), which the phone draws too. Orange only for what needs the human.
  private var color: Color { presentation.tone.color }
}
