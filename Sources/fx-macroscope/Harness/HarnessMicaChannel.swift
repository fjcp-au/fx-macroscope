import Foundation
import MacroHarness
import MacsSharedCore
import MicroProtocol
import MacsModel
import MacsTerminal

/// MICA reached through the window's harness, as one agent session (kind `agent`): the
/// pane is a watcher of it. `WindowHarness` does the work; this is the pane's handle.
/// It starts the session, or (`attachingTo`) joins one the harness started for mail.
@MainActor
final class HarnessMicaChannel: HarnessSessionHandle, MicaChannel {
  private var deliverEvent: (@MainActor (MicaChannelEvent) -> Void)?

  /// The queue the pane was last told of, so an unchanged one isn't told again.
  private var queued: [MicaQueuedLine] = []
  /// The summary's `pausing` as the pane was last told it.
  private var pausing = false
  /// The summary's `canUnpause` as the pane was last told it.
  private var canUnpause = false
  /// The summary's `dismissed` as the pane was last told it.
  private var dismissed: String?
  /// The summary's `shells` as the pane was last told them.
  private var shells: [HarnessShell]?
  /// Who started the agent, as the pane was last told it.
  private var startedBy: String?
  /// The summary's `roleName` as the pane was last told it (133221).
  private var role: String?
  /// Whether an exit 0 is the agent's `end-agent`, as the pane was last told it; nil before
  /// the first summary, so the first one always tells it (a row relaunched as a standing
  /// agent then drops a `true` left from its last run as a helper).
  private var endsItself: Bool?
  /// The agent's own progress, as the pane was last told it.
  private var progress: HarnessAgentProgress?
  /// Whether a tool call is open (the summary's `tool`, item 140832), as the pane was last
  /// told it.
  private var toolOpen = false
  private var openCall: OpenCall?
  /// The summary's `home`, as the pane was last told it.
  private var home: String?
  /// The summary's package and its notice, as the pane was last told them; nil before the
  /// first summary, so the first one always tells them.
  private var packageTold: PackageTold?
  /// The file the agent is attached to (`AttachedFile.path`), as the pane was last told it;
  /// nil before the first summary, so the first one always tells it, a detached one included
  /// (a row may still hold the file from an earlier run).
  private var attached: String??
  /// Whether the agent is starred, as the pane was last told it; nil before the first
  /// summary, so the first one always tells it.
  private var starred: Bool?
  /// The last sleep choice told (Keep Awake on or off): (stays, can).
  private var stayAwake = (false, false)
  /// The agent's usage limit, as the pane was last told it.
  private var limit: LimitStatus?
  /// The pacer's hold on the agent, as the pane was last told it.
  private var paceHold: PaceHold?
  /// The stop on the agent, as the pane was last told it.
  private var stop: AgentStop?
  /// The agent's state as maha names it (the summary's `status`), as the pane was last told it.
  private var agentStatus: AgentStatus?
  /// The agent's emergency provider, as the pane was last told it; nil before the first
  /// summary, so the first one always tells it.
  private var emergencyTold: AgentEmergency?
  /// The model, as the pane was last told it (023218); nil before the first summary, so the
  /// first one always tells it (a restarted agent drops its last run's model); the inner
  /// nil is a summary with none.
  private var modelTold: String??
  /// The ask of the summary's pending gate when it carries choices: the proof that this
  /// harness knows `choice` (only a choice-aware maha puts them there), as an older one
  /// ignores it and approves.
  private var choiceAsk: String?

  init(
    harness: WindowHarness, location: String, payload: String?,
    attachingTo session: HarnessSessionID? = nil, liftStop: Bool = false
  ) {
    super.init(
      harness: harness, kind: "agent", location: location, payload: payload,
      attachingTo: session)
    self.liftStop = liftStop
  }

  func start(_ deliver: @escaping @MainActor (MicaChannelEvent) -> Void) throws {
    deliverEvent = deliver
    try open()
  }

  func send(_ input: MicaInput) {
    send(input.wireLine) { [weak self] message in
      self?.deliver(.refused(input, message: message))
    }
  }

  func end() { close() }

  func sendShell(_ input: ShellInput) {
    send(input.wireLine) { [weak self] message in
      self?.deliver(.output(.diagnostic("The terminal refused that: \(message)")))
    }
  }

  var queuesInHarness: Bool { true }

  var sessionLabel: String? { session.map { String(describing: $0) } }

