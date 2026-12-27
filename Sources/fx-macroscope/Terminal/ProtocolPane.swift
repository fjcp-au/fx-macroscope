import AppKit
import MacroHarness
import MacsSharedCore
import MicroProtocol
import Observation
import MacsModel
import MacsTerminal

/// A protocol session's pane: MICA run bare (the protocol core — no flags, MICA 1.46.0)
/// behind `MicaSession`, its transcript drawn natively (the view its maker hands it,
/// `FolderPaneView` in the app) instead of a terminal. To the rest of the app it is a pane like any other — the same
/// `SessionPane` events, so rows, attention, notifications, restart, saves and the
/// phone all work unchanged:
///
/// - Its activity stated directly, as the enum the transcript decoded (`title` events
///   plus the open gates) — `activityChanged`, never a composed title to re-parse.
///   The conversation ID travels separately, via `.conversationChanged`.
/// - `.notificationReceived` when MICA opens an approval or a question, worded as MICA's
///   own notification (OSC 777 in a terminal): `approve? <command>`, `question: <text>`.
/// - `.conversationChanged`, `.output` (throttled), `.exited`, `.failedToStart`.
///
/// MICA's `shell` gate (a `$`/`$$` line) is answered here: the pane runs the line
/// itself (`LaunchCommand.shellEscape`: zsh locally, ssh for a remote session), draws
/// it through the same `shell-*` messages MICA used to send for its own run, and
/// answers with the output and exit code (4 Nov). MICA never runs the human's line.
///
/// Keystrokes from `send(_:)` — the phone's Send, Approve and keys — are read as what
/// they would mean at a terminal (`MicaTranscript.input(forKeystrokes:)`).
///
/// MICA is reached through a `MicaChannel`: run here from the launch command
/// (`DirectMicaChannel`), or, when the app sets `agentChannel`, as a session of the
/// window's harness (`HarnessMicaChannel`), where this pane is one watcher. The pane
/// draws and answers the same either way. Through the harness, the session's queue is
/// the harness's (fx-macroharness 0.9.0), so the Mac and the phone see one: a line for
/// a closed prompt is `queue`d there, a message that lost the race to the prompt
/// (another watcher answered first) is queued too, and the composer shows the
/// harness's entries in place of its own.
@MainActor
final class ProtocolPane: NSObject, SessionPane {
  var onEvent: ((SessionEvent) -> Void)?
  var isRunning = false
  let throttle: ActivityThrottle
  var agentChannel: (@MainActor () -> any MicaChannel)?

  private(set) var transcript = MicaTranscript()
  /// What the window's harness will send at this session's next prompts (its on-idle
  /// queue): the watchers' lines (fx-macroharness 0.9.0), then mail's "check your
  /// macromail" (0.8.1). Shown as the composer's queue on the harness path; the harness
  /// sends them, never this pane.
  let harnessQueue = HarnessQueueLines()
  /// The lines sent to the harness's queue that its summary doesn't list yet (175625).
  let queuedSendLog = QueuedSendLog()
  /// Seconds before a sending chip says "sending (slow)": set at launch from
  /// `[macroscope] composer-slow-after`, which has no built-in value (nil: no slow state).
  static var slowAfter: TimeInterval?
  /// The rows of lines sent at the prompt that the harness never filed (item 112602): its
  /// session ended, or the conversation changed, before their echo. Their rows say so.
  let unsent = UnsentRows()
  /// How the transcript is shown, Rendered (the rows) or As Text (`PlainTranscriptController`):
  /// per agent, held in memory only, so a relaunch shows Rendered again (S9, F3).
  let transcriptView = TranscriptViewModeState()
  var transcriptViewMode: TranscriptViewMode {
    get { transcriptView.mode }
    set { if transcriptView.mode != newValue { transcriptView.mode = newValue } }
  }
  /// Whether the transcript's Text view wraps its lines (View › Wrap Lines): off at first,
  /// kept by the agent's `layoutKey` across relaunches (`LineWrapStore`).
  let transcriptWrap = LineWrapChoice(.transcriptText)
  var transcriptWraps: Bool {
    get { transcriptWrap.wraps(key: layoutKey?()) }
    set { transcriptWrap.set(newValue, key: layoutKey?()) }
  }
  /// Whether the rendered transcript wraps its long lines (View › Wrap Lines, item 125257):
  /// on at first; off, code blocks, tables and long paths scroll sideways. Kept as the Text
  /// view's is.
  let renderedWrap = LineWrapChoice(.transcriptRendered)
  var renderedWraps: Bool {
    get { renderedWrap.wraps(key: layoutKey?()) }
    set { renderedWrap.set(newValue, key: layoutKey?()) }
  }

  /// How the transcript's file paths and its "Opened a viewer: …" lines reach the
  /// window's viewers; set by the app, nil in a pane with none.
  var viewerLinks: ViewerLinks?
  /// The session's microspace's focused editor or viewer: the composer's chip, and the
  /// message's editor context (v1.103.0); set by the app, nil in a pane with none.
  var editorFocus: EditorFocus?
  /// The session's title, as its row shows it, for the bar over the transcript
  /// (its `ConversationColumnHeader`); set by the app before the view is first built, nil
  /// in a pane with no session (the header is then blank).
  var panelTitle: (@MainActor () -> String)?
  /// The session's icon, as its row shows it, for the same header; nil in a pane with no
  /// session (the agent's icon is drawn).
  var panelSymbol: (@MainActor () -> String?)?
  /// The agent's own progress (`set-progress`), for the same bar; nil when it has set
  /// none, or in a pane with no session.
  var panelProgress: (@MainActor () -> HarnessAgentProgress?)?
  /// The oldest open tool call the agent's summary names (`open_call`, item 114833), for the
  /// transcript's working line ("Running NAME…"); nil when none, or in a pane with no session.
  var openCall: (@MainActor () -> OpenCall?)?
  /// The agent's home as the header shows it ("Home: $/x/"), when it isn't the default
  /// (macs-7); nil otherwise, or in a pane with no session.
  var panelHome: (@MainActor () -> String?)?
  /// What the agent will start with, as the harness last said (054643), for the composer's
  /// dimmed `Starts on …` line: a folder agent's from its row, a file agent's from its
  /// file's summary. Nil in a pane with no session, or when the harness sent none.
  var startsWith: (@MainActor () -> HarnessStartsWith?)?
  /// The macrospace's `[macroscope] send-editor-context` (macs-5): messages carry the open
  /// editor or viewer only when on. Set by the app; off in a pane it hasn't set.
  var sendsEditorContext: @MainActor () -> Bool = { false }
  /// The attached file's editor context (084231, 103935): the cursor and the selection of
  /// the editor of the file the agent is attached to, while it is shown, else nil
  /// (`AppModel.ownFileContext`). Set by the app for every agent's pane, read from the
  /// store each time; it goes on every message, whatever `sendsEditorContext` says.
  var ownFileContext: (@MainActor () -> EditorContext?)?
  /// Whether a message may carry the editor context the composer gives it: its attached
  /// file's always, any other as `sendsEditorContext` says.
  private var takesEditorContext: Bool { ownFileContext?() != nil || sendsEditorContext() }
  /// The header's pop-out (macs-4 part 3, D5; 102328): Open Panel in New Window, for the
  /// window whose panels draw it; nil when it can't go into one (no session, a shell
  /// outside the harness).
  var panelPopOut: (@MainActor (_ panels: WindowPanels?) -> (() -> Void)?)?
  /// What the agent's arrangement, Columns or Tabs, is remembered by (`LayoutBook`):
  /// its microspace and its conversation's stamp, read from the app's observable state so
  /// a view sees the key arrive; set by the app, nil in a pane with no session, and nil
  /// until the conversation is known.
  var layoutKey: (@MainActor () -> AgentLayoutKey?)?
  /// The agent's own background colour (item 073538), read from the app's observable state
  /// so a view sees it arrive with the stamp; nil without one, and in a pane with no session.
  var agentColor: (@MainActor () -> WindowColor.Name?)?
  /// Which of the agent's tabs is in front in Tabs (S9 part B): in memory only, the
  /// conversation at first.
  let panelFront = PanelFront()
  /// The agent's id in the window, its `Session.ID`: its shells' places
  /// (`ShellPlace.owner`). Set by the app.
  var agentID: UUID?
  /// Which call the agent's Tool Calls pane shows (item 131708, macs-2): picked from the
  /// transcript, else the latest.
  let toolCallsPick = ToolCallsPick()
  /// A tool line's click or its Show Call Details: shows its call (the tool row's entry id)
  /// in the agent's Tool Calls pane. Set by the app; nil in a pane with no agent, where
  /// neither is offered.
  var showCallDetails: (@MainActor (Int) -> Void)?
  /// The working row's click or its Show Model Output (094509): shows Model Output in the
  /// agent's detail panel. Set by the app, like `showCallDetails`.
  var showModelOutput: (@MainActor () -> Void)?
  /// The panels of the window that has the pane's own view (`view`, the first window's),
  /// for its slots' tabs: handed over by `PaneDeck.show`, so a pane moved to another window
  /// gets that window's on its next showing. What `AgentPanels.folder(_:)` reads; a folder
  /// pane's view keeps them too (`FolderPaneView.windowPanels`).
  var windowPanels: WindowPanels? {
    get { panelFront.window }
    set {
      if panelFront.window !== newValue { panelFront.window = newValue }
      (hostingView as? FolderPaneView)?.windowPanels = newValue
    }
  }

