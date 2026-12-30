import Foundation
import MacroHarness
import MacsSharedCore
import MicroProtocol

/// One agent session inside a microspace: a MICA process, shown as its transcript.
package struct Session: Identifiable, Hashable, Sendable {
  package typealias ID = UUID

  /// What runs in the pane: MICA, the only kind since the plain shell session went (item
  /// 163131; folder shells are the agent's own, `FolderShells`).
  package enum Kind: Hashable, Sendable {
    case microAgent
  }

  package enum State: Hashable, Sendable {
    /// A conversation on disk with no session here (restructuring 9): no pane, no
    /// process. Starting it resumes the conversation by name.
    case inactive
    /// Launched, but nothing has come back yet (no output, no title).
    case starting
    case running
    case exited(code: Int32?)
    /// The process never started (e.g. the executable wasn't found). Distinct from
    /// `exited(code: nil)` so the row can say "Failed to start" instead of "Ended".
    case startFailed

    package var isLive: Bool {
      switch self {
      case .starting, .running: true
      case .inactive, .exited, .startFailed: false
      }
    }
  }

  package let id: ID
  package let microspaceID: MicroSpace.ID
  package let kind: Kind
  /// 1-based, per microspace and kind, never reused within a session: "Session 3" stays 3.
  package let ordinal: Int
  package let createdAt: Date
  package var state: State = .starting
  // The last output is the store's, apart from the session (`MicroSpaceStore.lastActivity`,
  // 115118): a line of output must not change the session list.
  /// The terminal title the process last set (OSC 0/2). MICA puts the conversation ID in it
  /// and repaints it on every conversation switch. Nil until set, or when set to blank.
  package var terminalTitle: String?
  /// MICA started waiting for the user while this session wasn't on screen, and nobody
  /// has looked since. Drives the Dock badge.
  package var needsAttention = false
  /// A client dismissed the open ask's notification (macs-3, UX wave 3): the row keeps its
  /// mark while the ask waits, but the Dock badge doesn't count it and no banner shows.
  /// Cleared with the mark, and when a new ask marks the row.
  package var askDismissed = false
  /// A banner already went out for the ask that's open now. An ask reaches the app once
  /// (the protocol gate's note — the OSC-777-and-title pair died with terminal MICA
  /// sessions, v1.23.0); this catches a program RE-sending the same note (MICA repeats
  /// an approval prompt on some retries). Cleared when the ask is answered or the
  /// session ends.
  package var banneredThisAsk = false
  /// The conversation to resume: the one on disk an inactive row stands for (the
  /// directory name), replayed by the launch seam. Nil — the default — means a fresh
  /// conversation.
  package var savedConversation: String?
  /// Where the session (re)starts: the subdirectory an agent session was started in. Nil — the default — means the microspace root.
  package var savedDirectory: String?
  /// The working directory last recorded for the session (`recordDirectory`), read by the
  /// row display and Show in Finder. Nil until recorded. Nothing in the app records one
  /// since the old terminal renderer went (163131): an agent's place is its harness
  /// working directory.
  package var currentDirectory: String?
  /// A name the human gave the session, which beats MICA's title and the "Agent N"
  /// fallback (the human, 15 Oct). Nil — the default — means derive from the
  /// terminal title. The conversation ID still comes from MICA's announcement either
  /// way (see `conversationID`).
  package var customTitle: String?
  /// The conversation ID MICA announced about itself (OSC 775, `conversationChanged`).
  /// What `conversationID` reads. Nil until an announcement arrives.
  package var announcedConversation: String?
  /// The announced conversation's stamp (`2026-10-31-093512+1100`, protocol 2): unique
  /// and unchanged by renames, unlike the short ID beside it, so restarts and the
  /// sidebar's matching against the disk name it. Nil from a MICA that doesn't send one.
  package var announcedStamp: String?
  /// What MICA last asked for, verbatim (OSC 777, `notificationReceived`) — the text
  /// MICA sent with its desktop notification. Shown where the row shows state so the
  /// human can tell what the wait is about without opening the pane. Runtime-only,
  /// cleared when the session exits. Nil until one arrives.
  package var lastNotification: String?

  /// Who started this agent, when an agent did (`StartedBy.text`: `arch/arch, review`),
  /// from its summary's `starter` and `role` (fx-microprotocol 5.3.0). Nil when the human
  /// started it, or the harness says nothing. Runtime-only, never saved.
  package var startedBy: String?

  /// The agent's own role name as its summary sends it (`leadarch`, `coordinator`, ...), for
  /// the list's Role column (133221). Nil for `other`, no role, or nothing known. Runtime-only,
  /// never saved.
  package var role: String?

  /// Whether an exit 0 is this agent's own `end-agent` (`StartedBy.endsItselfOnCleanExit`:
  /// a helper another agent started, not a standing one): its row then goes inactive, as a
  /// Stop makes it, rather than staying "Exited" in Active. Runtime-only, never saved.
  package var endsItself = false

  /// The agent's own progress, as its summary carries it (`set-progress`, scki 6.24.0):
  /// the row's and the header's still bar. Nil when the agent has set none. Runtime-only,
  /// never saved; cleared with the other runtime signals.
  package var progress: HarnessAgentProgress?

  /// The agent's open tool call, as its summary's `tool` says (item 140832): when the row
  /// first saw it, and whether the row's sparkle ticks for it. Runtime-only, never saved;
  /// cleared with the other runtime signals.
  package var toolCall = ToolCallSeen()

  /// The human starred the agent (`/star`, fx-microprotocol 6.5.0): from its `meta.json` while
  /// the row is inactive (the last reconcile), then from its summary's `starred` while it
  /// runs. It belongs to the conversation, so it outlives the session; never saved here.
  package var isStarred = false

  /// The row shows a star and sorts with the starred: its harness run's word when the
  /// harness runs it unwatched, else its own.
  package var showsStar: Bool { harnessRun?.isStarred ?? isStarred }

  /// The agent stays awake (`/stay-awake-on`; item 013528): from the harness's listing while
  /// the row is inactive (`stay_awake`), then from its summary while it runs. It belongs to
  /// the conversation, so it outlives the session; never saved here.
  package var staysAwake = false

  /// The row shows the stay-awake mark: its harness run's word when the harness runs it
  /// unwatched, else its own.
  package var showsStaysAwake: Bool { harnessRun?.staysAwake ?? staysAwake }

  /// An inactive conversation's `mica.lock` names a live process: another app (or a
  /// terminal) has a session on it, so this window can't start or post to it. Refreshed
  /// from disk (`MicroSpaceStore.reconcile`); never set for a session running here.
  package var activeElsewhere = false
  /// The window's harness runs this inactive row's conversation with no pane here
  /// watching it: an agent session the harness started for mail (fx-macroharness 0.8).
  /// The row shows what its summary says, and opening it attaches the pane rather than
  /// starting a second MICA. Nil for any other row (`AppModel+HarnessMail.swift` keeps it).
  package var harnessRun: HarnessRun?

  /// An agent session of the window's harness, as an inactive row shows it.
  package struct HarnessRun: Hashable, Sendable {
    package init(
      session: String, status: Status, progress: HarnessAgentProgress? = nil,
      isStarred: Bool? = nil, stop: AgentStop? = nil, agentStatus: AgentStatus? = nil,
      staysAwake: Bool? = nil
    ) {
      self.staysAwake = staysAwake
      self.session = session
      self.status = status
      self.progress = progress
      self.isStarred = isStarred
      self.stop = stop
      self.agentStatus = agentStatus
    }

    /// The harness's id for the session.
    package let session: String
    /// What its summary says it is doing.
    package let status: Status
    /// The agent's own progress, as its summary carries it (`set-progress`): the inactive
    /// row's still bar (macs-4). Nil when it has set none.
    package let progress: HarnessAgentProgress?
    /// Its summary's `starred`; nil before there is a summary, when the row's own (from
    /// `meta.json`) stands.
    package let isStarred: Bool?
    /// Its summary's `stay_awake` (item 013528); nil before there is a summary, when the
    /// row's own (from the listing) stands.
    package let staysAwake: Bool?
    /// Its summary's `stop` (as-macs-3): a pending one makes a working row say it stops after
    /// this turn, a stopped one is in `status` already. Nil when there is none.
    package let stop: AgentStop?
    /// Its summary's `status` (macs-1): the state as maha names it. Nil from a maha that
    /// sends none, when the row's fallback from `status` stands.
    package let agentStatus: AgentStatus?
  }

  /// The conversation's last-active time as its record says, from the last reconcile;
  /// the inactive row shows it. Nil for conversations with no time.
  package var lastActiveOnDisk: Date?
  /// The conversation's working directory (fx-microprotocol 1.62.0), in `Workdir`'s
  /// form: from its `meta.json` while the row is inactive (the last reconcile), then from
  /// MICA's `cwd-changed` while it runs. It belongs to the conversation, so it outlives the
  /// session. Nil (an older conversation, or no word yet) means the root.
  package var workdir: String?
  /// The conversation's home (fx-microprotocol 6.8.0, `docs/agent-home.md`), in `Workdir`'s
  /// form: from its `meta.json`'s `home` while the row is inactive, then from MICA's
  /// `cwd-changed` and the session summary while it runs. Its row sits there, working or not
  /// (item 102545; macs-1: no longer, the row sits at its package). Nil (no word, or an older harness)
  /// means the default.
  package var home: String?
  /// The folder the harness proposes for a folder conversation whose folder moved
  /// (`meta.json`'s `cwd_proposal`, fx-macroharness 1.110.0), from the last reconcile; only
  /// a proposal, since it rests on the names in the folder. Nil when there is none.
  package var cwdProposal: String?
  /// The agent's package (`<slug>.agent`, from the microspace root): from the harness's
  /// listing while the row is inactive, then from the session summary while it runs. Its
  /// row sits at the package's folder. Nil for an agent in the old store.
  package var package: String?
  /// The store's package event count when this session last sent its own `package`
  /// (`recordPackage`); 0 when it never has. A listing asked before it is stale for the row.
  package var packageEvent = 0
  /// The package's notice (lost, copy, name clash): the row's title says it
  /// (`name (lost)`), and its menu has the notice's actions. Nil when it has none.
  package var packageNotice: AgentPackageNotice?
  /// The file the agent is attached to, from the microspace root (its summary's `about`
  /// joined with its package's folder, while it runs; 084222): its transcript sits beside
  /// that file's view. Nil for a detached agent, or one not running.
  package var attachedFile: String?
  /// The agent's stamp as the harness lists it beside a package agent's id, which is the
  /// package's path (`docs/notes.md.agent`), not a stamp; nil for an old-store agent.
  package var listedStamp: String? = nil
  /// The short id and slug the harness lists beside a package agent's id, which holds
  /// neither (`Conversation.listedShort`, `listedSlug`); nil for an old-store agent.
  package var listedShort: String? = nil
  package var listedSlug: String? = nil
  /// The listing says the agent is a file agent (its `about` names a file), from the last
  /// reconcile; while it runs, `attachedFile` says so too.
  package var listedFileAgent = false
  /// A file agent: its package is named for its file (`notes.md.agent`), not for itself.
  package var isFileAgent: Bool { attachedFile != nil || listedFileAgent }
  /// What the agent will start with (054643), from the harness's listing while the row is
  /// inactive: its start screen and its composer's dimmed `Starts on …` line. Kept while it
  /// runs (the listing sends none then), so the line stays until MICA says its provider.
  package var startsWith: HarnessStartsWith? = nil
  /// The stamp the row is matched on: the listed one, else its conversation's.
  package var stamp: String? { listedStamp ?? conversationID.map(Conversation.stamp(of:)) }

  /// Its conversation's short id: the slug when named, else the stamp's time (macs-11).
  package var conversationShortID: String? { conversationName.map(shortID(of:)) }

  /// Its conversation's slug; nil when never named.
  package var conversationSlug: String? {
    conversationName.flatMap { name in
      Conversation.isPackageID(name) ? listedSlug : Conversation.slug(of: name)
    }
  }

  /// The short id of `id`, one of its conversations: a package agent's id is its package's
  /// path, so its short id is the listed one, else its listed stamp's time, never the path.
  private func shortID(of id: String) -> String {
    guard Conversation.isPackageID(id) else { return Conversation.shortID(of: id) }
    return listedShort ?? Conversation.shortID(of: listedStamp ?? id)
  }

  /// A conversation's row: a MICA session tied to a conversation on disk, which stays
  /// (inactive) when its session ends. A fresh session not yet announced isn't one.
  package var isConversationRow: Bool { kind == .microAgent && conversationID != nil }

  /// The activity the pane last stated for itself (`SessionEvent.activityChanged`):
  /// MICA's `title` states plus its open gates, decoded off the wire — the honest
  /// source the composed title used to be re-parsed for. Runtime-only, never saved;
  /// nil once exited (cleared with the other runtime signals).
  package var statedActivity: MicaActivity? = nil

  /// The usage limit stopping the agent, as its pane last said (MICA's `limit` event,
  /// fx-microprotocol 6.6.0; `MicaTranscript.limit`): at its prompt, the row reads Limited.
  /// Nil while not limited. Runtime-only, never saved; cleared with the other runtime signals.
  package var limit: LimitStatus?

  /// The input size of the agent's last request and the recommended maximum per call (the
  /// transcript's `contextTokens` and `contextMaxTokens`, 004435): the row warns when the
  /// first is above the second. Runtime-only, never saved; cleared with the other runtime
  /// signals. Nil before a figure came.
  package var contextTokens: Int?
  package var contextMaxTokens: Int?
  /// The figures are the harness's estimate before the first real call (175632): the row
  /// shows no over-maximum warning on them, which matches scopekit's `contextOverMax` guard.
  package var contextIsEstimate = false

  /// The pacer's hold on the agent (its summary's `held`, the pace-to-quota design; macs-1):
  /// idle at its prompt, the row reads `Waiting for a slot`, neutral. Nil while not held.
  /// Runtime-only, never saved; cleared with the other runtime signals.
  package var paceHold: PaceHold?

  /// The stop on the agent (its summary's `stop`, the agent-states design; as-macs-3):
  /// `pending` while it will stop once its current tool call ends, `stopped` once it has. Nil while there
  /// is none. Runtime-only, never saved; cleared with the other runtime signals.
  package var stop: AgentStop?

  /// The stop mark the harness lists for the agent while no session runs it (110258): an
  /// inactive row with one reads Stopped and offers Carry On. Set by `reconcile` on an
  /// inactive row only, nil on any other; a running agent's stop is `stop`.
  package var listedStop: AgentStop? = nil

  /// The agent's state and waiting mail as the harness lists them while no session runs it
  /// (`status`, `mail`; macs-2): an Off row's icon and State column. Set by `reconcile` on an
  /// inactive row only, empty on any other.
  package var listedState = ListedAgentState()

  /// The agent's state as maha names it (its summary's `status`, the agent and worker states
  /// design; macs-1): the row's icon and State column read it while it runs here. Nil from a
  /// maha that sends none, when `agentState`'s fallback stands (once the pane has stated an
  /// activity; before that the row reads Starting, 104435). Runtime-only, never saved;
  /// cleared with the other runtime signals.
  package var agentStatus: AgentStatus?

  /// The agent's emergency provider (em-macs-1): from its summary while it runs, from the
  /// harness's listing while it is inactive. Its row's badge and menu item, the composer's
  /// red, and the gauge's count read it. Runtime-only, never saved; the listing replaces it
  /// once the row is inactive.
  package var emergency = AgentEmergency()

  /// The model the agent runs on, its whole id, from its summary while it runs (023218):
  /// the list's Model column shows its short form. Runtime-only, never saved; nil when none
  /// is known.
  package var model: String?

  /// The provider's label, the account (Claude Code's) and the tier the agent runs on, from
  /// its `provider-changed` while it runs (110823): the list's Provider and Model columns.
  /// Runtime-only, never saved; nil when none is known.
  package var provider: String?
  package var account: String?
  package var tier: String?

  /// Clears a blank rename back to no rename, so an emptied field means "fall back".
  package var effectiveCustomTitle: String? {
    customTitle?.trimmingCharacters(in: .whitespaces).isEmpty == false ? customTitle : nil
  }
  package var customTitleOrEmpty: String {
    customTitle ?? ""
  }

  /// A title that survives re-saving, so "Clear Custom Title" only appears when set.
  package var hasCustomTitle: Bool { effectiveCustomTitle != nil }

  package init(
    id: ID, microspaceID: MicroSpace.ID, kind: Kind = .microAgent, ordinal: Int, createdAt: Date
  ) {
    self.id = id
    self.microspaceID = microspaceID
    self.kind = kind
    self.ordinal = ordinal
    self.createdAt = createdAt
  }

  /// The session's MICA conversation ID, as saves and restarts name it. The announced
  /// stamp wins (a short ID can match several conversations, and MICA refuses an
  /// ambiguous one); then the announcement (OSC 775, or the protocol's
  /// `conversationChanged`) — MICA's own statement of its current conversation;
  /// otherwise the saved conversation it was started on. Nil when there's none, which
  /// saves as a fresh conversation.
  package var conversationID: String? {
    guard kind == .microAgent else { return nil }
    if let stamp = announcedStamp { return stamp }
    if let announced = announcedConversation { return announced }
    // An inactive row, or a resume MICA hasn't confirmed yet: the conversation it names.
    return savedConversation
  }

  /// The conversation's directory name, slug and all (`2026-11-07-212940+1100-engineer`):
  /// for a running session, from the stamp and short ID protocol 2 announces (the bare
  /// stamp `conversationID` gives would read as the stamp's time); else `conversationID`.
  package var conversationName: String? {
    guard kind == .microAgent else { return nil }
    if let stamp = announcedStamp, let short = announcedConversation {
      return Conversation.name(stamp: stamp, shortID: short)
    }
    return conversationID
  }

  /// The displayed title: a custom name wins; then the terminal title as the process
  /// wrote it, its leading activity icon dropped on display only (the row's state word
  /// says the same thing — the human, 13 Oct — and the activity now travels as the enum,
  /// so the icon is mere decoration to strip). A protocol session that hasn't painted
  /// a terminal title names itself by its package, else by its announced conversation.
  package var title: String {
    guard kind == .microAgent, let packageNotice else { return plainTitle }
    return packageNotice.displayName(of: plainTitle)
  }

  /// The agent's conversation title, when it has one: its rename, else the title its pane
  /// set. Nil before either, so a caller can fall back to a name of its own
  /// (an attached agent's file name; macs-14). Never the conversation's id.
  package var conversationTitle: String? {
    kind == .microAgent ? ownTitle : nil
  }

  /// The session's own title: its rename, else the title its pane set; nil before either.
  private var ownTitle: String? {
    if let custom = effectiveCustomTitle { return custom }
    guard let terminalTitle, !terminalTitle.isEmpty else { return nil }
    let stripped = TitleActivity.stripped(terminalTitle)
    return stripped.isEmpty ? terminalTitle : stripped
  }

  /// The title without the package's notice: the identity rules' name (macs-1, 142507). A
  /// folder agent goes by its package folder's name, less `.agent` (`Conversation.packageName`),
  /// from the start (013530); the package is renamed with the agent, so the name stays true.
  /// That holds for a file agent, a clash and a copy too: the notice says which they are. An
  /// old-store agent with no package keeps its saved slug. Nothing else names a row (not the
  /// announced id, not the saved one): with none of these it is `new-agent`, the name the
  /// harness gives a nameless package, never a number.
  private var plainTitle: String {
    if let ownTitle { return ownTitle }
    if let name = package.flatMap(Conversation.packageName(of:)) { return name }
    if package == nil, let saved = savedConversation, let slug = Conversation.slug(of: saved) { return slug }
    return Self.newAgentName
  }

  /// What a package with no name is called (miha-1): its folder's name, `new-agent`.
  package static let newAgentName = "new-agent"

  /// What the process is doing, from what its pane stated — the wire enum read
  /// directly, no title re-parse. Nil once exited, or before the pane's first
  /// statement.
  package var activity: TitleActivity? {
    guard kind == .microAgent, state.isLive else { return nil }
    return TitleActivity(statedActivity)
  }
}

