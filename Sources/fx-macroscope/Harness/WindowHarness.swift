import FXLog
import Foundation
import MacroHarness
import MacsSharedCore
import MamaProtocol
import MicroProtocol
import MacsModel
import MacsTerminal

/// The macro harness's start and end (macs-20): info for a start and an asked-for end,
/// error for an exit macs didn't ask for, with its stderr's last lines (the logging
/// design: a child that can't log its own crash is logged by its parent).
private let harnessLog = FXLog.Logger(category: "macroharness")

/// A window close's wait for the harness's answers to its `stop`s: `done` is called once,
/// when every stop has been answered or, sooner, when `finish` is called (the bound).
@MainActor
final class StopRound {
  private var left: Int
  private var done: (() -> Void)?

  init(count: Int, done: @escaping () -> Void) {
    left = count
    self.done = done
  }

  func answered() {
    left -= 1
    if left <= 0 { finish() }
  }

  func finish() {
    guard let done else { return }
    self.done = nil
    done()
  }
}

/// What `WindowHarness` needs of a harness process: `HarnessProcess` in production, a
/// fake in tests.
protocol HarnessConnection: AnyObject, Sendable {
  var client: HarnessClient { get }
  func start() throws
  /// Closes the harness's stdin: it ends every session and exits.
  func close()
  /// The harness's pid while it runs.
  var processID: pid_t? { get }
}

extension HarnessProcess: HarnessConnection {
  var processID: pid_t? { isRunning ? processIdentifier : nil }
}

/// One window's macro harness (fx-macroharness 0.3.0 or later for agents, 0.4.0 for the
/// mover, 0.5.1 for terminals, 0.6.0 for sharing; fx-agents-arch's
/// `macro-harness-design.md`, steps 5 to 8): the process the
/// window's sessions run in, each pane (and the mail mover) a watcher of one. The
/// harness lives as long as the window, at the most: started for the window's first
/// session (the mover, as the macrospace opens; again after it died), stopped by
/// closing its stdin when the window closes or the app quits, which ends every session
/// with it.
///
/// It routes the harness's lines to the sessions' handles by session, and carries their
/// input up. Each session's pid comes on its `started` reply (quit and the conversation
/// locks rely on it), and its `session-ended` comes once its instance has gone, so a
/// restart can resume the conversation at once.
@MainActor
final class WindowHarness {
  typealias MakeConnection =
    @MainActor (LaunchCommand, @escaping @Sendable (HarnessProcess.Event) -> Void) ->
    any HarnessConnection

  /// The macrospace root: every session's location is a folder within it. Nil for the
  /// "(no macrospace)" window's anonymous harness (fx-macroharness 0.14.0), whose
  /// locations are its listed folders' absolute paths.
  let root: URL?
  /// The anonymous harness's folders, as this window lists them (standardized and
  /// symlink-resolved): the launch's `--folder`s, then kept in step with `setFolders`.
  /// Empty for a macrospace's harness.
  private(set) var folders: [URL] = []
  /// Folders whose `remove-folder` the harness refused (a session still ending there):
  /// sent again as sessions end, until the harness lists them no longer.
  private var pendingRemovals: [URL] = []

  /// An anonymous harness: no macrospace, no mover, no mail.
  var isAnonymous: Bool { root == nil }

  private let makeConnection: MakeConnection
  /// The events this harness handed to the main thread, and the hops they took (115728).
  nonisolated let traffic = HarnessTraffic()
  /// How long an ending session (`session-ending`) may take to be `session-ended` before
  /// its handle is told it didn't, and let go: the harness's stop timeout (2 s), its
  /// kill, and room to spare. A kill a sandbox refuses never ends.
  var endTimeout: Duration = .seconds(5)

  private var connection: (any HarnessConnection)?
  /// Which launch is current: lines from an earlier, dying harness are dropped.
  private var token = UUID()
  private var handles: [HarnessSessionID: HarnessSessionHandle] = [:]
  /// Handles whose `start` hasn't been answered yet.
  private var starting: [HarnessSessionHandle] = []
  /// `scratch-new` requests out. Until each is answered, no session is known to be its
  /// agent: what a session no handle watches says is kept (`adoptedTraffic`), and none is
  /// offered a pane (`unwatched`).
  private var scratchesOut = 0
  /// The agent sessions a `scratch-new` started with this client already their watcher,
  /// that no handle has taken yet. The harness refuses an `attach` from a watcher
  /// ("already attached to …"), so a handle for one joins without asking (`open`).
  private var adoptable: Set<HarnessSessionID> = []
  /// What sessions no handle watches said while a `scratch-new` was out, or an adoptable
  /// session says before its handle begins: its greeting is sent once, after `scratch-made`,
  /// and an `attach` would have had it replayed. Handed to the handle that takes the
  /// session (`begin`); what isn't an adoptable's is dropped once no request is out.
  private var adoptedTraffic: [HarnessSessionID: [HarnessMessage]] = [:]
  /// The harness's last stderr lines: said when it dies, so the panes show why.
  private var stderrTail: [String] = []
  private static let stderrLines = 8
  /// Why this harness can't be used (a protocol it doesn't speak), once known.
  private var refusal: String?
  /// Set by `shutDown`: the harness's exit is asked for, not a crash.
  private var isShuttingDown = false
  /// The port the harness listens on for remote clients, while the window is shared.
  private(set) var sharedPort: Int?
  /// Told why, when sharing ends without an `unshare` (the harness died).
  var onSharingEnded: (@MainActor (String) -> Void)?
  /// Told each time the harness process starts (first, and again after it died).
  var onStarted: (@MainActor () -> Void)?
  /// Told when the link fails: the harness process didn't start, or it ended (item 103339).
  var onLinkFailed: (@MainActor () -> Void)?
  /// Whether the running harness starts viewer sessions (its `hello.kinds` lists
  /// `viewer`; fx-microprotocol 1.74.0's viewer protocol): opening a file is offered
  /// only then. False until its hello, and after it has gone.
  var offersViewers: Bool { registry.offers(HarnessKind.viewer) }
  /// Whether it starts editor sessions too (`hello.kinds` lists `editor`;
  /// fx-microprotocol 1.84.0's editor protocol): opening a file for editing is offered
  /// only then.
  var offersEditors: Bool { registry.offers(HarnessKind.editor) }
  /// Whether it serves the audit log (`hello.kinds` lists `audit`; fx-microprotocol
  /// 5.14.0's `docs/audit-log.md`, maha's step D): the Auditor row shows only then. A harness
  /// with the log off, or older than step D, leaves it out.
  var offersAudit: Bool { registry.offers(HarnessKind.audit) }
  /// Whether its hello has come (it lists the kinds it starts): what it offers is known
  /// from then on. False again once it has gone.
  var hasSaidHello: Bool { !registry.kinds.isEmpty }
  /// Every agent, terminal, viewer and editor session the harness runs, watched here or
  /// not (fx-macroharness 0.7.0's `sessions` and broadcasts; the mover isn't in it): the
  /// ones it started for mail, and the ones another client (the phone) started, have no
  /// pane of this window watching until one attaches. scopekit's registry keeps it (code
  /// split D, piece 7): from `list` (after `hello`, and after each `session-started`,
  /// whose broadcast carries no pid), the broadcasts, and the ends; what this keeps by
  /// session on top (the handles) is below.
  private(set) lazy var registry: HarnessSessionRegistry = {
    let registry = HarnessSessionRegistry { [weak self] in self?.connection?.client }
    registry.takes = { Self.isListed($0) }
    registry.onChange = { [weak self] in self?.registryChanged() }
    return registry
  }()
  /// Whether the registry lists a session of `kind`: the ones this window gives a pane
  /// or a row (the mover has neither).
  private static func isListed(_ kind: String) -> Bool {
    kind == HarnessKind.agent || kind == HarnessKind.terminal || kind == HarnessKind.viewer
      || kind == HarnessKind.editor
  }

  /// The registry's agent sessions.
  var agents: [HarnessSessionID: HarnessSessionInfo] {
    Dictionary(
      uniqueKeysWithValues: registry.sessions.filter { $0.kind == HarnessKind.agent }.map {
        ($0.session, $0)
      })
  }
  /// The agents in the middle of a turn (working, or asking, or waiting on an approval:
  /// `ResumeQuitQuestion.isMidTurn`), each named by its microspace's folder and, when its
  /// summary has one, its conversation's title, else an attached agent's file name
  /// ("folder/title", as the sidebar names it), so
  /// two agents in one microspace are two names; then the file agents mid-turn
  /// (`midTurnFileAgentNames`, backlog 20261125012915); sorted, no name twice. Quit asks
  /// about them. `forClose`: a window close's wait leaves out the kept-awake and standing
  /// ones, which a close doesn't stop (081024, 175802), so it doesn't wait for their turns.
  func midTurnAgentNames(forClose: Bool = false) -> [String] {
    let names = agents.values.filter {
      ResumeQuitQuestion.isMidTurn(state: $0.summary?.state)
        && !(forClose && $0.summary?.spared == true)
    }.map { info -> String in
      var name = folderName(of: info.location)
      if let title = info.summary?.title, !title.isEmpty {
        name += "/" + title
      } else if let file = info.summary?.attachedFilePath {
        // An attached agent with no title is named by its file (arch, 2 Dec; macs-14).
        let fileName = (file as NSString).lastPathComponent
        if !fileName.isEmpty { name += "/" + fileName }
      }
      return name
    }
    return Self.sortedOnce(names + midTurnFileAgentNames())
  }

  /// The agents of editors and viewers in the middle of a turn (their file session's
  /// `agentSummary`, while awake), each named by its microspace's folder and the file's
  /// name, as the sidebar names its row ("folder/notes.md"); sorted, no name twice. Unlike a
  /// folder agent, the harness doesn't resume their turns on relaunch (it reopens their
  /// files), so Quit's question says so (`ResumeQuitNote`).
  func midTurnFileAgentNames() -> [String] {
    let names = registry.sessions.filter {
      ($0.kind == HarnessKind.editor || $0.kind == HarnessKind.viewer)
        && ResumeQuitQuestion.isMidTurn(state: $0.summary?.agentSummary?.state)
    }.map { info -> String in
      let folder = folderName(of: info.summary?.microspace ?? info.location)
      guard let path = info.summary?.path, !path.isEmpty else { return folder }
      return folder + "/" + URL(fileURLWithPath: path).lastPathComponent
    }
    return Self.sortedOnce(names)
  }

  /// The agents the harness runs: its agent sessions, and the editors' and viewers' agents
  /// that are awake. Closing the macrospace's last window stops them all, except (with
  /// `forClose`) the kept-awake and standing ones, which it spares (`closeSpares`, 175802).
  func activeAgentCount(forClose: Bool = false) -> Int {
    registry.sessions.count {
      ($0.kind == HarnessKind.agent
        || (($0.kind == HarnessKind.editor || $0.kind == HarnessKind.viewer)
          && $0.summary?.isAgentAwake == true))
        && !(forClose && $0.summary?.spared == true)
    }
  }

  /// Whether a window close leaves the session's agent running: it stays awake (the cup)
  /// or is standing. The hub keeps such an agent when its last watcher leaves, and a close
  /// sends it no `stop`. This mirrors maha's `Session::outlives_watchers()`; backlog
  /// 093236 moves the rule to the hub, sent up as one summary field.
  func closeSpares(_ session: HarnessSessionID) -> Bool {
    registry.summary(session)?.spared == true
  }

  /// The folder a location names: its last component, or the root's for the root itself.
  private func folderName(of location: String) -> String {
    // The location "." is the root's own: `URL(fileURLWithPath: ".")` would resolve it
    // against the process's directory, so it is never made into a URL.
    let name =
      location == "." || location.isEmpty ? "" : URL(fileURLWithPath: location).lastPathComponent
    return name.isEmpty || name == "." ? root?.lastPathComponent ?? location : name
  }

