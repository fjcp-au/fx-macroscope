import AppKit
import MacroHarness
import MacsSharedCore
import MicroProtocol
import MacsModel

/// App-level things a pane reports. Delivered on the main actor. There's no "started": a
/// launch counts as running once output or a title comes back.
package enum SessionEvent: Equatable, Sendable {
  case failedToStart(reason: String)
  /// Some output arrived. Throttled by the pane, so it's an activity signal, not a data feed.
  case output
  case titleChanged(String)
  /// The session's activity, stated by the pane itself as the enum it decoded off the
  /// wire (protocol panes: MICA's `title` plus its open gates) — the store carries it
  /// directly instead of re-parsing a composed title. Nil when the session has none
  /// (before the first statement).
  case activityChanged(MicaActivity?)
  /// The shell reported its working directory (OSC 7, via MACS's ZDOTDIR shim); the
  /// path is percent-decoded and host-stripped. Shells report it every prompt.
  case directoryChanged(String)
  /// A MICA session's conversation working directory changed (`cwd-changed`, after every
  /// conversation announcement and on every `cd`), in `Workdir`'s form: `.` or `docs`.
  case workdirChanged(String)
  /// A MICA session's home (`cwd-changed`'s `home`, or its summary's; fx-microprotocol
  /// 6.8.0): where its row sits between turns.
  case homeChanged(String)
  /// A MICA session's package and its notice (its summary's): where its row sits, and the
  /// notice its title says.
  case packageChanged(String?, notice: AgentPackageNotice?)
  /// The file a MICA session's agent is attached to (its summary's `about`, from the
  /// microspace root; 084222): its transcript sits beside that file's view. Nil when
  /// detached.
  case attachedChanged(String?)
  /// MICA announced its current conversation (OSC 775 `convo=<id>`, `announceConversation`).
  /// Fires on session start and on /new-convo, /switch-convo and /rename-convo. A
  /// protocol session also carries the conversation's `stamp` (protocol 2), the
  /// unambiguous name a relaunch uses; nil from a terminal.
  case conversationChanged(String, stamp: String? = nil)
  /// A desktop notification arrived (OSC 777 `notify;<title>;<body>`, MICA's
  /// `console.notify`): what MICA said it wants, verbatim. The title MICA sends is
  /// redundant with the row — `[MICA] <microspace> (<conversation>)` — so the body is
  /// the payload that matters.
  case notificationReceived(title: String, body: String)
  /// Who started the agent, when an agent did (`StartedBy.text`, from its summary's
  /// `starter` and `role`): the row's and the header's "started by"; nil when the human did.
  case startedBy(String?)
  /// The agent's role name, for the list's Role column; nil for none or `other`.
  case role(String?)
  /// Whether an exit 0 is the agent's own `end-agent` (a helper another agent started, not
  /// a standing one): its row then goes inactive on that exit, as a Stop makes it.
  case endsItself(Bool)
  /// The agent's own progress (its summary's `progress`, `set-progress`): the row's and
  /// the header's still bar; nil when it has set none.
  case agentProgress(HarnessAgentProgress?)
  /// Whether a tool call is open while the agent works (its summary's `tool`, item 140832):
  /// the row's sparkle ticks once it has run a second.
  case toolCall(Bool)
  /// The oldest open call the summary names (its `open_call`, item 114833), told as it changes.
  case openCall(OpenCall?)
  /// Whether the agent is starred (its summary's `starred`): the row's star and its place.
  case starred(Bool)
  /// Whether the agent stays awake (its summary's `stay_awake`, item 013528): the row's mark.
  case staysAwake(Bool)
  /// MICA deleted the session's own conversation (`/delete-convo` on the current one,
  /// under fx-macroharness 1.1.0): the session is ending, and its row should go rather
  /// than end. The pane's `.exited` follows.
  case conversationDeleted
  /// Another client stopped the session (the harness's `stopped` end: the phone's
  /// close, say): it ends as this app's Stop ends it, its conversation's row inactive
  /// rather than exited. The pane's `.exited` follows, and is stale.
  case stopped
  /// The account's usage limits, as a protocol session reported them (`usage-limits`):
  /// for the app's gauge (`UsageState`), not the session's.
  case usageLimits(MicaUsageLimits)
  /// The account's extra usage, as a protocol session reported it (`usage-spend`,
  /// fx-microprotocol 6.9.0): for the gauge's Extra usage row (`UsageState.spend`).
  case usageSpend(UsageSpend)
  /// Whether the provider a protocol session now uses reports usage figures (its
  /// `provider-changed`, fx-microprotocol 1.109.0): the gauge's placeholder says so.
  case providerReportsUsage(Bool)
  /// The usage limit stopping the agent (MICA's `limit` event, fx-microprotocol 6.6.0): the
  /// row reads Limited while it is at its prompt; nil when the limit lifts.
  case limitChanged(LimitStatus?)
  /// The size of the agent's last request and the recommended maximum per call (the
  /// transcript's `contextTokens` and `contextMaxTokens`, from `prompt` and
  /// `context-status`, 004435): the row warns when the first is above the second.
  /// `estimate` (175632): the figures are the harness's starting estimate, not a real call's.
  case contextChanged(tokens: Int?, maxTokens: Int?, estimate: Bool = false)
  /// The pacer holds the agent until a slot is free (its summary's `held`; macs-1): the row
  /// reads `Waiting for a slot`, neutral, while it is at its prompt; nil when released.
  case paceHoldChanged(PaceHold?)
  /// The stop on the agent (its summary's `stop`; as-macs-3): pending, a working row says it
  /// is held after this turn; stopped, the row reads Held. Nil when there is none.
  case stopChanged(AgentStop?)
  /// The agent's state as maha names it (its summary's `status`; macs-1): the row's icon and
  /// State column read it. Nil from a maha that sends none, when the fallback stands.
  case agentStatusChanged(AgentStatus?)
  /// The agent's emergency provider (em-macs-1): the row's badge and menu item, and the
  /// gauge's count.
  case emergencyChanged(AgentEmergency)
  /// The model the agent runs on, its whole id (023218): the list's Model column.
  case modelChanged(String?)
  /// The provider's label, the account and the tier, as the pane's transcript holds them
  /// after a `provider-changed` (110823): the list's Provider and Model columns.
  case providerTierChanged(provider: String?, account: String?, tier: String?)
  /// A client dismissed the notification of the session's open ask (its summary's
  /// `dismissed` names it, fx-macroharness's `dismiss`): seen, though still unanswered.
  /// Told only when it is the open ask; a stale one is never told.
  case askDismissed
  /// An approval's card was answered in the pane (a button, or the `y`, `n`, `5` or `r`
  /// keys), with the answer given and the open ask's id, when it has one: logged.
  case approvalClicked(answer: String, ask: String?)
  /// MICA refused to start (ae-macs-1): it exited failing before it announced a
  /// conversation, saying why (`StartRefusal.message`). Told just ahead of its `exited`.
  case startRefused(String)
  /// The agent opened a viewer of `path` (its `file-view`, MICA's `open-file-viewer`), live,
  /// not replayed from its history: it shows beside the agent's transcript (044225).
  case openedViewer(path: String)
  case exited(code: Int32?)
}