extension Session {
  /// Whether `other` differs from this row in a field the sidebar can show (115939). The
  /// fields left out are ones no sidebar code reads: the last notification, whether it was
  /// bannered, and the package events counted. A field added to `Session` counts as shown
  /// until listed here.
  package func differsInSidebar(from other: Session) -> Bool {
    sidebarView(of: other) != self
  }

  /// `other` with every field the sidebar cannot show set to this row's: the one place that
  /// says what is hidden.
  private func sidebarView(of other: Session) -> Session {
    var hidden = other
    hidden.lastNotification = lastNotification
    hidden.banneredThisAsk = banneredThisAsk
    hidden.packageEvent = packageEvent
    // The tool call's start time, and the context figures while the warning stays as it was,
    // are read by no sidebar code (213029).
    if hidden.toolCall.shown == toolCall.shown && hidden.toolCall.openCall == toolCall.openCall {
      hidden.toolCall = toolCall
    }
    if contextWarningSame(as: other) {
      hidden.contextTokens = contextTokens
      hidden.contextMaxTokens = contextMaxTokens
    }
    return hidden
  }

  /// Whether the row's context warning is the same as `other`'s: both off, or both on with the
  /// same figures (the warning's text shows them).
  private func contextWarningSame(as other: Session) -> Bool {
    switch (contextOverMax, other.contextOverMax) {
    case (false, false): return true
    case (true, true): return contextTokens == other.contextTokens && contextMaxTokens == other.contextMaxTokens
    default: return false
    }
  }