  private static func sortedOnce(_ names: [String]) -> [String] {
    Array(Set(names)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
  }
  /// The mail the harness says it can't post (fx-macroharness 0.8.0's `mail-waiting`),
  /// until its `mail-cleared`: scopekit's board, emptied when the harness has gone.
  let mailBoard = HarnessMailBoard()
  /// What the harness is resuming after a relaunch (kind `resume`; fx-agents-arch's
  /// `docs/resume-after-relaunch-design.md`), for the sidebar's strip: fed by `resumeHandle`,
  /// emptied when the harness has gone. A local macrospace's harness only.
  let resumeQueue = ResumeQueue()
  private var resumeHandle: HarnessResume?
  /// `[macroharness] resume` for the next start of the harness only, over the setting (the
  /// window opened with Option held: this once, as `ask`); taken by that start.
  var resumeOnce: ResumeSetting?
  /// Told when `registry` or `mailBoard` changes.
  var onRegistryChanged: (@MainActor () -> Void)?

  init(root: URL, makeConnection: @escaping MakeConnection = WindowHarness.realConnection) {
    self.root = root.standardizedFileURL
    self.makeConnection = makeConnection
  }

  /// The "(no macrospace)" window's harness, for `folders` (fx-macroharness 0.14.0's
  /// `--anonymous`).
  init(
    anonymousFolders folders: [URL],
    makeConnection: @escaping MakeConnection = WindowHarness.realConnection
  ) {
    self.root = nil
    self.folders = folders.map(AnonymousMacroSpace.standard)
    self.makeConnection = makeConnection
  }

  static func realConnection(
    _ command: LaunchCommand, deliver: @escaping @Sendable (HarnessProcess.Event) -> Void
  ) -> any HarnessConnection {
    HarnessProcess(
      executable: URL(fileURLWithPath: command.executable), arguments: command.arguments,
      environment: command.environment, currentDirectory: command.currentDirectory,
      deliver: deliver)
  }

  /// The harness's pid while it runs: quit waits on it.
  var processID: pid_t? { connection?.processID }

  /// `directory` as a location within the root (`.` for the root itself); nil when it
  /// is outside, where the harness can't start a session. In an anonymous harness, a
  /// listed folder's path (the harness takes any path to it); nil for anything else.
  func location(of directory: URL) -> String? {
    // A scratch microspace, or a folder in one: its absolute path, in any harness (each
    // serves the scratch macrospace, fx-macroharness 1.92.0).
    if let scratchFolder, ScratchSpace.microspace(containing: directory, in: scratchFolder) != nil {
      return ScratchSpace.standard(directory)
    }
    guard let root else {
      let folder = AnonymousMacroSpace.standard(directory)
      return folders.contains(folder) ? folder.path : nil
    }
    return Self.relative(directory, to: root)
  }

  /// The folder a location the harness gave names: within the root, or (anonymous) the
  /// absolute path, symlink-resolved as this window keeps its folders (the harness's
  /// canonical `/private/tmp/x` is `/tmp/x` here).
  func directory(ofLocation location: String) -> URL {
    guard let root, !location.hasPrefix("/") else {
      return AnonymousMacroSpace.standard(URL(fileURLWithPath: location))
    }
    return location == "." ? root : root.appendingPathComponent(location)
  }

  // MARK: The anonymous harness's folders (fx-macroharness 0.14.0)

  /// The window's folders are `wanted` now: each new one is added (`add-folder`) and
  /// each gone one removed (`remove-folder`) on a running harness, never restarting it.
  /// A removal the harness refuses (a session still ending there) is sent again as
  /// sessions end. Nothing to send while it isn't running: its next launch lists them.
  func setFolders(_ wanted: [URL]) {
    guard isAnonymous else { return }
    let wanted = wanted.map(AnonymousMacroSpace.standard)
    let added = wanted.filter { !folders.contains($0) }
    let removed = folders.filter { !wanted.contains($0) }
    folders = wanted
    pendingRemovals.removeAll { wanted.contains($0) }
    guard connection != nil else {
      pendingRemovals = []
      return
    }
    for folder in added { add(folder) }
    for folder in removed { remove(folder) }
  }

  /// `add-folder`, whose answer only matters when it's refused, which is logged.
  private func add(_ folder: URL) {
    guard let client = connection?.client else { return }
    Task {
      if case .failure(let failure) = await client.addFolder(path: folder.path) {
        AppModel.log.error("fx-macroharness refused add-folder: \(failure.message)")
      }
    }
  }

  private func remove(_ folder: URL) {
    guard let client = connection?.client else { return }
    let token = self.token
    Task { @MainActor in
      let result = await client.removeFolder(location: folder.path)
      guard token == self.token, case .failure = result, !self.folders.contains(folder),
        !self.pendingRemovals.contains(folder)
      else { return }
      self.pendingRemovals.append(folder)
    }
  }

  /// A session ended: the removals it held up go again.
  private func retryRemovals() {
    let pending = pendingRemovals
    pendingRemovals = []
    for folder in pending { remove(folder) }
  }

  // MARK: Scratch microspaces (fx-macroharness 1.92.0; mitp `docs/scratch.md`)

  /// The scratch macrospace, whose microspaces this harness starts sessions in by their
  /// absolute paths; nil for none.
  var scratchFolder: URL?
  /// The anonymous harness's microspaces as its last `microspaces-changed` gave them, so
  /// one that changes the scratch rows re-walks the window.
  private let microspaceList = HarnessFolderList(client: { nil })

  /// A scratch request's answer, or the harness's refusal as a human reads it.
  enum ScratchOutcome: Equatable {
    case made(location: String, session: HarnessSessionID)
    case refused(String)
  }

  /// Sends a scratch request (`scratch-new`); `done` hears how it went, on the main actor.
  func scratch(_ request: HarnessRequest, done: @escaping @MainActor (ScratchOutcome) -> Void) {
    guard let client = scratchClient(refused: { done(.refused($0)) }) else { return }
    let token = self.token
    var isNew = false
    if case .scratchNew = request { isNew = true }
    if isNew { scratchesOut += 1 }
    Task { @MainActor in
      let result = await client.scratch(request)
      guard token == self.token else { return }
      if isNew {
        var made: HarnessSessionID?
        if case .success(.made(_, _, let session)) = result { made = session }
        scratchReturned(made: made)
      }
      done(Self.scratchOutcome(result))
      // Sessions offered no pane while it was out are offered now.
      if isNew, scratchesOut == 0 { registryChanged() }
    }
  }

  /// How a `scratch-note-new` went: the note made (its file and scratch microspace, both
  /// absolute, and the editor session the harness opened on it, this client its first
  /// watcher), or refused, with the harness's words.
  enum ScratchNoteOutcome: Equatable {
    case made(path: String, location: String, session: HarnessSessionID)
    case refused(String)
  }

  /// New Scratch Note (macs-6, fx-macroharness 1.145.0): asks for an empty note in the
  /// shared scratch microspace (`scratch-note-new`). Its editor session is this client's
  /// already, so it is held back from `unwatched` while the request is out and adopted
  /// after, as `scratch-new`'s agent is.
  func scratchNote(done: @escaping @MainActor (ScratchNoteOutcome) -> Void) {
    guard let client = scratchClient(refused: { done(.refused($0)) }) else { return }
    let token = self.token
    scratchesOut += 1
    Task { @MainActor in
      let result = await client.scratchNoteNew()
      guard token == self.token else { return }
      switch result {
      case .success(let note):
        scratchReturned(made: note.session)
        done(.made(path: note.path, location: note.location, session: note.session))
      case .failure(let failure):
        scratchReturned(made: nil)
        done(.refused(failure.message))
      }
      if scratchesOut == 0 { registryChanged() }
    }
  }

  /// The client a scratch request goes to; nil, with `refused` told why, when the harness
  /// can't be used or isn't running.
  private func scratchClient(refused: (String) -> Void) -> HarnessClient? {
    do {
      if let refusal { throw HarnessUnusable(reason: refusal) }
      try ensureRunning()
    } catch {
      refused(error.localizedDescription)
      return nil
    }
    guard let connection else {
      refused("fx-macroharness isn't running.")
      return nil
    }
    return connection.client
  }

  /// A `scratch-new` or `scratch-note-new` is back: the session it made, if any, is
  /// adoptable; once none is out, what other sessions said is dropped.
  private func scratchReturned(made session: HarnessSessionID?) {
    scratchesOut -= 1
    if let session {
      adoptable.insert(session)
      // Kept in `adoptedTraffic` already; the registry's copy would be a second.
      registry.discardHeld(for: session)
    }
    if scratchesOut == 0 { adoptedTraffic = adoptedTraffic.filter { adoptable.contains($0.key) } }
  }

  /// A scratch call's result as an outcome: made, or refused with the harness's words.
  nonisolated static func scratchOutcome(
    _ result: Result<HarnessScratchOutcome, HarnessCallFailure>
  ) -> ScratchOutcome {
    switch result {
    case .success(.made(let location, _, let session)):
      .made(location: location, session: session)
    case .failure(let failure): .refused(failure.message)
    }
  }

  // MARK: Making a microspace (fx-macroharness 1.6.0)

  /// How a `make-microspace` went: made, with the address its microbox got, or refused,
  /// with the harness's message, written to show as it is.
  enum MakeMicrospaceOutcome: Equatable {
    case made(address: String)
    case refused(String)
  }

  /// Makes `folder` a microspace with its microbox (`make-microspace`): `address` nil for
  /// the harness's default. The harness checks everything first; `done` hears how it
  /// went, on the main actor. The macrospace's `microspaces-changed` follows a make
  /// (`onMicrospacesChanged`).
  func makeMicrospace(
    at folder: URL, address: String?, done: @escaping @MainActor (MakeMicrospaceOutcome) -> Void
  ) {
    guard !isAnonymous, let location = location(of: folder) else {
      done(.refused("\(folder.path) isn't in this window's macrospace"))
      return
    }
    do { try start() } catch {
      done(.refused(error.localizedDescription))
      return
    }
    guard let connection else {
      done(.refused("fx-macroharness isn't running"))
      return
    }
    let token = self.token
    let client = connection.client
    Task { @MainActor in
      let result = await client.makeMicrospace(location: location, address: address)
      guard token == self.token else { return }
      switch result {
      case .success(let address): done(.made(address: address))
      case .failure(let failure): done(.refused(failure.message))
      }
    }
  }

  /// Links an orphaned file conversation to the file at `path` (fx-microprotocol
  /// 1.94.0's `relink`), in the microspace at `location`. `replace` lets it take the
  /// place of a conversation the file has already (never an awake one). `done` hears
  /// nil once relinked, or the harness's refusal.
  ///
  /// The same frame turns a folder conversation into a file's (no `replace`): the
  /// harness stops its session, relinks it and opens the file's session.
  func relink(
    conversation: String, location: String, path: String, replace: Bool,
    done: @escaping @MainActor (RelinkRefusal?) -> Void
  ) {
    do {
      if let refusal { throw HarnessUnusable(reason: refusal) }
      try ensureRunning()
    } catch {
      done(RelinkRefusal(message: error.localizedDescription))
      return
    }
    guard let connection else {
      done(RelinkRefusal(message: "fx-macroharness isn't running."))
      return
    }
    let token = self.token
    let client = connection.client
    Task { @MainActor in
      let result = await client.relink(
        conversation: conversation, location: location, path: path, replace: replace)
      guard token == self.token else { return }
      switch result {
      case .success: done(nil)
      // The frame's optional `reason` (scopekit 6.0.0's `HarnessCallFailure.reason`), kept as
      // it came; `RelinkRefusal.known` picks out the codes this app handles.
      case .failure(let failure):
        done(RelinkRefusal(message: failure.message, reason: failure.reason))
      }
    }
  }

  /// Whether the running harness offers `attach-agent` and `detach-agent` (its `hello` lists
  /// `attach-agent`, fx-microprotocol 8.7.0; the one-kind-of-agent design, 084222): Attach and
  /// Detach send them; before it, Attach falls back on `relink` and Detach is greyed out.
  var canAttach: Bool { refusal == nil && connection?.client.canAttach == true }

  /// Attaches the agent `agent` (its stamp) of the microspace at `location` to the file at
  /// `path`, relative to the microspace's root (`attach-agent`): the harness moves its package
  /// beside the file, restarting an idle active agent in place. `done` hears nil once
  /// attached, or the harness's refusal (`file-has-agent` names the file's agent).
  func attach(
    agent: String, location: String, path: String,
    done: @escaping @MainActor (AttachRefusal?) -> Void
  ) {
    sendAttachCall(done) { client in
      await client.attachAgent(agent: agent, location: location, path: path)
    }
  }

  /// Detaches the agent `agent` of the microspace at `location` from its file
  /// (`detach-agent`): the harness renames its package `Untitled N` in the same folder.
  /// `done` hears nil once detached, or the harness's refusal.
  func detach(
    agent: String, location: String, done: @escaping @MainActor (AttachRefusal?) -> Void
  ) {
    sendAttachCall(done) { client in await client.detachAgent(agent: agent, location: location) }
  }

  /// The frame of `attach` and `detach`, as `relink`'s: refused at once without a harness,
  /// and an answer to an older harness's call is dropped.
  private func sendAttachCall(
    _ done: @escaping @MainActor (AttachRefusal?) -> Void,
    _ call: @escaping @Sendable (HarnessClient) async -> Result<String?, HarnessCallFailure>
  ) {
    do {
      if let refusal { throw HarnessUnusable(reason: refusal) }
      try ensureRunning()
    } catch {
      done(AttachRefusal(message: error.localizedDescription))
      return
    }
    guard let connection else {
      done(AttachRefusal(message: "fx-macroharness isn't running."))
      return
    }
    let token = self.token
    let client = connection.client
    Task { @MainActor in
      let result = await call(client)
      guard token == self.token else { return }
      switch result {
      case .success: done(nil)
      case .failure(let failure):
        done(AttachRefusal(message: failure.message, reason: failure.reason, fileAgent: failure.agent))
      }
    }
  }

  /// Whether the running harness scans for agent packages (`hello` lists `agent-packages`,
  /// fx-microprotocol 6.11.0): then its `conversations` lists them, and `rescan` is offered.
  var offersPackages: Bool { refusal == nil && connection?.client.canRescan == true }

  /// The running harness's client when it offers packages: a lost package agent's history
  /// is read through it (`conversation-history`), since macs reads no package itself.
  var packageClient: HarnessClient? { offersPackages ? connection?.client : nil }

  /// The conversations of the microspace at `location` as the running harness lists them;
  /// nil when no harness runs, it offers no packages, or it refuses. Never starts the
  /// harness: a listing is a refresh, and a window without one reads the old store alone.
  func listedConversations(location: String) async -> [HarnessConversation]? {
    guard offersPackages, let client = connection?.client else { return nil }
    let token = self.token
    guard case .success(let items) = await client.conversations(location: location),
      token == self.token
    else { return nil }
    return items
  }

  /// Has the harness scan the microspace at `location` for agent packages again (`rescan`):
  /// the app came to the front, or a lost agent's Look Again. Nil once done, else the
  /// harness's words (no harness, or one without packages, says so at once).
  func rescan(location: String) async -> String? {
    guard offersPackages, let client = connection?.client else {
      return "This window's harness doesn't scan for agent packages."
    }
    switch await client.rescan(location: location) {
    case .success: return nil
    case .failure(let failure): return failure.message
    }
  }

  /// Whether the running harness detaches a file's agent (`hello` lists `attach-agent`,
  /// fx-microprotocol 8.7.0; design 084222): a drop of a file agent's package on its own asks
  /// to detach it only then.
  var offersDetach: Bool { refusal == nil && connection?.client.canAttach == true }

  /// Whether the running harness makes a new agent of a copied package
  /// (`new-agent-from-copy`, fx-microprotocol 8.7.0): a copy that carries a package, and
  /// Make a New Agent from This Copy, wait for it.
  var offersNewAgentFromCopy: Bool { refusal == nil && connection?.client.canNewAgentFromCopy == true }

  /// Detaches the agent `agent` (its stamp) of the microspace at `location` from its file
  /// (`detach-agent`): its package becomes `Untitled N.agent` in the same folder. Success is
  /// the package's new path from the microspace's root, when the harness says it; a refusal
  /// keeps its `reason` (`agent-busy`, `held-elsewhere`, …). Never starts the harness.
  func detachAgent(_ agent: String, location: String) async -> Result<String?, HarnessCallFailure> {
    guard offersDetach, let client = connection?.client else {
      return .failure(HarnessCallFailure(message: "This window's harness can't detach an agent from its file."))
    }
    return await client.detachAgent(agent: agent, location: location)
  }

  /// Makes a new agent of the copied package at `path` (from the root of the microspace at
  /// `location`) (`new-agent-from-copy`): a new stamp, its session and lock dropped. Nil once
  /// made, else the harness's words. Never starts the harness.
  func newAgentFromCopy(location: String, path: String) async -> String? {
    guard offersNewAgentFromCopy, let client = connection?.client else {
      return "This window's harness can't make a new agent from a copy."
    }
    switch await client.newAgentFromCopy(location: location, path: path) {
    case .success: return nil
    case .failure(let failure): return failure.message
    }
  }

  /// Asks the harness to look again for what a conversation is about (fx-macroharness
  /// 1.110.0's `repair`), in the microspace at `location`: an orphaned file's file, or a
  /// folder conversation's folder, by the ladder the harness runs (the file's identity,
  /// then its content; the folder's identity, then its names). `done` hears the new path
  /// when it paired, or the harness's refusal with its `reason`, kept as it came: the
  /// reasons are compared as strings (`RepairWords`), since `not-found` and `held-elsewhere`
  /// are `relink`'s too. A refusal can still have changed the record (`candidates`,
  /// `cwd_proposal`), so the caller reads the conversations again either way.
  func repair(
    conversation: String, location: String,
    done: @escaping @MainActor (RepairResult) -> Void
  ) {
    do {
      if let refusal { throw HarnessUnusable(reason: refusal) }
      try ensureRunning()
    } catch {
      done(.refused(RelinkRefusal(message: error.localizedDescription)))
      return
    }
    guard let connection else {
      done(.refused(RelinkRefusal(message: "fx-macroharness isn't running.")))
      return
    }
    let token = self.token
    let client = connection.client
    Task { @MainActor in
      let result = await client.repair(conversation: conversation, location: location)
      guard token == self.token else { return }
      switch result {
      case .success(let path): done(.paired(path: path))
      case .failure(let failure):
        done(.refused(RelinkRefusal(message: failure.message, reason: failure.reason)))
      }
    }
  }

  /// What a `delete-conversation` came to (093940).
  enum DeleteOutcome: Equatable {
    /// MICA moved the package to the Bin, so the Finder's Put Back can bring it back.
    case binned
    /// Gone, but not to the Bin (`conversation-removed` with no `bin`): removed for good.
    case removedForGood
    /// The harness's refusal, or why there is no harness to ask.
    case refused(String)
  }

  /// Deletes a conversation (fx-macroharness 1.96.0's `delete-conversation`) in the
  /// microspace at `location`; the harness stops a session running on it first. `done`
  /// hears whether it went to the Bin (`conversation-removed`'s `bin`, scki 18.0.0), or
  /// the harness's refusal.
  func deleteConversation(
    conversation: String, location: String,
    done: @escaping @MainActor (DeleteOutcome) -> Void
  ) {
    callForAnswer(
      done: { result in
        switch result {
        case .success(let removed): done(removed.bin == nil ? .removedForGood : .binned)
        case .failure(let refusal): done(.refused(refusal.reason))
        }
      },
      { client in
        await client.deleteConversation(conversation: conversation, location: location)
      })
  }

  /// Whether the running harness offers `archive-conversation` (scki 15.1.0's
  /// `canArchiveAgents`); false before the hello or with no harness.
  var offersArchive: Bool { connection?.client.canArchiveAgents ?? false }

  /// Archives an inactive conversation (fx-agents-arch's
  /// `docs/2026-12-02-archive-done-agents-design.md`) in the microspace at `location`: the
  /// harness moves its package into `z_archive/`. `done` hears nil once it's archived, or
  /// the harness's refusal (running, held elsewhere, a copy).
  func archiveConversation(
    conversation: String, location: String,
    done: @escaping @MainActor (String?) -> Void
  ) {
    callForRefusal(done: done) { client in
      await client.archiveConversation(conversation: conversation, location: location)
    }
  }

  /// Makes one harness call whose answer is only done or refused: `done` hears nil on
  /// success, or the refusal (the harness's, or why there is no harness to ask). An answer
  /// from a harness since replaced is dropped.
  private func callForRefusal<Answer>(
    done: @escaping @MainActor (String?) -> Void,
    _ call: @escaping @MainActor (HarnessClient) async -> Result<Answer, HarnessCallFailure>
  ) {
    callForAnswer(
      done: { result in
        switch result {
        case .success: done(nil)
        case .failure(let refusal): done(refusal.reason)
        }
      }, call)
  }

  /// Makes one harness call: `done` hears its answer, or the refusal (the harness's, or
  /// why there is no harness to ask). An answer from a harness since replaced is dropped.
  private func callForAnswer<Answer>(
    done: @escaping @MainActor (Result<Answer, CallRefusal>) -> Void,
    _ call: @escaping @MainActor (HarnessClient) async -> Result<Answer, HarnessCallFailure>
  ) {
    do {
      if let refusal { throw HarnessUnusable(reason: refusal) }
      try ensureRunning()
    } catch {
      done(.failure(CallRefusal(reason: error.localizedDescription)))
      return
    }
    guard let connection else {
      done(.failure(CallRefusal(reason: "fx-macroharness isn't running.")))
      return
    }
    let token = self.token
    let client = connection.client
    Task { @MainActor in
      let result = await call(client)
      guard token == self.token else { return }
      done(result.mapError { CallRefusal(reason: $0.message) })
    }
  }

  /// Why a harness call was refused, for a human.
  struct CallRefusal: Error {
    let reason: String
  }

  /// What a `rename-conversation` came to (the rename-agent design, step 5).
  enum RenameOutcome: Equatable {
    /// Renamed: the conversation's directory is `renamed` now.
    case renamed(String)
    /// A running agent renames itself at its next prompt; its summary retitles then.
    case pending
    /// The harness's refusal, as it is, for a human.
    case refused(String)
  }

  /// Whether the running harness offers `rename-conversation` (scki 6.29.0's
  /// `canRenameAgents`); false before the hello or with no harness.
  var offersRename: Bool { connection?.client.canRenameAgents ?? false }

  /// Renames a conversation (fx-macroharness's `rename-conversation`) in the microspace at
  /// `location` to `name`: `conversation` is its stamp, which a rename leaves alone. A
  /// running agent renames itself (at once, or `pending` mid-turn), a stopped one by MICA's
  /// one-shot; `done` hears which, or the refusal.
  func renameConversation(
    conversation: String, location: String, name: String,
    done: @escaping @MainActor (RenameOutcome) -> Void
  ) {
    do {
      if let refusal { throw HarnessUnusable(reason: refusal) }
      try ensureRunning()
    } catch {
      done(.refused(error.localizedDescription))
      return
    }
    guard let connection else {
      done(.refused("fx-macroharness isn't running."))
      return
    }
    let token = self.token
    let client = connection.client
    Task { @MainActor in
      let result = await client.renameConversation(
        conversation: conversation, location: location, name: name)
      guard token == self.token else { return }
      switch result {
      case .success(let rename): done(rename.pending ? .pending : .renamed(rename.renamed))
      case .failure(let failure): done(.refused(failure.message))
      }
    }
  }

  /// The macrospace's microspaces changed at the harness (`microspaces-changed`; a
  /// `make-microspace`, from any client): the window walks it again.
  var onMicrospacesChanged: (@MainActor () -> Void)?

  /// The resume queue's snapshot changed (`resumeQueue`): the rows read the new entries.
  var onResumeQueueChanged: (@MainActor () -> Void)?

  /// The account's usage limits as the harness sends them (fx-microprotocol 1.109.0): once
  /// after `hello` and on each newer set, before any session has spoken. Told the
  /// `usage-limits` message's text; the app's gauge keeps the latest per source
  /// (`UsageLimitsBoard.receive(payload:)`).
  var onUsageLimits: (@MainActor (String) -> Void)?

  /// The account's extra usage as the harness sends it (`usage-spend`, fx-microprotocol 6.9.0;
  /// macs-10): once after `hello` and on each newer set. The app's gauge keeps the newest per
  /// source (`UsageSpendBoard.keep`).
  var onUsageSpend: (@MainActor (UsageSpend) -> Void)?

  /// The pacer's state (`pacing`, fx-microprotocol's pacing; arch's pace-to-quota design,
  /// macs-1): a last value, replayed on attach.
  var onPacing: (@MainActor (Pacing) -> Void)?

  /// The Red Alert that is on, or nil when none is (`red-alert`, item 093439): on connect and
  /// on each change.
  var onRedAlert: (@MainActor (RedAlert?) -> Void)?

  /// Asks the hub to end the Red Alert or let all its agents go (the `red-alert` request). The
  /// hub's answer comes back as the detail, or the failure's message; a hub that doesn't offer
  /// `red-alert` fails at once.
  func redAlert(_ action: RedAlertAction) async -> Result<String, HarnessCallFailure> {
    guard let client = connection?.client else {
      return .failure(HarnessCallFailure(message: "not connected to the harness"))
    }
    return await client.redAlert(action)
  }

  /// Every Claude account's last figures (`claude-accounts`, scopekit 7.21.0), told the line's
  /// text, for the Pacer pane's Accounts section.
  var onClaudeAccounts: (@MainActor (String) -> Void)?

  /// The harness's `prepare-cold` events (133819): `compacting N of M` while agents compact,
  /// then one answer. Set by `prepareCold(progress:answer:)`.
  private var onPrepareColdProgress: (@MainActor (Int, Int) -> Void)?
  private var onPrepareColdAnswer: (@MainActor (PrepareColdAnswer) -> Void)?

  /// Whether the harness's `hello` offers `prepare-cold` (scopekit's `canPrepareCold`): an
  /// older one is never asked.
  var offersPrepareCold: Bool { refusal == nil && connection?.client.canPrepareCold == true }

  /// Asks the harness to compact its agents before a quit or restart; the answer comes once.
  func prepareCold(
    progress: @escaping @MainActor (Int, Int) -> Void,
    answer: @escaping @MainActor (PrepareColdAnswer) -> Void
  ) {
    onPrepareColdProgress = progress
    onPrepareColdAnswer = answer
    connection?.client.prepareCold()
  }

  /// A microspace's scheduled prompts (`scheduled-prompts`, scopekit 15.0.0; arch's scheduled
  /// prompts design, uharn-macs): told the microspace's location and its whole list, the last
  /// value replayed on attach; an empty list clears it.
  var onScheduledPrompts: (@MainActor (String, [ScheduledPrompt]) -> Void)?

  /// The navigation tree changed (`nav-root`, `nav-microspace` or `nav-level`, scopekit 20.2.0
  /// and 24.0.0; arch's maha-builds-the-tree and tree-on-expand designs): the client's
  /// `navTree` has taken it already.
  var onNavTree: (@MainActor () -> Void)?

  /// The microspaces' declared processes (`processes`, scopekit 23.1.0; arch's app-owned processes
  /// design, item 074504): every one, whole, on each change; none is sent while none is declared.
  var onProcesses: (@MainActor ([HarnessDeclaredProcess]) -> Void)?

  /// A viewer's window should be shown (`show-window`, scopekit's 112414; arch's design
  /// 095948): an agent's `file-view` asked for a window of its own. It follows the viewer's
  /// `session-started` when the viewer is new.
  var onShowWindow: (@MainActor (HarnessSessionID) -> Void)?

  /// Asks the harness to change the pace (`pacing-set`), from the Pace menu. No answer comes:
  /// the new state follows as `pacing`.
  func setPacing(_ change: PacingChange) {
    guard let client = connection?.client else { return }
    client.setPacing(change)
  }

  /// Asks the harness to put agents on their emergency provider, or take them off it
  /// (`emergency-on`, `emergency-off`; em-macs-1): `scope` names the agents (`CODE/STAMP`)
  /// or all of them. No answer comes: each agent's summary or listing follows. False when
  /// not connected, so the caller can say it wasn't sent.
  @discardableResult
  func setEmergency(_ on: Bool, scope: EmergencyScope) -> Bool {
    guard let client = connection?.client else { return false }
    return client.setEmergency(on, scope: scope)
  }

  /// An emergency switch can be sent: connected to the harness.
  var canSetEmergency: Bool { connection != nil }

  /// The harness offers `stop-after-turn` and `carry-on` (`agent-stop` in its hello; scki
  /// 10.0.2's `canStopAgents`); false before the hello or with no harness.
  var offersAgentStop: Bool { connection?.client.canStopAgents ?? false }

  /// Asks the harness to stop `agent` (`CODE/NAME`) once its current tool call ends (as-macs-3; 033541). No
  /// answer comes: its summary's `stop` follows.
  func stopAfterTurn(agent: String) {
    guard let client = connection?.client, client.canStopAgents else { return }
    client.stopAfterTurn(agent: agent)
  }

  /// Asks the harness to lift the stop on `agent` (`carry-on`). No answer comes.
  func carryOn(agent: String) {
    guard let client = connection?.client, client.canStopAgents else { return }
    client.carryOn(agent: agent)
  }

  /// The harness takes `process-stop` and `process-start` (`process-control` in its hello;
  /// scopekit's `canControlProcesses`, 081634); false before the hello or with no harness.
  var offersProcessControl: Bool { connection?.client.canControlProcesses ?? false }

  /// Stops the declared process `name` of the microspace at `location`. No answer comes: the
  /// `processes` list follows, with it `stopped`.
  func stopProcess(location: String, name: String) {
    guard let client = connection?.client, client.canControlProcesses else { return }
    client.stopProcess(microspace: location, name: name)
  }

  /// Starts a declared process that was stopped; same keys and answer as `stopProcess`.
  func startProcess(location: String, name: String) {
    guard let client = connection?.client, client.canControlProcesses else { return }
    client.startProcess(microspace: location, name: name)
  }

  /// The harness takes `reminder-cancel` (`reminders` in its hello; scki 20.4.0's
  /// `canCancelReminders`); false before the hello or with no harness.
  var offersReminderCancel: Bool { connection?.client.canCancelReminders ?? false }

  /// Asks the harness to cancel reminder `id` of the agent with start stamp `stamp`, in the
  /// microspace at `location`. No answer comes: the microspace's new list follows.
  func cancelReminder(location: String, stamp: String, id: String) {
    guard let client = connection?.client, client.canCancelReminders else { return }
    client.cancelReminder(microspace: location, stamp: stamp, id: id)
  }

  /// The harness takes `reminder-enable` (`reminder-switch` in its hello; scopekit's
  /// `canSwitchReminders`, 140744); false before the hello or with no harness.
  var offersReminderSwitch: Bool { connection?.client.canSwitchReminders ?? false }

  /// Asks the harness to switch reminder `id` of the agent with start stamp `stamp`, in the
  /// microspace at `location`, on or off. No answer comes: the microspace's new list follows.
  func switchReminder(location: String, stamp: String, id: String, on: Bool) {
    guard let client = connection?.client, client.canSwitchReminders else { return }
    client.switchReminder(microspace: location, stamp: stamp, id: id, on: on)
  }

  /// A channel for an agent session at `location` (a microspace's root), resuming
  /// `conversation` (MICA's argument; `-` for a new one), starting in `cwd` (relative to
  /// the microspace; nil for its root), with `home` its home (agent home, macs-7: a new
  /// agent's folder; nil leaves MICA's default). It starts when its pane starts it. No
  /// `core`: a new conversation runs on MICA's configured core, and `/provider` moves it.
  /// `liftStop` asks the harness to lift the agent's stop as it starts (macs-10). `file`
  /// starts a new agent attached to a file, with its view (103935).
  func channel(
    location: String, conversation: String = LaunchCommand.newConversation,
    cwd: String? = nil, home: String? = nil, file: FileStart? = nil, liftStop: Bool = false
  ) -> HarnessMicaChannel {
    // So the log can say where a new agent was told to live (111251).
    harnessLog.info(
      "agent start: location \(location) conversation \(conversation) cwd \(cwd ?? "-") home \(home ?? "-")"
        + (file == nil ? "" : " file"))
    return HarnessMicaChannel(
      harness: self, location: location,
      payload: Self.json(
        Self.agentStartPayload(conversation: conversation, cwd: cwd, home: home, file: file)),
      liftStop: liftStop)
  }

  /// An agent `start` payload's fields: `conversation` unless it is a new one, `cwd` and
  /// `home` unless they are the root. A harness older than the home ignores `home`, and
  /// `cwd` still starts the agent there. `file` (from the microspace root) and `view`
  /// (`editor` or `viewer`) go together, for a new agent attached to a file (maha's
  /// protocol, "Agent sessions").
  static func agentStartPayload(
    conversation: String, cwd: String?, home: String?, file: FileStart? = nil
  ) -> [String: Any] {
    var payload: [String: Any] = [:]
    if conversation != LaunchCommand.newConversation { payload["conversation"] = conversation }
    if let cwd, cwd != "." { payload["cwd"] = cwd }
    if let home, home != "." { payload["home"] = home }
    if let file {
      payload["file"] = file.path
      payload["view"] = file.view.rawValue
    }
    return payload
  }

  /// The window's mail mover, as a session of this harness (one per harness: a second
  /// start joins the first). It starts when the controller starts it.
  func mover(deliver: @escaping @Sendable (MacromailOutput) -> Void) -> HarnessMover {
    HarnessMover(harness: self, deliver: deliver)
  }

  /// An audit session of this harness, for the Auditor's view; it starts when the model opens
  /// it (`open()`).
  func audit(_ callbacks: HarnessAudit.Callbacks) -> HarnessAudit {
    HarnessAudit(harness: self, callbacks: callbacks)
  }

  /// Starts the harness if it isn't running, for its broadcasts (its registry and waiting
  /// mail) before any session of this window has started.
  func start() throws {
    if let refusal { throw HarnessUnusable(reason: refusal) }
    try ensureRunning()
  }

  /// Stops the harness, and every session with it: its stdin closes. The pid, for quit
  /// to wait on.
  @discardableResult
  func shutDown() -> pid_t? {
    let pid = processID
    sharedPort = nil
    if connection != nil { isShuttingDown = true }
    connection?.close()
    return pid
  }

  /// Set by `releaseSessions`: no handle sends a `detach` or `stop` any more.
  private var releasesSessions = false

  /// Lets go of every session without telling the harness: each handle is closed, but
  /// none sends a `detach` (the last watcher leaving would end its agent as stopped, so
  /// it wouldn't resume after a relaunch). Quit uses it before `shutDown`, so the
  /// harness sees only the end of its input, and no later close (a pane's `terminate`, a
  /// session still starting) sends one either. Not undone until the harness starts again.
  func releaseSessions() {
    releasesSessions = true
    for handle in handles.values { handle.close() }
  }

  /// Set by `stopAgentsThenShutDown`: an agent handle that closes late (its session was
  /// still starting) stops its session, as the ones already started were.
  private var stopsLateAgents = false
  /// The window close's wait, while it runs, and the agent handles still starting that it
  /// counts: each answers when its `started` has come and its `stop` is answered, or when
  /// its start fails.
  private var closeRound: StopRound?
  private var lateStarts: Set<ObjectIdentifier> = []
  /// Set once the window's close has begun: a second `stopAgentsThenShutDown` has nothing
  /// to do.
  private var isClosingWindow = false
  /// How long a window close waits for the harness to answer its `stop`s.
  static let stopAnswerLimit: Duration = .seconds(3)

  /// A window closed (the human confirmed it): every agent session this window holds is
  /// stopped, not detached, so the harness does not resume it after a relaunch (a
  /// detach then end of input is what a quit does too, and a quit's agents are resumed:
  /// maha cannot tell the two apart). It sends one `stop` per started agent session, and
  /// one for each agent still starting (attaching ones too) once its `started` has come,
  /// waits for the answers for at most `limit` (a refused stop is logged and does not
  /// hold the close; a start that fails answers for itself), then closes the harness's
  /// stdin (`shutDown`). Returns at once, with the harness's pid for quit to wait on; the
  /// wait runs in a task. The handles are released first, as a quit does, so no pane's
  /// own close sends a `detach` as well. With no agent started or starting it is
  /// `shutDown`.
  @discardableResult
  func stopAgentsThenShutDown(within limit: Duration = WindowHarness.stopAnswerLimit) -> pid_t? {
    let pid = processID
    guard !isClosingWindow else { return pid }
    isClosingWindow = true
    // A kept-awake or standing agent is not stopped: it ends with the harness as in a quit,
    // carries no stop mark, and resumes when the macrospace reopens (081024, 175802). One
    // still starting has no summary yet, and is stopped.
    let sessions = handles.values.filter { $0.kind == "agent" }.compactMap(\.session)
      .filter { !closeSpares($0) }
    let pending = starting.filter { $0.kind == "agent" }
    releaseSessions()
    stopsLateAgents = true
    guard !sessions.isEmpty || !pending.isEmpty, let connection else {
      shutDown()
      return pid
    }
    let token = self.token
    let client = connection.client
    let round = StopRound(count: sessions.count + pending.count) { [weak self] in
      guard let self, token == self.token else { return }
      self.closeRound = nil
      self.lateStarts = []
      self.shutDown()
    }
    closeRound = round
    lateStarts = Set(pending.map { ObjectIdentifier($0) })
    // Closed here, so each is stopped as its `started` arrives, whether or not its pane
    // has been terminated by then.
    for handle in pending { handle.close() }
    for session in sessions {
      Task { @MainActor in
        if case .failure(let failure) = await client.stop(session: session) {
          AppModel.log.error(
            "window close: stop of \(session) failed: \(String(describing: failure))")
        }
        round.answered()
      }
    }
    Task { @MainActor in
      try? await Task.sleep(for: limit)
      round.finish()
    }
    return pid
  }

  /// Whether `pid` is an instance this harness runs (until its `session-ended`), watched
  /// here or not: a conversation it holds isn't another app's.
  func owns(_ pid: pid_t) -> Bool {
    pid > 0
      && (handles.values.contains { $0.pid == pid } || registry.sessions.contains { $0.pid == pid })
  }

  /// Whether `handle` has no live session behind it (092143): it is not starting, and it
  /// never began, is finished or closed, is not the handle fed for its session, or its
  /// session has ended. A row or slot on such a handle shows a picture nothing feeds.
  /// A session the registry merely doesn't list for a moment doesn't make it stale.
  func isStale(_ handle: HarnessSessionHandle) -> Bool {
    if handle.isAwaitingStart { return false }
    guard let session = handle.session, !handle.isClosed, !handle.isFinished else { return true }
    return handles[session] !== handle || registry.hasEnded(session)
  }

  /// Whether a pane of this window watches the session, or is attaching to it.
  func isWatched(_ session: HarnessSessionID) -> Bool {
    handles[session] != nil || starting.contains { $0.attachingTo == session }
  }

  /// The registry's sessions no pane of this window watches or is attaching to, oldest
  /// first: each wants a pane (the human, 7 Nov: no session the harness runs is left
  /// unwatched while its window is open).
  var unwatched: [HarnessSessionInfo] {
    // While a `scratch-new` is out, its agent isn't known: attaching to it would be refused.
    // So is it while a start or attach is out (084757): the harness makes this client a
    // session's watcher before it sends the `started` reply, and a `session-started` can be
    // handled first, so the session of the start in flight looks unwatched, and a second
    // attach to it is refused ("already attached", a failed row). The last reply taken
    // offers what was held back (`open`).
    // An attach names its session, which `isWatched` already covers, so only a start (its
    // session unknown) and a scratch gate the rest (133652: an attach nobody answered hid
    // every other new session, and its row and ask, for three minutes).
    let waiting = registry.sessions.filter { !isWatched($0.session) && !letGo.contains($0.session) }
    guard scratchesOut == 0, newStartsOut == 0 else {
      noteHeld(waiting.count)
      return []
    }
    heldLogged = false
    return waiting.sorted {
      ($0.session.count, $0.session) < ($1.session.count, $1.session)
    }
  }

  /// How many sessions `unwatched` holds back for a start or scratch in flight (logged).
  var heldSessionCount: Int {
    guard scratchesOut != 0 || newStartsOut != 0 else { return 0 }
    return registry.sessions.filter { !isWatched($0.session) && !letGo.contains($0.session) }.count
  }

  /// A channel that attaches to an agent session the harness already runs (one it
  /// started for mail, or another client started), rather than starting one: it starts
  /// when its pane starts it.
  func channel(attachingTo session: HarnessSessionID) -> HarnessMicaChannel {
    let info = registry.info(session)
    return HarnessMicaChannel(
      harness: self, location: info?.location ?? ".", payload: nil, attachingTo: session)
  }

  /// A viewer of the file at `path` (relative to `location`, a microspace's), to start;
  /// or (`attachingTo`) one the harness already runs, joined. It starts when opened.
  func viewer(
    location: String, path: String, attachingTo session: HarnessSessionID? = nil
  ) -> HarnessViewer {
    HarnessViewer(harness: self, location: location, path: path, attachingTo: session)
  }

  /// An editor session's handle: `open()` starts it (or joins the one open already).
  func editor(
    location: String, path: String, attachingTo session: HarnessSessionID? = nil
  ) -> HarnessEditor {
    HarnessEditor(harness: self, location: location, path: path, attachingTo: session)
  }

  /// `directory` relative to `base` in `Workdir`'s form (`.` for `base` itself); nil
  /// when it is outside. Both resolved, so a symlinked path matches its target.
  nonisolated static func relative(_ directory: URL, to base: URL) -> String? {
    Workdir.relative(
      root: base.standardizedFileURL.resolvingSymlinksInPath().path,
      dir: directory.standardizedFileURL.resolvingSymlinksInPath().path)
  }

  /// A start payload as JSON text; nil for none.
  static func json(_ payload: [String: Any]) -> String? {
    guard !payload.isEmpty,
      let data = try? JSONSerialization.data(
        withJSONObject: payload, options: [.sortedKeys, .withoutEscapingSlashes])
    else { return nil }
    return String(decoding: data, as: UTF8.self)
  }

  // MARK: Sharing (fx-macroharness 0.6.0)

  /// Turns the harness's network listener on, on `port` (nil: one the system picks),
  /// for remote clients presenting `token`, starting the harness if it isn't running.
  /// Returns the port bound; throws with the harness's message when it refuses (a port
  /// in use, say), or when it has gone.
  /// `placeSource` (the Location item's device id) goes with it when the harness takes a
  /// place (`canPlace`); nil leaves the harness's choice as it was.
  func share(port: Int?, token: String, placeSource: String? = nil) async throws -> Int {
    if let refusal { throw HarnessUnusable(reason: refusal) }
    try ensureRunning()
    guard let connection else { throw HarnessUnusable(reason: "fx-macroharness isn't running.") }
    let launch = self.token
    let source = connection.client.canPlace ? placeSource : nil
    let result = await connection.client.share(port: port, token: token, placeSource: source)
    guard launch == self.token else {
      throw HarnessUnusable(reason: refusal ?? "fx-macroharness ended.")
    }
    switch result {
    case .success(let bound):
      sharedPort = bound
      return bound
    case .failure(let failure):
      throw HarnessUnusable(reason: "fx-macroharness: \(failure.message)")
    }
  }

  /// Turns the listener off, dropping every remote client; sessions a pane watches carry
  /// on.
  func unshare() {
    guard sharedPort != nil else { return }
    sharedPort = nil
    guard let client = connection?.client else { return }
    Task { _ = await client.unshare() }
  }

  // MARK: Place (the agent-location design, scki 7.14.0)

  /// A remote device offers its place (`place-offered`): its id and model. The app asks
  /// once whether it is the source (`LocationSource`).
  var onPlaceOffered: (@MainActor (PlaceDevice) -> Void)?

  /// The agents' place changed (`place-changed`): the new place, or nil and why.
  /// (`MacsSharedCore.Place`, by its module: the app's own `Place` is a sidebar place.)
  var onPlaceChanged: (@MainActor (MacsSharedCore.Place?, PlaceGone?) -> Void)?

  /// Tells the harness the device whose place is the agents' (nil: none, which withdraws
  /// it as `off`), when it takes a place and is running; a harness that starts later is
  /// told in `share`. A refusal is logged with the harness's message, never a place.
  func setPlaceSource(_ device: String?) {
    guard let client = connection?.client, client.canPlace else { return }
    Task {
      if case .failure(let failure) = await client.placeSource(device: device) {
        AppModel.log.error("fx-macroharness refused place-source: \(failure.message)")
      }
    }
  }

  // MARK: Focus (fx-macroharness 1.2.0, "Phone notifications")

  /// The session this window has on screen now (`AppModel.syncFocus`): a weak handle,
  /// not an id, so a session still starting gets the focus once it has begun, and a
  /// closed pane's goes with it.
  private weak var focusHandle: HarnessSessionHandle?
  /// The focus last sent on this connection; nil is none, which is where a new client
  /// starts.
  private(set) var sentFocus: HarnessSessionID?

  /// The window's focus is `handle`'s session (nil: none). Sent only when it changes,
  /// and again to a harness started afresh; it never starts the harness.
  func focus(on handle: HarnessSessionHandle?) {
    focusHandle = handle
    syncFocus()
  }

  private func syncFocus() {
    guard let connection else { return }
    let wanted = focusHandle.flatMap { $0.isFinished || $0.isClosed ? nil : $0.session }
    guard wanted != sentFocus else { return }
    sentFocus = wanted
    let client = connection.client
    Task { _ = await client.focus(session: wanted) }
  }

  // MARK: The handles' side

  fileprivate func open(_ handle: HarnessSessionHandle) throws {
    if let refusal { throw HarnessUnusable(reason: refusal) }
    try ensureRunning()
    guard let connection else { return }
    starting.append(handle)
    let token = self.token
    let client = connection.client
    let (attaching, kind, location, payload, liftStop) = (
      handle.attachingTo, handle.kind, handle.location, handle.payload, handle.liftStop
    )
    // Already this client's (`scratch-new`): nothing to ask, the handle just takes it.
    if let attaching, adoptable.contains(attaching) {
      Task { @MainActor in
        guard token == self.token else { return }
        let start = HarnessSessionStart(
          session: attaching, kind: kind, location: location, attached: true)
        self.started(handle, result: .success(start))
      }
      return
    }
    // Until its reply is in, what a session no handle watches yet says is held for it.
    registry.beginStart()
    startsOut += 1
    let isNew = attaching == nil
    if isNew { newStartsOut += 1 }
    // Whichever of the reply and the timeout comes first finishes the request; the other
    // finds it done (133652: no timeout left `startsOut` up for three minutes).
    let request = PendingRequest()
    let timeout = requestTimeout
    let ceiling = requestCeiling
    let sentAt = ContinuousClock.now
    Task { @MainActor in
      try? await Task.sleep(for: timeout)
      guard !request.done, token == self.token else { return }
      if !handle.failsOnTimeout {
        // 175510, 220501: the mover and an agent have no second pane to offer a late
        // session, so their handle waits for the answer. The counts are released (133652),
        // the registry's hold is kept so the session's first lines wait for the reply too.
        AppModel.log.warning(
          "harness \(attaching == nil ? "start" : "attach") unanswered after \(timeout): still waiting for the \(handle.kind)")
        request.released = true
        self.waitingOut += 1
        if isNew { self.newStartsOut -= 1 }
        self.startsOut -= 1
        if self.startsOut == 0, self.waitingOut == 0 { self.endedEarly = [:] }
        // Its `failed` is a note line (the pane's or the Mailer's), not an end.
        handle.failed("fx-macroharness is slow to answer: still waiting for the \(handle.kind).")
        self.registryChanged()
        // The wait has a ceiling: a dropped reply must not strand the row for good.
        let rest = max(ceiling - timeout, .zero)
        try? await Task.sleep(for: rest)
        guard !request.done, token == self.token else { return }
        let seconds = Int((ContinuousClock.now - sentAt) / .seconds(1))
        AppModel.log.error(
          "harness \(attaching == nil ? "start" : "attach") of \(handle.kind) unanswered after \(seconds) s: giving up")
        self.finish(
          request, handle, isNew: isNew,
          result: .failure(
            HarnessCallFailure(
              message: "no answer in \(max(seconds / 60, 1)) minutes: Restart to try again."
            )))
        return
      }
      AppModel.log.error(
        "harness \(attaching == nil ? "start" : "attach") unanswered after \(timeout): giving up")
      self.finish(
        request, handle, isNew: isNew,
        result: .failure(HarnessCallFailure(message: "fx-macroharness didn't answer in time.")))
    }
    Task { @MainActor in
      let result =
        if let attaching {
          await client.attachSession(attaching)
        } else {
          await client.startSession(
            kind: kind, location: location, payload: payload, liftStop: liftStop)
        }
      guard token == self.token else { return }
      let answerSeconds = (ContinuousClock.now - sentAt) / .seconds(1)
      let answered =
        "harness \(attaching == nil ? "start" : "attach") of \(kind) answered after \(String(format: "%.1f", answerSeconds)) s"
      if answerSeconds > 10 { AppModel.log.warning("\(answered)") } else { AppModel.log.info("\(answered)") }
      if request.done {
        // The timeout failed this handle already. The harness may have made this client the
        // session's watcher: it is left to `unwatched`, which offers it a pane of its own
        // (a later attach refused "already attached" is logged, no failed row). The handle
        // is not revived: its row shows the failure (133652).
        AppModel.log.info("harness: a start or attach answered after its timeout; the session is offered a pane")
        self.registryChanged()
        return
      }
      self.finish(request, handle, isNew: isNew, result: result)
    }
  }

  /// A start or attach's end, by its reply or its timeout.
  private func finish(
    _ request: PendingRequest, _ handle: HarnessSessionHandle, isNew: Bool,
    result: Result<HarnessSessionStart, HarnessCallFailure>
  ) {
    request.done = true
    started(handle, result: result)
    // A waiting handle's counts were released at its timeout.
    if !request.released {
      if isNew { newStartsOut -= 1 }
      startsOut -= 1
    } else {
      waitingOut -= 1
    }
    if startsOut == 0, waitingOut == 0 { endedEarly = [:] }
    registry.endStart()
    // Sessions offered no pane while a start was out (another client's, or one whose
    // `session-started` came first) are offered now.
    if request.released || startsOut == 0 || (isNew && newStartsOut == 0) { registryChanged() }
  }

  /// One info line each time `unwatched` starts holding sessions back: why, and how many.
  private func noteHeld(_ waiting: Int) {
    guard waiting > 0, !heldLogged else { return }
    heldLogged = true
    AppModel.log.info(
      "harness: \(waiting) session(s) wait for a pane: scratchesOut \(scratchesOut), newStartsOut \(newStartsOut), startsOut \(startsOut)"
    )
  }

  fileprivate func send(
    _ payload: String, for handle: HarnessSessionHandle,
    refused: @escaping @MainActor (String) -> Void
  ) {
    // Never a silent drop: a line with nowhere to go is refused, so the pane gives it
    // back in the field and says so (a file session's first message once vanished here).
    guard let session = handle.session else {
      AppModel.log.error("harness input dropped: the \(handle.kind) session hasn't started")
      refused("the agent hasn't started yet")
      return
    }
    guard let connection else {
      AppModel.log.error("harness input dropped: the harness isn't running")
      refused("the harness isn't running")
      return
    }
    let token = self.token
    connection.client.sendInput(session: session, payload: payload) { message in
      DispatchQueue.main.async {
        MainActor.assumeIsolated {
          guard token == self.token else { return }
          refused(message)
        }
      }
    }
  }

  /// Answers the approval `ask` of the handle's session (fx-macroharness 1.8.0's `decide`):
  /// `answered` hears nil when it was taken, or why not, in a person's words (the client's
  /// `HarnessDecideOutcome.failureWords`), or why it could not be sent at all.
  fileprivate func decide(
    ask: String, decision: HarnessDecision, for handle: HarnessSessionHandle,
    answered: @escaping @MainActor (String?) -> Void
  ) {
    decide({ client, session in
      await client.decide(session: session, ask: ask, decision: decision)
    }, for: handle, answered: answered)
  }

  /// Answers the approval `ask` with one of the choices it offered (fx-scopekit 7.5.0's
  /// `decide(session:ask:choice:)`); only ever for a gate that offered choices, as an older
  /// harness ignores `choice` and approves.
  fileprivate func decide(
    ask: String, choice: String, for handle: HarnessSessionHandle,
    answered: @escaping @MainActor (String?) -> Void
  ) {
    decide({ client, session in
      await client.decide(session: session, ask: ask, choice: choice)
    }, for: handle, answered: answered)
  }

  private func decide(
    _ make: @escaping @Sendable (HarnessClient, HarnessSessionID) async -> HarnessDecideOutcome,
    for handle: HarnessSessionHandle, answered: @escaping @MainActor (String?) -> Void
  ) {
    guard let session = handle.session, let connection else {
      answered("the agent hasn't started")
      return
    }
    let token = self.token
    let client = connection.client
    Task { @MainActor in
      let outcome = await make(client, session)
      // A reconnect meanwhile: the answer is lost, and a notification's wait times out.
      guard token == self.token else { return }
      answered(outcome.failureWords)
    }
  }

  /// A typed call about the handle's session (fx-macroharness 0.9.0's `queue` and
  /// `unqueue`, 1.5.0's `label` and `pause`): `make` makes it, given the client and the
  /// session; `refused` hears the harness's refusal, or why it could not be sent at all
  /// (no session yet, no harness); `replied` hears the value of an accepted one.
  fileprivate func call<Value: Sendable>(
    _ make: @escaping @Sendable (HarnessClient, HarnessSessionID) async ->
      Result<Value, HarnessCallFailure>,
    for handle: HarnessSessionHandle,
    refused: @escaping @MainActor (String) -> Void,
    replied: (@MainActor (Value) -> Void)? = nil
  ) {
    guard let session = handle.session, let connection else {
      refused("the agent hasn't started")
      return
    }
    let token = self.token
    let client = connection.client
    Task { @MainActor in
      let result = await make(client, session)
      guard token == self.token else { return }
      switch result {
      case .success(let value): replied?(value)
      case .failure(let failure): refused(failure.message)
      }
    }
  }

  /// This client's id, as the harness's `hello` gave it: a queued entry's `client` says
  /// who queued it. Nil before the hello.
  var clientID: Int? { connection?.client.clientID }

  /// Whether the running harness offers `restart-agent` for a session of `kind` (its
  /// `hello.features`, scopekit 4.1.0); false before the hello or with no harness.
  func offersAgentRestart(ofKind kind: String) -> Bool {
    connection?.client.canRestartAgent(ofKind: kind) ?? false
  }

  /// Whether the running harness offers `stop-agent` for a session of `kind`.
  func offersAgentStop(ofKind kind: String) -> Bool {
    connection?.client.canStopAgent(ofKind: kind) ?? false
  }

  /// Whether the running harness offers `unpause` (its `hello.features`, scopekit 6.32.0).
  var offersUnpause: Bool { connection?.client.canUnpause ?? false }

  /// Whether the running harness offers `dismiss` (its `hello.features`, scopekit 6.32.0).
  var offersDismiss: Bool { connection?.client.canDismiss ?? false }

  /// Whether the running harness sends the navigation tree (`nav-tree` in its `hello`).
  var offersNavTree: Bool { connection?.client.offers(feature: HarnessFeature.navTree) ?? false }

  /// Whether the running harness offers `resume-go-all` (Start all): an older one would do a
  /// bare go, so the button stays off without it.
  var offersResumeGoAll: Bool {
    connection?.client.offers(feature: HarnessFeature.resumeGoAll) ?? false
  }

  /// The navigation tree as the harness last sent it; empty with no harness.
  var navTree: NavTreeStore { connection?.client.navTree ?? NavTreeStore() }

  /// Whether the running harness sends a row's children when asked (`nav-levels` in its
  /// `hello`, scopekit 24.0.0; arch's tree-on-expand design).
  var offersNavLevels: Bool { connection?.client.canOpenLevels ?? false }

  /// The levels and hidden choice this window last asked of its client: a new client starts
  /// from none.
  private var levelsAsked: (open: Set<String>, showsHidden: Bool)?

  /// Asks the harness for the levels `open` and no others, and for hidden files or not
  /// (`showHidden`, `openLevels`, `closeLevels`), sending only what changed: the rows open at
  /// once go in one `openLevels`. Says whether it closed any, which drops their levels from
  /// the client's tree.
  @discardableResult
  func syncLevels(open: Set<String>, showsHidden: Bool) -> Bool {
    guard let client = connection?.client, client.canOpenLevels else { return false }
    let asked = levelsAsked ?? (open: [], showsHidden: false)
    if showsHidden != asked.showsHidden { client.showHidden(showsHidden) }
    let closing = asked.open.subtracting(open)
    let opening = open.subtracting(asked.open)
    if !closing.isEmpty { client.closeLevels(closing.sorted()) }
    if !opening.isEmpty { client.openLevels(opening.sorted()) }
    levelsAsked = (open: open, showsHidden: showsHidden)
    return !closing.isEmpty
  }

  /// The file sessions this window let go of while another client watched them (macs-28):
  /// never picked up again as unwatched.
  private var letGo: Set<HarnessSessionID> = []

  /// Whether this window's watch is the session's only one, by a fresh list (macs-28). A
  /// list that fails says no, so another client's view is never stopped on a guess.
  private func watchedHereAlone(_ session: HarnessSessionID) async -> Bool {
    guard await registry.refresh().listed else { return false }
    return (registry.sessions.first { $0.session == session }?.watchers ?? 0) <= 1
  }

  /// The handle is done with its session: it detaches (the last watcher leaving ends
  /// the session; a kept-awake or standing agent is kept by the hub, 175802), or stops it
  /// for everyone (the mover's restart). A file session stops only when no other client
  /// watches it (`closesUnlessWatched`); else it detaches, and this window lets go of it
  /// for good. One still starting does so as soon as its `started` arrives.
  fileprivate func close(_ handle: HarnessSessionHandle) {
    // A window close stops the agents (`stopAgentsThenShutDown`), the one still starting
    // included, once its `started` arrives; a quit leaves every session alone.
    let stopsLate = releasesSessions && stopsLateAgents && handle.kind == "agent"
    guard !releasesSessions || stopsLate, let session = handle.session, let connection else { return }
    let token = self.token
    let client = connection.client
    let stops = handle.closesByStopping || handle.stopsForEveryone || stopsLate
    let asks = !stops && handle.closesUnlessWatched
    // An agent that was still starting when its window closed is counted by the close's
    // wait: it answers once this stop has.
    let round = lateStarts.contains(ObjectIdentifier(handle)) ? closeRound : nil
    Task { @MainActor in
      let stopping = asks ? await self.watchedHereAlone(session) : stops
      let result =
        if stopping { await client.stop(session: session) } else { await client.detach(session: session) }
      if let round {
        if case .failure(let failure) = result {
          AppModel.log.error(
            "window close: stop of \(session) failed: \(String(describing: failure))")
        }
        round.answered()
      }
      guard token == self.token else { return }
      // The `session-ended` that follows normally ends it; a refused detach or stop
      // (the session already gone) ends it here.
      if case .failure = result {
        self.ended(session, code: 0)
      } else if asks, !stopping {
        // Another client's view goes on: no `session-ended` comes for this window.
        self.letGo.insert(session)
        if self.handles[session] === handle { self.handles.removeValue(forKey: session) }
      }
    }
  }

  // MARK: The harness process

  private func ensureRunning() throws {
    guard connection == nil else { return }
    let token = UUID()
    self.token = token
    releasesSessions = false
    stopsLateAgents = false
    isClosingWindow = false
    closeRound = nil
    lateStarts = []
    stderrTail = []
    pendingRemovals = []
    isShuttingDown = false
    let command =
      if let root {
        LaunchCommand.macroHarness(root: root, resumeOnce: takeResumeOnce())
      } else {
        LaunchCommand.anonymousMacroHarness(folders: folders)
      }
    // A burst of lines takes one main-queue hop, not one each (115728). The connection
    // keeps this harness alive while it runs, as the per-line hop did before: a harness
    // nothing else holds still hears its session's announcement.
    let batch = MainBatch<HarnessProcess.Event>(traffic: traffic) { events in
      for event in events {
        guard self.token == token else { return }
        self.handle(event)
      }
    }
    let connection = makeConnection(command) { event in batch.post(event) }
    do {
      try connection.start()
    } catch {
      onLinkFailed?()
      throw error
    }
    self.connection = connection
    harnessLog.info(
      "fx-macroharness started for \(root?.path ?? "(no macrospace)"), pid \(connection.processID.map(String.init) ?? "-")")
    // A new client has no focus, and no levels open: the window's go to it afresh.
    sentFocus = nil
    levelsAsked = nil
    syncFocus()
    onStarted?()
  }

  private func takeResumeOnce() -> ResumeSetting? {
    defer { resumeOnce = nil }
    return resumeOnce
  }

  /// Joins the harness's resume queue, when it has one (`hello.kinds` lists `resume`): one
  /// watcher per harness, started again after the harness is.
  private func watchResume() {
    guard root != nil, resumeHandle == nil, registry.offers(HarnessKind.resume) else { return }
    let handle = HarnessResume(harness: self, queue: resumeQueue) { [weak self] ended in
      if self?.resumeHandle === ended { self?.resumeHandle = nil }
    }
    resumeHandle = handle
    do {
      try handle.start()
    } catch {
      resumeHandle = nil
      AppModel.log.error(
        "harness resume session not started: \(error.localizedDescription)")
    }
  }

  private func handle(_ event: HarnessProcess.Event) {
    switch event {
    case .message(let message): route(message)
    case .stderr(let line):
      stderrTail.append(line)
      if stderrTail.count > Self.stderrLines { stderrTail.removeFirst() }
    case .exited(let code): harnessExited(code: code)
    }
  }

  private func route(_ message: HarnessMessage) {
    switch message {
    case .hello:
      guard !HarnessClient.speaks(message), case .hello(let version, let build, _, _, _) = message
      else {
        // The kinds it offers; a new client's stream opens, and its first `list` is asked
        // for at once, so the broadcasts after it are kept against the reply.
        registry.receive(message)
        relist(registry.streamOpened(resumed: false))
        watchResume()
        watchOutputTicks()
        return
      }
      refusal =
        "fx-macroharness \(build) speaks protocol \(version); this FXMacroscope knows "
        + "\(HarnessClient.protocolVersion). Update the one that's behind."
      harnessLog.error(refusal ?? "")
      let refused = connection
      refused?.close()
    case .event(let session, _), .diagnostic(let session, _), .gateResolved(let session, _):
      if let handle = handles[session] {
        handle.received(message)
      } else {
        // A start may be out whose reply hasn't been taken yet: it may be that session's.
        // So may a `scratch-new`'s, or its agent's, not taken yet.
        if scratchesOut > 0 || adoptable.contains(session) {
          adoptedTraffic[session, default: []].append(message)
        }
        if scratchesOut > 0 || !adoptable.contains(session) { registry.hold(message, for: session) }
      }
    case .sessionStarted, .sessionUpdated, .sessionEnding, .sessionEnded:
      if let event = registry.receive(message) { react(to: event) }
    case .microspacesChanged(let items):
      // A macrospace's: a folder was made a microspace; the window walks again.
      guard isAnonymous else {
        onMicrospacesChanged?()
        return
      }
      // What the harness lists now: a pending removal it no longer lists is done.
      let listed = Set(items.map { directory(ofLocation: $0.location) })
      pendingRemovals.removeAll { !listed.contains($0) }
      // The scratch microspaces in the list are not shown here: only the scratch
      // macrospace's own window lists them (from its own walk), so no re-walk for them.
      microspaceList.receive(message)
    case .mailWaiting(let location, _, _, _), .mailCleared(let location, _):
      // The listing's `mail` and `status` changed with it (Stopped has mail): list again,
      // as on `session-ended` (macs-2).
      if mailBoard.receive(message) {
        registryChanged()
        onMailChanged?(location)
      }
    case .usageLimits(let payload):
      onUsageLimits?(payload)
    case .usageSpend(let spend):
      onUsageSpend?(spend)
    case .pacing(let pacing):
      onPacing?(pacing)
    case .redAlert(let alert):
      onRedAlert?(alert)
    case .claudeAccounts(let payload):
      onClaudeAccounts?(payload)
    case .prepareColdProgress(let done, let total):
      onPrepareColdProgress?(done, total)
    case .prepareColdAnswer(let answer):
      let take = onPrepareColdAnswer
      onPrepareColdProgress = nil
      onPrepareColdAnswer = nil
      take?(answer)
    case .scheduledPrompts(let microspace, let prompts):
      onScheduledPrompts?(microspace, prompts)
    case .processes(let items):
      onProcesses?(items)
    case .placeOffered(let device, let deviceName):
      onPlaceOffered?(PlaceDevice(id: device, name: deviceName))
    case .placeChanged(let place, let why):
      onPlaceChanged?(place, why)
    case .outputTicks(_, let workers):
      if !workers.isEmpty { onOutputTicks?(workers) }
    case .showWindow(let session):
      onShowWindow?(session)
    case .unknown(let type) where type == "nav-root" || type == "nav-microspace" || type == "nav-level":
      onNavTree?()
    default: break
    }
  }

  /// The workers (shells) whose output ticked: each id a shell's `worker`, so its row's cog
  /// turns (the agent and worker states design, macs-1).
  var onOutputTicks: (@MainActor ([String]) -> Void)?

  /// Mail began or stopped waiting in the microspace at a location: its agents are listed
  /// again, for their `mail` and `status` (macs-2).
  var onMailChanged: (@MainActor (String) -> Void)?

  /// Asks for the `output-ticks` line, after each `hello` (the ask lasts as long as the
  /// client's id); a hub that doesn't offer it is left alone.
  private func watchOutputTicks() {
    guard let client = connection?.client else { return }
    Task {
      guard client.canWatchOutputTicks else { return }
      if case .failure(let failure) = await client.watchOutputTicks() {
        AppModel.log.error("fx-macroharness refused watch-output-ticks: \(failure.message)")
      }
    }
  }

  /// What a session message did to the registry, for what this keeps by session: the
  /// handles.
  private func react(to event: HarnessSessionEvent) {
    switch event {
    case .hello:
      break
    case .started(let info):
      handles[info.session]?.noteSummary(info.summary)
      relist()
    case .updated(let session, let summary, _):
      handles[session]?.noteSummary(summary)
    case .ending(let session, let reason, _, let successor):
      if reason.isConversationDeleted { handles[session]?.noteConversationDeleted() }
      // `/restart`, or a switch to another agent (scopekit's `isReplaced`): the harness
      // started the replacement first and names it (`replacedBy`),
      // so the handle moves to it and nothing ends. No replacement named (the relaunch
      // failed), or one never announced: it ends as usual. The replacement's
      // `session-started` came first, and may already have had a pane attach to it as an
      // unwatched session (a nameless "Agent N" row that then ended with a red cross, item
      // 20261124063850): that attach is superseded, its row dropped, before the handover.
      if let next = successor, handles[session] != nil, registry.contains(next) {
        supersedeAttaches(to: next)
        if handles[next] == nil {
          handOver(from: session, to: next)
          return
        }
      }
      ending(session, code: Self.exitCode(reason, code: nil))
    case .ended(let session, let reason, let code, _, _):
      if reason.isConversationDeleted { handles[session]?.noteConversationDeleted() }
      // Stopped by a client (the phone's close): told once the instance has gone, so
      // the conversation's directory reads as it stands after (item 20261121102005).
      if reason == .stopped { handles[session]?.noteStopped() }
      let exit = Self.exitCode(reason, code: code)
      harnessLog.info(
        "session \(session) ended: reason \(reason), exit code \(exit.map(String.init) ?? "none")")
      // A start may be out whose reply hasn't been taken: the session is over already.
      if handles[session] == nil, startsOut > 0 || waitingOut > 0 { endedEarly[session] = .some(exit) }
      ended(session, code: exit)
      if !pendingRemovals.isEmpty { retryRemovals() }
    }
  }

  /// Asks for every session again (`listing`: the one the registry already asked for): the
  /// agents' pids and summaries as they stand.
  private func relist(_ listing: Task<HarnessListOutcome, Never>? = nil) {
    guard connection != nil else { return }
    let token = self.token
    Task { @MainActor in
      let outcome: HarnessListOutcome
      if let listing {
        outcome = await listing.value
      } else {
        outcome = await self.registry.refresh()
      }
      guard token == self.token, outcome.listed else { return }
      self.listed()
    }
  }

  /// A `sessions` reply is in the registry: a handle that attached before its session's
  /// pid was known gets it now, and each one its session's summary.
  private func listed() {
    for info in registry.sessions {
      guard let handle = handles[info.session] else { continue }
      if handle.pid == nil { handle.pid = info.pid }
      if handle.summary != info.summary { handle.noteSummary(info.summary) }
    }
  }

  /// Starts out whose reply hasn't been taken, and the sessions that ended meanwhile (by
  /// exit code): a started reply can come after the session's end.
  private var startsOut = 0
  /// Of those, the starts of a new session (no attach): its session isn't known, so no
  /// other session is offered a pane while one is out (`unwatched`).
  private var newStartsOut = 0
  /// How long a start or attach may wait for its reply before it fails (133652).
  var requestTimeout: Duration = .seconds(30)
  /// The whole wait of an agent's or the mover's start or attach, from the send (220501).
  var requestCeiling: Duration = .seconds(600)
  /// Released requests (their handle waits past `requestTimeout`) still unanswered.
  private var waitingOut = 0
  private var heldLogged = false
  private final class PendingRequest {
    var done = false
    /// The timeout released the counts, and the handle still waits (`failsOnTimeout` false).
    var released = false
  }
  private var endedEarly: [HarnessSessionID: Int32?] = [:]

  private func registryChanged() { onRegistryChanged?() }

  /// `handle`'s session `old` has been replaced by `next`: the handle carries on with it.
  private func handOver(from old: HarnessSessionID, to next: HarnessSessionID) {
    guard let handle = handles.removeValue(forKey: old) else { return }
    handle.session = next
    handle.pid = registry.info(next)?.pid
    handles[next] = handle
    handle.noteSummary(registry.summary(next))
    handle.movedToSession()
    syncFocus()
  }

  /// Each pane's handle attaching to `next`, or attached to it by `attach`, which a
  /// watched session's `/restart` now hands its own handle to: it lets go without a
  /// detach (the session is the handed-over handle's) and its row goes.
  private func supersedeAttaches(to next: HarnessSessionID) {
    var dropped = starting.filter { $0.attachingTo == next }
    starting.removeAll { $0.attachingTo == next }
    if let other = handles[next], other.attachingTo == next {
      handles.removeValue(forKey: next)
      dropped.append(other)
    }
    for handle in dropped { handle.supersede() }
  }

  /// The exit a handle reports for a session that ended for `reason`: the instance's
  /// own code when it exited by itself, 0 when a watcher ended it or the idle rule did
  /// (made on purpose, so it reads Exited and stays off the Attention list), nil when the
  /// harness ended it otherwise (read as Failed).
  private static func exitCode(_ reason: HarnessEndReason, code: Int32?) -> Int32? {
    if reason == .idle { return 0 }
    switch reason {
    case .exited: return code
    case .stopped, .lastWatcherLeft: return 0
    case .shutdown, .other: return nil
    }
  }

  /// A session is ending: its `session-ended` should follow once its instance has gone.
  /// If it doesn't within `endTimeout` (a kill the harness couldn't make), the handle is
  /// told and let go, its instance perhaps still holding its conversation.
  private func ending(_ session: HarnessSessionID, code: Int32?) {
    guard let handle = handles[session] else { return }
    let token = self.token
    Task { @MainActor [weak self] in
      try? await Task.sleep(for: self?.endTimeout ?? .zero)
      guard let self, self.token == token, self.handles[session] === handle else { return }
      let pid = handle.pid.map { " (pid \($0))" } ?? ""
      handle.failed(
        "fx-macroharness: the agent's \(handle.instanceName)\(pid) hasn't exited; "
          + handle.stillRunningRisk)
      self.ended(session, code: code)
    }
  }

  /// A session is over, its instance gone: its handle finishes.
  private func ended(_ session: HarnessSessionID, code: Int32?) {
    handles.removeValue(forKey: session)?.finish(code: code)
    adoptable.remove(session)
    adoptedTraffic[session] = nil
    syncFocus()
  }

  /// The start of fx-macroharness's refusal of an `attach` from a client that already
  /// watches the session (`attach` in `hub.rs`: "already attached to SESSION"). A match on
  /// its words: a weak point, until the harness gives the refusal a typed code.
  static let alreadyAttachedRefusal = "already attached to"

  private func started(
    _ handle: HarnessSessionHandle, result: Result<HarnessSessionStart, HarnessCallFailure>
  ) {
    if case .failure(let failure) = result, failure.message == HarnessClient.goneMessage,
      connection != nil
    {
      // The harness has gone, and its exit is on the way: that says why, to this
      // handle with the rest.
      return
    }
    starting.removeAll { $0 === handle }
    // Superseded while attaching (`supersedeAttaches`): the session is another handle's.
    if handle.isSuperseded { return }
    switch result {
    case .success(let start):
      if start.attached {
        // A mover already running, or an agent session started for mail: joined, not
        // started. An agent's pid is the listed one.
        begin(handle, start: start, pid: registry.info(start.session)?.pid)
        handle.noteSummary(registry.summary(start.session))
      } else {
        begin(handle, start: start, pid: start.pid)
      }
      if let exit = endedEarly[start.session] { ended(start.session, code: exit) }
    case .failure(let failure):
      if let session = handle.attachingTo, failure.message.contains(Self.alreadyAttachedRefusal) {
        AppModel.log.warning(
          "attach refused: \(handle.kind) session \(session) is already this client's; \(failure.message)"
        )
        // This client already watches it: another handle has it, and this one's row goes
        // (as when a `/restart` hands the session over), never a failed row.
        if handles[session] != nil {
          handle.supersede()
          if lateStarts.remove(ObjectIdentifier(handle)) != nil { closeRound?.answered() }
          return
        }
      }
      handle.failed("fx-macroharness: \(failure.message)")
      handle.finish(code: 1)
      // A window close was waiting on this start: nothing to stop.
      if lateStarts.remove(ObjectIdentifier(handle)) != nil { closeRound?.answered() }
    }
  }

  private func begin(_ handle: HarnessSessionHandle, start: HarnessSessionStart, pid: pid_t?) {
    let session = start.session
    handle.session = session
    handle.pid = pid
    handles[session] = handle
    adoptable.remove(session)
    // Listed, with its pid, before its `session-started` comes (and after the handle
    // watches it, so no pane is offered for it).
    if Self.isListed(start.kind), !registry.hasEnded(session) { registry.adopt(start) }
    // The harness announces a session (`session-started`, with its first summary) around
    // its `started` reply, and a summary that came before the handle was known went
    // nowhere: a file session whose `asleep` was missed showed "Starting…" for good.
    if !start.attached { handle.noteSummary(registry.summary(session)) }
    if handle.isClosed {
      close(handle)
    } else {
      handle.began(attached: start.attached)
      // What the session said before its reply was taken.
      let adopted = adoptedTraffic.removeValue(forKey: session) ?? []
      for message in adopted + registry.takeHeld(for: session) { handle.received(message) }
    }
    syncFocus()
  }

  /// The harness has gone: every session went with it, and each handle hears why.
  private func harnessExited(code: Int32?) {
    connection = nil
    // A harness that exits while asked to prepare-cold will never answer: an empty answer
    // lets the quit or restart go on (133819).
    if let take = onPrepareColdAnswer {
      onPrepareColdProgress = nil
      onPrepareColdAnswer = nil
      take(PrepareColdAnswer())
    }
    onNavTree?()  // no connection, no tree: the sidebar's copy goes
    startsOut = 0
    waitingOut = 0
    newStartsOut = 0
    scratchesOut = 0
    adoptable = []
    adoptedTraffic = [:]
    endedEarly = [:]
    mailBoard.reset()
    resumeHandle = nil
    resumeQueue.disconnect()
    resumeQueue.reset()
    registry.reset()  // tells `onRegistryChanged`
    onLinkFailed?()
    let how: String = code.map { $0 == 0 ? "" : " (exit code \($0))" } ?? " (killed)"
    let tail: String = stderrTail.isEmpty ? "." : ": " + stderrTail.joined(separator: "\n")
    let ended: String = "fx-macroharness ended" + how + tail
    let why: String = refusal ?? ended
    if isShuttingDown || refusal != nil {
      harnessLog.info("fx-macroharness ended" + how)
    } else {
      harnessLog.error(Self.unexpectedExit(code: code, stderrTail: stderrTail))
    }
    isShuttingDown = false
    let gone = Array(handles.values) + starting
    handles = [:]
    starting = []
    for handle in gone {
      handle.failed(why)
      handle.finish(code: nil)
    }
    if sharedPort != nil {
      sharedPort = nil
      onSharingEnded?(why)
    }
  }

  /// The error line for a harness exit macs didn't ask for: the exit code (or killed) and
  /// its stderr's last lines, joined by line breaks (which the log file writes `\n`).
  nonisolated static func unexpectedExit(code: Int32?, stderrTail: [String]) -> String {
    let how = code.map { "exit code \($0)" } ?? "killed by a signal"
    let tail = stderrTail.isEmpty ? "; no stderr" : "; stderr's last lines:\n" + stderrTail.joined(separator: "\n")
    return "fx-macroharness exited unexpectedly (\(how))" + tail
  }

  struct HarnessUnusable: LocalizedError {
    let reason: String
    var errorDescription: String? { reason }
  }
}

/// One session of the window's harness, as one watcher sees it: the base of each kind's
/// handle (`HarnessMicaChannel`, `HarnessMover`). The harness sets its session and pid
/// and calls the hooks; a subclass turns them into its own kind's outputs.
@MainActor
class HarnessSessionHandle {
  let kind: String
  let location: String
  /// The start's payload, as JSON text; nil for none. A subclass whose payload is only
  /// known at start (a terminal's first size) overrides it.
  var payload: String? { initialPayload }
  private let initialPayload: String?
  /// The running session this handle joins (`attach`) instead of starting one: an agent
  /// session the harness started for mail. Nil to start one.
  let attachingTo: HarnessSessionID?
  /// Its `start` lifts the agent's stop (`lift_stop`, macs-10): a confirmed Start or Restart.
  var liftStop = false
  /// The harness's id for the session, once `started` (or `attached`) has come.
  fileprivate(set) var session: HarnessSessionID?
  /// The session's instance, as `started` named it.
  fileprivate(set) var pid: pid_t?
  /// The owner is done with it (`close`).
  private(set) var isClosed = false
  /// Closed by `stopForEveryone`: a stop, however many clients watch it.
  private(set) var stopsForEveryone = false
  /// The session is over, and its handle has said so.
  private(set) var isFinished = false
  /// Its attach was superseded by a `/restart`'s handover (`supersede`).
  private(set) var isSuperseded = false