  /// Hands `view` its window's panels: the pane's own view's go on the pane too
  /// (`windowPanels`); every other window's view (macs-17) keeps its own, so two windows
  /// showing the agent never overwrite each other's (002410).
  func setWindowPanels(_ panels: WindowPanels?, for view: NSView) {
    if view === hostingView {
      windowPanels = panels
    } else {
      (view as? FolderPaneView)?.windowPanels = panels
    }
  }

  /// The panels of the window `view` draws in.
  func windowPanels(of view: NSView) -> WindowPanels? {
    (view as? FolderPaneView)?.windowPanels ?? (view === hostingView ? windowPanels : nil)
  }
  /// The agent's shells (v1.105.0; sidebar rows since macs-9): the shells the harness runs
  /// for this session. Empty, and not a folder session, until the session's summary
  /// lists shells. The app sets where a reveal shows a shell and what a shell's end
  /// empties (`onReveal`, `onGone`).
  let shells = FolderShells()

  /// Said in place of the composer's placeholder when no message can be sent at all: an
  /// orphaned file conversation's "readable, not startable". Nil for every other pane.
  var composerNote: String?

  /// The session's queue is the harness's, not the transcript's.
  var queuesInHarness: Bool { channel?.queuesInHarness ?? false }
  /// The composer's unsent text, kept here so it outlives the composer view when the
  /// human switches sessions and back (the human, 21 Oct). In memory only. Observable, so the
  /// composer shows a draft set from elsewhere (a refused message back).
  var draft: String {
    get { composerDraft.text }
    set { if composerDraft.text != newValue { composerDraft.text = newValue } }
  }
  let composerDraft = ComposerDraft()

  /// Parks `text` for the session's next prompt: in the harness's queue on the harness
  /// path (shown once its summary lists it), else in the transcript's. False when there
  /// is nothing to queue for: an empty line, an ended session, or (the transcript's) MICA
  /// already at its prompt.
  ///
  /// On the harness path, while an entry can take it (`appendTarget`), the line is added
  /// to that entry, unless `asNew` (⌥Return) or it is a `$` line, which always goes alone.
  @discardableResult
  func queue(_ text: String, editorContext: EditorContext? = nil, asNew: Bool = false) -> Bool {
    guard let channel, channel.queuesInHarness else { return transcript.enqueue(text) }
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard isRunning, !trimmed.isEmpty else { return false }
    // As a line sent at the prompt: the editor context the chip shows, and the shell a
    // `$` line names (the harness hands both to MICA's `line`).
    let extras = transcript.queuedLineFields(
      trimmed, editorContext: EditorContextSetting.allowed(editorContext, on: takesEditorContext),
      shell: shells.lineShell)
    let append = !asNew && appendTarget != nil && extras.shell == nil
      && trimmed != "$" && !trimmed.hasPrefix("$ ")
    // The sending chip shows from Enter until the first summary after the harness's reply
    // (104258's design); the field clears at once either way (175625).
    let sendID = transcript.addQueuedSend(
      text: trimmed, appendTarget: append ? appendTarget?.id : nil)
    queuedSendLog.began(sendID)
    if let slowAfter = Self.slowAfter {
      Task { @MainActor [weak self] in
        try? await Task.sleep(for: .seconds(slowAfter))
        self?.transcript.tickQueuedSends(slowAfter: slowAfter)
      }
    }
    channel.queue(
      trimmed, editorContext: extras.editorContext, shell: extras.shell, append: append,
      sendID: sendID)
    return true
  }

  /// The text a refused or put-back send gave back (`returnedText`) goes ahead of the draft,
  /// unless it is the one already seen (`id`).
  private func adoptReturnedText(after id: Int?) {
    guard let returned = transcript.returnedText, returned.id != id else { return }
    draft = draft.isEmpty ? returned.text : returned.text + "\n" + draft
  }

  /// A click on a "not sent" chip: its text comes back to the composer.
  func putBackQueuedSend(_ id: Int) {
    let before = transcript.returnedText?.id
    transcript.putBackQueuedSend(id)
    adoptReturnedText(after: before)
  }

  /// The harness's queued entry a line sent now would be added to (Return), with ⌥Return
  /// queueing a new one instead; nil when there is none, or the queue isn't the harness's.
  var appendTarget: MicaQueuedLine? {
    guard queuesInHarness else { return nil }
    return harnessQueue.lines.last { $0.isAppendTarget }
  }

  /// Takes a watcher's entry back from the harness's queue, unsent (the ✕ on its chip).
  func withdraw(_ entry: MicaQueuedLine) {
    guard entry.isWithdrawable else { return }
    channel?.unqueue(entry.id)
  }

  /// Sent messages, most recent last — the composer's ↑/↓ walks it shell-style. In
  /// memory only, per session, like the draft; the phone keeps its own ways.
  private(set) var history: [String] = []
  /// Where ↑/↓ has walked to, else nil (not navigating). `history.count` would mean
  /// back on the draft, which is represented as nil again.
  var historyIndex: Int? {
    didSet { if historyIndex == nil { draftBeforeWalk = nil } }
  }
  /// The half-typed message as it was when ↑ entered the walk: the walk's bottom entry,
  /// which ↓ past the newest gives back unchanged. Kept apart from `draft`, which
  /// follows the field and so holds whichever history entry is showing.
  private(set) var draftBeforeWalk: String?

  /// The composer's ↑/↓ over `history`, shell-style: ↑ enters the walk at the newest
  /// sent message and steps back, ↓ steps forward and returns to the draft at the end;
  /// further ↑ at the oldest holds there. Entering the walk sets the draft aside, since
  /// the field (and `draft` with it) then shows the entries; ↓↓ comes home to it as it
  /// was. An edit to an entry while walking doesn't disturb the walk. Returns nil when
  /// the key belongs to the field: an empty history, or ↓ while not navigating.
  func walkHistory(up: Bool) -> String? {
    if up {
      guard !history.isEmpty else { return nil }
      if let index = historyIndex, index > 0 {
        historyIndex = index - 1
      } else if historyIndex == nil {
        historyIndex = history.count - 1
        draftBeforeWalk = draft
      }
      return history[historyIndex ?? 0]
    }
    guard let index = historyIndex else { return nil }
    guard index + 1 < history.count else {
      let saved = draftBeforeWalk ?? draft
      historyIndex = nil
      return saved
    }
    historyIndex = index + 1
    return history[index + 1]
  }

  private var channel: (any MicaChannel)?
  var harnessHandle: AnyObject? { channel }
  /// The launch the session runs from, so the pane can expose its directory and run a
  /// `$` line where MICA runs. Set by `start`; tests set it directly.
  var launchCommand: LaunchCommand?
  /// The session's diagnostics until it announces a conversation: an exit before then,
  /// failing, is a refused start (ae-macs-1), said in the transcript and told the app.
  private(set) var startRefusal = StartRefusal()

  /// The `$`/`$$` line running for MICA's open `shell` gate, if any.
  private var escape: (any ShellEscapeRun)?

