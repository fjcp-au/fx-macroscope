import Foundation
import MacroHarness
import MacsModel
import MacsSharedCore

/// Reminders (fx-agents-arch's `2026-12-03-sidebar-rows-and-names-design.md`, "Reminder rows";
/// the scheduled prompts of `2026-12-02-scheduled-prompts-design.md`): each scheduled prompt is
/// a row of its own under its agent's row, after its shells, behind the same chevron. The
/// window's harness sends each microspace's list (`scheduled-prompts`); `AppModel+Harness`
/// routes it here, and the board files each prompt under its agent's stamp.
///
/// - **The row:** the prompt's label, an alarm clock, Due (green, filled) near its time or
///   while queued, else Waiting (blue, filled); the State column counts down, `in 12m`, or
///   says `due 20:00` (scopekit's `NavState.reminder`, 25.4.0); the tooltip ends with the
///   clock time, `Next: Sun 7 Dec 20:00` (`reminderHelp`).
/// - **A click** shows its prompt, schedule, next due and last ran in the content area
///   (`ReminderDetailView`), with Cancel while the harness takes `reminder-cancel` (it offers
///   `reminders`, scopekit 20.4.0): an older harness doesn't know the request.
/// - **Under Active** an agent with a reminder is listed, running or not (`sidebarFacts`).
/// - **The look changes with the clock,** with nothing on the wire: the list redraws at the
///   next change (`nextReminderChange`), as it does at the end of Macromail's halo.
extension AppModel {
  /// One reminder's row: its agent's row (a session's id, or a file agent's first viewer's),
  /// and the prompt's owner stamp and id.
  struct ReminderPlace: Hashable {
    let owner: UUID
    let stamp: String
    let id: String

    /// Its tree key, the row's id: `reminder:<stamp>:<id>`.
    var key: String { AppModel.reminderKey(stamp: stamp, id: id) }
  }

  /// A reminder row's key. A stamp holds no colon, so the first one ends it.
  nonisolated static func reminderKey(stamp: String, id: String) -> String { "reminder:\(stamp):\(id)" }

  /// The stamp and id a reminder row's key names; nil for any other key.
  nonisolated static func reminderIDs(ofKey key: String) -> (stamp: String, id: String)? {
    let prefix = "reminder:"
    guard key.hasPrefix(prefix) else { return nil }
    let rest = key.dropFirst(prefix.count)
    guard let colon = rest.firstIndex(of: ":") else { return nil }
    let stamp = String(rest[..<colon])
    let id = String(rest[rest.index(after: colon)...])
    guard !stamp.isEmpty, !id.isEmpty else { return nil }
    return (stamp, id)
  }

  /// The prompt a reminder row's key names, while the board still holds it.
  func reminder(ofKey key: String) -> ScheduledPrompt? {
    guard let (stamp, id) = Self.reminderIDs(ofKey: key) else { return nil }
    return scheduledPrompts.reminders(forStamp: stamp).first { $0.id == id }
  }

  /// A reminder row is selected: its key, the prompt or not (it may have gone since).
  var selectedReminderKey: String? {
    macroWindow.selectedTreeKey.flatMap { Self.reminderIDs(ofKey: $0) == nil ? nil : $0 }
  }

  /// The selected reminder row's prompt, while the board holds it.
  var selectedReminder: ScheduledPrompt? { selectedReminderKey.flatMap(reminder(ofKey:)) }

  /// Cancel shows for the reminder: the harness takes `reminder-cancel`, and the reminder is
  /// still listed, in a microspace the harness serves.
  func canCancelReminder(key: String) -> Bool {
    windowHarness?.offersReminderCancel == true && reminderLocation(ofKey: key) != nil
  }

  /// Asks the harness to cancel the reminder (`reminder-cancel`). No answer comes: the
  /// microspace's new list follows, and the row goes with it.
  func cancelReminder(key: String) {
    guard let (stamp, id) = Self.reminderIDs(ofKey: key), let location = reminderLocation(ofKey: key),
      windowHarness?.offersReminderCancel == true
    else { return }
    windowHarness?.cancelReminder(location: location, stamp: stamp, id: id)
  }

  /// The reminder's state (140744): On, Off, or Off while its agent is inactive. The agent is
  /// the session with the reminder's stamp; a file agent has none here, so its reminder reads
  /// On or Off by its flag alone.
  func reminderState(key: String) -> ReminderState? {
    guard let (stamp, _) = Self.reminderIDs(ofKey: key), let prompt = reminder(ofKey: key) else { return nil }
    let session = store.sessions.first { $0.kind == .microAgent && $0.stamp == stamp }
    return prompt.state(
      agent: session?.agentState ?? .idle, sessionRuns: session?.agentSessionRuns ?? true)
  }

  /// Turn Off or Turn On Reminder shows: the harness takes `reminder-enable`, and the
  /// reminder is still listed. Turning on is refused for a one-off whose time has passed.
  func canSwitchReminder(key: String, now: Date = Date()) -> Bool {
    guard windowHarness?.offersReminderSwitch == true, reminderLocation(ofKey: key) != nil,
      let prompt = reminder(ofKey: key)
    else { return false }
    return prompt.enabled || prompt.canSwitchOn(now: now)
  }

  /// Asks the harness to switch the reminder on or off (`reminder-enable`). No answer comes:
  /// the microspace's new list follows.
  func switchReminder(key: String, on: Bool) {
    guard let (stamp, id) = Self.reminderIDs(ofKey: key), let location = reminderLocation(ofKey: key),
      windowHarness?.offersReminderSwitch == true
    else { return }
    windowHarness?.switchReminder(location: location, stamp: stamp, id: id, on: on)
  }