  fileprivate weak var harness: WindowHarness?

  init(
    harness: WindowHarness, kind: String, location: String, payload: String?,
    attachingTo: HarnessSessionID? = nil
  ) {
    self.harness = harness
    self.kind = kind
    self.location = location
    self.initialPayload = payload
    self.attachingTo = attachingTo
  }

  // MARK: For subclasses to override

  /// Whether closing stops the session for everyone (the mover: a restart is stop then
  /// start), rather than detaching from it.
  var closesByStopping: Bool { false }
  /// Whether an unanswered start fails the handle at the timeout. The mover's and an
  /// agent's do not: they wait for the answer, up to `requestCeiling` (175510, 220501).
  var failsOnTimeout: Bool { true }
  /// Started, and no answer yet: the session is not there to send to.
  var isAwaitingStart: Bool { session == nil && !isClosed && !isFinished }
  /// Whether closing stops the session only when no other client watches it, else
  /// detaches (a file session, macs-28: the phone's view stays).
  var closesUnlessWatched: Bool { false }
  /// What the instance is, for a human ("MICA").
  var instanceName: String { kind }
  /// What a session that never ended may still be doing, for a human.
  var stillRunningRisk: String { "it may still be running." }
  /// One line of the session's own traffic: `event`, `diagnostic` or `gate-resolved`.
  func received(_ message: HarnessMessage) {}
  /// Why the session failed or went, from the harness's side.
  func failed(_ text: String) {}
  /// The session is over (once): `code` as the harness maps it.
  func ended(code: Int32?) {}
  /// The session's MICA deleted its own conversation (`conversation-deleted`, once,
  /// before `ended`): the session's row should go, not end.
  func conversationDeleted() {}
  /// A client stopped the session (`session-ended` with reason `stopped`; once, just
  /// before `ended`): it ends as a Stop, not as an exit.
  func stopped() {}
  /// The session is this handle's now (`started`, or `attached` to one already
  /// running): its id is set, and input can be sent.
  func began(attached: Bool) {}
  /// The session was restarted in place (`/restart`) and this handle follows the new
  /// one: its id and pid are the new session's, and nothing has ended.
  func movedToSession() {}
  /// The session's summary, as the harness last gave it (nil: none).
  func summaryChanged(_ summary: HarnessSessionSummary?) {}