  /// Starts a `$` line's run, delivering its events from any thread: the real
  /// `ShellEscape` by default; tests substitute their own.
  var startEscape:
    (LaunchCommand.EscapeLaunch, @escaping @Sendable (ShellEscape.Event) -> Void) throws
      -> any ShellEscapeRun = { launch, deliver in
        let command = launch.command
        let escape = ShellEscape(
          executable: command.executable, arguments: command.arguments,
          environment: command.environment, currentDirectory: command.currentDirectory,
          input: launch.input, reportMarker: launch.reportMarker, deliver: deliver)
        try escape.start()
        return escape
      }
  /// Which launch the current session is: outputs of an earlier one (a restart's dying
  /// process) are dropped.
  private var sessionToken = UUID()
  /// The activity last reported, so an unchanged one isn't re-sent.
  private var reportedActivity: MicaActivity?
  /// How long `terminate` lets MICA wind down (it saves and exits once stdin closes)
  /// before the SIGTERM backstop.
  private let grace: Duration

  /// Makes the view that draws this pane. Handed in by whoever makes the pane (App's
  /// `PaneFactory` makes a `FolderPaneView`), so Terminal never names a view; tests
  /// that never show the pane get an empty one.
  private let makeView: @MainActor (ProtocolPane) -> NSView

  init(
    activityInterval: TimeInterval = 1, grace: Duration = .seconds(3),
    makeView: @escaping @MainActor (ProtocolPane) -> NSView = { _ in NSView() }
  ) {
    self.grace = grace
    self.makeView = makeView
    throttle = ActivityThrottle(interval: activityInterval)
    super.init()
  }

  /// Built once and kept: a fresh hosting view per read rebuilt the whole transcript on
  /// every SwiftUI update of the detail column (the v1.21.2 session-switch regression).
  private lazy var hostingView: NSView = makeView(self)

  /// What the pane's views do when the app drops the pane (`closeViews`).
  private var closeHandlers: [() -> Void] = []

  /// A view of this pane asks to tear down when the pane goes.
  func onCloseViews(_ handler: @escaping () -> Void) { closeHandlers.append(handler) }

  /// The app dropped the pane (closed, stopped, deleted, replaced by a restart): its views
  /// tear down, so the transcript saves its reading place. Once.
  func closeViews() {
    let handlers = closeHandlers
    closeHandlers = []
    handlers.forEach { $0() }
  }

  /// Whether a deck shows this pane, and which of its views; observed by those views only
  /// (`FolderPaneView`), so a switch redraws just what reads it.
  let visibility = PaneVisibility()

  var view: NSView { hostingView }

  /// The window that has `hostingView` (macs-17): the first to ask for a view; nil until
  /// one asks, or once that window has closed.
  private var hostWindow: UUID?
  /// Every other window's own view of the pane, made as the first is (`makeView`): each
  /// window draws the one transcript, so two windows showing the agent stay in step on
  /// its content.
  private var windowViews: [UUID: NSView] = [:]
  /// Which view each holder (a deck, a column) shows now, by the holder: the pane counts
  /// as shown while any view is, and each view as shown while a holder shows it.
  private var showing: [ObjectIdentifier: Showing] = [:]

  /// A holder's shown view; a holder gone without saying is dropped. A class, not a struct:
  /// Swift 6.4's debug builds crash on `showing[key]?.view` for a missing key when the value
  /// is a struct holding a weak reference ("Weak reference loaded from … not in the weak
  /// references table").
  private final class Showing {
    weak var holder: AnyObject?
    let view: ObjectIdentifier

    init(holder: AnyObject, view: ObjectIdentifier) {
      self.holder = holder
      self.view = view
    }
  }

  /// An agent is shown in one window at a time (085219, back to 222005): the other windows
  /// show a placeholder with a button that brings that window forward.
  /// A variable so the tests of the many-window machinery (`view(in:)`, `dropView(in:)`)
  /// can turn it on; the app leaves it off (211250).
  var drawsInManyWindows = false

  func view(in window: UUID?) -> NSView {
    guard let window, drawsInManyWindows else { return hostingView }
    if let made = windowViews[window] { return made }
    if hostWindow == nil || hostWindow == window {
      hostWindow = window
      return hostingView
    }
    let made = makeView(self)
    windowViews[window] = made
    return made
  }

  func dropView(in window: UUID) {
    if hostWindow == window {
      hostWindow = nil
      forget(hostingView)
      // The closed window's panels go with it, until another window takes the view.
      windowPanels = nil
      return
    }
    guard let gone = windowViews.removeValue(forKey: window) else { return }
    forget(gone)
    (gone as? FolderPaneView)?.tearDown()
    gone.removeFromSuperview()
  }

  func setShown(_ shown: Bool, view: NSView, by holder: AnyObject) {
    let key = ObjectIdentifier(holder)
    let id = ObjectIdentifier(view)
    // Before the insert: a new holder may reuse a gone one's identifier.
    showing = showing.filter { $0.value.holder != nil }
    if shown {
      showing[key] = Showing(holder: holder, view: id)
    } else if showing[key]?.view == id {
      showing[key] = nil
    }
    publishShown()
  }

  /// No holder shows `view` any more: its window has closed.
  private func forget(_ view: NSView) {
    let id = ObjectIdentifier(view)
    showing = showing.filter { $0.value.holder != nil && $0.value.view != id }
    publishShown()
  }

  private func publishShown() {
    let views = Set(showing.values.map(\.view))
    if visibility.shownViews != views { visibility.shownViews = views }
    setVisible(!views.isEmpty)
  }

  func start(_ command: LaunchCommand) {
    guard !isRunning else { return }
    isRunning = true
    reportedActivity = nil
    historyIndex = nil
    pauseBlanksLeft = 0
    pauseAsked = false
    harnessPausing = false
    unpauseAsked = false
    harnessCanUnpause = false
    dismissedAsk = nil
    launchCommand = command
    startRefusal = StartRefusal()
    stopEscape()
    transcript.started()
    forgetClosedApprovalComment()
    shells.reset()
    shells.send = { [weak self] input in self?.channel?.sendShell(input) }
    shells.workingDirectory = { [weak self] in self?.baseURL?.path }
    let token = UUID()
    sessionToken = token
    pendingDecides = [:]
    let channel = agentChannel?() ?? DirectMicaChannel(command: command, grace: grace)
    self.channel = channel
    do {
      try channel.start { [weak self] event in
        guard let self, self.sessionToken == token else { return }
        self.receive(event)
      }
    } catch {
      isRunning = false
      self.channel = nil
      let reason = "\(command.executable): \(error.localizedDescription)"
      transcript.apply(.diagnostic(reason))
      transcript.apply(.exited(nil))
      onEvent?(.failedToStart(reason: reason))
    }
  }

