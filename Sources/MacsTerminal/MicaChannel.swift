import Foundation
import MacroHarness
import MacsSharedCore
import MicroProtocol
import MacsModel

/// What a MICA channel reports to its pane, on the main actor, in order.
package enum MicaChannelEvent: Equatable, Sendable {
  /// One output from MICA; `.exited` is always the last event.
  case output(MicaOutput)
  /// Another watcher answered the gate named (`prompt`, `approve`, `reply`, `shell`).
  case gateResolved(String)
  /// The input was refused, and never reached MICA (another watcher answered first).
  case refused(MicaInput, message: String)
  /// The lines the harness will submit at the session's next prompts, in send order
  /// (fx-macroharness's on-idle queue, from its summary: mail's since 0.8.1, the
  /// watchers' since 0.9.0): the whole queue each time, empty once it has gone.
  case queued([MicaQueuedLine])
  /// The harness refused to queue `text` (`queue`): it never joined the queue.
  case queueRefused(String, message: String, sendID: Int?)
  /// The harness took the line `sendID` (`queue`'s `queued` reply) as entry `queuedID`.
  case queueReplied(sendID: Int, queuedID: String)
  /// A summary arrived after a `queued` reply: the sending chips that replied go (175625).
  case queueSummary
  /// The harness refused to take an entry back (`unqueue`): it sent it already, say.
  case unqueueRefused(message: String)
  /// The harness answered a `decide` for the approval `ask`: taken (nil), or refused,
  /// saying why (a gate already answered, a five-minute pass it doesn't open).
  case decideAnswered(ask: String, refusal: String?)
  /// MICA deleted the session's own conversation and is exiting (the harness's
  /// `conversation-deleted` end, fx-macroharness 1.1.0): `.exited` still follows.
  case conversationDeleted
  /// A client stopped the session (the harness's `stopped` end): `.exited` still follows.
  case stopped
  /// The harness's pause of the session is going, or not (its summary's `pausing`,
  /// fx-macroharness 1.5.0, "Pausing"): told as it changes.
  case harnessPausing(Bool)
  /// The harness answered `pause`: begun (nil), or refused, saying why. A refusal
  /// means the session isn't inactive (busy, queued, starting, paused already).
  case pauseAnswered(refusal: String?)
  /// The harness can unpause the paused session (its summary's `canUnpause`,
  /// fx-macroharness's `unpause`), or can't: told as it changes.
  case canUnpause(Bool)
  /// The harness answered `unpause`: done (nil), or refused, saying why (not paused, or
  /// already unpausing, say).
  case unpauseAnswered(refusal: String?)
  /// The ask a client dismissed the notification of (its summary's `dismissed`), or nil:
  /// told as it changes. The ask itself still waits for its answer.
  case dismissed(String?)
  /// Who started the agent, when an agent did (its summary's `starter` and `role`,
  /// fx-microprotocol 5.3.0; `StartedBy.text`), told as it changes; nil when the human did.
  case startedBy(String?)
  /// The agent's role name (its summary's `roleName`), told as it changes; nil for none or `other`.
  case role(String?)
  /// Whether an exit 0 is the agent's own `end-agent` (`StartedBy.endsItselfOnCleanExit`:
  /// a helper another agent started, not a standing one), told as it changes.
  case endsItself(Bool)
  /// The agent's own progress (its summary's `progress`, `set-progress`), told as it
  /// changes; nil when it has set none.
  case agentProgress(HarnessAgentProgress?)
  /// Whether a tool call is open while the agent works (its summary's `tool`, item 140832),
  /// told as it changes.
  case toolCall(Bool)
  /// The oldest open call the summary names (its `open_call`, item 114833), told as it
  /// changes; nil when none.
  case openCall(OpenCall?)
  /// Whether the agent is starred (its summary's `starred`, fx-microprotocol 6.5.0), told
  /// as it changes.
  case starred(Bool)
  /// Whether the agent stays awake (its summary's `stay_awake`, `/stay-awake-on`), and whether
  /// its MICA can (`can_stay_awake`); a file session's are its agent's. Told as either
  /// changes.
  case stayAwake(stays: Bool, can: Bool)
  /// The agent's home (its summary's `home`, fx-microprotocol 6.8.0, `docs/agent-home.md`),
  /// in `Workdir`'s form; told as it changes, and only when the summary names one (an
  /// older harness names none, and says nothing).
  case home(String)
  /// The agent's package and its notice (its summary's `package`, `lost`, `copy` and
  /// `clash`, fx-microprotocol 6.11.0), told as either changes; nil for an agent in the
  /// old store, or with no notice.
  case package(String?, notice: AgentPackageNotice?)
  /// The file the agent is attached to (its summary's `about`, joined with its package's
  /// folder; the agent column, 084222), from the microspace root, told as it changes; nil
  /// for a detached agent.
  case attached(String?)
  /// The usage limit stopping the agent (its summary's `limited` state and `limit`,
  /// fx-microprotocol 6.6.0; a file session's from its agent's), told as it changes; nil
  /// when not limited.
  case limit(LimitStatus?)
  /// The pacer holds the agent, idle, until a slot is free (its summary's `held`, the
  /// pace-to-quota design; macs-1), told as it changes; nil when not held.
  case paceHold(PaceHold?)
  /// The stop on the agent (its summary's `stop`, the agent-states design; as-macs-3), told
  /// as it changes; nil when there is none.
  case stop(AgentStop?)
  /// The agent's state as maha names it (its summary's `status`, the agent and worker states
  /// design; macs-1), told as it changes; nil from a maha that sends none.
  case agentStatus(AgentStatus?)
  /// The agent's emergency provider (its summary's `emergency` and `emergency_provider`, a
  /// file session's from its agent's; em-macs-1), told as either changes.
  case emergency(AgentEmergency)
  /// The model the agent runs on, its whole id (its summary's `model`, 023218), told as it
  /// changes; nil when the summary leaves it out.
  case model(String?)
  /// A folder session's shells, from its summary (fx-macroharness 1.92.0): nil while it
  /// has none (a file session's agent), `[]` before shell 1 starts.
  /// Told as it changes.
  case shells([HarnessShell]?)
  /// A frame about one of the shells: its terminal's bytes and size, a command starting
  /// or ending (fx-microprotocol 1.95.0's `docs/shells.md`).
  case shell(ShellEvent)
}