  func queue(
    _ text: String, editorContext: EditorContext?, shell: String?, append: Bool, sendID: Int?
  ) {
    queueLine(
      text, editorContext: editorContext, shell: shell, append: append,
      replied: { [weak self] queuedID in
        guard let self, let sendID else { return }
        self.summaryDue = true
        self.deliver(.queueReplied(sendID: sendID, queuedID: queuedID))
      }
    ) { [weak self] message in
      self?.deliver(.queueRefused(text, message: message, sendID: sendID))
    }
  }

  /// A `queued` reply came, so the next summary drops its sending chip (175625).
  private var summaryDue = false

  func unqueue(_ id: String) {
    unqueueLine(id) { [weak self] message in self?.deliver(.unqueueRefused(message: message)) }
  }

  var decidesInHarness: Bool { true }

  // Every answer goes back to the pane as `.decideAnswered`: a refusal is said as
  // "Not sent: …" (`MicaTranscript.refused`), and reaches a notification's note. Never
  // resent as input: a refusal is mostly a gate someone else already answered.
  func decide(ask: String, approve: Bool) {
    decide(ask: ask, decision: approve ? .approve : .deny, answered: answered(ask))
  }

  func decideReadPass(ask: String) {
    decide(ask: ask, decision: .readPass, answered: answered(ask))
  }

  func decideFiveMinutes(ask: String) {
    decide(ask: ask, decision: .fiveMinutes, answered: answered(ask))
  }

  private func answered(_ ask: String) -> @MainActor (String?) -> Void {
    { [weak self] refusal in self?.deliver(.decideAnswered(ask: ask, refusal: refusal)) }
  }

  func decidesChoiceInHarness(ask: String) -> Bool { choiceAsk == ask }

  func decideChoice(ask: String, choice: String) {
    decide(ask: ask, choice: choice, answered: answered(ask))
  }

  var dismissesInHarness: Bool { hubOffersDismiss }

  // `dismiss(ask:)` is `HarnessSessionHandle`'s: a refusal (a stale ask) is only logged.

  var pausesInHarness: Bool { true }

  func pause() {
    call({ client, session in await client.pause(session: session) }) { [weak self] _ in
      self?.deliver(.pauseAnswered(refusal: nil))
    } refused: { [weak self] message in
      self?.deliver(.pauseAnswered(refusal: message))
    }
  }

  var unpausesInHarness: Bool { true }

  var harnessOffersUnpause: Bool { hubOffersUnpause }

  func unpause(liftStop: Bool) {
    call({ client, session in await client.unpause(session: session, liftStop: liftStop) }) {
      [weak self] _ in
      self?.deliver(.unpauseAnswered(refusal: nil))
    } refused: { [weak self] message in
      self?.deliver(.unpauseAnswered(refusal: message))
    }
  }

  /// The session's MICA until its session has ended: its conversation lock is this
  /// window's.
  var processID: pid_t? { livePID }

  override var instanceName: String { "MICA" }
  override var stillRunningRisk: String { "it may still hold its conversation." }

  override func received(_ message: HarnessMessage) {
    switch message {
    case .event(_, let payload):
      // A folder session's shells' frames ride among MICA's lines (fx-macroharness 1.92.0),
      // each a `shell-*` type MICA never sends to a watcher.
      switch SessionFrame(payload: payload) {
      case .shell(let event): deliver(.shell(event))
      case .shellSkipped: break
      case .mica(let line):
        deliver(.output(MicaMessage(line: line).map(MicaOutput.message) ?? .stray(line)))
      case .viewer, .editor: break
      }
    case .diagnostic(_, let text): deliver(.output(.diagnostic(text)))
    case .gateResolved(_, let gate): deliver(.gateResolved(gate))
    default: break
    }
  }

  /// 220501: an agent waits for the hub's answer (up to the ceiling), as the mover does,
  /// so a slow hub never shows a failure that invites a second start.
  override var failsOnTimeout: Bool { false }

  override func failed(_ text: String) { deliver(.output(.diagnostic(text))) }