  /// One event from the channel: an output, another watcher's answer, or a refusal.
  func receive(_ event: MicaChannelEvent) {
    // A refusal or a withdrawal can drop a row marked unsent.
    defer {
      pruneUnsent()
      forgetClosedApprovalComment()
    }
    switch event {
    case .output(let output): receive(output)
    case .gateResolved(let gate):
      transcript.gateResolved(gate)
      reportActivity()
    case .queued(let lines):
      harnessQueue.lines = lines
      // The session came back: sends the drop left as "not sent" settle by what the queue
      // and the transcript hold now (design, "Reconnect").
      if transcript.queuedSends.contains(where: { $0.state == .notSent }) {
        let before = transcript.returnedText?.id
        transcript.queuedSendsReconnected(
          queueTexts: lines.filter(\.isWithdrawable).map(\.text), fieldIsEmpty: draft.isEmpty)
        adoptReturnedText(after: before)
      }
    case .queueReplied(let sendID, let queuedID):
      transcript.queuedSendReplied(sendID, queuedID: queuedID)
      queuedSendLog.replied(sendID, queuedID: queuedID)
    case .queueSummary:
      let gone = transcript.queuedSends.filter(\.replied).map(\.id)
      transcript.queuedSendsSummary()
      for id in gone { queuedSendLog.settled(id, session: channel?.sessionLabel, outcome: "queued") }
    case .queueRefused(_, let message, let sendID?):
      // The chip goes, the transcript says why, and the text comes back once.
      let before = transcript.returnedText?.id
      transcript.refusedQueuedSend(sendID, message: message)
      adoptReturnedText(after: before)
      queuedSendLog.settled(sendID, session: channel?.sessionLabel, outcome: "refused")
    case .queueRefused(let text, let message, nil):
      // It never joined the queue: back in the field, as a refused message comes back.
      transcript.refused(.line(text), message: message)
      draft = draft.isEmpty ? text : text + "\n" + draft
    case .unqueueRefused(let message):
      transcript.note("Not taken back: \(message).")
    case .decideAnswered(let ask, let refusal):
      decideAnswered(ask: ask, refusal: refusal)
    case .conversationDeleted:
      onEvent?(.conversationDeleted)
    case .stopped:
      onEvent?(.stopped)
    case .startedBy(let text):
      onEvent?(.startedBy(text))
    case .role(let role):
      onEvent?(.role(role))
    case .endsItself(let endsItself):
      onEvent?(.endsItself(endsItself))
    case .agentProgress(let progress):
      onEvent?(.agentProgress(progress))
    case .toolCall(let open):
      onEvent?(.toolCall(open))
    case .openCall(let call):
      onEvent?(.openCall(call))
    case .starred(let starred):
      onEvent?(.starred(starred))
    case .stayAwake(let stays, let can):
      staysAwake = stays
      canStayAwake = can
      onEvent?(.staysAwake(stays))
    case .home(let home):
      onEvent?(.homeChanged(home))
    case .package(let package, let notice):
      onEvent?(.packageChanged(package, notice: notice))
    case .attached(let path):
      onEvent?(.attachedChanged(path))
    case .limit(let limit):
      onEvent?(.limitChanged(limit))
    case .paceHold(let hold):
      onEvent?(.paceHoldChanged(hold))
    case .stop(let stop):
      onEvent?(.stopChanged(stop))
    case .agentStatus(let status):
      onEvent?(.agentStatusChanged(status))
    case .emergency(let emergency):
      onEvent?(.emergencyChanged(emergency))
    case .model(let model):
      onEvent?(.modelChanged(model))
    case .harnessPausing(let pausing):
      harnessPausing = pausing
    case .pauseAnswered(let refusal):
      pauseAsked = false
      if let refusal { AppModel.log.info("fx-macroharness refused pause: \(refusal)") }
    case .canUnpause(let can):
      harnessCanUnpause = can
    case .unpauseAnswered(let refusal):
      unpauseAsked = false
      // Shown where the other refusals are, in the transcript's own words.
      if let refusal { transcript.note("Not woken: \(refusal).") }
    case .dismissed(let ask):
      dismissedAsk = ask
      if let ask, ask == transcript.gateAsk { onEvent?(.askDismissed) }
    case .shells(let list):
      shells.update(list)
    case .shell(let shellEvent):
      shells.receive(shellEvent)
      transcript.apply(shell: shellEvent)
    case .refused(let input, _) where queuesInHarness && Self.lineText(input) != nil:
      // The message lost the race to the prompt (another watcher answered first): it
      // joins the harness's queue, for the next prompt, rather than the field. Its row,
      // drawn when it was sent, goes, so the queue's echo draws it where it really happens
      // (scopekit 25.3.0, item 102447).
      transcript.withdrawSentLine(input)
      queue(Self.lineText(input) ?? "")
    case .refused(let input, let message):
      // The text goes back in the field: ahead of anything typed since, so it can be
      // sent again as it was.
      transcript.refused(input, message: message)
      if case .line(let text, _, _) = input, !text.isEmpty {
        draft = draft.isEmpty ? text : text + "\n" + draft
      }
      reportActivity()
    }
  }

  /// A refused input's text when it is a plain line with text; nil for anything else.
  private static func lineText(_ input: MicaInput) -> String? {
    guard case .line(let text, _, _) = input, !text.isEmpty else { return nil }
    return text
  }

  /// One output from the session: into the transcript, and the events the app tracks.
  /// A `shell` gate starts the `$` line's run.
  func receive(_ output: MicaOutput) {
    noteStart(output)
    transcript.apply(output)
    forgetClosedApprovalComment()
    noteUnsent(output)
    switch output {
    case .exited(let code):
      isRunning = false
      channel = nil
      stopEscape()
      // An ended session has nothing to wait on: a queued message can never drain.
      transcript.clearQueue()
      queuedShellLines = []
      harnessQueue.lines = []
      for send in transcript.queuedSends where !send.replied {
        queuedSendLog.settled(send.id, session: nil, outcome: "not-sent")
      }
      transcript.queuedSendsConnectionLost()
      shells.sessionEnded()
      pauseAsked = false
      harnessPausing = false
      unpauseAsked = false
      harnessCanUnpause = false
      // No answer can come for a decide sent before the end; its wait times out alone.
      pendingDecides = [:]
      onEvent?(.exited(code: code))
      return
    case .message(.conversationChanged(let id, let stamp)):
      onEvent?(.conversationChanged(id, stamp: stamp))
    case .message(.approve), .message(.reply):
      if let note = transcript.gateNote {
        onEvent?(.notificationReceived(title: "", body: note))
      }
    case .message(.cwdChanged(let cwd, let home)):
      // The home first, so the row is placed once (fx-agents-arch
      // `docs/2026-11-30-agent-once-in-tree-design.md`).
      if let home { onEvent?(.homeChanged(home)) }
      onEvent?(.workdirChanged(cwd))
    case .message(.usageLimits(let limits)):
      onEvent?(.usageLimits(limits))
    case .message(.usageSpend(let spend)):
      onEvent?(.usageSpend(spend))
    case .message(.providerChanged(_, let reports, _, _, _, _, _, _)):
      if let reports { onEvent?(.providerReportsUsage(reports)) }
      onEvent?(
        .providerTierChanged(
          provider: transcript.provider, account: transcript.account, tier: transcript.tier))
    case .message(.prompt), .message(.contextStatus):
      onEvent?(
        .contextChanged(
          tokens: transcript.contextTokens, maxTokens: transcript.contextMaxTokens,
          estimate: transcript.contextIsEstimate))
    case .message(.limit):
      onEvent?(.limitChanged(transcript.limit?.status))
    case .message(.shell(let command, let shared, let cwd)):
      runShellEscape(command, shared: shared, in: cwd)
    case .message(.openFile(let path, let window)):
      // Always live: a replay brings back only the "Opened a viewer" notice, a history
      // entry, so a file opened long ago isn't opened again (044225). One asking for a
      // window of its own is shown in one by the harness's `show-window` (095948), not in
      // a side slot as well.
      if !window { onEvent?(.openedViewer(path: path)) }
    default: break
    }
    reportActivity()
    continuePause(output)
    drainQueueIfPromptReturned(output)
    if throttle.shouldEmit() { onEvent?(.output) }
  }

  // MARK: `$` and `$$` lines

  /// Runs the line MICA's `shell` gate asks about and answers the gate with it, as
  /// MICA's core-side run did before (fx-microharness `shell_escape::stream`): the same
  /// `shell-started`, `shell-output` and `shell-done` rows, a notice and code 127 when
  /// zsh can't be started, and for a bare `$` or `$$` MICA's usage line and code 0.
  private func runShellEscape(_ line: String, shared: Bool, in cwd: String) {
    guard !line.isEmpty else {
      receive(.message(.notice(
        text: MicaTranscript.shellUsage, voice: .harness, blankAfter: false, separate: true)))
      answer(transcript.answerShell(output: "", code: 0))
      return
    }
    receive(.message(.shellStarted(command: line, shared: shared)))
    let token = sessionToken
    do {
      guard let launchCommand else { throw POSIXError(.ENOENT) }
      escape = try startEscape(launchCommand.shellEscape(line, in: cwd)) { [weak self] event in
        DispatchQueue.main.async {
          MainActor.assumeIsolated {
            guard let self, self.sessionToken == token else { return }
            self.escapeDelivered(event, line: line)
          }
        }
      }
    } catch {
      receive(.message(.notice(
        text: "[could not run zsh: \(error.localizedDescription)]", voice: .harness,
        blankAfter: false, separate: true, severity: .error)))
      finishEscape(line: line, output: "", code: 127)
    }
  }

  private func escapeDelivered(_ event: ShellEscape.Event, line: String) {
    guard escape != nil else { return }
    switch event {
    case .output(let text): receive(.message(.shellOutput(text: text)))
    case .finished(let output, let code, let report):
      finishEscape(line: line, output: output, code: code, report: report)
    }
  }

