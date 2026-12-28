import MacsModel
import SwiftUI

/// One slot column's cell in column 1 (macs-3): an agent's row draws that slot alone
/// (`SessionRow` with `only`), so the list's columns show the same marks as the sidebar's
/// row slots, drawn once. Last Active is the list's one slot column since Progress became
/// words (item 074815). An open file's row shows its editor's mark in it. Every other Last
/// Active cell, a file's agent's included, shows `listLastActive(of:)`, in words to fit (the
/// navigation columns design, step 3). A file's agent's row has no other slot to show, so
/// its live attached agent's slots (103935) are its Name cell's progress bar and marks.
struct ListSlotCell: View {
  let kind: AppModel.SidebarItem.Kind
  let slot: RowSlot
  /// The row's stripe, which the slot's icon is flattened over (review F3).
  let stripe: NSColor
  @Environment(AppModel.self) private var model
  @Environment(MacroWindow.self) private var window: MacroWindow?

  /// Read within the list's window (macs-19): a cell's body runs outside the list's.
  var body: some View {
    model.within(window) { content }
      .onAppear { ListTick.shared.start() }
  }

  @ViewBuilder private var content: some View {
    switch kind {
    case .session(let id):
      if let session = model.store.session(id) { sessionRow(session) }
    case .viewer(let id):
      if slot == .time, let viewer = model.viewer(id) {
        ViewerRow(viewer: viewer, editor: model.fileSession(.editor, of: viewer), only: .time)
      }
    default:
      if slot == .time, AppModel.listMayHaveLastActive(kind) {
        // Read at each 10 s tick, as the agents' times are: a microspace's latest agent
        // only while its row is on screen. Files and folders stay blank, with no tick
        // (120819).
        let now = ListTick.shared.now
        let lastActive = model.within(window, { model.listLastActive(of: kind) })
        let _ = lastActive.map { Self.expectLabelChange(of: $0, at: now) }
        Group {
          if let date = lastActive {
            RelativeTimeLabel(date: date, now: now)
              .help(date.formatted(date: .abbreviated, time: .standard))
              .monospacedDigit()
              .lineLimit(1)
              .font(.caption)
              .foregroundStyle(.secondary)
              .frame(maxWidth: .infinity, alignment: .trailing)
          }
        }
      }
    }
  }

  /// Tells the clock when this label next reads differently, so it moves `now` then (140642).
  private static func expectLabelChange(of date: Date, at now: Date) {
    ListTick.shared.expectChange(
      at: now.addingTimeInterval(ListTick.secondsUntilLabelChanges(of: date, at: now)))
  }

  /// What an agent's cell shows that depends on `now`: its last activity's label, and, when
  /// it shows a progress bar (its staleness) or a limit (its words and countdown), every tick.
  private static func expectChanges(
    of presentation: SessionRowPresentation, lastActivity: Date, at now: Date
  ) {
    var isLimited = false
    if case .limited = presentation.status { isLimited = true }
    if presentation.progress != nil || isLimited { ListTick.shared.expectEveryTick() }
    expectLabelChange(of: lastActivity, at: now)
  }

  /// An agent's slot, with the time slot's 10 s tick, as the sidebar's row has it.
  private func sessionRow(_ session: Session) -> some View {
    let now = ListTick.shared.now
    let presentation = SessionRowPresentation(session, now: now)
    let lastActivity = model.store.shownLastActivity(of: session)
    Self.expectChanges(of: presentation, lastActivity: lastActivity, at: now)
    return Group {
      SessionRow(
        presentation: presentation,
        lastActivity: lastActivity,
        cogKick: session.state.isLive
          ? SessionRowPresentation.cogKick(model.store.lastActivity(session.id)) : nil,
        now: now,
        hasMail: model.mail.isMarked(session.id),
        recipientMark: model.mailRecipientMark(session),
        backgroundCommands: model.backgroundCommandCount(of: session.id),
        only: slot, iconBackground: stripe)
    }
  }
}