/// The app's pane CONTRACT: everything outside `Terminal/` talks to panes only through
/// this protocol — a session's lifecycle, the events it reports, what the app asks of it —
/// with the pane beneath it: `ProtocolPane`, MICA's native transcript over the JSONL
/// protocol (the old terminal pane went with item 163131). The protocol keeps the app
/// apart from the app module's pane, and lets the tests put a fake in its place.
///
/// A protocol, not a base class: the pane lives in the app module, and a `package`
/// class can't be subclassed across modules. Each conformer holds the shared state
/// itself: the event hook, the running flag, the activity throttle and the channel
/// maker.
@MainActor
package protocol SessionPane: AnyObject {
  /// The events the app tracks: rows, attention, notifications, saves, the phone.
  var onEvent: ((SessionEvent) -> Void)? { get set }
  /// The view to embed. Owned by the pane; the UI just hosts it.
  var view: NSView { get }
  /// The view to embed in one window (macs-17, 140335): a pane that draws in many windows
  /// (`drawsInManyWindows`) gives each window a view of its own, on the one session; any
  /// other gives `view`, whichever window asks. Nil asks for `view`.
  func view(in window: UUID?) -> NSView
  /// Whether each window can draw the pane at once, each in a view of its own: a
  /// transcript can, a terminal (one emulator on one process) can't.
  var drawsInManyWindows: Bool { get }
  /// The window has closed: the view it had goes.
  func dropView(in window: UUID)
  /// A holder (a deck, a column) shows or hides `view`, the view of the pane it holds;
  /// a holder that lets the view go says false. Each view is shown while a holder shows
  /// it (macs-17), so one window hiding its view never hides another's.
  func setShown(_ shown: Bool, view: NSView, by holder: AnyObject)
  /// The pane flips it in `start` and on exit; the app only reads it.
  var isRunning: Bool { get set }
  /// The throttled `.output` emitter — activity pulses, not a data feed. One per pane:
  /// the interval is the pane's choice (tests pass 0 to get events at once).
  var throttle: ActivityThrottle { get }
  /// Where a MICA pane's next `start` reaches MICA: when set, through the channel it
  /// makes (the window's harness, `WindowHarness`); when nil, by running the launch
  /// command itself. Set by the app before each start.
  var agentChannel: (@MainActor () -> any MicaChannel)? { get set }
  /// The harness session the pane watches, while its channel is one of the window's
  /// harness (`HarnessMicaChannel`): what the window's focus names.
  /// Opaque to this module (the handle class is the app's); the app reads it as `harness`.
  /// Nil for a pane that runs its process itself.
  var harnessHandle: AnyObject? { get }

  func start(_ command: LaunchCommand)
  /// Keystrokes for the pane's process, as a keyboard would deliver them.
  func send(_ text: String)
  /// A line from MACS itself in the pane's history (a transcript's status line), e.g.
  /// why it relaunched the session. A terminal has nowhere honest to put it: no-op.
  func note(_ text: String)
  /// The pane back to its initial state — history cleared — before relaunching a pane
  /// whose view is reused.
  func reset()
  /// The view was just embedded in the window (`PaneDeck`): a selection in the
  /// sidebar, a window's first appearance, a switch back. A terminal takes the keyboard
  /// itself; a transcript hands it to the composer inside its SwiftUI host.
  func viewDidEmbed()
  func resize(columns: Int, rows: Int)
  func terminate()
  /// The pid of the pane's running process, or nil when none is running — what quit
  /// waits on (and SIGKILLs if it lingers) so nothing outlives the app (`ChildReaper`).
  var processID: pid_t? { get }
  /// The pane's whole history as plain text — the phone's screen view. Nil when the
  /// pane keeps none (the fakes in tests).
  var historyText: String? { get }
  /// The local directory the session runs in, when there is one: what relative file
  /// paths in a transcript resolve against (tool-row file links). Nil for panes without
  /// a directory (a remote session, the fakes in tests).
  var baseURL: URL? { get }
}

package extension SessionPane {
  func view(in window: UUID?) -> NSView { view }
  var drawsInManyWindows: Bool { false }
  func dropView(in window: UUID) {}
  func setShown(_ shown: Bool, view: NSView, by holder: AnyObject) {}
  var harnessHandle: AnyObject? { nil }
  func note(_ text: String) {}
  func viewDidEmbed() {}
  var processID: pid_t? { nil }
  var historyText: String? { nil }
  var baseURL: URL? { nil }
}

/// Creates panes; the app uses `PaneFactory`, tests use a fake.
@MainActor
package protocol SessionPaneFactory {
  /// A MICA session's pane: its transcript.
  func makePane() -> SessionPane
}