  /// The session's summary as the harness last gave it (nil: none yet). Its `onScreen`
  /// says some client has the session in focus (fx-macroharness 1.2.0).
  private(set) var summary: HarnessSessionSummary?

  fileprivate func noteSummary(_ summary: HarnessSessionSummary?) {
    self.summary = summary
    summaryChanged(summary)
  }

  // MARK: For subclasses to call

  /// Starts the session.
  func open() throws {
    guard let harness else {
      throw WindowHarness.HarnessUnusable(reason: "the window has closed")
    }
    try harness.open(self)
  }

  /// Sends one input payload; `refused` hears the harness's refusal, if any.
  func send(_ payload: String, refused: @escaping @MainActor (String) -> Void) {
    guard !isClosed else {
      AppModel.log.error("harness input dropped: the \(self.kind) session is closed")
      refused("the agent has closed")
      return
    }
    guard let harness else {
      refused("the window has closed")
      return
    }
    harness.send(payload, for: self, refused: refused)
  }

  /// Makes a typed call about the session (`make` gets the client and the session's id);
  /// `replied` hears the value of an accepted one, `refused` the harness's refusal.
  func call<Value: Sendable>(
    _ make: @escaping @Sendable (HarnessClient, HarnessSessionID) async ->
      Result<Value, HarnessCallFailure>,
    replied: (@MainActor (Value) -> Void)? = nil,
    refused: @escaping @MainActor (String) -> Void
  ) {
    guard !isClosed, let harness else {
      refused("the agent has stopped")
      return
    }
    harness.call(make, for: self, refused: refused, replied: replied)
  }