  /// Answers the gate with the run, and where its shell finished when it reported
  /// (`LaunchCommand.finalDirectory`): MICA keeps that as the conversation's working
  /// directory, or refuses one outside the microspace.
  private func finishEscape(line: String, output: String, code: Int, report: String? = nil) {
    escape = nil
    receive(.message(.shellDone(command: line, code: code)))
    let final = LaunchCommand.finalDirectory(report: report)
    answer(
      transcript.answerShell(
        output: output, code: code, cwd: final.cwd, cwdOutside: final.outside))
  }

  /// Stops a running `$` line whose MICA has gone (an exit, a restart): there is no
  /// gate left to answer.
  private func stopEscape() {
    escape?.interrupt()
    escape = nil
  }

  // MARK: Pause

  /// How many blank Enters a pause sends at most: MICA pauses itself (its `away` title)
  /// after this many in a row at its prompt.
  static let pauseBlankEnters = 3

  /// Blank Enters a pause still owes, for a MICA the pane runs itself (a direct
  /// channel): MicroProtocol has no pause input, so Pause does what the human would do at
  /// the keyboard, blank Enters at the prompt, one per returned prompt (each blank
  /// closes the gate until MICA's next `prompt`). A harness session's pause is the
  /// harness's (`pausesInHarness`), which does the same.
  private(set) var pauseBlanksLeft = 0

  /// A harness `pause` asked for, unanswered yet.
  private var pauseAsked = false
  /// The harness's pause is going (its summary's `pausing`, fx-macroharness 1.5.0).
  private(set) var harnessPausing = false

  /// The pause is in flight: blanks sent (or the harness's going), MICA not yet `away`.
  var isPausing: Bool { pauseBlanksLeft > 0 || pauseAsked || harnessPausing }

  /// Pausable: MICA idle at its prompt — not already paused, not mid-turn or at an
  /// approval or question, nothing queued to send.
  var canPause: Bool {
    transcript.gate == .prompt && transcript.activity == .idle
      && transcript.queuedMessages.isEmpty && harnessQueue.lines.isEmpty && !isPausing
      && !staysAwake
  }

  // MARK: Keep Awake

  /// The agent is kept awake (`/stay-awake-on`, its summary's `stay_awake`): Sleep is greyed
  /// out for it, and Sleep Idle Agents skips it (the asleep design, 072042).
  private(set) var staysAwake = false
  /// Its MICA offers the choice (the summary's `can_stay_awake`): the menu's Keep Awake
  /// works.
  private(set) var canStayAwake = false

  /// Keeps the agent awake (`stays`) or lets it sleep (Keep Awake's tick), by sending the
  /// agent `/stay-awake-on` or `/stay-awake-off` as a line, as the human would type it;
  /// nothing when it is already the choice, and false when its MICA doesn't offer it.
  @discardableResult
  func setStaysAwake(_ stays: Bool) -> Bool {
    guard canStayAwake else { return false }
    guard stays != staysAwake else { return true }
    return submit(HarnessStayAwake.line(setting: stays))
  }

  // MARK: Lines never filed

  /// After a session's end or a new conversation, every line still waiting for its echo
  /// never will be (`pendingSubmissionRows`, scopekit 25): its row is marked unsent. Any
  /// other output only unmarks: a late echo, a refusal or a trim can take a marked row out
  /// of `pendingSubmissionRows`.
  private func noteUnsent(_ output: MicaOutput) {
    switch output {
    case .exited, .message(.conversationDivider):
      let rows = Set(transcript.pendingSubmissionRows)
      if unsent.rows != rows { unsent.rows = rows }
    default:
      pruneUnsent()
    }
  }

  /// Unmarks the rows no longer pending; nothing to do while none is marked.
  private func pruneUnsent() {
    guard !unsent.rows.isEmpty else { return }
    let rows = unsent.rows.intersection(transcript.pendingSubmissionRows)
    if unsent.rows != rows { unsent.rows = rows }
  }

  // MARK: A refused start

  /// Follows the start (`startRefusal`): a refused one is said in the transcript ahead of
  /// its "MICA ended" line, and told the app (`.startRefused`) ahead of its exit.
  private func noteStart(_ output: MicaOutput) {
    switch output {
    case .diagnostic(let text):
      startRefusal.diagnostic(text)
    case .message(.conversationChanged):
      startRefusal.announced()
    case .exited(let code):
      guard let message = startRefusal.message(exitCode: code) else { return }
      transcript.note(StartRefusal.note(message))
      onEvent?(.startRefused(message))
    default:
      break
    }
  }

  // MARK: Decides

  /// An answer sent to the harness by its ask's id, unanswered yet: the answer given, and
  /// who waits to hear how it went (a notification's answer).
  private struct PendingDecide {
    let answer: String
    let outcome: (@MainActor (ApprovalOutcome) -> Void)?
  }

  /// The answers sent by ask id that the harness hasn't answered yet, by ask.
  private var pendingDecides: [String: PendingDecide] = [:]

  /// The log's word for an answer: `approve`, `deny`, `five-minutes`, `read-pass`, or
  /// `choice` and the choice's id.
  static func decisionWord(_ answer: String) -> String {
    switch answer {
    case "y": "approve"
    case "n": "deny"
    case ApprovalVerdict.approveForFiveMinutes.answer: "five-minutes"
    case ApprovalOffer.readPassAnswer: "read-pass"
    default: "choice \(answer)"
    }
  }

  /// The harness answered a `decide`: a refusal is said in the transcript, as a refused
  /// input is ("Not sent: …"), and both are logged and told to whoever waits.
  private func decideAnswered(ask: String, refusal: String?) {
    let pending = pendingDecides.removeValue(forKey: ask)
    let word = pending.map { Self.decisionWord($0.answer) } ?? "-"
    guard let refusal else {
      AppModel.log.info("decided: ask \(ask) \(word)")
      pending?.outcome?(.decided)
      return
    }
    AppModel.log.info("decide refused: ask \(ask) \(word): \(refusal)")
    transcript.refused(.decision(pending?.answer ?? ""), message: refusal)
    reportActivity()
    pending?.outcome?(.refused(refusal))
  }

  /// An answer goes to the harness by ask id: logged, and kept until the harness answers.
  private func decideSent(
    ask: String, answer: String, outcome: (@MainActor (ApprovalOutcome) -> Void)?
  ) {
    AppModel.log.info("decide sent: ask \(ask) \(Self.decisionWord(answer))")
    pendingDecides[ask] = PendingDecide(answer: answer, outcome: outcome)
  }

  // MARK: Unpause

  /// A harness `unpause` asked for, unanswered yet.
  private var unpauseAsked = false
  /// The harness can unpause the session (its summary's `canUnpause`, scopekit 6.32.0).
  private(set) var harnessCanUnpause = false
  /// The ask a client last dismissed the notification of (the summary's `dismissed`).
  private(set) var dismissedAsk: String?

  /// Paused: a running MICA is away (a pause, its own or the harness's).
  var isPaused: Bool { channel != nil && transcript.activity == .away }

  /// Unpausable: paused, no unpause in flight, and the other end offers it: a harness
  /// session's hub (`hello` named `unpause`) with its summary's `canUnpause`, or a MICA run
  /// directly that named `unpause` in its own `hello`. Never offered otherwise, so nothing
  /// is sent to a MICA or a hub that wouldn't know it.
  var canUnpause: Bool {
    guard isPaused, !unpauseAsked, let channel else { return false }
    if channel.unpausesInHarness {
      return channel.harnessOffersUnpause && harnessCanUnpause
    }
    return transcript.acceptsUnpause
  }

  /// Brings a paused session back to idle at its prompt; false when it can't. No turn
  /// starts. A harness refusal shows in the transcript (`Not woken: ...`). `liftStop` lifts
  /// the agent's stop too, through the harness alone (macs-10).
  @discardableResult
  func unpause(liftStop: Bool = false) -> Bool {
    guard canUnpause, let channel else { return false }
    if channel.unpausesInHarness {
      unpauseAsked = true
      channel.unpause(liftStop: liftStop)
    } else {
      channel.send(.unpause)
    }
    reportActivity()
    return true
  }

