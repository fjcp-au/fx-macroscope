import Foundation
import MacroHarness
import MacsSharedCore
import MicroProtocol
import MacsModel
import Synchronization

/// Text shown for a session in the navbar. Kept out of the views so it's unit-testable.
/// What the session is doing comes from `Session.status` (Model); this maps it to the
/// shared status kind, whose words, glyph and tone are scki's (`SessionStatusKind`, the
/// agent-states design; as-macs-3). The phone reads the same table (from the harness's
/// summaries), so the Mac row and the iPhone app can't disagree. Only an exit's words are the
/// Mac's own.
struct SessionRowPresentation: Equatable {

  let title: String
  /// Process state, refined by MICA's title icon while it's live: "Working", "Waiting for
  /// you", "Needs approval", "Idle", "Held", "Asleep" (a shell the human paused too).
  let stateLabel: String
  /// The shared status: its urgency, and through `tone` its colour.
  let kind: SessionStatusKind
  /// The colour, by scki's table: a limit that lifts by itself is idle blue.
  var tone: StatusTone {
    if case .limited(let limit) = status { kind.tone(limit: limit) } else { kind.tone }
  }
  /// What the session is doing, as Model decides it.
  let status: Session.Status
  /// Where the session is working: a shell's last reported directory (its tail, so it
  /// reads as "ws → subdir"), or a MICA conversation's working directory (`$/docs/`);
  /// nil for a shell that hasn't reported.
  let directory: String?
  /// An agent's home as the header and the tooltip show it (`$/tools/fx-x/`), only when it
  /// isn't the default (the microspace root); nil otherwise (agent home, fx-agents-arch
  /// `docs/2026-11-27-agent-home-design.md`).
  let home: String?
  /// "started by arch/arch, review" when another agent started the session (its summary's
  /// `starter` and `role`); nil when the human did, or nothing says (the app looks as before).
  let startedBy: String?
  /// The agent's own progress (`set-progress`): the row's still bar and `short` count,
  /// the header's bar and words; nil when it has set none (the row looks as before).
  let progress: HarnessAgentProgress?
  /// The human starred the agent (`/star`): a small star after the title (the harness's tree
  /// sorts it first in its group).
  let isStarred: Bool
  /// The agent stays awake (`/stay-awake-on`; item 013528): a small cup after the title
  /// (and the star), "Stays awake" its tooltip.
  let staysAwake: Bool
  /// When a limit with a reset time lifts: the row's time slot shows how soon, in the
  /// limit's tone, instead of the idle time (backlog 20261126223429: one fixed slot, not a
  /// caption of its own), in words to fit in the list (`RelativeTimeLabel`, "in 30
  /// minutes"); nil when not limited or no reset time is known (the time slot keeps the
  /// idle time, the words are the help).
  let limitLiftsAt: Date?
  /// The agent is on the emergency provider (em-macs-1): the red `emergency` badge after
  /// the title, naming the provider in its help; nil when it isn't.
  let emergencyProvider: String?

  /// The star's symbol and words, shared by the agent's and the file's rows.
  static let starSymbol = "star.fill"
  static let starHelp = "Starred (/unstar in the agent takes it off)"
  /// The stay-awake mark's symbol and tooltip, shared by the tree's rows (item 013528).
  static let staysAwakeSymbol = "cup.and.saucer.fill"
  static let staysAwakeHelp = "Stays awake"

  /// The list row's icon (the agent and worker states design; macs-1): an agent's sparkle,
  /// its `AgentStatus`'s look.
  let rowIcon: RowIconLook

  /// The row's Level 3 state, as the State column says it: the agent's `AgentStatus`; a
  /// folder shell's row (`AppModel+ListState`) gives a `ShellState` (macs-3).
  let level3: Level3

  /// A row's Level 3 state: an agent's or a shell's, or a navigation row's own words
  /// (`NavState.words`, the navigation states design).
  enum Level3: Equatable {
    case agent(AgentStatus)
    case shell(ShellState)
    case words(String)

    /// The State column's words; `spinning` turns the states that wait on output into
    /// their output words, as the icon spins. A navigation row's never spin.
    func words(spinning: Bool) -> String {
      switch self {
      case .agent(let status): status.displayName(spinning: spinning)
      case .shell(let status): status.displayName(spinning: spinning)
      case .words(let words): words
      }
    }
  }

  /// The progress as VoiceOver reads it in the row's label: `progress 3 of 7, tests`.
  var progressSpoken: String? { progress.map { "progress " + $0.spoken } }