  /// Answers the approval `ask` through the harness; `answered` hears nil when it was
  /// taken, or why not.
  func decide(
    ask: String, decision: HarnessDecision, answered: @escaping @MainActor (String?) -> Void
  ) {
    guard !isClosed, let harness else {
      answered("the agent has stopped")
      return
    }
    harness.decide(ask: ask, decision: decision, for: self, answered: answered)
  }

  /// Answers the approval `ask` with the choice `choice` it offered; `answered` hears nil
  /// when it was taken, or why not.
  func decide(
    ask: String, choice: String, answered: @escaping @MainActor (String?) -> Void
  ) {
    guard !isClosed, let harness else {
      answered("the agent has stopped")
      return
    }
    harness.decide(ask: ask, choice: choice, for: self, answered: answered)
  }

  /// This window's client id at the harness (`hello`'s `client`); nil before its hello.
  var clientID: Int? { harness?.clientID }

  // MARK: The on-idle queue (a folder agent's, and a file agent's since maha's
  // `feat/file-agent-queue`: the same requests on the file session's id)

  /// Queues `text` for the agent's next prompt (`queue`), added to the last appendable
  /// entry when `append` (scopekit 6.22.0); `refused` hears why not.
  func queueLine(
    _ text: String, editorContext: EditorContext?, shell: String?, append: Bool = false,
    replied: (@MainActor (String) -> Void)? = nil,
    refused: @escaping @MainActor (String) -> Void
  ) {
    // The context goes as the JSON text of its `editor_context` object, as on a `line`.
    let context = editorContext.flatMap {
      try? JSONSerialization.data(withJSONObject: $0.object, options: [.sortedKeys])
    }.map { String(decoding: $0, as: UTF8.self) }
    call({ client, session in
      await client.queue(
        session: session, text: text, editorContext: context, shell: shell, append: append)
    }, replied: replied, refused: refused)
  }

