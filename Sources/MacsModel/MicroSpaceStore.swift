import Foundation
import MacroHarness
import MacsSharedCore
import MicroProtocol
import Observation

/// One window's selected session (macs-19): each window owns one (`MacroWindow.selection`),
/// and only the store sets it, so a session's removal moves every window's selection on.
@MainActor
@Observable
package final class SessionSelection {
  package fileprivate(set) var id: Session.ID?

  package init() {}
}

/// A session's last output (115118), kept apart from `MicroSpaceStore.sessions`: a line of
/// output wakes only what reads this session's time, not everything that watches the list.
@MainActor
@Observable
package final class ActivityClock {
  package fileprivate(set) var last: Date?
  /// `last`, readable with no watching, for a pass that is told of a change another way
  /// (`MicroSpaceStore.activityRevision`, 140642).
  @ObservationIgnored fileprivate(set) var unwatched: Date?

  init() {}

  fileprivate func set(_ date: Date?) {
    unwatched = date
    last = date
  }
}

/// A count that moves when one session changes (103735), so a reader of that session wakes
/// for its own changes alone, not for every other session's.
@MainActor
@Observable
final class SessionVersion {
  var count = 0
}

/// The app's single source of truth: open microspaces, their sessions, and the selection.
/// Pure model with no terminal or UI types, so it is fully unit-testable.
@MainActor
@Observable
package final class MicroSpaceStore {
  package private(set) var microspaces: [MicroSpace] = []
  /// The rows, hand-written as `@Observable` writes a stored property, so a pass can read
  /// them without watching them (`untracked`, 115939). Every write goes through `rows`'s
  /// `didSet`, which keeps the indexes and `sidebarRevision`.
  @ObservationIgnored private var rows: [Session] = [] {
    didSet { rowsChanged(from: oldValue) }
  }
  /// One counter per session: `session(_:)` watches its own, so a reader of one session wakes
  /// for that session's changes alone, where `sessions` wakes for any (103735).
  @ObservationIgnored private var versions: [Session.ID: SessionVersion] = [:]
  /// The one session `update` is writing, so `rowsChanged` need not compare them all.
  @ObservationIgnored private var touched: Session.ID?
  /// Every session; a reader of it wakes at any change to any session. Prefer `session(_:)`.
  package private(set) var sessions: [Session] {
    get {
      if untrackedReads == 0 { access(keyPath: \.sessions) }
      return rows
    }
    set { withMutation(keyPath: \.sessions) { rows = newValue } }
    _modify {
      if untrackedReads == 0 { access(keyPath: \.sessions) }
      _$observationRegistrar.willSet(self, keyPath: \.sessions)
      defer { _$observationRegistrar.didSet(self, keyPath: \.sessions) }
      yield &rows
    }
  }
  /// Goes up whenever a row changes in a field the sidebar can show, or rows come, go or
  /// move (115939): a pass that reads the rows `untracked` watches this instead, so a change
  /// the sidebar doesn't show (a notification) starts no pass.
  package private(set) var sidebarRevision = 0

  /// Goes up when a session's last output moves to a new step (140642). The list's pass reads
  /// last outputs unwatched (`untracked`) and watches this apart, so a line of output redraws
  /// that session's row alone (`activityMoved(since:)`), not a pass over every row.
  package private(set) var activityRevision = 0
  /// The `activityRevision` at each session's last move. Each reader (a window's list) keeps
  /// the revision it last saw, so one reader never empties what another has yet to read.
  @ObservationIgnored private var activityMovedAt: [Session.ID: Int] = [:]

  /// The sessions whose last output moved after `revision` (an earlier `activityRevision`).
  package func activityMoved(since revision: Int) -> Set<Session.ID> {
    Set(activityMovedAt.filter { $0.value > revision }.keys)
  }

  /// The first differing field of each bump of `sidebarRevision` by a row, counted for the
  /// minute's `sidebar bumps` log line (213029).
  @ObservationIgnored private var sidebarBumpFields: [String: Int] = [:]

  /// The minute's `sidebar bumps: field=count, ...` line (top 8, the rest as `other`), and a
  /// fresh minute; nil when nothing bumped it.
  package func takeSidebarBumps() -> [String: Int] {
    defer { sidebarBumpFields = [:] }
    return sidebarBumpFields
  }

  /// The line for counts summed over every store; nil when empty.
  package static func sidebarBumpsLine(_ counts: [String: Int]) -> String? {
    guard !counts.isEmpty else { return nil }
    let sorted = counts.sorted { ($0.value, $1.key) > ($1.value, $0.key) }
    var parts = sorted.prefix(8).map { "\($0.key)=\($0.value)" }
    let rest = sorted.dropFirst(8).reduce(0) { $0 + $1.value }
    if rest > 0 { parts.append("other=\(rest)") }
    return "sidebar bumps: " + parts.joined(separator: ", ")
  }
  /// Each row's position in `rows`, and each microspace's, in order: rebuilt when rows come,
  /// go or move (`reindex`), never for a row changed in place.
  @ObservationIgnored private var positions: [Session.ID: Int] = [:]
  @ObservationIgnored private var positionsIn: [MicroSpace.ID: [Int]] = [:]
  /// How many `untracked` blocks are open: while any is, reading the rows watches nothing.
  @ObservationIgnored private var untrackedReads = 0
  /// How many times the rows were indexed afresh (a test reads it).
  @ObservationIgnored package private(set) var reindexCount = 0
  /// When each agent row last became idle (`Session.isIdle`), in this run only (003050): the
  /// Active filter keeps it listed for `AgentFilter.idleLinger` after, so an agent between
  /// turns of a burst of mail doesn't flick out and back. A row idle when first seen, as
  /// after a relaunch, has none: it hides at once.
  @ObservationIgnored package private(set) var idleSince: [Session.ID: Date] = [:]
  /// Called with the moment an agent's linger ends, when one row has just become idle, so
  /// the owner redraws the list then.
  @ObservationIgnored package var onIdleBegan: ((Date) -> Void)?
  /// Bumped when a row's linger has ended since the last `lingerEnded` (042033); `isIdleListed` reads it, so whatever
  /// listed by it is built again.
  private var idleTick = 0
  /// `idleTick`, read untracked for the list's pass causes (175721).
  package var idleTickForLog: Int { idleTick }
  /// The active window's selection (macs-19): the one `select` sets and the queries read.
  /// The window that becomes active makes its own the active one (`activate`); the pointer
  /// itself is not observed, so a view watches only its own window's selection.
  @ObservationIgnored package private(set) var selection = SessionSelection()
  /// Every window's selection, the active one included, held weakly: a removed session
  /// moves on each that held it.
  @ObservationIgnored private var selections: [WeakSelection] = []
  /// How many package events sessions have sent (`recordPackage`), counted as they come: a
  /// listing asked at one count is stale for a row whose session has sent one since (135947).
  @ObservationIgnored package private(set) var packageEvents = 0
  package var selectedSessionID: Session.ID? { selection.id }
  package private(set) var lastActiveSessionID: [MicroSpace.ID: Session.ID] = [:]
  private var nextOrdinal: [MicroSpace.ID: [Session.Kind: Int]] = [:]
  /// Each session's last output (115118), made on first use and dropped with its session.
  @ObservationIgnored private var clocks: [Session.ID: ActivityClock] = [:]
  /// How finely the last output is kept: more output within the same step changes nothing.
  /// The cog's kick rounds to the same step (`SessionRowPresentation.cogKick`).
  private let activityStep: TimeInterval
  private let now: () -> Date

  package init(
    now: @escaping () -> Date = Date.init,
    activityStep: TimeInterval = MicaTranscript.pulseRedrawInterval
  ) {
    self.now = now
    self.activityStep = activityStep
  }

  // MARK: Queries

  package var selectedSession: Session? { selectedSessionID.flatMap(session) }

  package var selectedMicroSpaceID: MicroSpace.ID? { selectedSession?.microspaceID }

  /// One session. A reader wakes only when this session changes, or, if it is not there,
  /// when sessions come or go (103735).
  package func session(_ id: Session.ID) -> Session? {
    guard let position = positions[id] else {
      if untrackedReads == 0 { access(keyPath: \.sessions) }
      return nil
    }
    if untrackedReads == 0 { _ = version(id).count }
    return rows[position]
  }

  /// Runs `body` with the rows read but not watched: what it reads from `sessions`,
  /// `session(_:)` and `sessions(in:)` starts no observation. The caller watches
  /// `sidebarRevision` instead (115939).
  package func untracked<Result>(_ body: () -> Result) -> Result {
    untrackedReads += 1
    defer { untrackedReads -= 1 }
    return body()
  }

  private func version(_ id: Session.ID) -> SessionVersion {
    if let version = versions[id] { return version }
    let version = SessionVersion()
    versions[id] = version
    return version
  }

  package func microspace(_ id: MicroSpace.ID) -> MicroSpace? {
    microspaces.first { $0.id == id }
  }

  package func sessions(in microspaceID: MicroSpace.ID) -> [Session] {
    guard let at = positionsIn[microspaceID] else {
      if untrackedReads == 0 { access(keyPath: \.sessions) }
      return []
    }
    let all = sessions
    return at.map { all[$0] }
  }

  package var liveSessionCount: Int { sessions.count { $0.state.isLive } }

  /// The session's last output here; nil before any, or once it ends. Observed apart from
  /// `sessions` (115118).
  package func lastActivity(_ id: Session.ID) -> Date? {
    // Inside `untracked` the read watches nothing: the reader watches `activityRevision`.
    if let clock = clocks[id] { return untrackedReads > 0 ? clock.unwatched : clock.last }
    // Making the clock here is safe in a getter: `clocks` is `@ObservationIgnored`, and
    // the reader then observes the new clock's `last`.
    guard session(id) != nil else { return nil }
    let made = clock(id)
    return untrackedReads > 0 ? made.unwatched : made.last
  }

  /// Sessions that started waiting for the user while off screen; the Dock badge count.
  /// An ask dismissed on a client keeps its row's mark but leaves the count.
  package var attentionCount: Int { sessions.count(where: { $0.needsAttention && !$0.askDismissed }) }

  // MARK: MicroSpaces

  /// Adds the microspace, or returns the existing one if the same directory is already open.
  @discardableResult
  package func openMicroSpace(at url: URL) -> MicroSpace {
    openMicroSpace(MicroSpace(url: url))
  }

  /// Adds the microspace (local or remote), or returns the open one with the same ID.
  @discardableResult
  package func openMicroSpace(_ candidate: MicroSpace) -> MicroSpace {
    if let existing = microspace(candidate.id) { return existing }
    microspaces.append(candidate)
    return candidate
  }

  /// Removes the microspace and all its sessions; returns the removed session IDs so the
  /// caller can terminate their processes.
  @discardableResult
  package func closeMicroSpace(_ id: MicroSpace.ID) -> [Session.ID] {
    let removed = sessions(in: id).map(\.id)
    let held = selectionsHolding(Set(removed))
    sessions.removeAll { $0.microspaceID == id }
    for gone in removed {
      clocks[gone] = nil
      activityMovedAt[gone] = nil
    }
    microspaces.removeAll { $0.id == id }
    lastActiveSessionID[id] = nil
    nextOrdinal[id] = nil
    for selection in held { select(fallbackSelection(near: nil), in: selection) }
    return removed
  }

  // MARK: The macrospace's microspaces and conversations (restructuring 9)

  /// Brings the microspaces in line with a walk: in the walk's order, new ones added,
  /// gone ones dropped — but a gone one with a live session keeps its place at the end
  /// until the session ends. Returns the ids dropped, whose panes the caller ends.
  @discardableResult
  package func setMicroSpaces(_ walked: [MicroSpace]) -> [Session.ID] {
    let wanted = Set(walked.map(\.id))
    let lingering = microspaces.filter {
      !wanted.contains($0.id) && sessions(in: $0.id).contains { $0.state.isLive }
    }
    var dropped: [Session.ID] = []
    for gone in microspaces where !wanted.contains(gone.id) && !lingering.contains(gone) {
      dropped += closeMicroSpace(gone.id)
    }
    microspaces = walked + lingering
    return dropped
  }

  /// Brings a microspace's rows in line with its conversations on disk, `conversations`
  /// in the order they're to show (`ConversationIndex.ordered`). Every conversation gets
  /// a row (inactive when new); an inactive row whose conversation is gone, or that
  /// duplicates a live row (a session that switched to it), goes. Rows run: fresh MICA
  /// sessions not yet announced, then the conversations in order, then shells. An
  /// inactive row is marked active elsewhere when its lock names a live pid that
  /// `isOurs` doesn't claim. Selection is untouched unless its row went: then it moves to
  /// the live row that took its conversation (item 20261124230219: a harness agent resumed
  /// at launch merges the restored selection's row into its own), else the first row.
  package func reconcile(
    _ microspaceID: MicroSpace.ID, with conversations: [Conversation],
    packageListingAsked: Int? = nil, isOurs: (pid_t) -> Bool = { _ in false }
  ) {
    guard microspace(microspaceID) != nil else { return }
    var rows = sessions(in: microspaceID)
    let live = rows.filter { $0.kind == .microAgent && $0.state != .inactive }
    var claimed: Set<Session.ID> = []
    var ordered: [Session] = []
    for conversation in conversations {
      // A copy shares its original's stamp (arch 20261128000245), so it is matched by its
      // package, and an original never takes a copy's row.
      let isCopy = conversation.notice == .copy
      let matches: (Session) -> Bool = {
        guard $0.kind == .microAgent, !claimed.contains($0.id) else { return false }
        if isCopy { return $0.packageNotice == .copy && $0.package == conversation.package }
        // By the true stamp: a package agent's id is its path, a running one's the stamp.
        return $0.packageNotice != .copy && $0.stamp == conversation.stamp
      }
      var row: Session
      if !isCopy, let running = live.first(where: matches) {
        row = running
      } else if let inactive = rows.first(where: { $0.state == .inactive && matches($0) }) {
        row = inactive
        row.savedConversation = conversation.id
        if case .held(let pid) = conversation.lock, !isOurs(pid) {
          row.activeElsewhere = true
        } else {
          row.activeElsewhere = false
        }
      } else {
        row = makeSession(in: microspaceID, kind: .microAgent)
        row.state = .inactive
        row.savedConversation = conversation.id
        if case .held(let pid) = conversation.lock, !isOurs(pid) { row.activeElsewhere = true }
        rows.append(row)
      }
      row.lastActiveOnDisk = conversation.lastActive
      row.cwdProposal = conversation.cwdProposal
      // A running session's summary is fresher than the file, as for its workdir.
      if row.state == .inactive { row.isStarred = conversation.isStarred }
      // Stay Awake likewise (item 013528).
      if row.state == .inactive { row.staysAwake = conversation.staysAwake }
      // A running session's own `cwd-changed` is fresher than the file it writes.
      if row.state == .inactive || row.workdir == nil { row.workdir = conversation.workdir }
      // The home likewise: the running session's word is fresher than its `meta.json`.
      if row.state == .inactive || row.home == nil { row.home = conversation.home }
      // The package and its notice likewise: the running session's summary is fresher. But
      // a fresh listing (`packageListingAsked`: the event count when it was asked) wins
      // over a path no session event has changed since: a rename moves the folder and the
      // summary doesn't say (135947). A listing older than the row's last event loses.
      if row.state == .inactive || row.package == nil {
        row.package = conversation.package
      } else if let asked = packageListingAsked, row.packageEvent <= asked,
        let listed = conversation.package, listed != row.package
      {
        row.package = listed
      }
      if row.state == .inactive { row.packageNotice = conversation.notice }
      // The emergency flags likewise (em-macs-1): a running agent's summary says.
      if row.state == .inactive { row.emergency = conversation.emergency }
      // The stop mark only on an inactive row (110258): a running agent's summary says.
      row.listedStop = row.state == .inactive ? conversation.listedStop : nil
      // The listed state and mail on a row no session runs here (macs-2): an inactive one,
      // or one that exited or failed, whose listed word wins over its exit code (M2-1).
      row.listedState = row.state.isLive ? ListedAgentState() : conversation.listedState
      // A running agent's role comes from its summary; a row no session runs shows the listing's (133221).
      if !row.state.isLive { row.role = conversation.listedState.role }
      row.listedStamp = conversation.listedStamp
      row.listedShort = conversation.listedShort
      row.listedSlug = conversation.listedSlug
      row.listedFileAgent = conversation.isFileConversation
      // The listing says what it starts with only while it has no session; a running row
      // keeps the last word, for its dimmed line until MICA says its provider.
      if row.state == .inactive { row.startsWith = conversation.startsWith }
      claimed.insert(row.id)
      ordered.append(row)
    }
    let fresh = rows.filter {
      $0.kind == .microAgent && !claimed.contains($0.id) && $0.state != .inactive
    }
    let kept = fresh + ordered
    let keptIDs = Set(kept.map(\.id))
    let gone = Set(sessions(in: microspaceID).map(\.id)).subtracting(keptIDs)
    let held = selectionsHolding(gone).map { ($0, $0.id.flatMap(session)) }
    replaceRows(of: microspaceID, with: kept)
    for (selection, selected) in held {
      let heir = selected?.stamp.flatMap { gone in
        kept.first { $0.kind == .microAgent && $0.packageNotice != .copy && $0.stamp == gone }
      }
      select(heir?.id ?? kept.first?.id, in: selection)
    }
  }

  /// A conversation row's session ended here (its tab closed, or the app let it go): the
  /// row goes back to inactive, naming the conversation the session was last in (it may
  /// have switched), with every runtime trace dropped. Named in full, slug and all: the
  /// bare stamp protocol 2 announces would leave the row showing the stamp's time.
  package func markInactive(_ id: Session.ID) {
    update(id) {
      let current = $0.conversationName
      $0.state = .inactive
      $0.clearRuntimeSignals()
      $0.savedConversation = current
      $0.announcedConversation = nil
      $0.announcedStamp = nil
      $0.terminalTitle = nil
      $0.activeElsewhere = false
    }
    clearActivity(id)
  }

  /// An inactive row is about to start: back to starting, resuming its conversation.
  package func markStarting(_ id: Session.ID) {
    update(id) {
      $0.state = .starting
      $0.activeElsewhere = false
      $0.listedStop = nil
      $0.listedState = ListedAgentState()
    }
  }

  /// The harness sessions that inactive rows stand for (`Session.harnessRun`): `runs`
  /// replaces them all; a row not in it has none, and a live row never has one.
  package func setHarnessRuns(_ runs: [Session.ID: Session.HarnessRun]) {
    // A row starting has its run until its pane takes it (`takeHarnessRun`).
    for session in rows {
      let run = session.state == .inactive ? runs[session.id] : nil
      if session.harnessRun != run { update(session.id) { $0.harnessRun = run } }
    }
  }

  /// A new row (not inactive) whose pane is about to attach to the harness's session
  /// `run`: `takeHarnessRun` gives it to the pane at once.
  package func attachHarnessRun(_ id: Session.ID, _ run: Session.HarnessRun) {
    update(id) { $0.harnessRun = run }
  }

  /// The row's harness run, which its pane is about to attach to: taken off the row, so
  /// a later start (a restart) starts afresh.
  package func takeHarnessRun(_ id: Session.ID) -> Session.HarnessRun? {
    guard let run = session(id)?.harnessRun else { return nil }
    update(id) { $0.harnessRun = nil }
    return run
  }

  /// The conversation row for `conversation` in the microspace, matched on its stamp.
  package func conversationRow(_ conversation: String, in microspaceID: MicroSpace.ID) -> Session? {
    sessions(in: microspaceID).first {
      $0.kind == .microAgent && $0.conversationID.map { Conversation.same($0, conversation) } == true
    }
  }

  /// A new session value with the microspace's next ordinal for its kind; not added.
  private func makeSession(in microspaceID: MicroSpace.ID, kind: Session.Kind) -> Session {
    var ordinals = nextOrdinal[microspaceID] ?? [:]
    let assigned = ordinals[kind, default: 1]
    ordinals[kind] = assigned + 1
    nextOrdinal[microspaceID] = ordinals
    return Session(id: UUID(), microspaceID: microspaceID, kind: kind, ordinal: assigned, createdAt: now())
  }

  /// Replaces one microspace's rows, keeping the others' where they are.
  private func replaceRows(of microspaceID: MicroSpace.ID, with rows: [Session]) {
    var replaced: [Session] = []
    var inserted = false
    for session in sessions {
      if session.microspaceID == microspaceID {
        if !inserted {
          replaced += rows
          inserted = true
        }
      } else {
        replaced.append(session)
      }
    }
    if !inserted { replaced += rows }
    let keptIDs = Set(rows.map(\.id))
    if let last = lastActiveSessionID[microspaceID], !keptIDs.contains(last) {
      lastActiveSessionID[microspaceID] = nil
    }
    sessions = replaced
    let ids = Set(replaced.map(\.id))
    clocks = clocks.filter { ids.contains($0.key) }
    activityMovedAt = activityMovedAt.filter { ids.contains($0.key) }
  }

  // MARK: Sessions

  /// Adds a session to an open microspace and selects it. Returns nil for an unknown
  /// microspace. Ordinals are per microspace and kind. Restore passes `ordinal` to recreate a saved
  /// numbering and `conversation`/`directory` to resume a saved one; normal use leaves
  /// them nil.
  @discardableResult
  package func addSession(
    to microspaceID: MicroSpace.ID, kind: Session.Kind = .microAgent, ordinal: Int? = nil,
    conversation: String? = nil, directory: String? = nil, customTitle: String? = nil,
    selecting: Bool = true
  ) -> Session? {
    guard microspace(microspaceID) != nil else { return nil }
    var ordinals = nextOrdinal[microspaceID] ?? [:]
    let assigned = ordinal ?? ordinals[kind, default: 1]
    ordinals[kind] = max(ordinals[kind] ?? 1, assigned + 1)
    nextOrdinal[microspaceID] = ordinals
    var session = Session(
      id: UUID(), microspaceID: microspaceID, kind: kind, ordinal: assigned, createdAt: now())
    session.savedConversation = conversation
    session.savedDirectory = directory
    session.customTitle = customTitle
    sessions.append(session)
    if selecting { select(session.id) }
    return session
  }

  /// Records a shell's reported working directory (OSC 7) for the row display and the
  /// next macrospace save.
  package func recordDirectory(_ id: Session.ID, path: String) {
    update(id) { $0.currentDirectory = path }
  }

  /// Records who started a session, as its summary says (`StartedBy.text`); nil when the human
  /// did, or the harness says nothing. Unchanged values change nothing.
  package func recordStartedBy(_ id: Session.ID, _ text: String?) {
    guard let session = session(id), session.startedBy != text else { return }
    update(id) { $0.startedBy = text }
  }

  /// Records a session's role name, as its summary says (`roleName`); nil for none or `other`.
  /// Unchanged values change nothing.
  package func recordRole(_ id: Session.ID, _ role: String?) {
    guard let session = session(id), session.role != role else { return }
    update(id) { $0.role = role }
  }

  /// Records whether an exit 0 is the session's own `end-agent`, as its summary says
  /// (`StartedBy.endsItselfOnCleanExit`). Unchanged values change nothing.
  package func recordEndsItself(_ id: Session.ID, _ endsItself: Bool) {
    guard let session = session(id), session.endsItself != endsItself else { return }
    update(id) { $0.endsItself = endsItself }
  }

  /// Records an agent's own progress, as its summary says (`set-progress`); nil when it
  /// has set none. Unchanged values change nothing.
  package func recordProgress(_ id: Session.ID, _ progress: HarnessAgentProgress?) {
    guard let session = session(id), session.progress != progress else { return }
    update(id) { $0.progress = progress }
  }

  /// Records whether an agent has a tool call open, as its summary says (`tool`, item
  /// 140832), at `now` (`ToolCallSeen.clock()`); returns when to look again
  /// (`lookAgainAtToolCall`), or nil. Unchanged values change nothing.
  @discardableResult
  package func recordToolCall(_ id: Session.ID, open: Bool, now: Double) -> Double? {
    guard let session = session(id) else { return nil }
    var seen = session.toolCall
    let again = seen.take(open: open, now: now)
    if seen != session.toolCall { update(id) { $0.toolCall = seen } }
    return again
  }

  /// Records the call a summary names as the oldest open one (`open_call`, item 114833).
  /// Unchanged values change nothing.
  package func recordOpenCall(_ id: Session.ID, _ openCall: OpenCall?) {
    guard let session = session(id) else { return }
    var seen = session.toolCall
    seen.take(openCall: openCall)
    if seen != session.toolCall { update(id) { $0.toolCall = seen } }
  }

  /// Looks at an agent's open tool call again at `now`: the sparkle ticks once it has run a
  /// second. Returns when to look again, or nil.
  @discardableResult
  package func lookAgainAtToolCall(_ id: Session.ID, now: Double) -> Double? {
    guard let session = session(id) else { return nil }
    var seen = session.toolCall
    let again = seen.lookAgain(now: now)
    if seen != session.toolCall { update(id) { $0.toolCall = seen } }
    return again
  }

  /// Records the usage limit stopping an agent, as its pane says (`limit`); nil when it
  /// lifts. Unchanged values change nothing.
  package func recordLimit(_ id: Session.ID, _ limit: LimitStatus?) {
    guard let session = session(id), session.limit != limit else { return }
    update(id) { $0.limit = limit }
  }

  /// Records the pacer's hold on an agent, as its summary says (`held`; macs-1); nil when it
  /// is released. Unchanged values change nothing.
  package func recordPaceHold(_ id: Session.ID, _ hold: PaceHold?) {
    guard let session = session(id), session.paceHold != hold else { return }
    update(id) { $0.paceHold = hold }
  }

  /// Records the context figures of an agent's pane (004435): the last call's size and the
  /// recommended maximum. Unchanged values change nothing.
  package func recordContext(
    _ id: Session.ID, tokens: Int?, maxTokens: Int?, estimate: Bool = false
  ) {
    guard let session = session(id),
      session.contextTokens != tokens || session.contextMaxTokens != maxTokens
        || session.contextIsEstimate != estimate
    else { return }
    update(id) {
      $0.contextTokens = tokens
      $0.contextMaxTokens = maxTokens
      $0.contextIsEstimate = estimate
    }
  }

  /// Records the stop on an agent, as its summary says (`stop`; as-macs-3); nil when there
  /// is none. Unchanged values change nothing.
  package func recordStop(_ id: Session.ID, _ stop: AgentStop?) {
    guard let session = session(id), session.stop != stop else { return }
    update(id) { $0.stop = stop }
  }

  /// Records an agent's state as maha names it (its summary's `status`; macs-1); nil from a
  /// maha that sends none. Unchanged values change nothing.
  package func recordAgentStatus(_ id: Session.ID, _ status: AgentStatus?) {
    guard let session = session(id), session.agentStatus != status else { return }
    update(id) { $0.agentStatus = status }
  }

  /// Records whether an agent is starred, as its summary says (`starred`). Unchanged
  /// values change nothing.
  package func recordStarred(_ id: Session.ID, _ starred: Bool) {
    guard let session = session(id), session.isStarred != starred else { return }
    update(id) { $0.isStarred = starred }
  }

  /// Records whether an agent stays awake, as its summary says (`stay_awake`, item 013528).
  /// Unchanged values change nothing.
  package func recordStaysAwake(_ id: Session.ID, _ stays: Bool) {
    guard let session = session(id), session.staysAwake != stays else { return }
    update(id) { $0.staysAwake = stays }
  }

  /// Records a MICA session's working directory (`cwd-changed`) for the row display.
  package func recordWorkdir(_ id: Session.ID, cwd: String) {
    update(id) { $0.workdir = cwd }
  }

  /// Records a MICA session's home (`cwd-changed`'s `home`, or its summary's): where its
  /// row sits. Unchanged values change nothing.
  package func recordHome(_ id: Session.ID, home: String) {
    guard let session = session(id), session.home != home else { return }
    update(id) { $0.home = home }
  }

  /// Records a MICA session's package and its notice (the session summary's `package`,
  /// `lost`, `copy` and `clash`): where its row sits, and what its title says. Unchanged
  /// values change nothing.
  package func recordPackage(_ id: Session.ID, package: String?, notice: AgentPackageNotice?) {
    guard let session = session(id),
      session.package != package || session.packageNotice != notice
    else { return }
    packageEvents += 1
    let event = packageEvents
    update(id) {
      $0.package = package
      $0.packageNotice = notice
      $0.packageEvent = event
    }
  }

  /// Records the file a MICA session's agent is attached to (its summary's `about`, from
  /// the microspace root; 084222). Unchanged values change nothing.
  package func recordAttachedFile(_ id: Session.ID, path: String?) {
    guard let session = session(id), session.attachedFile != path else { return }
    update(id) { $0.attachedFile = path }
  }

  /// Records a MICA session's emergency provider (its summary's `emergency` and
  /// `emergency_provider`, a file session's its agent's; em-macs-1). Unchanged values change
  /// nothing.
  package func recordEmergency(_ id: Session.ID, _ emergency: AgentEmergency) {
    guard let session = session(id), session.emergency != emergency else { return }
    update(id) { $0.emergency = emergency }
  }

  /// Records the model a MICA session runs on, its whole id (its summary's `model`, 023218):
  /// the list's Model column. Unchanged values change nothing.
  package func recordModel(_ id: Session.ID, _ model: String?) {
    guard let session = session(id), session.model != model else { return }
    update(id) { $0.model = model }
  }

  /// Records the provider's label, the account and the tier a MICA session runs on (its
  /// `provider-changed`, also after `/tier` and `/provider`; 110823): the list's Provider and
  /// Model columns. Unchanged values change nothing.
  package func recordProviderTier(
    _ id: Session.ID, provider: String?, account: String?, tier: String?
  ) {
    guard let session = session(id),
      session.provider != provider || session.account != account || session.tier != tier
    else { return }
    update(id) {
      $0.provider = provider
      $0.account = account
      $0.tier = tier
    }
  }

  /// Records the conversation MICA announced about itself (OSC 775): the authoritative
  /// current-conversation ID for saves and restarts, preferred over the title parse
  /// (see `Session.conversationID`). Blank IDs are ignored — a blank never means
  /// "no conversation"; it means nothing was announced. Events for unknown sessions
  /// are ignored by `update` as everywhere else. The `stamp` (protocol 2) is recorded
  /// alongside, or cleared when absent, so it never outlives its conversation.
  package func recordConversation(_ id: Session.ID, conversation: String, stamp: String? = nil) {
    guard !conversation.trimmingCharacters(in: .whitespaces).isEmpty else { return }
    let stamp = stamp?.trimmingCharacters(in: .whitespaces).isEmpty == false ? stamp : nil
    update(id) {
      $0.announcedConversation = conversation
      $0.announcedStamp = stamp
    }
  }

  /// Keeps what MICA last asked for (OSC 777) so rows and the iPhone app can show it.
  /// A blank body clears — a notification of nothing says nothing.
  package func recordNotification(_ id: Session.ID, body: String) {
    let trimmed = body.trimmingCharacters(in: .whitespaces)
    update(id) { $0.lastNotification = trimmed.isEmpty ? nil : body }
  }

  /// Names the session (nil clears it): the custom title beats MICA's terminal title
  /// and the "Agent N" fallback in the row, the iPhone app and the
  /// notifications. A blank clears, so an emptied field means "fall back again".
  package func renameSession(_ id: Session.ID, to name: String?) {
    update(id) { $0.customTitle = name }
  }

  /// Resets a session for a restart in place: back to starting, attention dropped, and
  /// the resume state refreshed to what the session had at the moment of the restart —
  /// the conversation ID from the live title (MICA repaints it on `/switch-convo`, so
  /// it beats the save-time one). The row keeps its identity, ordinal, name and place.
  package func prepareRestart(_ id: Session.ID) {
    update(id) {
      $0.state = .starting
      $0.clearRuntimeSignals()
      if $0.kind == .microAgent, let current = $0.conversationID {
        $0.savedConversation = current
      }
    }
    clearActivity(id)
  }

  /// Readies a session whose saved conversation MICA couldn't find for a relaunch into
  /// a new one: back to starting, and every trace of the old conversation dropped —
  /// saved and announced alike — so the launch passes `-` and the next save can't
  /// carry the dead name forward.
  package func prepareFreshConversation(_ id: Session.ID) {
    update(id) {
      $0.state = .starting
      $0.clearRuntimeSignals()
      $0.savedConversation = nil
      $0.announcedConversation = nil
      $0.announcedStamp = nil
    }
  }

  /// What a launch needs to resume this session as it stands right now (see
  /// `prepareRestart`): the saved conversation and directory, nils meaning fresh.
  package func resume(of id: Session.ID) -> LaunchCommand.Resume {
    guard let session = session(id) else { return .fresh }
    return LaunchCommand.Resume(session)
  }

  /// Removes a session. If it was selected, selection moves to a neighbour in the same
  /// microspace, else to the most recently active session anywhere, else nothing.
  package func removeSession(_ id: Session.ID) {
    guard let index = sessions.firstIndex(where: { $0.id == id }) else { return }
    let removed = sessions.remove(at: index)
    clocks[id] = nil
    activityMovedAt[id] = nil
    if lastActiveSessionID[removed.microspaceID] == id {
      lastActiveSessionID[removed.microspaceID] = nil
    }
    for selection in selectionsHolding([id]) {
      select(fallbackSelection(near: removed), in: selection)
    }
  }

  /// Selects in the active window.
  package func select(_ id: Session.ID?) { select(id, in: selection) }

  /// Selects in one window's selection; a removal moves on a window that isn't active too.
  package func select(_ id: Session.ID?, in selection: SessionSelection) {
    guard let id else {
      selection.id = nil
      return
    }
    guard let session = session(id) else { return }
    selection.id = id
    lastActiveSessionID[session.microspaceID] = id
    onSelect?(session, selection)
  }

  /// Told of every selection, whatever made it (a click, a new session, a notification,
  /// a restore), with the window's selection that took it: that window reveals the row
  /// (`AppModel.reveal`).
  @ObservationIgnored package var onSelect: ((Session, SessionSelection) -> Void)?

  /// Makes `selection` the active one, the one `select` sets and the queries read, and
  /// keeps it among the windows' selections (macs-19).
  package func activate(_ selection: SessionSelection) {
    self.selection = selection
    track(selection)
  }

  /// Keeps a new window's selection among the windows' selections, so a removal moves it on.
  package func track(_ selection: SessionSelection) {
    selections.removeAll { $0.selection == nil }
    if !selections.contains(where: { $0.selection === selection }) {
      selections.append(WeakSelection(selection: selection))
    }
  }

  /// Drops a closed window's selection.
  package func forget(_ selection: SessionSelection) {
    selections.removeAll { $0.selection == nil || $0.selection === selection }
  }

  /// The windows' selections, the active one included, that hold one of `ids`.
  private func selectionsHolding(_ ids: Set<Session.ID>) -> [SessionSelection] {
    track(selection)
    return selections.compactMap(\.selection).filter { $0.id.map(ids.contains) ?? false }
  }

  /// Selects the microspace's most recently active session, falling back to its first one.
  package func selectMicroSpace(_ id: MicroSpace.ID) {
    let target = lastActiveSessionID[id] ?? sessions(in: id).first?.id
    if let target { select(target) }
  }

  // MARK: Reordering

  /// Moves a session among its siblings in the same microspace (drag and drop in the
  /// sidebar). Ordinals are identity, not position, so they don't change; selection stays
  /// on the moved session. A foreign session or an out-of-range index is a no-op.
  package func moveSession(_ id: Session.ID, to index: Int) {
    guard let moved = session(id) else { return }
    var siblings = sessions(in: moved.microspaceID)
    guard let from = siblings.firstIndex(where: { $0.id == id }),
      index >= 0, index <= siblings.count
    else { return }
    siblings.moveElement(at: from, toOffset: index)
    var reordered = siblings.makeIterator()
    // Same-microspace sessions may be interleaved with other microspaces' in the array, so
    // the reordered run is written back into the slots it already occupies.
    sessions = sessions.map {
      $0.microspaceID == moved.microspaceID ? reordered.next()! : $0
    }
  }

  /// Moves a microspace among the open ones (drag and drop in the sidebar). Selection is
  /// untouched, since it hangs off sessions. Unknown or out-of-range moves are no-ops.
  package func moveMicroSpace(_ id: MicroSpace.ID, to index: Int) {
    guard let from = microspaces.firstIndex(where: { $0.id == id }),
      index >= 0, index <= microspaces.count
    else { return }
    microspaces.moveElement(at: from, toOffset: index)
  }

  // MARK: Session events

  package func markExited(_ id: Session.ID, code: Int32?) {
    update(id) {
      $0.state = .exited(code: code)
      $0.clearRuntimeSignals()
    }
  }

  /// The process never ran; like an exit, it clears any attention flag, and the harness run
  /// its pane never took (215319: it would count the row as running under Active).
  package func markStartFailed(_ id: Session.ID) {
    update(id) {
      $0.state = .startFailed
      $0.harnessRun = nil
      $0.clearRuntimeSignals()
    }
  }

  /// Output is the first sign of life, so it also ends `.starting`. The time goes to the
  /// session's clock, and only when it moves to a new step (115118): the sessions change
  /// only for the first line.
  package func recordActivity(_ id: Session.ID) {
    guard session(id) != nil else { return }
    let stamp = now()
    let clock = clock(id)
    if clock.unwatched.map({ step(of: $0) != step(of: stamp) }) ?? true {
      clock.set(stamp)
      activityRevision += 1
      activityMovedAt[id] = activityRevision
    }
    update(id) { Self.markRunningIfStarting(&$0) }
  }

  /// Which `activityStep` a time falls in; every time is its own with no step.
  private func step(of date: Date) -> Double {
    let seconds = date.timeIntervalSinceReferenceDate
    return activityStep > 0 ? (seconds / activityStep).rounded(.down) : seconds
  }

  private func clock(_ id: Session.ID) -> ActivityClock {
    if let clock = clocks[id] { return clock }
    let clock = ActivityClock()
    clocks[id] = clock
    return clock
  }

  /// The session ended or restarts: it has no output here yet.
  private func clearActivity(_ id: Session.ID) {
    if let clock = clocks[id], clock.unwatched != nil {
      clock.set(nil)
      activityRevision += 1
      activityMovedAt[id] = activityRevision
    }
  }

  /// A blank title clears it, so the row falls back to its other names. A title is also
  /// a sign of life. No activity icon to parse: the activity travels only as the pane's
  /// stated enum (`recordActivity`).
  package func updateTerminalTitle(_ id: Session.ID, to title: String) {
    let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
    update(id) {
      $0.terminalTitle = trimmed.isEmpty ? nil : trimmed
      Self.markRunningIfStarting(&$0)
      Self.settleAttention(&$0)
    }
  }

  /// The pane stated the session's activity (protocol: MICA's `title` plus its open
  /// gates, decoded off the wire). A sign of life; and any non-ask state — back to
  /// work, or a pause (the human's own act) — means the wait was answered (perhaps from
  /// MICA's phone page, perhaps by the human at the keyboard), so the attention flag
  /// clears. The statement restates MICA's state fully; only the BANNER decision
  /// never trusts a mere note.
  package func recordActivity(_ id: Session.ID, stated: MicaActivity?) {
    recordActivity(id)
    update(id) {
      $0.statedActivity = stated
      Self.settleAttention(&$0)
    }
  }

  /// The ask-answer half both activity statements share: while the session isn't
  /// holding an open ask, the whole episode closes — nothing left to banner, badge or
  /// resurrect on the next leave.
  private static func settleAttention(_ session: inout Session) {
    guard session.activity?.isAnOpenAsk != true else { return }
    session.needsAttention = false
    session.askDismissed = false
    session.lastNotification = nil
    session.banneredThisAsk = false
  }

  /// Flags a live session as waiting for the user unseen.
  package func markNeedsAttention(_ id: Session.ID) {
    update(id) {
      if $0.state.isLive {
        $0.needsAttention = true
        $0.askDismissed = false
      }
    }
  }

  package func clearNeedsAttention(_ id: Session.ID) {
    update(id) {
      $0.needsAttention = false
      $0.askDismissed = false
    }
  }

  /// A client dismissed the open ask's notification: the row stays marked (the ask still
  /// waits), but the badge stops counting it.
  package func markAskDismissed(_ id: Session.ID) {
    update(id) { $0.askDismissed = true }
  }

  /// A banner went out for the session's current ask; its twin event must not post again.
  package func markBannered(_ id: Session.ID) {
    update(id) { $0.banneredThisAsk = true }
  }

  // MARK: The idle linger (003050)

  /// Whether the Active filter treats `session` as idle now: idle, and past its linger. A
  /// row idle with no moment noted (seen idle at launch) is past it.
  package func isIdleListed(_ session: Session) -> Bool {
    _ = idleTick
    guard session.isIdle else { return false }
    guard let since = idleSince[session.id] else { return true }
    return now().timeIntervalSince(since) >= AgentFilter.idleLinger
  }

  /// A linger may have ended: the lists that read `isIdleListed` are built again when one did.
  /// Bumps only when some row's linger ended since the last call (042033): a call for a linger
  /// an earlier call already covered starts no list pass with nothing to show.
  package func lingerEnded() {
    let moment = now()
    let last = lastLingerCheck
    lastLingerCheck = moment
    let ended = idleSince.values.contains {
      let end = $0.addingTimeInterval(AgentFilter.idleLinger)
      return end > last && end <= moment
    }
    if ended { idleTick &+= 1 }
  }

  /// When `lingerEnded` last ran.
  @ObservationIgnored private var lastLingerCheck = Date.distantPast

  /// Keeps the indexes and the sidebar's revision in step with a write to the rows: one
  /// walk, comparing the old rows with the new, and cheap for a row that didn't change.
  private func rowsChanged(from old: [Session]) {
    noteIdleChanges(from: old)
    var moved = old.count != rows.count
    var shown = moved
    if !moved {
      for (before, after) in zip(old, rows) {
        if before.id != after.id || before.microspaceID != after.microspaceID {
          moved = true
          shown = true
          break
        }
        if !shown, before != after, after.differsInSidebar(from: before) {
          shown = true
          sidebarBumpFields[after.firstSidebarDifference(from: before), default: 0] += 1
        }
      }
    }
    if moved { reindex() }
    if shown { sidebarRevision += 1 }
    wakeSessionReaders(from: old, moved: moved)
  }

  /// Wakes the readers of the sessions that changed (103735): the one `update` wrote, or, for
  /// any other write, every one that differs or has gone.
  private func wakeSessionReaders(from old: [Session], moved: Bool) {
    if let id = touched {
      touched = nil
      versions[id]?.count &+= 1
      return
    }
    if versions.isEmpty { return }
    if !moved {
      for (before, after) in zip(old, rows) where before != after {
        versions[after.id]?.count &+= 1
      }
      return
    }
    let now = Set(rows.map(\.id))
    let oldByID = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
    for row in rows where oldByID[row.id] != row { versions[row.id]?.count &+= 1 }
    for gone in oldByID.keys where !now.contains(gone) {
      versions[gone]?.count &+= 1
      versions[gone] = nil
    }
  }

  private func reindex() {
    reindexCount += 1
    var byID: [Session.ID: Int] = [:]
    var byMicrospace: [MicroSpace.ID: [Int]] = [:]
    byID.reserveCapacity(rows.count)
    for (index, row) in rows.enumerated() {
      byID[row.id] = index
      byMicrospace[row.microspaceID, default: []].append(index)
    }
    positions = byID
    positionsIn = byMicrospace
  }

  /// Notes the rows that became idle, or stopped being, between `old` and the rows.
  private func noteIdleChanges(from old: [Session]) {
    let before = Dictionary(old.map { ($0.id, $0.isIdle) }, uniquingKeysWith: { $1 })
    var began = false
    var kept: [Session.ID: Date] = [:]
    for session in rows where session.isIdle {
      if let since = idleSince[session.id] {
        kept[session.id] = since
      } else if before[session.id] == false {
        kept[session.id] = now()
        began = true
      }
    }
    if kept != idleSince { idleSince = kept }
    if began { onIdleBegan?(now().addingTimeInterval(AgentFilter.idleLinger)) }
  }

  // MARK: Private

  private static func markRunningIfStarting(_ session: inout Session) {
    if session.state == .starting { session.state = .running }
  }

  /// Writes the session back only when the change changed it: every write wakes all that
  /// watches `sessions`, a no-op's too (115118).
  private func update(_ id: Session.ID, _ change: (inout Session) -> Void) {
    guard let index = positions[id] else { return }
    var changed = rows[index]
    change(&changed)
    if changed != rows[index] {
      touched = id
      withMutation(keyPath: \.sessions) { rows[index] = changed }
    }
  }

  private func fallbackSelection(near removed: Session?) -> Session.ID? {
    if let removed {
      let siblings = sessions(in: removed.microspaceID)
      if let next = siblings.first(where: { $0.ordinal > removed.ordinal }) ?? siblings.last {
        return next.id
      }
    }
    let latest = { (session: Session) in self.clocks[session.id]?.last ?? session.createdAt }
    let byRecency = sessions.sorted { latest($0) > latest($1) }
    return byRecency.first?.id
  }
}

/// A window's selection, held without keeping the window alive.
private struct WeakSelection {
  weak var selection: SessionSelection?
}

extension Session {
  /// Drops what only a running process can assert: the attention flag, MICA's last
  /// note, its stated activity, progress and open tool call. Exit, start failure and
  /// restart all do.
  fileprivate mutating func clearRuntimeSignals() {
    needsAttention = false
    askDismissed = false
    lastNotification = nil
    banneredThisAsk = false
    statedActivity = nil
    progress = nil
    toolCall = ToolCallSeen()
    limit = nil
    contextTokens = nil
    contextMaxTokens = nil
    contextIsEstimate = false
    paceHold = nil
    stop = nil
    agentStatus = nil
  }
}

extension Array {
  /// Moves the element at `from` so it lands before the element that was at `offset` (the
  /// meaning of SwiftUI's `move(fromOffsets:toOffset:)` for one element, without SwiftUI).
  package mutating func moveElement(at from: Int, toOffset offset: Int) {
    let element = remove(at: from)
    insert(element, at: offset > from ? offset - 1 : offset)
  }

  /// The element at `index`, or nil past either end (a saved position may be stale).
  package subscript(safe index: Int) -> Element? {
    indices.contains(index) ? self[index] : nil
  }
}
