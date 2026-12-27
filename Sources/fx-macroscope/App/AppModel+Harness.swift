import Foundation
import MacroHarness
import MacsModel
import MacsSharedCore
import MacsTerminal

/// Sessions through the window's macro harness (steps 5 to 7 of fx-agents-arch's
/// `macro-harness-design.md`): each window runs a `WindowHarness`, and its mail mover
/// and its local agent and shell sessions inside its macrospace run as sessions of it.
/// Remote microspaces and microspaces outside the macrospace run directly, one process
/// each.
extension AppModel {
  /// Whether real harnesses run: only in the app bundle (a test run or `swift run` never
  /// starts one).
  static func runsHarnesses(bundle: Bundle = .main) -> Bool {
    bundle.bundleURL.pathExtension == "app"
  }

  /// The window's macrospace is `root` now: a harness for it.
  /// It starts with its first session (the mover, at once); one for another folder is
  /// stopped first, and the window's sharing with it.
  func harnessRootChanged(to root: URL) {
    guard windowHarness?.root?.path != root.standardizedFileURL.path else { return }
    let harness = makeHarness(root)
    // Option held while the window opens: this harness resumes its agents as `ask` this
    // once (everything held until Resume now), over the setting.
    if resumeAskedOnce() { harness?.resumeOnce = .ask }
    installHarness(harness)
  }

  /// The harness began connecting (`onStarted`): its rows show Starting until it lists its
  /// agents, and Unknown if it hasn't within `NavRollUp.listWait` (item 103339).
  func harnessConnecting(now: Date = Date()) {
    harnessLink = HarnessLink(connectingSince: now)
    Task { @MainActor [weak self] in
      try? await Task.sleep(for: .seconds(NavRollUp.listWait))
      guard let self, self.harnessLink.connectingSince == now,
        self.windowHarness?.registry.listedSinceOpen != true
      else { return }
      self.harnessLink.waitOver = true
    }
  }

  /// The agents in the middle of a turn in this window's harness, for Quit's question.
  func midTurnAgentNames(forClose: Bool = false) -> [String] {
    windowHarness?.midTurnAgentNames(forClose: forClose) ?? []
  }
  /// The file agents among them, whose turns don't resume on relaunch.
  func midTurnFileAgentNames() -> [String] { windowHarness?.midTurnFileAgentNames() ?? [] }
  /// The agents a close of the macrospace's last window would stop: the harness's, or the
  /// window's live sessions when they are more (a window with no harness has only those).
  /// With `forClose`, only the agents the close stops: the kept-awake and standing ones
  /// are left out (`closeLeavesAwake`, 175802).
  func activeAgentCount(forClose: Bool = false) -> Int {
    let live = store.sessions.filter { $0.state.isLive }
    let sessions = forClose ? live.filter { !closeLeavesAwake(.session($0.id)) }.count : live.count
    return max(windowHarness?.activeAgentCount(forClose: forClose) ?? 0, sessions)
  }

  /// The window is the anonymous macrospace now (`AppModel+Anonymous.swift`): an
  /// anonymous harness for its folders (fx-macroharness 0.14.0),
  /// kept, and told of each folder that comes or goes (`setFolders`), once it has one.
  func harnessFoldersChanged(to folders: [URL]) {
    if let harness = windowHarness, harness.isAnonymous {
      harness.setFolders(folders)
      return
    }
    installHarness(makeAnonymousHarness(folders))
  }