  /// Starts a pause; false when the session isn't idle at its prompt. A harness session
  /// asks the harness (`pause`), which may still refuse: then it wasn't inactive.
  @discardableResult
  func pause() -> Bool {
    guard canPause else { return false }
    if let channel, channel.pausesInHarness {
      pauseAsked = true
      channel.pause()
      return true
    }
    if transcript.acceptsPause {
      // A MICA that takes `pause` (fx-microprotocol 1.109.0, `docs/pause.md`) goes away
      // at once, from the prompt gate: one input, no blank Enters to count.
      channel?.send(.pause)
      reportActivity()
      return true
    }
    pauseBlanksLeft = Self.pauseBlankEnters
    sendPauseBlank()
    return true
  }

  private func sendPauseBlank() {
    pauseBlanksLeft -= 1
    answer(transcript.submit(""))
  }

  /// Carries a pause on as MICA answers each blank. MICA's reply to a blank Enter is
  /// only a title and a fresh prompt — unless the last turn failed, when a blank Enter
  /// RESENDS it. Anything else arriving (dots, an answer, a tool) is that resend, so
  /// the pause stops at once: at most one retried turn, never a run of them. A queued
  /// message stops it too (the human's next thought outranks a pause).
  private func continuePause(_ output: MicaOutput) {
    guard isPausing else { return }
    switch output {
    case .message(.title), .message(.blankLine): break
    case .message(.prompt):
      if transcript.activity == .away || !transcript.queuedMessages.isEmpty
        || !harnessQueue.lines.isEmpty
      {
        pauseBlanksLeft = 0
      } else {
        sendPauseBlank()
      }
    default: pauseBlanksLeft = 0
    }
  }

  /// The prompt gate returning (a fresh `.prompt` line after every turn — or the very
  /// first one) sends the queue's HEAD, one message only: MICA works it as a fresh
  /// turn, and its next prompt drains the next. A queue that deepened while MICA was
  /// already at its prompt would starve the wait — one per return keeps the human's
  /// own next message ahead of the parked ones.
  private func drainQueueIfPromptReturned(_ output: MicaOutput) {
    guard case .message(.prompt) = output else { return }
    guard let message = transcript.dequeueForPrompt() else { return }
    // A shell composer's line runs in its own shell, not the one shown now; it is not a
    // composed message, so it isn't filed into the agent composer's history.
    if let index = queuedShellLines.firstIndex(where: { $0.line == message }) {
      let shell = queuedShellLines.remove(at: index).shell
      pauseBlanksLeft = 0
      _ = answer(transcript.submit(message, editorContext: nil, shell: shell))
    } else {
      submit(message)
    }
  }

  private func reportActivity() {
    let activity = transcript.activity
    guard activity != reportedActivity else { return }
    reportedActivity = activity
    onEvent?(.activityChanged(activity))
  }

  // MARK: The human's side (AgentPaneBody)

  /// Sends `text` at the open prompt or question, and files it into the composer's
  /// history (the ↑/↓ walk). Only non-empty prompt submissions are filed: a phone-typed
  /// reply or an approval comment rides the same channel but is not a composed message.
  @discardableResult
  func submit(_ text: String, editorContext: EditorContext? = nil) -> Bool {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    // The gate check rides the transcript BEFORE submit: transcript.submit closes the
    // gate, so the after-check would never file.
    let atPrompt = transcript.gate == .prompt || transcript.isAsleep
    if atPrompt, !trimmed.isEmpty {
      history.append(text)
      historyIndex = nil
    }
    // A message of the human's own ends a pause in flight: its next prompt is theirs.
    if !trimmed.isEmpty { pauseBlanksLeft = 0 }
    // A `$` or `$$` line runs in the terminal's chosen shell (a folder session's).
    return answer(
      transcript.submit(
        text, editorContext: EditorContextSetting.allowed(editorContext, on: takesEditorContext),
        shell: shells.lineShell))
  }

  // MARK: The shell composer (macs-8)

  /// What the shell composer's send came to: sent at the prompt, queued for the next one
  /// (with the line as queued), or refused (nothing to send, or the agent has ended).
  enum ShellSend: Equatable {
    case sent
    case queued(line: String)
    case refused
  }

  /// Lines sent from each shell's composer, oldest first, by shell name: its ↑/↓ walk. In
  /// memory only, for the pane's life.
  private(set) var shellHistory: [String: [String]] = [:]

  /// The shell composer's lines in the transcript's own queue (no harness queue), oldest
  /// first, with the shell each was sent from: the drain runs each there. A line recalled
  /// or removed off its chip drops its pair (`forgetQueuedShellLine`), so a later agent
  /// message of the same text isn't run in a shell; the queue's clearing clears these too.
  private(set) var queuedShellLines: [(line: String, shell: String)] = []

  /// A queued message left the transcript's queue off its chip, unsent: the first pair
  /// whose line matches goes with it, as the drain takes the first.
  func forgetQueuedShellLine(_ message: String) {
    if let index = queuedShellLines.firstIndex(where: { $0.line == message }) {
      queuedShellLines.remove(at: index)
    }
  }

  /// The line the shell composer sends for `text`: `$ text`, or `$$ rest` when it starts
  /// with `$` (shared with the agent); nil for nothing to run.
  static func shellLine(_ text: String) -> String? {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard trimmed.hasPrefix("$") else { return trimmed.isEmpty ? nil : "$ \(trimmed)" }
    let rest = trimmed.dropFirst().trimmingCharacters(in: .whitespaces)
    return rest.isEmpty ? nil : "$$ \(rest)"
  }

  /// Runs `text` in shell `name`, as the agent composer's `$` line would: at the prompt
  /// it goes at once; while MICA works it queues, alone, for the next prompt. Marks the
  /// shell shown, so a later `$` in the agent's composer goes there too, and files the
  /// text into that shell's history; a refused send does neither.
  func runInShell(_ text: String, shell name: String) -> ShellSend {
    guard transcript.isRunning, let line = Self.shellLine(text) else { return .refused }
    let result = sendShellLine(line, shell: name)
    guard result != .refused else { return .refused }
    shells.shown(name)
    shellHistory[name, default: []].append(text.trimmingCharacters(in: .whitespacesAndNewlines))
    return result
  }

  /// `runInShell`'s send: at the prompt, into the harness's queue, or into the transcript's.
  private func sendShellLine(_ line: String, shell name: String) -> ShellSend {
    if transcript.gate == .prompt || transcript.isAsleep {
      pauseBlanksLeft = 0
      return answer(transcript.submit(line, editorContext: nil, shell: name)) ? .sent : .refused
    }
    if let channel, channel.queuesInHarness {
      guard isRunning else { return .refused }
      let shell = transcript.queuedLineFields(line, editorContext: nil, shell: name).shell
      channel.queue(line, editorContext: nil, shell: shell, append: false, sendID: nil)
      return .queued(line: line)
    }
    guard transcript.enqueue(line) else { return .refused }
    queuedShellLines.append((line: line, shell: name))
    return .queued(line: line)
  }

  /// Asks MICA for the entries before the oldest one shown (scrolling up past a capped
  /// replay); false when there are none to ask for, or MICA can't.
  @discardableResult
  func loadEarlier() -> Bool {
    answer(transcript.requestEarlier())
  }

  /// Sends an input the transcript made for the view: a reveal's request for earlier
  /// entries (`CallReveal`).
  @discardableResult
  func sendTranscriptInput(_ input: MicaInput) -> Bool {
    answer(input)
  }

  /// Whether the open approval offers "Approve for 5 Minutes": no read pass offered, and
  /// not a `chrome-*` command, for which MICA opens no pass (`offersFiveMinutes(command:)`),
  /// and not a gate with choices (macs-7), whose answer is one of them.
  var offersFiveMinutes: Bool {
    guard case .approve(let command, _) = transcript.gate, transcript.gateChoices == nil
    else { return false }
    return transcript.approvalOffer?.offersFiveMinutes(command: command) == true
  }