  /// The harness location of the microspace whose list holds the reminder.
  private func reminderLocation(ofKey key: String) -> String? {
    guard let (stamp, id) = Self.reminderIDs(ofKey: key), let harness = windowHarness else { return nil }
    let microspace = store.microspaces.first { microspace in
      scheduledPrompts.prompts(for: microspace.id).contains { $0.stamp == stamp && $0.id == id }
    }
    return microspace?.url.flatMap { harness.location(of: $0) }
  }

  /// A microspace's list, as its harness last sent it: an empty one clears it. The board is
  /// set only when the list changed, so a repeat redraws nothing.
  func applyScheduledPrompts(_ prompts: [ScheduledPrompt], to microspace: MicroSpace.ID) {
    var board = scheduledPrompts
    board.apply(microspace: microspace, prompts: prompts)
    guard board != scheduledPrompts else { return }
    scheduledPrompts = board
  }

  /// The stamp the board files an agent's reminders under: a folder agent's own, or the
  /// listed one of the agent about a file (`owner` is the file's first viewer's id); nil for
  /// a shell session or an unknown id.
  func reminderStamp(of owner: UUID) -> String? {
    if let session = store.session(owner) {
      return session.kind == .microAgent ? session.stamp : nil
    }
    guard let viewer = viewer(owner) else { return nil }
    return fileConversation(path: viewer.path, in: viewer.microspaceID)?.stamp
  }

  /// The agent's reminders, soonest first.
  func reminders(of owner: UUID) -> [ScheduledPrompt] {
    reminderStamp(of: owner).map(scheduledPrompts.reminders(forStamp:)) ?? []
  }

  /// The agent has a reminder: it lists in Active, running or not.
  func hasReminders(stamp: String?) -> Bool {
    stamp.map(scheduledPrompts.hasReminders(stamp:)) ?? false
  }

  /// An agent's reminder rows, after its shells', at `depth`.
  func reminderRows(of owner: UUID, depth: Int) -> [SidebarItem] {
    guard let stamp = reminderStamp(of: owner) else { return [] }
    return scheduledPrompts.reminders(forStamp: stamp).map { prompt in
      let place = ReminderPlace(owner: owner, stamp: stamp, id: prompt.id)
      return SidebarItem(kind: .reminder(place), depth: depth, id: place.key)
    }
  }

  /// A reminder row's state: Due or Waiting, with its time's words.
  func reminderNavState(_ place: ReminderPlace, now: Date = Date()) -> NavState? {
    reminder(ofKey: place.key).map { NavState.reminder($0, now: now) }
  }

  /// When the next reminder's look changes by the clock alone (it comes within
  /// `reminderDueSpan` of its time, or leaves it, after its time or its last run; or its
  /// countdown's words change, scopekit's `nextWordsChange`); nil when none will.
  func nextReminderChange(now: Date = Date()) -> Date? {
    let span = NavState.reminderDueSpan
    var next: Date?
    for microspace in store.microspaces {
      for prompt in scheduledPrompts.prompts(for: microspace.id) {
        var edges: [Date] = []
        if let due = ReminderTime.date(prompt.nextDue) {
          edges += [due.addingTimeInterval(-span), due.addingTimeInterval(span)]
        }
        if let ran = prompt.lastRan.flatMap(ReminderTime.date) {
          edges.append(ran.addingTimeInterval(span))
        }
        if let words = prompt.nextWordsChange(now: now) { edges.append(words) }
        for edge in edges where edge > now && edge < (next ?? .distantFuture) { next = edge }
      }
    }
    return next
  }

  /// A reminder row's tooltip: its prompt (or, for a call, the command or script it runs,
  /// 105037), then its next firing's clock time, as the detail shows it
  /// (`Next: Sun 7 Dec 20:00`), since the row itself shows the countdown; then a call's last
  /// exit, once it has run (`Last exit: exit 2`), or that it is running now.
  static func reminderHelp(_ prompt: ScheduledPrompt) -> String {
    var help = prompt.shownAction + "\nNext: " + ReminderTime.shown(prompt.nextDue)
    if prompt.runsCall {
      let exit = prompt.running ? ReminderDetailLook.running : prompt.lastExitText
      if !exit.isEmpty { help += "\n" + ReminderDetailLook.lastExitLabel + ": " + exit }
    }
    return help
  }
}

/// The wire's date-times (RFC 3339 with an offset), read and shown for the reminder rows. The
/// formatters are made per call, as scopekit's own `PromptTime` does: one shared would not be
/// `Sendable`.
enum ReminderTime {
  /// The date `text` names; nil when it can't be read.
  static func date(_ text: String) -> Date? {
    let plain = ISO8601DateFormatter()
    if let date = plain.date(from: text) { return date }
    let fractional = ISO8601DateFormatter()
    fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return fractional.date(from: text)
  }

  /// A date-time as the detail shows it: `Thu 4 Dec 09:00`; `text` as sent when it can't be
  /// read.
  static func shown(_ text: String, timeZone: TimeZone = .current) -> String {
    guard let date = date(text) else { return text }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_AU_POSIX")
    formatter.timeZone = timeZone
    formatter.dateFormat = "EEE d MMM HH:mm"
    return formatter.string(from: date)
  }
}