/// One entry of the harness's queue for a session, as the composer shows it.
package struct MicaQueuedLine: Equatable, Sendable, Identifiable {
  /// The harness's id for it, unique within the session (`q1`, `q2`, ...).
  package var id: String
  /// The line it submits.
  package var text: String
  /// A watcher's entry, which can be taken back; mail's can't.
  package var isWithdrawable: Bool
  /// Another client queued it (the phone, say), not this window.
  package var isFromAnotherClient: Bool
  /// The entry a `queue` with `append` adds to (scopekit's `QueuedEntries.lastAppendable`:
  /// the last watcher entry that isn't a `$` line); at most one per queue.
  package var isAppendTarget: Bool

  package init(
    id: String, text: String, isWithdrawable: Bool = false, isFromAnotherClient: Bool = false,
    isAppendTarget: Bool = false
  ) {
    self.id = id
    self.text = text
    self.isWithdrawable = isWithdrawable
    self.isFromAnotherClient = isFromAnotherClient
    self.isAppendTarget = isAppendTarget
  }
}

/// The one seam between a protocol pane and the MICA it draws: the pane decides what
/// to send and draws what comes back; the channel carries both. Two kinds:
///
/// - `DirectMicaChannel`: the pane runs MICA itself, from its launch command (today's
///   default, and every remote session)
/// - `HarnessMicaChannel`: MICA runs in the window's harness (fx-macroharness), as one
///   of its agent sessions; the pane is a watcher of it
@MainActor
package protocol MicaChannel: AnyObject {
  /// Starts MICA (or the session). Events arrive on the main actor; `.exited` comes
  /// last. Throws when nothing could be started at all; nothing is delivered then.
  func start(_ deliver: @escaping @MainActor (MicaChannelEvent) -> Void) throws
  /// One line for MICA.
  func send(_ input: MicaInput)
  /// Ends MICA (or leaves the session); the exit still arrives as `.exited`.
  func end()
  /// MICA's pid when this app is its parent, for quit to wait on; nil otherwise.
  var processID: pid_t? { get }
  /// The session's queue lives at the other end (the harness's, fx-macroharness 0.9.0),
  /// not in the pane: a line for a closed prompt goes by `queue`, and comes back as
  /// `.queued`. False for a channel that has none (the pane queues itself).
  var queuesInHarness: Bool { get }
  /// Queues a line for the session's next prompt; `.queueRefused` if it isn't.
  /// `editorContext` and `shell` ride with it, as on a `line`. `append` adds it to the
  /// queue's append target instead of making a new entry (an older harness makes one).
  /// `sendID` names the composer's sending chip, echoed on `.queueReplied` and `.queueRefused`.
  func queue(
    _ text: String, editorContext: EditorContext?, shell: String?, append: Bool, sendID: Int?)
  /// The harness's session id, for log lines; nil for a channel that has none.
  var sessionLabel: String? { get }
  /// Takes back the queued entry `id`, unsent; `.unqueueRefused` if it can't.
  func unqueue(_ id: String)
  /// The other end pauses the session (fx-macroharness 1.5.0's `pause`), not the pane
  /// with blank Enters of its own. False for a channel that can't.
  var pausesInHarness: Bool { get }
  /// Asks the other end to pause the session: `.pauseAnswered` says how it went.
  func pause()
  /// The other end unpauses the session (fx-macroharness's `unpause`); false for a
  /// channel that can't, which sends MICA's own `unpause` input instead.
  var unpausesInHarness: Bool { get }
  /// The other end offers `unpause` now (the hub's `hello` named it); only asked when
  /// `unpausesInHarness`.
  var harnessOffersUnpause: Bool { get }
  /// Asks the other end to unpause the session: `.unpauseAnswered` says how it went.
  /// `liftStop` lifts the agent's stop too (`lift_stop`, a confirmed Wake; macs-10).
  func unpause(liftStop: Bool)
  /// A frame about the session's shells (a folder session's terminal); nothing for a
  /// channel without them.
  func sendShell(_ input: ShellInput)
  /// The other end answers an approval by its ask's id (fx-macroharness `decide`),
  /// rather than the pane sending the answer as input. False for a channel that can't.
  var decidesInHarness: Bool { get }
  /// Approves or denies the approval `ask` (a plain `y` or `n`; comments go as input).
  /// Every decide's answer comes back as `.decideAnswered`.
  func decide(ask: String, approve: Bool)
  /// Answers the approval `ask` with the Chrome read pass (`HarnessDecision.readPass`, wire
  /// word `read-pass`, which the harness turns into `r`), for a gate that offered it.
  func decideReadPass(ask: String)
  /// Approves `ask` and opens MICA's five-minute pass (`HarnessDecision.fiveMinutes`, wire
  /// word `five-minutes`, which the harness turns into `5`), for a gate that offers it
  /// (`ApprovalOffer.offersFiveMinutes(command:)`).
  func decideFiveMinutes(ask: String)
  /// Answers the approval `ask` with one of the choices it offered (`MicaChoices`; the
  /// harness's `decide` with `choice`, fx-scopekit 7.5.0), never for a gate without them,
  /// and only where `decidesChoiceInHarness(ask:)`.
  func decideChoice(ask: String, choice: String)
  /// The other end has shown it knows choices for the gate `ask` (its summary's pending
  /// gate carries them): an older harness ignores `choice` and approves, so without this
  /// the choice goes as input. False for a channel that can't.
  func decidesChoiceInHarness(ask: String) -> Bool
  /// The other end can mark an ask seen (the hub's `hello` named `dismiss`). False for a
  /// channel that can't: a dismissed notification then sends nothing.
  var dismissesInHarness: Bool { get }
  /// Marks the open ask `ask` seen for every client (fx-macroharness's `dismiss`).
  func dismiss(ask: String)
}