  /// Answers the open approval: `y`, `5` (approve, and MICA's five-minute pass), `r` (the
  /// Chrome read pass) or `n`, with an optional comment. `r` and `5` are sent only for a
  /// gate that offers them (`approvalOffer`, `offersFiveMinutes`); at any other they are
  /// refused here, and nothing is sent.
  @discardableResult
  func decide(_ verdict: String, comment: String = "") -> Bool {
    // The card's own buttons and keys: logged, so a click can be traced to its ask; a key
    // with no gate open answers nothing, so it isn't logged.
    if transcript.gate != nil {
      onEvent?(.approvalClicked(answer: verdict, ask: transcript.gateAsk))
    }
    let decided = decide(verdict, comment: comment, outcome: nil)
    // The comment went with its answer: the next approval's field starts empty.
    if decided { approvalComment.text = "" }
    return decided
  }

  /// `decide(_:comment:)`, for the card or a notification. `outcome` hears how the harness
  /// took an answer sent by ask id; an answer sent as input is taken as decided at once.
  private func decide(
    _ verdict: String, comment: String, outcome: (@MainActor (ApprovalOutcome) -> Void)?
  ) -> Bool {
    // A gate with choices (fx-microprotocol 6.6.0) is answered with a choice's id: to the
    // harness by the gate's ask id (`decide` with `choice`, fx-scopekit 7.5.0) when it has
    // one, no comment rides along and the harness has shown it knows choices for that ask
    // (an older maha would approve, turning Cancel into Send); otherwise as input, and MICA
    // reads the id. Any
    // choice's id goes so, even one spelt like a plain answer (`y`), so it never reaches
    // the harness as a plain approve or deny.
    if transcript.gateChoices?.choice(id: verdict) != nil {
      let plain = comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      guard let ask = transcript.gateAsk, plain, channel?.decidesInHarness == true,
        channel?.decidesChoiceInHarness(ask: ask) == true
      else {
        return answer(transcript.decide(verdict, comment: comment), outcome: outcome)
      }
      guard transcript.decide(verdict) != nil else { return false }
      decideSent(ask: ask, answer: verdict, outcome: outcome)
      channel?.decideChoice(ask: ask, choice: verdict)
      reportActivity()
      return true
    }
    // Anything else is a plain answer or nothing: a choice id the open gate didn't offer
    // (one chosen at a gate since closed) is refused, so it never lands on a later gate.
    guard ["y", "n", "5", ApprovalOffer.readPassAnswer].contains(verdict) else { return false }
    let readPass = verdict == ApprovalOffer.readPassAnswer
    if readPass, transcript.approvalOffer?.offersReadPass != true { return false }
    let fiveMinutes = verdict == ApprovalVerdict.approveForFiveMinutes.answer
    if fiveMinutes, !offersFiveMinutes { return false }
    // A plain answer (yes, no, the read pass, five minutes) goes to the harness by the
    // gate's ask id, when it has one (an older maha's gate has none), so it can't land on
    // a later gate. A comment still goes as input, which `decide` can't carry.
    let ask = transcript.gateAsk
    let plain = comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    guard let ask, plain, channel?.decidesInHarness == true else {
      return answer(transcript.decide(verdict, comment: comment), outcome: outcome)
    }
    guard transcript.decide(verdict) != nil else { return false }
    decideSent(ask: ask, answer: verdict, outcome: outcome)
    if readPass {
      channel?.decideReadPass(ask: ask)
    } else if fiveMinutes {
      channel?.decideFiveMinutes(ask: ask)
    } else {
      channel?.decide(ask: ask, approve: verdict == "y")
    }
    reportActivity()
    return true
  }

  /// Stop: cuts the turn short, withdraws from an open approval or question, or stops
  /// the running `$` line (SIGINT to its group; its answer, code 130, closes the gate).
  @discardableResult
  func interrupt() -> Bool {
    pauseBlanksLeft = 0
    approvalComment.text = ""
    if let escape {
      escape.interrupt()
      return true
    }
    return answer(transcript.interrupt())
  }

  /// The approval card's comment field: the pane's, so ⌘. from the menu bar (Agent › Stop
  /// the Turn) denies with what was typed, as the card's own Deny does.
  let approvalComment = ApprovalComment()

  /// The comment belongs to the open approval alone: once it closes, however it was
  /// answered (here, on the phone, in the terminal, by a notification), the next one's
  /// card starts empty, even when it follows with no other gate between.
  private func forgetClosedApprovalComment() {
    let open: ApprovalComment.Approval? =
      if case .approve = transcript.gate { .init(gate: transcript.gate, ask: transcript.gateAsk) } else { nil }
    guard open != approvalComment.approval else { return }
    approvalComment.approval = open
    if !approvalComment.text.isEmpty { approvalComment.text = "" }
  }

  /// What ⌘. does now, in the transcript and as Agent › Stop the Turn (034812, macs-2): at
  /// an approval, its Deny (a gate with choices: its cancel choice, and nothing when it has
  /// none); else Stop, mid-turn or while a `$` line runs. Nothing at a question, whose
  /// Withdraw has no key, nor at the prompt.
  var turnStop: TurnStop? {
    switch transcript.gate {
    case .approve:
      guard transcript.gateChoices != nil else { return .deny("n") }
      return ApprovalChoiceButtons(transcript.gateChoices)?.cancelID.map(TurnStop.deny)
    case .reply: return nil
    case .prompt, .shell, nil: return transcript.isWorking ? .interrupt : nil
    }
  }

  /// ⌘.: `turnStop`, done; false when there is nothing to stop or deny.
  @discardableResult
  func stopTheTurn() -> Bool {
    switch turnStop {
    case .deny(let answer): decide(answer, comment: approvalComment.text)
    case .interrupt: interrupt()
    case nil: false
    }
  }

  /// A file session's agent is awake and waiting at its prompt: where `quit` and a
  /// `/restart` line are taken (`quit` answers `prompt`). Mid-turn, Stop cuts the turn
  /// short first.
  var isAwakeAtPrompt: Bool { transcript.gate == .prompt && !transcript.isAsleep }

  /// A file session's Stop Session: asks its MICA to end (`quit`); the harness puts the
  /// session back to sleep, and the next message wakes it. False when it isn't awake
  /// at its prompt.
  @discardableResult
  func quitAgent() -> Bool {
    guard isAwakeAtPrompt else { return false }
    channel?.send(.quit)
    reportActivity()
    return true
  }

  /// Sends what the transcript made of the human's action, if anything, and states the
  /// activity at once: an answered approval stops reading as "needs approval" before
  /// MICA's next line arrives. False when the action meant nothing at this gate.
  @discardableResult
  private func answer(
    _ input: MicaInput?, outcome: (@MainActor (ApprovalOutcome) -> Void)? = nil
  ) -> Bool {
    guard let input else { return false }
    channel?.send(input)
    reportActivity()
    // Sent as input, as before `decide`: no answer comes back to wait for.
    outcome?(.decided)
    return true
  }

  // MARK: SessionPane

  /// Keystrokes from `send(_:)` — the phone's Send, Approve and keys — are read as what
  /// they would mean at a terminal.
  func send(_ text: String) {
    if escape != nil, text == "\u{1B}" || text == "\u{03}" {
      interrupt()
      return
    }
    answer(transcript.input(forKeystrokes: text))
  }

  // MARK: The human's side (the transcript)

  /// The whole transcript as text — the row menu's "Copy".
  var transcriptText: String { transcript.plainText }

  /// The transcript from the entry with `id` on, as text — the row menu's
  /// "Copy from Here". Nil when no entry carries that id.
  func transcriptText(fromEntry id: MicaTranscript.Entry.ID) -> String? {
    transcript.text(fromEntry: id)
  }

  func note(_ text: String) { transcript.note(text) }

  func reset() {
    transcript.clear()
    harnessQueue.lines = []
    unsent.rows = []
  }

  /// The view was just embedded — the analogue of a terminal view becoming first
  /// responder: the composer (or an open card's field) takes the keyboard, so a click
  /// in the sidebar types into the transcript without a second click.
  func viewDidEmbed() { viewDidEmbed(view) }

  /// As `viewDidEmbed()`, for the view of the window it was embedded in (macs-17): that
  /// window's panels say what is in front.
  func viewDidEmbed(_ view: NSView) {
    // In Tabs, the tab in front takes the keyboard.
    let panels = AgentPanels.folder(self, window: windowPanels(of: view))
    if panels.arrangement == .tabs {
      panels.focusFront()
    } else {
      transcript.requestFocus()
    }
  }