  /// `harness` replaces the window's: the old one is stopped
  /// first, and the window's sharing with it.
  private func installHarness(_ harness: WindowHarness?) {
    // The audit session is the old harness's; the new one's `hello` brings the row back.
    closeAudit()
    syncOffersAudit(false)
    windowHarness?.shutDown()
    harnessSharing = .off
    isSharePopoverShown = false
    windowHarness = harness
    windowHarness?.scratchFolder = scratchFolder
    windowHarness?.onSharingEnded = { [weak self] why in self?.sharingEnded(why) }
    // Deferred: the harness starts inside a session's open, or a share's.
    windowHarness?.onStarted = { [weak self, weak harness] in
      guard let self, self.windowHarness === harness else { return }
      self.harnessConnecting()
      Task { @MainActor in self.resumeSharingIfRemembered() }
    }
    // The link failed: the rows waiting on the agents' list turn Unknown (item 103339). An
    // old harness's end, after its replacement came, isn't this window's.
    windowHarness?.onLinkFailed = { [weak self, weak harness] in
      guard let self, self.windowHarness === harness else { return }
      self.harnessLink.failed = true
      self.logHeldWindows(because: "the harness link failed")
      // No viewers are coming: a restored file's window shows its microspace (item 133304).
      self.settlePendingFiles(answered: true)
      // No listing is coming either: the opens waiting on one settle (091747).
      self.openPendingPath()
    }
    harnessLink = HarnessLink()
    windowHarness?.onRegistryChanged = { [weak self] in self?.harnessRegistryChanged() }
    // A folder made a microspace (from here or the phone): the walk finds it.
    windowHarness?.onMicrospacesChanged = { [weak self] in self?.refresh() }
    // The resume queue changed: the rows of agents queued or starting read Starting (104435).
    windowHarness?.onResumeQueueChanged = { [weak self] in self?.refreshConversations() }
    // The account's usage, from connect (maha 1.109.0): the gauge fills before any
    // session has spoken.
    windowHarness?.onUsageLimits = { [weak self] payload in self?.usage.board.receive(payload: payload) }
    // The account's extra usage, from connect (macs-10): the gauge's third row.
    windowHarness?.onUsageSpend = { [weak self] spend in self?.usage.spend.keep(spend) }
    // The pacer's state (macs-1): the Pacer row, its pane and its menu. A menu choice goes
    // back to the harness that sent it.
    windowHarness?.onPacing = { [weak self] pacing in
      self?.usage.keep(pacing: pacing) { [weak self] change in self?.windowHarness?.setPacing(change) }
    }
    // The Red Alert (093439): scki's one banner above every pane while one is on.
    windowHarness?.onRedAlert = { [weak self] alert in self?.keep(redAlert: alert) }
    // The accounts' figures (macs-5): the Pacer pane's Accounts section.
    windowHarness?.onClaudeAccounts = { [weak self] line in self?.usage.keep(claudeAccountsLine: line) }
    // Where the human is (the agent-location design): the Mac's one source, for every window.
    windowHarness?.onPlaceOffered = { LocationSource.shared.offered($0) }
    windowHarness?.onPlaceChanged = { LocationSource.shared.changed(place: $0, why: $1) }
    // Shells whose output ticked (the agent and worker states design): their cogs turn.
    windowHarness?.onOutputTicks = { [weak self] workers in self?.noteShellOutput(workers: workers) }
    // Mail began or stopped waiting: the harness lists the microspace's agents again, for
    // an Off row's mail and state (Stopped has mail; macs-2). The listing alone, not the
    // disk (M2-2).
    windowHarness?.onMailChanged = { [weak self] location in
      guard let self, let harness = self.windowHarness,
        let id = self.microspaceID(atHarnessLocation: location, in: harness)
      else { return }
      self.listPackageAgents(in: [id])
    }
    // A microspace's scheduled prompts, the last list the harness sent (scki 15.0.0):
    // the location maps to the microspace, as mail's does; one this window hasn't
    // opened is skipped.
    windowHarness?.onScheduledPrompts = { [weak self] location, prompts in
      guard let self, let harness = self.windowHarness,
        let id = self.microspaceID(atHarnessLocation: location, in: harness)
      else { return }
      self.applyScheduledPrompts(prompts, to: id)
    }
    // The navigation tree (macs-10): the client keeps it; the sidebar takes a copy.
    windowHarness?.onNavTree = { [weak self] in self?.navTreeArrived() }
    // The declared processes (macs-7, item 074504): the last list, whole; their rows end
    // the macrospace's Services group.
    windowHarness?.onProcesses = { [weak self] items in self?.keepDeclaredProcesses(items) }
    // An agent's viewer in a window of its own (095948, `AppModel+ViewerWindow`).
    windowHarness?.onShowWindow = { [weak self] session in self?.showViewerWindow(session) }
    scheduledPrompts = ScheduledPromptBoard()
    viewerWindowsWaiting = [:]
    declaredProcesses = []
    navTree = nil
    relistedForHarness = []
    packagesListedForClient = nil
    autoAttachedHarnessSessions = []
    forgetViewers()
  }

  /// The harness channel `session`'s pane should start with, or nil for the direct
  /// path: no harness, not a MICA session, a remote microspace, or one outside the
  /// macrospace's folder. A saved subdirectory (a subdirectory row's New Agent Session) is
  /// the start's `cwd`, while it still exists inside the microspace. A row the harness
  /// already runs (a session it started for mail, `Session.harnessRun`) attaches to that
  /// session instead, once: the run is taken off the row. A confirmed Start or Restart's
  /// `liftStopOnStart` goes with the start as `lift_stop`, once (macs-10). A new agent
  /// started on a file (`startingOnFile`, 103935) carries its `file` and `view`.
  func harnessChannel(
    for session: Session, in microspace: MicroSpace, resume: LaunchCommand.Resume
  ) -> (@MainActor () -> any MicaChannel)? {
    guard session.kind == .microAgent, let (harness, location, cwd) = harnessPlace(microspace, resume)
    else { return nil }
    let liftStop = liftStopOnStart.remove(session.id) != nil
    if let run = store.takeHarnessRun(session.id) {
      return { harness.channel(attachingTo: run.session) }
    }
    let conversation = LaunchCommand.resumeArgument(resume.conversation)
    // A new agent's folder (a directory row's New Agent) is its home too (macs-7); a
    // resumed one keeps the home its conversation saved.
    let isNew = conversation == LaunchCommand.newConversation
    let home = isNew ? cwd : nil
    let file = isNew ? startingOnFile : nil
    return {
      harness.channel(
        location: location, conversation: conversation, cwd: cwd, home: home, file: file,
        liftStop: liftStop)
    }
  }

  /// The harness session a row stands for: the one its pane watches, else the one it is
  /// made to attach to (`harnessRun`); nil for a row outside the harness.
  func harnessSessionID(of session: Session) -> HarnessSessionID? {
    pane(for: session.id)?.harness?.session ?? session.harnessRun?.session
  }

  /// Where a session of `microspace` would run in the window's harness: the harness,
  /// the microspace's location in it, and the saved directory relative to the
  /// microspace (nil when there is none, it's gone, or it's outside). Nil when there's
  /// no harness, or the microspace is remote or outside the macrospace's folder.
  private func harnessPlace(
    _ microspace: MicroSpace, _ resume: LaunchCommand.Resume
  ) -> (WindowHarness, location: String, cwd: String?)? {
    guard let harness = windowHarness, case .local(let url) = microspace.location,
      let location = harness.location(of: url)
    else { return nil }
    let cwd = resume.directory.flatMap { directory -> String? in
      var isDirectory: ObjCBool = false
      guard FileManager.default.fileExists(atPath: directory, isDirectory: &isDirectory),
        isDirectory.boolValue
      else { return nil }
      return WindowHarness.relative(URL(fileURLWithPath: directory), to: url)
    }
    return (harness, location, cwd)
  }
}