  /// Takes back the queued entry `id`, unsent (`unqueue`); `refused` hears why not.
  func unqueueLine(_ id: String, refused: @escaping @MainActor (String) -> Void) {
    call({ client, session in await client.unqueue(session: session, id: id) }, refused: refused)
  }

  /// The summary's queue as the composer shows it, another client's entries marked, and
  /// the one an appended line joins.
  func queuedLines(_ summary: HarnessSessionSummary?) -> [MicaQueuedLine] {
    let me = clientID
    let queued = summary?.queued ?? []
    let target = QueuedEntries.lastAppendable(queued)?.id
    return queued.map {
      MicaQueuedLine(
        id: $0.id, text: $0.text, isWithdrawable: $0.isWithdrawable,
        isFromAnotherClient: $0.client != nil && $0.client != me,
        isAppendTarget: $0.id == target)
    }
  }

  /// The hub offers `restart-agent` for this running session (`hello.features`): the
  /// agent restarts in place whatever it is doing, mid-turn included.
  var hubOffersAgentRestart: Bool {
    session != nil && !isFinished && harness?.offersAgentRestart(ofKind: kind) == true
  }

  /// The hub offers `stop-agent` for this running session.
  var hubOffersAgentStop: Bool {
    session != nil && !isFinished && harness?.offersAgentStop(ofKind: kind) == true
  }