  /// A new agent the human asked for (⌘T, New Agent): its first showing takes the keyboard even
  /// while the navigator holds it, since he asked for it to type into (backlog
  /// 20261121074658). The deck reads it once (`takeFocusOnFirstShow`).
  var focusOnFirstShow = false

  /// Whether this showing is the new agent's first, which takes the keyboard; once.
  func takeFocusOnFirstShow() -> Bool {
    defer { focusOnFirstShow = false }
    return focusOnFirstShow
  }

  /// The deck shows or hides this pane. Under a row cap (`PaneRowCap`: none since macs-5
  /// unless `CPURowCap` sets one) a hidden pane keeps the shorter transcript, and one with
  /// no turn open is trimmed to it at once.
  func setVisible(_ visible: Bool) {
    if visibility.isShown != visible { visibility.isShown = visible }
    let idle = !RunningIndicatorPolicy.turnOpen(
      running: transcript.isRunning, asleep: transcript.isAsleep, gate: transcript.gate)
    PaneRowCap.apply(to: transcript, visible: visible, idle: idle)
  }

  func resize(columns: Int, rows: Int) {}

  /// Ends MICA by closing its stdin — it cuts any turn short, saves the conversation and
  /// exits 0 — with SIGTERM after the grace as a backstop; a harness session is left
  /// (detached), which ends it, the harness doing the rest. The exit arrives as
  /// `.exited` like any other.
  func terminate() {
    channel?.end()
  }

  var historyText: String? { transcript.plainText }

  /// The directory MICA is launched in — the microspace root, also for a session in a
  /// subdirectory (`--cwd`), since MICA's paths are the root's (`$/`). A transcript's
  /// relative file paths resolve against it (tool-row file links); nil
  /// for a remote microspace, where a local open would be the wrong file — the launch
  /// command carries no local directory at all.
  var baseURL: URL? {
    guard let command = launchCommand, let directory = command.currentDirectory,
      directory.isFileURL
    else { return nil }
    return directory
  }

  /// The session's remote identity (host + microspace path), for the paste bridge.
  /// Nil for a local session.
  var remoteTarget: LaunchCommand.RemoteTarget? {
    launchCommand?.remoteTarget
  }

  var processID: pid_t? { channel?.processID }
}

/// Approve, Approve for 5 Minutes and Deny on a notification (the approval categories): the
/// same answer the card's buttons give, by the gate's ask id, so it can't land on a later
/// gate.
extension ProtocolPane: ApprovalAnswering {
  /// A gate with choices of a kind that has no category of its own keeps Approve and Deny
  /// here (arch's ruling, macs-7): the plain y and n through the harness, which the cold
  /// gate takes as Send and Cancel. The cold-resume and yes/no/cancel gates get their own
  /// buttons (`openApprovalChoiceCategory`).
  var openApprovalAsk: String? {
    guard case .approve = transcript.gate, channel?.decidesInHarness == true else { return nil }
    return transcript.gateAsk
  }

  var openApprovalOffersFiveMinutes: Bool { offersFiveMinutes }

  var openApprovalChoiceCategory: String? {
    guard case .approve = transcript.gate else { return nil }
    return HarnessPushAction.category(forChoices: transcript.gateChoices)
  }

  func answerApproval(
    ask: String, verdict: ApprovalVerdict, outcome: @escaping @MainActor (ApprovalOutcome) -> Void
  ) -> ApprovalAnswer {
    guard let channel else { return .notAnswered("The agent has stopped.") }
    guard case .approve = transcript.gate, transcript.gateAsk == ask else {
      return .notAnswered("That approval has already been answered.")
    }
    guard channel.decidesInHarness else {
      return .notAnswered("The agent isn't connected to its harness.")
    }
    if verdict == .approveForFiveMinutes, !offersFiveMinutes {
      return .notAnswered("That approval can't open five minutes of approvals.")
    }
    return decide(verdict.answer, comment: "", outcome: outcome)
      ? .sent : .notAnswered("That approval has already been answered.")
  }

  var openAsk: String? { transcript.gateAsk }

  /// The summary's `dismissed` names the open ask, even when it arrived before the gate.
  var openAskDismissed: Bool {
    guard let ask = transcript.gateAsk else { return false }
    return dismissedAsk == ask
  }

  @discardableResult
  func dismissAsk(_ ask: String) -> Bool {
    // A stale dismissal (the ask answered meanwhile, a later one open) does nothing.
    guard let channel, channel.dismissesInHarness, transcript.gateAsk == ask else { return false }
    channel.dismiss(ask: ask)
    return true
  }
}

/// The lines a harness session's on-idle queue will send, in send order: observable, so
/// the composer redraws as the harness's summary changes.
@MainActor
@Observable
final class HarnessQueueLines {
  var lines: [MicaQueuedLine] = []
}

/// The timing behind each sending chip's log line (175625). The chips' state is the
/// transcript's (`MicaTranscript.queuedSends`); this only times each send.
@MainActor
final class QueuedSendLog {
  private struct Entry {
    let entered: Date
    var queuedID: String?
    var replyMs: Int?
  }

  private var entries: [Int: Entry] = [:]
  private let clock: () -> Date
  /// Where the line goes; a test swaps it.
  var write: (String) -> Void = { AppModel.log.info("\($0)") }

  init(clock: @escaping () -> Date = { Date() }) { self.clock = clock }

  func began(_ id: Int) { entries[id] = Entry(entered: clock()) }

  func replied(_ id: Int, queuedID: String) {
    guard var entry = entries[id] else { return }
    entry.queuedID = queuedID
    entry.replyMs = ms(since: entry.entered)
    entries[id] = entry
  }

  /// One line, when the send settles: `outcome` is `queued`, `refused` or `not-sent`.
  func settled(_ id: Int, session: String?, outcome: String) {
    guard let entry = entries.removeValue(forKey: id) else { return }
    let reply = entry.replyMs.map(String.init) ?? "-"
    write(
      "composer queue: session=\(session ?? "-") id=q\(id) queued=\(entry.queuedID ?? "-") "
        + "reply_ms=\(reply) summary_ms=\(ms(since: entry.entered)) outcome=\(outcome)")
  }

  private func ms(since date: Date) -> Int { Int(clock().timeIntervalSince(date) * 1000) }
}

/// The ids of the rows whose lines were sent but never filed: observable, so the
/// transcript draws them again, marked.
@MainActor
@Observable
final class UnsentRows {
  var rows: Set<Int> = []
}

/// Whether the deck has this pane on screen. Observable, so the pane's deck view can tell
/// its footer; true until the deck says otherwise.
@MainActor
@Observable
final class PaneVisibility {
  /// Any view of the pane is shown: the row cap's test.
  var isShown = true
  /// The views of the pane a deck or column shows now (macs-17); nil until one has said,
  /// when each view goes by `isShown`.
  var shownViews: Set<ObjectIdentifier>?

  /// Whether `view`, one window's view of the pane, is on screen: a window's view that
  /// its deck has hidden or let go is not, whatever another window shows.
  func isShown(_ view: NSView) -> Bool {
    shownViews.map { $0.contains(ObjectIdentifier(view)) } ?? isShown
  }
}

/// How a transcript is shown: its rows, or the loaded rows as one plain text body.
enum TranscriptViewMode: Hashable {
  case rendered
  case text
}

/// The pane's transcript view mode, observable, so the transcript, the composer's picker
/// and View › Conversation follow one another.
@MainActor
@Observable
final class TranscriptViewModeState {
  var mode: TranscriptViewMode = .rendered
}

/// What ⌘. does to an agent (`ProtocolPane.turnStop`): answer its approval with `deny`'s
/// answer (`n`, or a gate's cancel choice), or stop its turn.
enum TurnStop: Equatable {
  case deny(String)
  case interrupt
}

/// The approval card's comment, observable, so the card and Agent › Stop the Turn share it.
@MainActor
@Observable
final class ApprovalComment {
  var text = ""

  /// The open approval the text was typed for (`ProtocolPane.forgetClosedApprovalComment`).
  @ObservationIgnored var approval: Approval?

  struct Approval: Equatable {
    let gate: MicaTranscript.Gate?
    let ask: String?
  }
}

/// The composer's draft, observable, so every composer of the session follows it.
@MainActor
@Observable
final class ComposerDraft {
  var text = ""
}
