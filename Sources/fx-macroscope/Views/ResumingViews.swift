import MacroHarness
import MacsModel
import SwiftUI

/// What the Resumer's view shows, worked out from scopekit's `ResumeQueue` (its words and its
/// judgement of which buttons are on, used as they are): a plain value, so the view's states
/// are tested without drawing it. fx-agents-arch's `docs/resume-after-relaunch-design.md`,
/// "What the human sees"; backlog `20261124110447` moved it from a strip at the top of the
/// sidebar to a row and a view of its own.
struct ResumingContent: Equatable {
  /// "Resuming: 2 running, 3 queued, 1 held".
  var headline: String
  /// The queue's own state (paused, held and why); nil when simply running.
  var note: String?
  /// "Claude has quota again" while agents are on the emergency provider and the active
  /// account is free (em-macs-1); nil otherwise. Nothing switches back by itself.
  var emergencyNote: String?
  /// The buttons that are on, in the order they are drawn.
  var buttons: [Action]
  var rows: [Row]

  enum Action: Equatable, Hashable {
    case pause, resumeNow, startAll, skipAll
    /// Emergency Provider for All and Emergency Off for All (em-macs-1), as on the phone's strip.
    case emergencyOn, emergencyOff

    var title: String {
      switch self {
      case .pause: ResumeControls.pauseTitle
      case .resumeNow: ResumeControls.resumeNowTitle
      case .startAll: ResumeControls.startAllTitle
      case .skipAll: ResumeControls.skipAllTitle
      case .emergencyOn: EmergencyStatus.onForAllTitle
      case .emergencyOff: EmergencyStatus.offForAllTitle
      }
    }
  }

  struct Row: Equatable, Identifiable {
    var id: String
    var name: String
    /// The entry's state in plain words ("held: …", "skipped", "starting").
    var words: String
    var state: ResumeEntryState
    var canSkip: Bool
    var canStartNow: Bool
    /// The start button's title, scopekit's `ResumeEntryControls.startTitle(for:)`: "Try now"
    /// for an entry held by a usage limit, else "Start this one".
    var startTitle: String = ResumeEntryControls.startNowTitle
  }

  /// Nil when there is nothing to show (nothing listed: nothing to resume, or the queue is
  /// done), when the row is hidden too. The emergency buttons follow the queue's, each when
  /// `emergency` offers it; `claudeHasQuota` is `EmergencyStatus.claudeHasQuota`'s answer.
  @MainActor
  init?(
    _ queue: ResumeQueue, emergency: EmergencyStatus = EmergencyStatus(),
    claudeHasQuota: Bool = false
  ) {
    guard queue.showsStrip else { return nil }
    headline = queue.stripText
    note = queue.note
    emergencyNote = emergency.offersOff && claudeHasQuota ? EmergencyStatus.quotaAgain : nil
    var buttons: [Action] = []
    if queue.canPause { buttons.append(.pause) }
    if queue.canResumeNow { buttons.append(.resumeNow) }
    if queue.canStartAll { buttons.append(.startAll) }
    if queue.canSkipAll { buttons.append(.skipAll) }
    if emergency.offersOn { buttons.append(.emergencyOn) }
    if emergency.offersOff { buttons.append(.emergencyOff) }
    self.buttons = buttons
    rows = queue.entries.map { entry in
      let controls = queue.controls(for: entry)
      return Row(
        id: entry.id, name: Self.name(of: entry), words: Self.words(for: entry, in: queue),
        state: entry.state, canSkip: controls.skip, canStartNow: controls.startNow,
        startTitle: ResumeEntryControls.startTitle(for: entry))
    }
  }

  /// An entry's words: scopekit's, with its shells' names after them (item 085833). Scopekit
  /// names them for a queued or starting entry; a held, skipped or failed one gets them here.
  @MainActor
  static func words(for entry: ResumeEntry, in queue: ResumeQueue) -> String {
    let words = queue.words(for: entry)
    return words + shellsWords(entry, after: words)
  }

  /// What an entry's shells add after `words`: nothing for a queued or starting entry, whose
  /// words already name them, or for an entry with none; " Its shells: build, tests." after
  /// words that end a sentence, else ", with its shells: build, tests".
  static func shellsWords(_ entry: ResumeEntry, after words: String) -> String {
    guard !entry.shells.isEmpty, entry.state != .queued, entry.state != .starting else {
      return ""
    }
    let names = entry.shells.joined(separator: ", ")
    return words.hasSuffix(".") ? " Its shells: \(names)." : ", with its shells: \(names)"
  }