  /// The whole row's VoiceOver label: the title, the star, stays awake, the state, who started it,
  /// its progress, then the mail marks the view knows.
  func accessibilityLabel(recipient: String? = nil, hasMail: Bool = false) -> String {
    [
      title, isStarred ? "starred" : nil, staysAwake ? "stays awake" : nil,
      emergencyProvider == nil ? nil : EmergencyStatus.spoken,
      stateLabel, startedBy, progressSpoken, recipient,
      hasMail ? "has mail" : nil,
    ]
      .compactMap { $0 }.joined(separator: ", ")
  }

  /// The title's tooltip in the sidebar tree: the title, then the directory when there is
  /// one, then who started it. The row no longer draws the directory (the tree already says
  /// it), so a collapsed or scrolled tree finds it here.
  var titleHelp: String {
    // Away from the default home, both: where it lives and where it works now.
    guard let home else {
      return [title, directory, startedBy].compactMap { $0 }.joined(separator: "\n")
    }
    return [title, "Home: \(home)", directory.map { "Directory: \($0)" }, startedBy]
      .compactMap { $0 }.joined(separator: "\n")
  }

  /// The header's words for a home that isn't the default (`Home: $/x/`); nil at the default.
  var homeLine: String? { home.map { "Home: \($0)" } }

  /// A folder agent's home as shown, when it isn't the default: nil for an agent with no
  /// home known, or one at the microspace root.
  static func homeLabel(_ session: Session) -> String? {
    guard session.kind == .microAgent, let home = session.home.flatMap(Workdir.normalise),
      home != Workdir.root
    else { return nil }
    return Workdir.shown(home)
  }

  /// The words' clock is `now`'s, in `timeZone` (a reset on another day names its day).
  init(_ session: Session, now: Date = Date(), timeZone: TimeZone = .current) {
    title = session.title
    directory = Self.directoryLabel(session)
    home = Self.homeLabel(session)
    startedBy = session.startedBy.map(StartedBy.sentence)
    // An inactive row the harness runs unwatched shows its run's progress (macs-4).
    progress = session.progress ?? session.harnessRun?.progress
    isStarred = session.showsStar
    staysAwake = session.kind == .microAgent && session.showsStaysAwake
    emergencyProvider =
      session.emergency.on ? (session.emergency.provider ?? EmergencyStatus.badge) : nil
    status = session.status
    limitLiftsAt = if case .limited(let limit) = status { limit.resetsAt } else { nil }
    let kind = Self.kind(status)
    self.kind = kind
    level3 = .agent(session.agentState)
    rowIcon = session.agentLook
    stateLabel =
      switch status {
      // MacsSharedCore's rule, which the phone uses too: only exit 0 is clean.
      case .exited(let code): SessionStatusKind.exitLabel(code: code.map(Int.init))
      case .limited(let limit): kind.words(limit: limit.shown, now: now, timeZone: timeZone)
      case .held(let hold): kind.words(hold: hold)
      default: kind.words(stopping: session.isStopping)
      }
  }

  /// The shared kind of a status: its words, glyph, tone and urgency.
  static func kind(_ status: Session.Status) -> SessionStatusKind {
    switch status {
    case .inactive: .inactive
    case .elsewhere: .elsewhere
    case .starting: .starting
    case .working: .working
    case .waiting: .waiting
    case .approval: .approval
    // Asleep (the wire's paused) is NOT an open ask (no banner, no attention flag: the
    // user put it to sleep, so they know), so it isn't orange.
    case .paused: .paused
    case .running: .idle
    case .limited: .limited
    // Held by the pacer (macs-1): neutral, never Limited's orange: it needs nothing.
    case .held: .held
    case .stopped: .stopped
    case .exited(let code): SessionStatusKind(exitCode: code.map(Int.init))
    case .failed: .failed
    }
  }

  /// How long the macromail row's ring stays on after a delivery. The session rows' ring
  /// is gone (macs-11): their cog spins on each output instead.
  static let activeWindow: TimeInterval = 3

  /// The working cog's look in column 0's state slot (the shell-composer-and-working-cog
  /// design, macs-11): grey and still when inactive, blue and still when idle, pulsing
  /// while it works. An exited agent row keeps its glyph. Nil for every other state, which
  /// keeps its SF Symbol.
  var cogLook: WorkingCogLook? {
    switch status {
    case .inactive: .inactive
    case .running: .idle
    case .working: .working
    default: nil
    }
  }