  /// The hub offers `unpause` for this running session.
  var hubOffersUnpause: Bool {
    session != nil && !isFinished && harness?.offersUnpause == true
  }

  /// The hub offers `dismiss` for this running session.
  var hubOffersDismiss: Bool {
    session != nil && !isFinished && harness?.offersDismiss == true
  }

  /// Marks the session's open ask `ask` seen for every client (`dismiss`): its
  /// notification was dismissed here. Sends nothing when the hub doesn't offer it; a
  /// refusal (a stale ask, no longer the open one) is only logged.
  func dismiss(ask: String) {
    guard hubOffersDismiss else { return }
    call({ client, session in await client.dismiss(session: session, ask: ask) }, refused: { message in
      AppModel.log.info("fx-macroharness refused dismiss: \(message)")
    })
  }

  /// Restarts the session's agent in place (`restart-agent`); `refused` hears the hub's
  /// words when it won't. The summary's `agentEnding` shows the restart until it is done.
  /// `liftStop` lifts the agent's stop as it starts (macs-10).
  func restartAgent(liftStop: Bool = false, refused: @escaping @MainActor (String) -> Void) {
    let kind = self.kind
    call(
      { client, session in await client.restartAgent(session: session, kind: kind, liftStop: liftStop) },
      refused: refused)
  }