  /// The resumer's rule (item 085833; fx-agents-arch's
  /// `docs/2026-12-02-resume-running-shells-design.md`, "When the resumer resumes agents
  /// today"): when the harness brings agents back, and when it doesn't. The Resumer row's
  /// help and the top of its view, empty queue or not. Scopekit has no shared copy yet, so it
  /// lives here.
  // isos keeps a word-for-word copy of this text (isos-4); keep them in step.
  static let ruleLines = [
    "At each start, the harness queues:",
    "• each agent that was mid-turn (working, waiting on the AI or a tool, or at an approval)",
    "• each agent with lines you queued for it",
    "• each agent with shells marked to come back, which run again",
    "• each microspace's standing agents, started idle",
    "• each agent a usage limit stopped, once the limit lifts",
    "It never resumes:",
    "• an idle agent: mail starts it when mail comes",
    "• an agent you stopped, or whose tab you closed",
    "• an agent that ended itself",
    "It holds for you: a cut older than 24 hours, a crash loop, a full microspace, a locked"
      + " conversation, or [harness] resume = \"ask\".",
    "A quit is not a stop: quitting FXMacroscope or closing a macrospace resumes its agents"
      + " next time.",
  ]

  /// `ruleLines` as one text.
  static var rule: String { ruleLines.joined(separator: "\n") }

  /// What a row calls its agent (backlog 025747, as the phone does): the harness's display
  /// name, else its address, else "Agent"; never the stamp, which an older harness leaves
  /// as the only name. It relies on scopekit's `displayName` order (name, else address, else
  /// stamp): only its last fallback equals the stamp.
  static func name(of entry: ResumeEntry) -> String {
    let name = entry.displayName
    return name == entry.stamp ? AppModel.unnamedAgent : name
  }

  /// The row's badge: the entries still to come, queued, starting and held (not the
  /// skipped or failed, which stay listed until the queue is done); nil when none.
  @MainActor
  static func badge(of queue: ResumeQueue) -> Int? {
    let snapshot = queue.snapshot
    let count = snapshot.count(.queued) + snapshot.count(.starting) + snapshot.count(.held)
    return count > 0 ? count : nil
  }
}

/// The Resumer row at the end of column 0: its name and how many entries are still to come;
/// dimmed, with `note` ("nothing to resume"), while the queue lists nothing.
struct ResumingSidebarRow: View {
  var badge: Int?
  var note: String? = nil

  /// scopekit's word (`ResumeNotice.title`, in ResumeWords.swift): the row is the Resumer;
  /// its state stays Resuming.
  nonisolated static let title = ResumeNotice.title
  static let symbol = "arrow.clockwise.circle"
  /// Column 1's filled form, while there is something to resume (the navigation states
  /// design).
  static let filledSymbol = "arrow.clockwise.circle.fill"

  var body: some View {
    // The badge where the Mailer row's held count is (`RowSlot`, backlog
    // 20261126223429), so the counts line up down the list.
    HStack(spacing: RowSlot.spacing) {
      Text(Self.title)
        .fontWeight(.medium)
        .lineLimit(1)
        .layoutPriority(1)
        .foregroundStyle(note == nil ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
      Spacer(minLength: 4)
      if let note {
        Text(note)
          .font(.caption)
          .lineLimit(1)
          .truncationMode(.tail)
          .foregroundStyle(.secondary)
      }
      Group {
        if let badge {
          Text("\(badge)")
            .font(.caption.monospacedDigit())
            .padding(.horizontal, 5)
            .background(Capsule().fill(.quaternary))
            .help("Queued, starting or held")
        }
      }
      .rowSlot(.background)
      BlankRowSlots(.mail, through: .state)
    }
    .help(Self.help(note: note))
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Self.accessibilityLabel(badge: badge, note: note))
  }

  /// The row's help, empty queue or not (item 085833): its title, with `note` while there is
  /// nothing to resume, then the resumer's rule.
  static func help(note: String?) -> String {
    let title = note.map { "\(Self.title): \($0)" } ?? Self.title
    return title + "\n\n" + ResumingContent.rule
  }

  static func accessibilityLabel(badge: Int?, note: String? = nil) -> String {
    if let note { return "\(title), \(note)" }
    return badge.map { "\(title), \($0) to come" } ?? title
  }
}