  /// A cog's kick from the last output (`recordActivity`), on the reference-date clock
  /// `WorkingCog` takes, rounded down to `MicaTranscript.pulseRedrawInterval`: the cog
  /// sees a new kick, and its view is woken, at most that often. Nil with no output yet.
  @MainActor static func cogKick(_ lastActivity: Date?) -> Double? {
    guard let lastActivity else { return nil }
    let step = MicaTranscript.pulseRedrawInterval
    return (lastActivity.timeIntervalSinceReferenceDate / step).rounded(.down) * step
  }

  /// A session's working directory as the row shows it. A MICA conversation's is its
  /// own (`Workdir.shown`: `$/` at the root, `$/docs/` below), from `cwd-changed` or its
  /// `meta.json`; before either, an agent session's launch subdirectory (its last path
  /// component), else the root.
  static func directoryLabel(_ session: Session) -> String? {
    if session.kind == .microAgent, session.workdir != nil || session.savedDirectory == nil {
      return Workdir.shown(session.workdir ?? Workdir.root)
    }
    // A MICA session's savedDirectory is its launch subdirectory (the picker's pick,
    // v1.23.0); a MICA-reported directory is stored but not shown.
    if session.currentDirectory != nil { return nil }
    guard let directory = session.savedDirectory else { return nil }
    return (directory as NSString).lastPathComponent
  }

  /// How a time is worded (finding 83's design, D4): `full` "21 minutes ago", `short`
  /// "21 min. ago", `compact` "21m". The list's Last Active takes the longest that fits.
  enum TimeStyle: CaseIterable {
    case full, short, compact
  }

  /// How long ago `date` was, or with `lift` how soon it comes (a limit's reset: "in 30
  /// minutes", the compact form unsigned, "30m").
  /// - One unit, as the compact form counts: minutes under an hour, hours under a day, then
  ///   days, so 30 days never reads "4 weeks ago" beside "30d".
  /// - No seconds (the human, 30 Oct): the rows tick every 10 s, so "now" covers the first
  ///   minute, in every form.
  /// - The words follow `locale`: the Mac's, or `en_US` in the tests.
  static func relativeTime(
    _ date: Date, now: Date, style: TimeStyle = .compact, lift: Bool = false,
    locale: Locale = .autoupdatingCurrent
  ) -> String {
    let seconds = max(0, Int(lift ? date.timeIntervalSince(now) : now.timeIntervalSince(date)))
    let (count, unit, letter): (Int, Calendar.Component, String) =
      switch seconds {
      case ..<60: (0, .second, "")
      case ..<3600: (seconds / 60, .minute, "m")
      case ..<86400: (seconds / 3600, .hour, "h")
      default: (seconds / 86400, .day, "d")
      }
    guard count > 0 else { return "now" }
    if style == .compact { return "\(count)\(letter)" }
    var parts = DateComponents()
    parts.setValue(lift ? count : -count, for: unit)
    let key = "\(style) \(locale.identifier)"
    return relativeFormatters.withLock { formatters in
      if formatters[key] == nil {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = locale
        formatter.dateTimeStyle = .numeric
        formatter.unitsStyle = style == .full ? .full : .short
        formatters[key] = formatter
      }
      return formatters[key]!.localizedString(from: parts)
    }
  }

  /// One formatter per form and language, made once: `ViewThatFits` asks up to three
  /// forms per row at each tick. Used only inside the lock.
  private static let relativeFormatters = Mutex<[String: RelativeDateTimeFormatter]>([:])

  /// The row's leading icon, by kind (v1.30.6, the human): an agent's `sparkles`. Untinted;
  /// the state icon at the far right carries the state.
  static func kindSymbol(_ kind: Session.Kind) -> String {
    switch kind {
    case .microAgent: SidebarSymbols.agent
    }
  }

  /// The state icon pulses while the session works (the human, via arch, 28 Nov: like the
  /// iPhone's `StateIcon`). The row draws
  /// the cog for working (`cogLook`), which pulses itself; this stays for the other views.
  var pulses: Bool { status == .working }

  /// The state's SF Symbol, at the far right of the row (v1.30.6; it led the row
  /// before), tinted by the tone — the state text the row used to carry under the
  /// name, as a glyph instead (the human,
  /// 22 Oct). Keyed on `status`, so shells read the same table (a working shell is a
  /// gearshape like a working MICA); every exit shares one glyph, its tone telling a
  /// clean exit from a failed one. The words survive as the glyph's help text and the
  /// row's VoiceOver label.
  var stateSymbol: String {
    switch status {
    // Every exit shares one glyph, a failed one too; its tone tells them apart.
    case .exited: SessionStatusKind.exited.glyph
    default: kind.glyph
    }
  }
}