  /// Whether the context figures call for the warning: both seen, a maximum above 0, and the
  /// tokens above it. The one home of the rule `ContextWarning` follows; it matches
  /// scopekit's `MicaTranscript.contextOverMax`.
  package var contextOverMax: Bool {
    Self.contextOverMax(tokens: contextTokens, maxTokens: contextMaxTokens, estimate: contextIsEstimate)
  }

  package static func contextOverMax(tokens: Int?, maxTokens: Int?, estimate: Bool = false) -> Bool {
    guard !estimate, let tokens, let maxTokens else { return false }
    return maxTokens > 0 && tokens > maxTokens
  }

  /// The name of the first stored field in which this row differs from `other` as the sidebar
  /// sees it, for the log of what bumps the sidebar's revision (213029); "other" if none is found.
  package func firstSidebarDifference(from other: Session) -> String {
    let view = sidebarView(of: other)
    for (a, b) in zip(Mirror(reflecting: self).children, Mirror(reflecting: view).children) {
      guard let label = a.label, !Self.same(a.value, b.value) else { continue }
      if label == "toolCall" {
        return toolCall.shown != view.toolCall.shown ? "toolCall.shown" : "toolCall.openCall"
      }
      return label
    }
    return "other"
  }

  /// Equal by `Equatable` when the field has it (a `Date`'s sub-second change counts), else by
  /// its description.
  private static func same(_ a: Any, _ b: Any) -> Bool {
    func equal<T: Equatable>(_ a: T, _ b: Any) -> Bool { b as? T == a }
    if let a = a as? any Equatable { return equal(a, b) }
    return String(describing: a) == String(describing: b)
  }
}
