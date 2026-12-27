import Foundation
import MacroHarness
import SwiftUI

/// A reminder (a scheduled prompt), as its row opens it in the main pane (fx-agents-arch's
/// `2026-12-03-sidebar-rows-and-names-design.md`, "Reminder rows"): its label, then its
/// prompt, schedule, next due, last run and agent, read-only, and Cancel Reminder while the
/// harness takes `reminder-cancel` (`AppModel.canCancelReminder`). A reminder that runs a call
/// (105037, arch's 100857 design) shows the call, its timeout and its last exit too
/// (`ReminderDetailLook.rows`). A state row says On, Off, or Off while the agent is inactive
/// (140744), with Turn Off Reminder or Turn On Reminder beside Cancel while the harness takes
/// `reminder-enable`.
struct ReminderDetailView: View {
  /// The prompt, while the harness still lists it; nil once it has gone.
  let prompt: ScheduledPrompt?
  /// Its state, for the state row; nil shows no row.
  var state: ReminderState? = nil
  /// Cancels it; nil hides the button (an older harness doesn't know the request).
  var cancel: (() -> Void)? = nil
  /// Switches it on (true) or off; nil hides the button (an older harness, or a one-off past).
  var switchTo: ((Bool) -> Void)? = nil

  var body: some View {
    if let prompt {
      // A minute's tick, so "next due" stays true without traffic.
      TimelineView(.everyMinute) { context in
        Form {
          Section {
            ForEach(ReminderDetailLook.rows(prompt, state: state, now: context.date)) { row in
              if row.selectable {
                LabeledContent(row.label) { Text(row.value).textSelection(.enabled) }
              } else {
                LabeledContent(row.label, value: row.value)
              }
            }
          } header: {
            Label(prompt.shownLabel, systemImage: SidebarSymbols.reminder).font(.headline)
          }
          if cancel != nil || switchTo != nil {
            Section {
              if let switchTo {
                Button(ReminderDetailLook.switchTitle(on: prompt.enabled)) { switchTo(!prompt.enabled) }
                  .accessibilityIdentifier("reminderSwitch")
              }
              if let cancel {
                Button(ReminderDetailLook.cancel, role: .destructive, action: cancel)
                  .accessibilityIdentifier("reminderCancel")
              }
            }
          }
        }
        .formStyle(.grouped)
      }
      .accessibilityIdentifier("reminderDetail")
    } else {
      ContentUnavailableView {
        Label(ReminderDetailLook.title, systemImage: SidebarSymbols.reminder)
      } description: {
        Text(ReminderDetailLook.goneWords)
      }
    }
  }
}

/// The reminder detail's words.
enum ReminderDetailLook {
  static let title = "Reminder"
  static let goneWords = "This reminder is no longer scheduled."
  static let promptLabel = "Prompt"
  static let runsLabel = "Runs"
  static let scheduleLabel = "Schedule"
  static let timeoutLabel = "Timeout"
  static let nextDueLabel = "Next due"
  static let lastRanLabel = "Last ran"
  static let lastExitLabel = "Last exit"
  static let agentLabel = "Agent"
  static let never = "Not yet"
  static let running = "Running now"
  static let unsandboxed = " (unsandboxed)"
  static let cancel = "Cancel Reminder"
  static let stateLabel = "State"
  static let turnOff = "Turn Off Reminder"
  static let turnOn = "Turn On Reminder"

  /// The switch's title: Turn Off while the reminder is on, Turn On while it is off.
  static func switchTitle(on enabled: Bool) -> String { enabled ? turnOff : turnOn }

  /// One labelled line of the detail.
  struct Row: Equatable, Identifiable {
    let label: String
    let value: String
    /// Its text can be selected (an agent wrote it: the prompt, the call).
    var selectable = false
    var id: String { label }
  }

  /// The detail's lines, top to bottom.
  /// - **A prompt:** Prompt, Schedule, Next due, Last ran, Agent.
  /// - **A call** (105037): Runs (the command, or the script's name, marked when it runs
  ///   unsandboxed), its Prompt only when it has one (it heads the wake turn), Schedule,
  ///   Timeout, Next due, Last ran, Last exit (`ok`, `exit 2`, `timed out or lost`; Running now
  ///   while it runs; Not yet before a first run), Agent.
  /// With a `state`, a State row comes first (140744).
  static func rows(_ prompt: ScheduledPrompt, state: ReminderState? = nil, now: Date = Date()) -> [Row] {
    (state.map { [Row(label: stateLabel, value: $0.words)] } ?? []) + bodyRows(prompt, now: now)
  }

  private static func bodyRows(_ prompt: ScheduledPrompt, now: Date) -> [Row] {
    let schedule = Row(label: scheduleLabel, value: prompt.schedule.words())
    let nextDue = Row(label: nextDueLabel, value: prompt.nextDueText(now: now))
    let lastRan = Row(
      label: lastRanLabel, value: prompt.lastRan.map { ReminderTime.shown($0) } ?? never)
    let agent = Row(label: agentLabel, value: prompt.shownAgent)
    let promptRow = Row(label: promptLabel, value: prompt.shownPrompt, selectable: true)
    guard let call = prompt.call else { return [promptRow, schedule, nextDue, lastRan, agent] }
    let runs = Row(
      label: runsLabel, value: call.words + (call.unsandboxed ? unsandboxed : ""), selectable: true)
    let exit = prompt.running ? running : prompt.lastExitText.isEmpty ? never : prompt.lastExitText
    return [runs] + (promptRow.value.isEmpty ? [] : [promptRow]) + [
      schedule, Row(label: timeoutLabel, value: prompt.timeoutText), nextDue, lastRan,
      Row(label: lastExitLabel, value: exit), agent,
    ]
  }
}
