import AppKit
import FXLog
import MacsEditor
import MacsModel
import MacsTerminal

/// The application: builds the menu bar, routes documents and `macs` URLs to the
/// `WindowManager`, and opens the first window. A bare process (`swift run`, the
/// debugger) is not a foreground app until it says so: no Dock icon, and keystrokes go
/// to the launching terminal — hence the explicit activation policy.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
  let manager: WindowManager = {
    let manager = WindowManager()
    manager.scratchFolder = ScratchSpace.folder()
    manager.useAuditAnchor(at: AppModel.defaultAuditAnchorURL())
    manager.layoutsDirectory = LayoutFileStore.defaultDirectory()
    manager.defaultsDirectory = DefaultTrees.defaultDirectory()
    // At most ten rebuilds a second of each list (144653; the human: up to 100 ms of lag is fine).
    manager.sidebarRebuildGap = .milliseconds(100)
    return manager
  }()
  /// The File menu's items and their live validation; app-lifetime, like the menu bar.
  private var fileMenu: FileMenuOwner?
  private var restartMenu: RestartMenuOwner?
  /// The Agent menu's items, likewise.
  private var agentMenu: AgentMenuOwner?
  /// The provider and Claude account switches: no menus of their own since the tour's
  /// findings 45 and 46, they run the Providers pane's buttons (`ProviderControls`).
  private var providerMenu: ProviderMenuOwner?
  /// Runs the Claude Code account commands for the Providers pane (tour finding 46).
  private var claudeAccountRunner: ClaudeAccountRunner?
  /// The View and Go menus' items, likewise.
  private var viewMenu: ViewMenuOwner?
  /// Finder's right-click "Open in FXMacroscope" (a Service), app-lifetime.
  private var finderService: FinderService?
  /// Opens the next five-hour window when one ends (v1.116.0); app-lifetime.
  private let windowStarter = WindowStarter()
  /// The Window menu's Scratch Macrospace item, likewise.
  private var windowMenu: WindowMenuOwner?
  /// The Dock icon's right-click menu (v1.139.0), app-lifetime.
  private var dockMenu: DockMenuOwner?
  /// The OAuth MCP servers' sheet and banners; app-lifetime, as the servers hold it weakly.
  private var mcpPrompter: McpSignInPrompter?

  /// Runs before AppKit delivers any launch-time documents or URLs: the menu bar and the
  /// real window builder must exist by then, so an opened document lands in a window
  /// built the same way as every other.
  func applicationWillFinishLaunching(_ notification: Notification) {
    // Always dark, whatever the system's appearance (v1.99.0), before any window.
    AppAppearance.apply(to: NSApp)
    // The editor module knows nothing of the app's appearance; hand it the resolver.
    EditorAppearance.resolve = AppAppearance.resolved
    // The Settings window's toggle became `[macroscope] send-editor-context` (macs-5): an
    // on default is carried into the user's macrospace.toml once, before any window reads it
    // (a failed write leaves the default, so it is tried again at the next launch).
    _ = try? EditorContextSetting.migrateDefault()
    let restartMenu = RestartMenuOwner(manager: manager)
    self.restartMenu = restartMenu
    let owner = FileMenuOwner(manager: manager)
    fileMenu = owner
    let agent = AgentMenuOwner(manager: manager)
    agentMenu = agent
    let provider = ProviderMenuOwner(manager: manager)
    providerMenu = provider
    Task { await provider.probe() }
    let claudeAccount = ClaudeAccountRunner(manager: manager)
    claudeAccountRunner = claudeAccount
    // The Providers pane's buttons run as these menus run them (item 092509).
    manager.providerControls = ProviderControls(
      canSwitchAccount: { claudeAccount.canSwitch },
      isSwitching: { claudeAccount.running },
      switchAccount: { name in await claudeAccount.switchTo(name) },
      choices: { macrospace in
        ProviderChoices.read(userDirectory: provider.userDirectory, macrospace: macrospace)
      },
      canSetDefault: { provider.canSetDefault },
      isSettingDefault: { provider.running },
      setDefault: { name, level, window in
        await provider.setDefault(
          name, level: level, root: window.providerRoot, window: window)
      },
      listedAccounts: { claudeAccount.accounts },
      refreshAccounts: { await claudeAccount.refresh() },
      listingNote: { claudeAccount.listingNote },
      addAccount: { claudeAccount.addAccount() },
      switchingTo: { claudeAccount.switchingTo },
      lastSwitch: { claudeAccount.lastSwitch })
    // The OAuth MCP servers: one list for every window, picking up the stored sign-ins.
    let mcpPrompter = McpSignInPrompter(notifier: manager.notifier)
    self.mcpPrompter = mcpPrompter
    let mcpServers = McpServersLaunch.make(prompter: mcpPrompter)
    manager.mcpServers = mcpServers
    Task { await mcpServers.start() }
    let view = ViewMenuOwner(manager: manager)
    viewMenu = view
    let window = WindowMenuOwner(manager: manager)
    windowMenu = window
    dockMenu = DockMenuOwner(manager: manager)
    // The place source reaches every window's harness when it changes.
    LocationSource.shared.tell = { [weak manager] device in
      for model in manager?.models ?? [] { model.windowHarness?.setPlaceSource(device) }
    }
    MainMenu.install(
      MainMenu.build(
        file: owner.menu, view: view.menu, go: view.goMenu, agent: agent.menu,
        tabs: view.windowTabItems, scratch: window.scratchItem, restart: restartMenu.item),
      in: NSApp)
    claudeAccount.watchActivation()
    Task { await claudeAccount.probe() }
    // The sidebar is the app's tab bar; macOS window tabs on top of it only confuse.
    NSWindow.allowsAutomaticWindowTabbing = false
    NSApp.setActivationPolicy(.regular)
    manager.installRealSpawn()
    let service = FinderService(
      open: { [manager] in manager.handleFolder($0) },
      edit: { [manager] in manager.editFiles($0) })
    finderService = service
    NSApp.servicesProvider = service
    // Has the Services list re-read, so a fresh install's entry shows without a logout.
    NSUpdateDynamicServices()
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    if let problem = manager.hosts.loadProblem {
      let alert = NSAlert()
      alert.alertStyle = .warning
      alert.messageText = "Your SSH hosts couldn't be loaded"
      alert.informativeText = problem
      alert.addButton(withTitle: "Continue")
      alert.runModal()
    }
    manager.finishLaunching()
    // Another Claude account's limited window resetting is told once (em-macs-1).
    manager.watchAccountResets()
    // The human away from the Mac drops every window's focus, so an ask alerts the phone (135114).
    manager.watchAway()
    windowStarter.start()
    // The round 7 variants set for this launch, if any (`CPUVariants`): logged, and the
    // mouse-move ones installed.
    MouseMoveCap.shared.install(.launch)
    // An install over the running app is noticed (the pickers need to know).
    AppUpdateWatch.shared.start()
    // The footprint and the harness traffic, once a minute in the log (115728).
    MemoryLog.shared.extraLines = { [manager] in
      var counts: [String: Int] = [:]
      for model in manager.models {
        counts.merge(model.store.takeSidebarBumps(), uniquingKeysWith: +)
      }
      var lines = [MicroSpaceStore.sidebarBumpsLine(counts)].compactMap { $0 }
      if let all = ListNavigatorController.ListPassStats.appWide.takeLine() { lines.append(all) }
      return lines
    }
    MemoryLog.shared.start()
    // Main-thread hangs, logged beside it (175721).
    MainThreadWatchdog.shared.start()
    NSApp.activate()
  }

  /// Zero windows keeps the app running; the Dock icon re-click opens a fresh window.
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    false
  }

  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
    if !hasVisibleWindows { manager.openWindow() }
    return true
  }

  /// The Dock icon's menu, built each time it's shown: New Scratch Conversation, then the
  /// latest conversations (`DockMenuOwner`).
  func applicationDockMenu(_ sender: NSApplication) -> NSMenu? { dockMenu?.menu() }

  /// The `macs` CLI hands microspaces over as `fx-macroscope://open?path=...` URLs; AppKit
  /// delivers them whether or not a window exists, at launch or later. Dock drops of
  /// folders arrive here as file URLs: the macrospace holding the folder opens, each
  /// folder of a multiple drop once (`handleFolders`).
  func application(_ application: NSApplication, open urls: [URL]) {
    manager.handleFolders(urls.filter(\.isFileURL))
    for url in urls where !url.isFileURL { manager.handleURL(url) }
  }

  /// Finder's "Open With…" and `open` in a terminal arrive as an open-document request
  /// (no URL handler covers files); same handling as the file URLs above.
  func application(_ application: NSApplication, openFile filename: String) -> Bool {
    manager.handleFolder(URL(fileURLWithPath: filename))
    return true
  }

  /// ⌘Q (or logout) with an agent mid-turn asks first, once, naming each macrospace
  /// (`WindowManager.quitPlan`): Quit Now quits (the agents carry on when the app opens
  /// again), Quit When Their Turns End waits, bounded (`TurnsWait`), then quits. With nothing
  /// to cut it quits unasked. A quit another app sends (FXNanovisor restarting the app from
  /// the phone) asks nothing: nobody is at the Mac to answer (`QuitSource`).
  ///
  /// Then every session is ended and the quit waits — briefly, never on a dialog — for the
  /// processes to go, SIGKILLing stragglers, before replying (review 2026-10-20 ISSUE-011):
  /// a child alive after the app exits keeps the Dock icon up as "running in the
  /// background". The panes' own SIGKILL timers would die with the app.
  ///
  /// The wait is not inside `.terminateLater`: AppKit runs the main loop in a modal-panel
  /// mode until the reply, which would hold the wait's timers and the banner's buttons for
  /// up to the limit, while the agents work and may need an approval. The first quit is
  /// cancelled instead; when the wait ends in a quit the manager remembers the question is
  /// answered (`takeQuitAnswer`) and the app terminates again, which comes straight here
  /// and goes on with nothing more asked.
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    let source = QuitSource.current()
    // Quitting again while a quit waits changes nothing: its banner has Quit Now. A quit
    // another app sends (FXNanovisor's restart) is that Quit Now.
    if manager.absorbQuit(source: source) { return .terminateCancel }
    // The agents are compacting before the quit (item 133819): its sheet has Quit Now.
    // A logout, restart or shut down is never held: it ends the compaction instead.
    if manager.prepareColdRun != nil {
      guard QuitSource.currentIsSystemQuit() else { return .terminateCancel }
      manager.endCompactionForSystemQuit()
    }
    // Once the quit is confirmed, a close waiting for turns ends as its Cancel does, lifting
    // the stops it set; a cancelled quit leaves it waiting (`planQuit`).
    switch manager.planQuit(source: source) {
    case .cancel:
      return .terminateCancel
    case .wait:
      waitForTurns()
      return .terminateCancel
    case .goOn:
      // The harnesses compact their agents first when a new prompt would make the cache
      // cold (item 133819); the quit comes again when they have answered.
      if manager.compactBeforeQuit(
        source: source, systemQuit: QuitSource.currentIsSystemQuit(),
        quit: { Self.terminateAgain() })
      {
        return .terminateCancel
      }
      manager.prepareToQuit()
      return endSessionsThenTerminate(sender)
    }
  }

  /// Ends every session, and the window starter's run, and waits for their processes, then
  /// lets the quit go.
  private func endSessionsThenTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    let pids = manager.shutDown()
    let starter = windowStarter
    guard !pids.isEmpty || starter.current != nil else {
      starter.stop()
      return .terminateNow
    }
    Task { @MainActor in
      await Self.waitForChildren(pids, starter: starter)
      sender.reply(toApplicationShouldTerminate: true)
    }
    return .terminateLater
  }

  /// Waits until the children a quit ends have gone: the sessions' `pids` (`ChildReaper`),
  /// and the window starter's run with everything it started (item 033844).
  static func waitForChildren(_ pids: [pid_t], starter: WindowStarter) async {
    async let starterEnded: Void = starter.shutDown()
    await ChildReaper.waitForExit(pids)
    await starterEnded
  }

  /// Quit When Their Turns End: the app stays up, its windows say who it waits for, and
  /// the quit goes ahead when they are done, at the limit, or on Quit Now (by terminating
  /// again, with the question answered); Cancel drops it.
  private func waitForTurns() {
    manager.startQuitWait(quit: { Self.terminateAgain() }, cancelled: {})
  }

  /// Asks AppKit to quit again, once a wait has ended in a quit (item 040532).
  ///
  /// From the run loop, never from a main-queue job such as a `Task`: the quit's
  /// `.terminateLater` makes AppKit run the loop nested inside the caller until the reply,
  /// and while a main-queue job runs the main queue isn't drained, so the reply (itself a
  /// main-actor task) would never come and the app would hang with Quit disabled.
  static func terminateAgain(_ terminate: @escaping @MainActor () -> Void = { NSApp.terminate(nil) }) {
    FXLog.Logger(category: "quit").info("the wait ended in a quit: terminating again")
    RunLoop.main.perform(inModes: [.default]) {
      MainActor.assumeIsolated { terminate() }
    }
  }

  func applicationDidBecomeActive(_ notification: Notification) {
    AppUpdateWatch.shared.check()
    for model in manager.models { model.appDidBecomeActive() }
  }

  /// A backstop: `applicationShouldTerminate` has normally ended everything already.
  func applicationWillTerminate(_ notification: Notification) {
    _ = manager.shutDown()
    windowStarter.killNow()
    FXLog.Logger(category: "app").info("FXMacroscope quitting")
    LogCenter.flush()
  }
}