package extension MicaChannel {
  var queuesInHarness: Bool { false }
  func queue(
    _ text: String, editorContext: EditorContext?, shell: String?, append: Bool, sendID: Int?
  ) {}
  func unqueue(_ id: String) {}
  var sessionLabel: String? { nil }
  var pausesInHarness: Bool { false }
  func pause() {}
  var unpausesInHarness: Bool { false }
  var harnessOffersUnpause: Bool { false }
  func unpause(liftStop: Bool) {}
  func sendShell(_ input: ShellInput) {}
  var decidesInHarness: Bool { false }
  func decide(ask: String, approve: Bool) {}
  func decideReadPass(ask: String) {}
  func decideFiveMinutes(ask: String) {}
  func decideChoice(ask: String, choice: String) {}
  func decidesChoiceInHarness(ask: String) -> Bool { false }
  var dismissesInHarness: Bool { false }
  func dismiss(ask: String) {}
}

/// MICA run by the pane itself: `MicaSession` over the launch command.
@MainActor
package final class DirectMicaChannel: MicaChannel {
  private let command: LaunchCommand
  /// How long `end` lets MICA wind down (it saves and exits once stdin closes) before
  /// the SIGTERM backstop.
  private let grace: Duration
  private var session: MicaSession?

  package init(command: LaunchCommand, grace: Duration) {
    self.command = command
    self.grace = grace
  }

  package func start(_ deliver: @escaping @MainActor (MicaChannelEvent) -> Void) throws {
    // Outputs arrive on the session's reader threads; the main queue keeps their order
    // (a Task per output wouldn't promise to).
    let session = MicaSession(
      executable: URL(fileURLWithPath: command.executable), arguments: command.arguments,
      environment: command.environment, currentDirectory: command.currentDirectory
    ) { output in
      DispatchQueue.main.async {
        MainActor.assumeIsolated { deliver(.output(output)) }
      }
    }
    try session.start()
    self.session = session
  }

  package func send(_ input: MicaInput) { session?.send(input) }

  /// Closing stdin is enough for MICA; SIGTERM after the grace is the backstop.
  package func end() { session?.end(grace: grace) }

  package var processID: pid_t? {
    guard let session, session.isRunning else { return nil }
    return session.processIdentifier
  }
}