  override func summaryChanged(_ summary: HarnessSessionSummary?) {
    let startedBy = StartedBy.text(for: summary)
    if startedBy != self.startedBy {
      self.startedBy = startedBy
      deliver(.startedBy(startedBy))
    }
    if summary?.roleName != role {
      role = summary?.roleName
      deliver(.role(role))
    }
    let endsItself = StartedBy.endsItselfOnCleanExit(summary)
    if endsItself != self.endsItself {
      self.endsItself = endsItself
      deliver(.endsItself(endsItself))
    }
    if summary?.progress != progress {
      progress = summary?.progress
      deliver(.agentProgress(progress))
    }
    let toolOpen = summary?.tool ?? false
    if toolOpen != self.toolOpen {
      self.toolOpen = toolOpen
      deliver(.toolCall(toolOpen))
    }
    // After `tool`: the store drops a call that isn't open, so a stale name never shows.
    let openCall = toolOpen ? summary?.openCall : nil
    if openCall != self.openCall {
      self.openCall = openCall
      deliver(.openCall(openCall))
    }
    // A summary without `home` (an older harness) leaves the row's home (from `meta.json`
    // or `cwd-changed`) as it is.
    if let home = summary?.home, home != self.home {
      self.home = home
      deliver(.home(home))
    }
    // The package and its notice (fx-microprotocol 6.11.0): no summary yet leaves the row's
    // own (from the harness's listing) as they are.
    if let summary {
      let told = PackageTold(package: summary.package, notice: summary.packageNotice)
      if told != packageTold {
        packageTold = told
        deliver(.package(told.package, notice: told.notice))
      }
      // The file it is attached to (084222): its transcript sits beside that file's view.
      let attached = AttachedFile.path(of: summary)
      if attached != self.attached {
        self.attached = attached
        deliver(.attached(attached))
      }
    }
    // No summary yet leaves the row's own star (from `meta.json`) as it is.
    if let summary, summary.isStarred != starred {
      starred = summary.isStarred
      deliver(.starred(summary.isStarred))
    }
    // The sleep choice (the asleep design, 072042; arch 041225): a file session's is its agent's.
    let awake = (summary?.agentStaysAwake ?? false, summary?.agentCanStayAwake ?? false)
    if awake != stayAwake {
      stayAwake = awake
      deliver(.stayAwake(stays: awake.0, can: awake.1))
    }
    // The summary's limit (a file session's from its agent's): a watcher that joins late
    // has it before MICA's next `limit` event.
    if summary?.agentLimitStatus != limit {
      limit = summary?.agentLimitStatus
      deliver(.limit(limit))
    }
    // The pacer's hold (macs-1): the summary stays idle and says `held`.
    if summary?.paceHold != paceHold {
      paceHold = summary?.paceHold
      deliver(.paceHold(paceHold))
    }
    // The stop (as-macs-3): pending while the turn runs, stopped at the prompt.
    if summary?.stop != stop {
      stop = summary?.stop
      deliver(.stop(stop))
    }
    // The agent's state (macs-1): maha's `status`, else scopekit's fallback from the
    // summary's fields (`agentStatus`, as `AppModel+HarnessMail` reads it; review F2). Nil
    // only with no summary yet, when the row's own fallback stands.
    if summary?.agentStatus != agentStatus {
      agentStatus = summary?.agentStatus
      deliver(.agentStatus(agentStatus))
    }
    // The emergency provider (em-macs-1): a file session's is its agent's.
    if let summary {
      let emergency = AgentEmergency(summary: summary)
      if emergency != emergencyTold {
        emergencyTold = emergency
        deliver(.emergency(emergency))
      }
    }
    // The model it runs on (023218): told as it changes; a summary without one tells nil.
    if let summary, modelTold != .some(summary.model) {
      modelTold = .some(summary.model)
      deliver(.model(summary.model))
    }
    choiceAsk = summary?.pending.flatMap { $0.choices == nil ? nil : $0.ask }
    if summary?.shells != shells {
      shells = summary?.shells
      deliver(.shells(shells))
    }
    // The summary's `workers` is not read: only shells are workers (the only shells are
    // workers design).
    let pausing = summary?.pausing ?? false
    if pausing != self.pausing {
      self.pausing = pausing
      deliver(.harnessPausing(pausing))
    }
    let canUnpause = summary?.canUnpause ?? false
    if canUnpause != self.canUnpause {
      self.canUnpause = canUnpause
      deliver(.canUnpause(canUnpause))
    }
    if summary?.dismissed != dismissed {
      dismissed = summary?.dismissed
      deliver(.dismissed(dismissed))
    }
    if summaryDue {
      summaryDue = false
      deliver(.queueSummary)
    }
    let queued = queuedLines(summary)
    guard queued != self.queued else { return }
    self.queued = queued
    deliver(.queued(queued))
  }

  override func conversationDeleted() { deliver(.conversationDeleted) }

  override func stopped() { deliver(.stopped) }

  override func ended(code: Int32?) {
    deliverEvent?(.output(.exited(code)))
    deliverEvent = nil
  }

  private func deliver(_ event: MicaChannelEvent) {
    guard !isFinished else { return }
    deliverEvent?(event)
  }
}

/// A summary's package and its notice, as `HarnessMicaChannel` last told them.
private struct PackageTold: Equatable {
  let package: String?
  let notice: AgentPackageNotice?
}