  /// Stops the session's agent (`stop-agent`): a file's agent sleeps again. `refused`
  /// hears the hub's words when it won't.
  func stopAgent(refused: @escaping @MainActor (String) -> Void) {
    let kind = self.kind
    call({ client, session in await client.stopAgent(session: session, kind: kind) }, refused: refused)
  }

  /// Done with the session: detach (or stop).
  func close() {
    guard !isClosed else { return }
    isClosed = true
    harness?.close(self)
  }

  /// Done with the session, and it must end: a stop even when another client watches it
  /// (the Bin, whose editor must save and end before its file goes).
  func stopForEveryone() {
    stopsForEveryone = true
    close()
  }

  /// The instance's pid until its session has ended.
  var livePID: pid_t? {
    guard let pid, harness?.owns(pid) == true else { return nil }
    return pid
  }

  /// The `conversation-deleted` end has been told (`session-ending`, and again on
  /// `session-ended`): `conversationDeleted` runs once.
  private var toldConversationDeleted = false

  fileprivate func noteConversationDeleted() {
    guard !toldConversationDeleted, !isFinished else { return }
    toldConversationDeleted = true
    conversationDeleted()
  }

  /// Another handle carries on with the session this one was attaching to (a `/restart`
  /// handed it over): this one forgets the session, so its close sends nothing and its
  /// pid is no one's; its row goes, as a deleted conversation's does; and it finishes.
  fileprivate func supersede() {
    guard !isFinished else { return }
    isSuperseded = true
    session = nil
    pid = nil
    noteConversationDeleted()
    finish(code: nil)
  }

  fileprivate func noteStopped() {
    guard !isFinished else { return }
    stopped()
  }

  fileprivate func finish(code: Int32?) {
    guard !isFinished else { return }
    isFinished = true
    ended(code: code)
  }
}

extension HarnessSessionSummary {
  /// Kept awake or standing: a window close doesn't stop it (see `WindowHarness.closeSpares`).
  fileprivate var spared: Bool { agentStaysAwake || agentIsStanding }
}