/// The Resumer's view in the detail column: what the harness is resuming, what is queued,
/// what is held and why, with Pause, Resume now, Start all and Skip (one, or all), and Start
/// this one (Try now for a limited entry) on each queued or held entry.
/// The harness decides everything; this shows its queue and sends the requests
/// (`resume-pause`, `resume-go`, `resume-skip`).
///
/// No window of its own (macs-19): the queue and emergency mode are the model's, the same
/// in every window.
struct ResumingPaneView: View {
  @Environment(AppModel.self) private var model

  var body: some View {
    Group {
      if let queue = model.resumeQueue,
        let content = ResumingContent(
          queue, emergency: model.emergencyStatus,
          claudeHasQuota: EmergencyStatus.claudeHasQuota(model.usage.claudeAccounts))
      {
        VStack(spacing: 0) {
          ruleView(openByDefault: false)
          Divider()
          header(content, queue: queue)
          Divider()
          List(content.rows) { row in rowView(row, queue: queue) }
            .listStyle(.inset)
        }
      } else {
        VStack(spacing: 0) {
          ruleView(openByDefault: true)
          Divider()
          ContentUnavailableView(
            "Nothing to resume", systemImage: ResumingSidebarRow.symbol,
            description: Text("The harness has nothing left to start."))
        }
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(ColumnsBackground.swiftUI)
    .accessibilityIdentifier("resuming-pane")
  }

  /// The human's choice to open or close the rule; nil until he does, so it follows the queue.
  @State private var ruleOpen: Bool?

  /// The resumer's rule, at the top of the view, empty queue or not (item 085833). It
  /// folds, so a short window keeps room for the entries: open with nothing to resume,
  /// closed while the list has entries, until the human opens or closes it.
  private func ruleView(openByDefault: Bool) -> some View {
    DisclosureGroup(
      isExpanded: Binding(
        get: { ruleOpen ?? openByDefault }, set: { ruleOpen = $0 })
    ) {
      VStack(alignment: .leading, spacing: 2) {
        ForEach(ResumingContent.ruleLines, id: \.self) { line in
          Text(line)
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.top, 2)
    } label: {
      Text("When agents resume").font(.subheadline.weight(.semibold))
    }
    .textSelection(.enabled)
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(12)
    .accessibilityIdentifier("resuming-rule")
  }

  private func header(_ content: ResumingContent, queue: ResumeQueue) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 10) {
        Image(systemName: ResumingSidebarRow.symbol)
        Text(content.headline).font(.headline).lineLimit(2).layoutPriority(1)
        Spacer(minLength: 8)
        ForEach(content.buttons, id: \.self) { button in
          Button(button.title) { press(button, queue: queue) }
            .disabled(Self.isEmergency(button) && !model.canSwitchEmergency)
        }
      }
      if let note = content.note {
        Text(note)
          .font(.callout)
          .foregroundStyle(.secondary)
          .textSelection(.enabled)
      }
      if let note = content.emergencyNote {
        Text(note).font(.callout).foregroundStyle(.green)
      }
    }
    .padding(12)
  }

  private func rowView(_ row: ResumingContent.Row, queue: ResumeQueue) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      VStack(alignment: .leading, spacing: 2) {
        Text(row.name)
          .fontWeight(.medium)
          .lineLimit(1)
          .truncationMode(.middle)
        Text(row.words)
          .font(.caption)
          .foregroundStyle(.secondary)
          .help(row.words)
      }
      Spacer(minLength: 8)
      if row.canStartNow {
        Button(row.startTitle) {
          if let entry = entry(row, in: queue) { queue.start(entry) }
        }
          .controlSize(.small)
      }
      if row.canSkip {
        Button(ResumeEntryControls.skipTitle) {
          if let entry = entry(row, in: queue) { queue.skip(entry) }
        }
          .controlSize(.small)
      }
    }
    .padding(.vertical, 2)
  }

  private func press(_ button: ResumingContent.Action, queue: ResumeQueue) {
    switch button {
    case .pause: queue.pause()
    case .resumeNow: queue.resumeNow()
    case .startAll: queue.startAll()
    case .skipAll: queue.skipAll()
    case .emergencyOn: model.setEmergencyForAll(true)
    case .emergencyOff: model.setEmergencyForAll(false)
    }
  }

  static func isEmergency(_ button: ResumingContent.Action) -> Bool {
    button == .emergencyOn || button == .emergencyOff
  }

  private func entry(_ row: ResumingContent.Row, in queue: ResumeQueue) -> ResumeEntry? {
    queue.entries.first { $0.id == row.id }
  }
}
