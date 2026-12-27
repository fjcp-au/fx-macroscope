import AppKit
import FXLog
import MacroHarness
import Observation
import SwiftUI
import MacsModel
import MacsTerminal

private let log = FXLog.Logger(category: "attention")
/// Each window opened, at info (macs-20).
let windowLog = FXLog.Logger(category: "window")
/// A quit's or close's wait for turns: its start and how it ended, at info (040532).
let quitLog = FXLog.Logger(category: "quit")

/// Coordinates the app's windows: one `AppModel` per macrospace folder (restructuring 9),
/// with one or more windows on it, each with its own `MacroWindow` (macs-19: File › New
/// Window), and the routing that finds a path's macrospace. Every
/// window — the launch window, a macrospace opening, Dock reopen, a `macs` URL — is built by
/// `spawnWindow` the same way: an AppKit window whose root is `MainSplitViewController`,
/// retained here until it closes.
/// The shared notifier lives here too, so notifications and the Dock badge are app-wide.
@MainActor
@Observable
final class WindowManager {
  private(set) var entries: [WindowEntry] = []
  let notifier: (any AttentionNotifier)?
  /// Registered SSH hosts, shared by every window.
  let hosts: HostStore
  /// The validator every window's model uses; injectable for tests.
  var validate: (URL) -> Result<URL, MicroSpaceValidationError> = {
    MicroSpaceValidator.validate($0)
  }

  private let factory: SessionPaneFactory
  /// AppKit windows this manager created; nothing else keeps them alive.
  private var spawnedWindows: [NSWindow] = []
  /// The key window, as the menus see it; tests stand in for it, since a locked
  /// screen leaves the test app without one.
  var currentKeyWindow: @MainActor () -> NSWindow? = { NSApp?.keyWindow }
  /// Whether FXMacroscope is the frontmost app; tests stand in for it.
  var isAppActive: @MainActor () -> Bool = { NSApp?.isActive ?? false }
  /// The app and window observers that keep every window's focus current.
  private var focusObservers: [any NSObjectProtocol] = []
  /// Whether the human is away from the Mac (`watchAway`); nil, never away.
  @ObservationIgnored private var away: AwayWatcher?
  /// Per-window observers (closing, becoming key, moving, resizing, changing screen and
  /// full screen), by the window's `MacroWindow`, removed on unregister.
  private var windowObservers: [ObjectIdentifier: [any NSObjectProtocol]] = [:]
  /// The model whose window was key most recently: where alerts and the File menu land.
  /// Survives the app going to the background (when there's no key window at all).
  private(set) weak var lastKeyModel: AppModel?
  /// This Mac's macrospace settings: which were open, and each one's selection.
  var settings = MacroSpaceSettings()
  /// Where the macrospaces' layout files live (macs-4 part 1): fx-macroscope's state
  /// directory's `layouts/`, set by the app; nil (the tests), and every window's layouts
  /// stay in memory.
  @ObservationIgnored var layoutsDirectory: URL?
  /// Where the default layouts file lives (050702): `~/.config/fx-macroscope/`, set by the
  /// app; nil (the tests), and every item takes today's look.
  @ObservationIgnored var defaultsDirectory: URL?
  /// Each window's sidebar-width keeper, for the macrospace it shows.
  @ObservationIgnored var sidebarKeepers: [ObjectIdentifier: SidebarWidthKeeper] = [:]
  /// The screens a restored window is fitted to (`WindowPlacement`), the main first, each
  /// with its display's UUID (macs-23); tests stand in an off-screen one, so their windows
  /// stay off-screen.
  @ObservationIgnored var screens: () -> [MacsModel.WindowPlacement.Screen] = { WindowManager.liveScreens() }
  /// The account's usage limits, the app's one board: every window's model reports to
  /// it and every window's sidebar shows it.
  let usage = UsageState()
  /// The alerts bannered, shared by every window, so each alert gets one banner however
  /// many windows watch its log (backlog 20261128030708).
  let alertBanners = AlertBanners()
  /// The other Claude accounts' limited windows, watched for their resets (em-macs-1):
  /// each is told once, as a notification (`checkAccountResets`).
  @ObservationIgnored var accountResets = AccountResetWatch()
  /// Checks for account resets every minute, from `watchAccountResets`; nil in tests.
  @ObservationIgnored var accountResetTimer: Timer?
  /// Reads a macrospace folder; tests substitute fixtures.
  var readFolder: (URL) throws -> MacroSpaceFolder = { try MacroSpaceFolder.open($0) }
  /// The nearest macrospace at or above a path; tests stand in for it, since their
  /// scratch folders may sit inside the human's real macrospace.
  var findMacroSpaceRoot: (URL) -> URL? = { MacroSpaceFolder.root(containing: $0) }
  /// Set once a quit is going ahead: the windows closing then aren't the human closing
  /// them, so the list of open macrospaces is left as it was.
  var isTerminating = false
  /// Shows an alert when no window can host it (a bad `macs` path while windowless).
  var presentWindowlessAlert: @MainActor (AppAlert) -> Void = { alert in
    let panel = NSAlert()
    panel.messageText = alert.title
    panel.informativeText = alert.message
    NSApp?.activate()
    panel.runModal()
  }

  /// Asks one of the open URL's questions (205002, `URLOpenGate`); true to go ahead.
  /// Injectable for tests.
  var confirmURLOpen: @MainActor (URLOpenQuestion) -> Bool = { URLOpenQuestion.askModally($0) }
  /// True while an open URL's question is up: another URL then is dropped, with a beep.
  var isAskingAboutURL = false

  /// The share popover's "On Tailscale" indicator: an indication only, never a
  /// connection change (the harness listens on every interface either way). It relabels
  /// the pairing link's host for the network the phone is on (MagicDNS vs mDNS). Set
  /// through `setTailscaleIndicator`, which persists it; restored from defaults here,
  /// so the choice survives a relaunch.
  var isTailscaleOn = false
  /// The Keychain in production; tests substitute a double.
  var tokenStore: any SharingTokenKeeping = SharingTokenStore()
  /// Set when the last token couldn't be saved to the Keychain; the popover shows it.
  var tokenWarning: String?

  /// The scratch macrospace's folder (`AppModel.scratchFolder`), always a window of its
  /// own; the app sets it, tests leave it nil unless they need one.
  var scratchFolder: URL?
  /// The least time between two rebuilds of a window's list (144653): each model's
  /// `sidebarRebuildGap`. The app's is 100 ms; a test's none, so its lists follow at once.
  var sidebarRebuildGap: Duration = .zero
  /// The app's one audit anchor, shared by every window (`useAuditAnchor`). Nil (tests):
  /// every window keeps its own anchor in memory.
  private(set) var auditAnchorKeeper: AuditAnchorKeeper?
  /// What the Providers pane's buttons reach (the Claude Account and Provider menus' owners);
  /// the app delegate sets it at launch, tests leave it nil.
  var providerControls: ProviderControls?
  /// The OAuth MCP servers, one list for the whole app (fx-agents-arch's
  /// `2026-12-03-mcp-client-oauth-design.md`, "Several windows"); the app delegate sets it at
  /// launch, tests leave it nil.
  var mcpServers: McpOAuthServers?

  /// Keeps the audit anchor in `url` (`AppModel.defaultAuditAnchorURL`; the app calls it at
  /// launch, before any window), reading it now so a held alarm shows at once.
  func useAuditAnchor(at url: URL, record: AuditAnchorKeeper.Record = .settings()) {
    auditAnchorKeeper = AuditAnchorKeeper(store: AuditAnchorStore(url: url), record: record)
  }

  /// How the manager makes its windows; tests substitute an off-screen one (`QuietWindow`).
  var windowMaker: (NSRect, NSWindow.StyleMask) -> NSWindow = { rect, style in
    NSWindow(contentRect: rect, styleMask: style, backing: .buffered, defer: false)
  }
  /// Brings the app forward; a no-op in tests, which must never take focus.
  var activateApp: () -> Void = { NSApp?.activate() }

  init(
    notifier: (any AttentionNotifier)? = nil,
    factory: SessionPaneFactory = PaneFactory(),
    hosts: HostStore = HostStore(fileURL: HostStore.defaultFileURL)
  ) {
    self.factory = factory
    self.hosts = hosts
    self.isTailscaleOn = UserDefaults.standard.bool(forKey: Self.tailscaleDefaultsKey)
    self.notifier = notifier ?? SystemAttentionNotifier.makeIfAvailable()
    // One slot for notification clicks, owned here for good: an `AppModel` that also
    // claimed it would let the newest window's model win and steal clicks for sessions
    // it doesn't even have. The window that has the session answers, and comes forward.
    // `self.notifier`, not the parameter: production passes no notifier and this creates
    // one, so the parameter is nil exactly when the assignment must happen.
    self.notifier?.onActivate = { [weak self] click in self?.activate(click) }
    // A held message's click: the window whose mover holds it shows its Mailer pane
    // (any window with a mover, should the message have gone meanwhile).
    self.notifier?.onActivateHeld = { [weak self] messageID in
      self?.showMacromail(holding: messageID)
    }
    self.notifier?.onActivateMail = { [weak self] microspaceID in
      self?.showMail(in: microspaceID)
    }
    // An alert's click: a window whose harness serves the audit log shows the trail at it.
    self.notifier?.onActivateAlert = { [weak self] seq in self?.showAuditAlert(seq) }
    // An MCP server's banner: Sign In signs in where the app is; a click shows the MCP
    // Servers pane in the most recent window.
    self.notifier?.onMcpSignIn = { [weak self] raw in self?.signInMcp(raw) }
    self.notifier?.onActivateMcp = { [weak self] _ in self?.showMcpServers() }
    // Approve, Approve for 5 Minutes or Deny on a notification: answered by the window
    // that has the session, which stays where it is.
    self.notifier?.onDecide = { [weak self] id, ask, verdict, outcome in
      self?.answerApproval(id, ask: ask, verdict: verdict, outcome: outcome)
        ?? .notAnswered("FXMacroscope is closing.")
    }
    // A notification closed rather than clicked: the window that has the session tells
    // its harness the ask was seen; nothing comes forward.
    self.notifier?.onDismiss = { [weak self] id, ask in self?.notificationDismissed(id, ask: ask) }
    self.notifier?.onDismissHeld = { [weak self] messageID in
      self?.heldNotificationDismissed(messageID)
    }
    // The "couldn't answer" note: reported to the audit log by the window that has the
    // session.
    self.notifier?.onNotAnswered = { [weak self] id, ask, title, body in
      self?.notAnsweredPosted(id, ask: ask, title: title, body: body)
    }
    observeFocus()
  }

  /// A click on a session's notification: the window that has the session comes forward
  /// and selects it. A session that has gone (after any relaunch every session has a new
  /// id, so an older notification names none) is looked for by its agent's conversation,
  /// in every window, and selected like any row (nothing here shows a gate: the pane has
  /// it if the agent still asks; a listed agent that isn't running is selected too). The
  /// conversation is matched by its stamp, which is to the second, so the notification's
  /// microspace has to match as well when it carries one. When that finds nothing
  /// either, the front window says so, once: a click never does nothing (21 Nov; the log
  /// showed clicks "routed" and then nothing opened).
  func activate(_ click: AttentionClick) {
    log.info(
      "click routed: \(click.session.uuidString) conversation \(click.conversation ?? "-") across \(self.entries.count) entries"
    )
    pruneStaleEntries()
    if let model = models.first(where: { $0.store.session(click.session) != nil }),
      let entry = frontEntry(of: model)
    {
      bringForward(entry)
      entry.model.select(click.session)
      log.info(
        "click routed: selected \(entry.model.store.selectedSessionID?.uuidString ?? "nil") in the entry that has it"
      )
      return
    }
    if let conversation = click.conversation {
      for model in models {
        guard
          let session = model.store.sessions.first(where: {
            (click.microspace == nil || $0.microspaceID == click.microspace)
              && $0.conversationID.map { Conversation.same($0, conversation) } == true
          }),
          let entry = frontEntry(of: model)
        else { continue }
        bringForward(entry)
        entry.model.select(session.id)
        log.info(
          "click routed: no such session; selected \(session.id.uuidString) by its conversation"
        )
        return
      }
    }
    log.info("click routed: neither the session nor its agent is open; said so")
    let shown =
      entries.first(where: { $0.window?.isKeyWindow == true })
      ?? entries.first(where: { $0.window != nil })
    if let shown {
      bringForward(shown)
      // Never over an alert the window already shows (it may offer something), and a burst
      // of clicks leaves the one: each `AppAlert` is a new one to SwiftUI.
      if shown.model.alert == nil { shown.model.alert = click.gone }
    } else if !isSayingGone {
      // A modal alert still runs the main queue, so a second click would stack another.
      isSayingGone = true
      defer { isSayingGone = false }
      presentWindowlessAlert(click.gone)
    }
  }

  /// True while the windowless "gone" alert is up.
  private var isSayingGone = false

  /// Answers an approval chosen on a notification (`AppModel.answerApproval`), in the
  /// window that has `id`; not answered when none does. `outcome` later hears how the
  /// harness took an answer that was sent.
  func answerApproval(
    _ id: Session.ID, ask: String, verdict: ApprovalVerdict,
    outcome: @escaping @MainActor (ApprovalOutcome) -> Void = { _ in }
  ) -> ApprovalAnswer {
    pruneStaleEntries()
    let entry = entries.first(where: { $0.model.store.session(id) != nil })
    let word = ProtocolPane.decisionWord(verdict.answer)
    let agent = entry?.model.logName(of: id) ?? id.uuidString
    AppModel.log.info("banner action \(word): ask \(ask) agent \(agent)")
    guard let entry else { return .notAnswered("That agent has gone.") }
    return entry.model.answerApproval(id, ask: ask, verdict: verdict, outcome: outcome)
  }

  /// A session's notification was dismissed: the window that has the session handles it
  /// (`AppModel.notificationDismissed`); none does, nothing happens.
  func notificationDismissed(_ id: Session.ID, ask: String) {
    pruneStaleEntries()
    entries.first(where: { $0.model.store.session(id) != nil })?.model
      .notificationDismissed(id, ask: ask)
  }

  /// A "couldn't answer" note was posted: the window that has the session reports it.
  func notAnsweredPosted(_ id: Session.ID, ask: String, title: String, body: String) {
    pruneStaleEntries()
    entries.first(where: { $0.model.store.session(id) != nil })?.model
      .reportNotAnswered(id, ask: ask, title: title, body: body)
  }

  /// A held message's notification was dismissed: the window whose mover holds it tells
  /// that mover's session.
  func heldNotificationDismissed(_ messageID: String) {
    pruneStaleEntries()
    entries.first { $0.model.macromail.monitor.held[messageID] != nil }?.model
      .heldNotificationDismissed()
  }

  // MARK: The Mac's focus (fx-macroharness 1.2.0, "Phone notifications")

  /// The app coming forward or going back, and any window becoming or ceasing to be key,
  /// change what each window has on screen: each tells its harness, once AppKit has
  /// settled (a resign comes before the matching become).
  private func observeFocus() {
    let center = NotificationCenter.default
    let names = [
      NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification,
      NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification,
    ]
    focusObservers = names.map { name in
      center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
        DispatchQueue.main.async {
          MainActor.assumeIsolated { self?.syncFocus() }
        }
      }
    }
  }

  /// Every window tells its harness what it has on screen now. The human coming back to the
  /// app is seen at once, not at the watcher's next idle check.
  func syncFocus() {
    away?.update()
    for model in models { model.syncFocus() }
  }

  /// Watches for the human being away from the Mac (135114); the app starts it, the tests give
  /// their own. Each change makes every window tell its harness again.
  func watchAway(_ watcher: AwayWatcher = AwayWatcher()) {
    away?.stop()
    away = watcher
    watcher.onChange = { [weak self] in self?.syncFocus() }
    watcher.start()
  }

  /// The human is away from the Mac: no window has a session on screen. Never without a watcher.
  var isAway: Bool { away?.isAway ?? false }

  /// Which of `model`'s views is in front: its window, while the app is active and it is
  /// key; nil otherwise.
  func frontView(of model: AppModel) -> FrontView? {
    guard isAppActive(), let key = currentKeyWindow() else { return nil }
    return entries.contains(where: { $0.model === model && $0.window === key }) ? .window : nil
  }

  /// Brings forward the window whose alert says `microspaceID` has mail (else any window
  /// with that microspace) and selects the microspace.
  func showMail(in microspaceID: MicroSpace.ID) {
    pruneStaleEntries()
    let holder =
      models.first { $0.mail.hasMarks(in: microspaceID) }
      ?? models.first { $0.store.microspace(microspaceID) != nil }
    guard let holder, let entry = frontEntry(of: holder) else { return }
    bringForward(entry)
    holder.showMail(in: microspaceID)
  }

  /// Brings forward the most recent window whose harness serves the audit log, and shows its
  /// trail with the alert `seq` selected.
  func showAuditAlert(_ seq: Int) {
    pruneStaleEntries()
    guard let holder = models.last(where: { $0.offersAudit }), let entry = frontEntry(of: holder)
    else { return }
    bringForward(entry)
    holder.showAuditAlert(seq)
  }

  /// Sign In on an MCP server's banner: the sign-in opens the browser; no window comes forward.
  func signInMcp(_ raw: String) {
    guard let servers = mcpServers, let key = McpServerKey(raw) else { return }
    Task { await servers.signIn(key) }
  }

  /// Brings forward the most recent window and shows its MCP Servers pane.
  func showMcpServers() {
    pruneStaleEntries()
    guard let holder = models.last, let entry = frontEntry(of: holder) else { return }
    bringForward(entry)
    holder.selectMcpServers()
  }

  /// Brings forward the window whose mover holds `messageID` and selects its Macromail
  /// row; failing that, the most recent window with a mover.
  func showMacromail(holding messageID: String) {
    pruneStaleEntries()
    let holder =
      models.first { $0.macromail.monitor.held[messageID] != nil }
      ?? models.last { $0.macromail.root != nil }
    guard let holder, let entry = frontEntry(of: holder) else { return }
    bringForward(entry)
    holder.selectMacromail()
  }

  /// A window, the model whose microspaces it shows, and the window's own part of it
  /// (macs-19: a model has one entry per window). The window is weak; an entry that had a
  /// window and lost it is stale and gets pruned.
  struct WindowEntry: Identifiable {
    let id = UUID()
    weak var window: NSWindow?
    let model: AppModel
    let macroWindow: MacroWindow
    /// Registered without a window: the test seam. Never pruned.
    let isHeadless: Bool
  }

  /// Every window's model, once each, in the order their first windows opened.
  var models: [AppModel] {
    var seen = Set<ObjectIdentifier>()
    return entries.map(\.model).filter { seen.insert(ObjectIdentifier($0)).inserted }
  }

  /// `model`'s front-most window's entry: the key one, else the highest on screen, else
  /// the first.
  func frontEntry(of model: AppModel) -> WindowEntry? {
    let own = entries.filter { $0.model === model }
    if let key = own.first(where: { $0.window?.isKeyWindow == true }) { return key }
    let shown = own.filter { $0.window?.isVisible == true }
    let order = NSApp?.orderedWindows ?? []
    let front = shown.min { a, b in
      (order.firstIndex { $0 === a.window } ?? .max) < (order.firstIndex { $0 === b.window } ?? .max)
    }
    return front ?? own.first
  }

  /// Brings `entry`'s window forward and makes its part the model's active one at once,
  /// before AppKit's key notification, so what follows acts in it.
  func bringForward(_ entry: WindowEntry) {
    entry.window?.makeKeyAndOrderFront(nil)
    entry.model.activate(entry.macroWindow)
  }

  /// Builds a model wired to the shared notifier; one per window. Tests pass their
  /// own pane factory (fakes: no real processes).
  func makeModel(factory: (any SessionPaneFactory)? = nil) -> AppModel {
    let model = AppModel(
      factory: factory ?? self.factory,
      launch: { kind, microspace, resume in
        LaunchCommand.session(kind, in: microspace, resume: resume)
      },
      validate: validate, notifier: notifier)
    model.settings = settings
    model.usage = usage
    model.alertBanners = alertBanners
    model.scratchFolder = scratchFolder
    model.sidebarRebuildGap = sidebarRebuildGap
    model.providerControls = { [weak self] in self?.providerControls }
    model.mcpServers = { [weak self] in self?.mcpServers }
    model.isAway = { [weak self] in self?.isAway ?? false }
    if let auditAnchorKeeper { model.attachAuditAnchor(auditAnchorKeeper) }
    return model
  }

  /// Registers a window for `model` and its part `macroWindow` (the model's active one when
  /// nil), idempotent per part. A nil window attaches headlessly — that's the test seam;
  /// production always has a real window (`spawnWindow`).
  func register(model: AppModel, window: NSWindow?, macroWindow: MacroWindow? = nil) {
    let part = macroWindow ?? model.macroWindow
    model.onSelectionChanged = { [weak self, weak model] in
      // A window closed or quitting has saved its selection already (`unregister`,
      // `prepareToQuit`): what its sessions' ending does to it later must not overwrite it.
      guard let self, let model, !self.isTerminating, !self.isClosing(model),
        self.entries.contains(where: { $0.model === model })
      else { return }
      self.recordSelection(of: model)
    }
    // Not while quitting, nor once the last window has gone (macs-22).
    model.recordsWindows = { [weak self, weak model] in
      guard let self, let model else { return false }
      return !self.isTerminating && !self.isClosing(model)
        && self.entries.contains { $0.model === model }
    }
    if let window {
      let closeGuard = WindowCloseGuard.install(
        on: window,
        mayClose: { [weak self, weak model, weak part, weak window] in
          self?.mayCloseWindow(
            model, part,
            ask: { question, answered in askEndSheet(question, on: window, answered: answered) },
            closeAgain: { window?.performClose(nil) }) ?? true
        })
      closeGuard.failedFullScreen = { [weak self, weak window, weak part] in
        guard let self, let part else { return }
        self.clearStaleFullScreen(of: window, part)
      }
      // Any of the model's windows; the front-most comes forward.
      model.isKey = { [weak self, weak model] in
        self?.entries.contains { $0.model === model && $0.window?.isKeyWindow == true } ?? false
      }
      model.bringForward = { [weak self, weak model] in
        guard let self, let model, let entry = self.frontEntry(of: model) else { return }
        self.bringForward(entry)
      }
      // One window in particular: where a reveal finds its item (macs-20).
      model.bringWindowForward = { [weak self, weak model] part in
        guard let self,
          let entry = self.entries.first(where: { $0.model === model && $0.macroWindow === part })
        else { return }
        self.bringForward(entry)
      }
      window.tabbingMode = .disallowed
      observe(window, for: model, part: part)
    }
    model.onAttentionChanged = { [weak self] in self?.syncBadge() }
    model.raiseElsewhere = { [weak self, weak model] id in
      self?.raiseOwner(of: id, except: model) ?? false
    }
    // A double-click's new window (macs-24): as File › New Window puts its part in one.
    model.spawnWindow = { [weak self, weak model] part in
      guard let self, let model else { return }
      self.spawnAnother(model, part, true)
    }
    // An agent's viewer window (095948): in front of the app's windows, the app not activated.
    model.spawnWindowQuietly = { [weak self, weak model] part in
      guard let self, let model else { return }
      self.spawnQuietly(model, part)
    }
    model.sharingToken = { [weak self] in self?.sharingToken().raw }
    model.frontView = { [weak self, weak model] in
      guard let self, let model else { return nil }
      return self.frontView(of: model)
    }
    if !entries.contains(where: { $0.macroWindow === part }) {
      entries.append(
        WindowEntry(window: window, model: model, macroWindow: part, isHeadless: window == nil))
      if window == nil || window?.isKeyWindow == true {
        noteBecameKey(model)
        model.activate(part)
      }
    } else if let index = entries.firstIndex(where: { $0.macroWindow === part }) {
      entries[index].window = window
    }
  }

  /// Unregisters a window that is gone: `part`'s, or every window of `model` when nil.
  /// One of several windows on a macrospace closes alone, its sessions running on in the
  /// others (macs-19). The last one's close ends the sessions: the model stops counting
  /// toward the quit check and the badge, and its macrospace no longer reopens at launch.
  func unregister(model: AppModel, _ part: MacroWindow? = nil) {
    if let part, entries.contains(where: { $0.model === model && $0.macroWindow !== part }) {
      recordSelection(of: model)
      // Its record goes with it; the last window's stays, for the next open (macs-22).
      if !isTerminating { model.layouts.removeWindow(id: part.id.uuidString) }
      entries.removeAll { $0.macroWindow === part }
      model.removeWindow(part)
      removeObservers(of: part)
      return
    }
    // Saved before the agents stop, once (`mayCloseWindow` may have done it): what their
    // stopping does to the rows must not be what the next open finds (item 074020).
    saveBeforeStop(of: model)
    model.shutDown(.windowClose)
    closingModels.remove(ObjectIdentifier(model))
    let gone = entries.filter { $0.model === model }
    entries.removeAll { $0.model === model }
    recordOpenMacroSpaces()
    for entry in gone { removeObservers(of: entry.macroWindow) }
  }

  /// The models whose last window is closing for good: saved already, so nothing records
  /// them again (`saveBeforeStop`).
  private var closingModels: Set<ObjectIdentifier> = []

  func isClosing(_ model: AppModel) -> Bool { closingModels.contains(ObjectIdentifier(model)) }

  /// Saves the selection and layouts of `model`, whose last window is closing, and from then
  /// on records nothing for it: the agents' stopping changes the rows, and a save after it
  /// would keep that instead of what the human closed with (item 074020). Once per close.
  func saveBeforeStop(of model: AppModel) {
    guard !isClosing(model) else { return }
    // Before the flag: the records are saved only while the model records (`recordsWindows`).
    recordSelection(of: model)
    model.flushLayouts(now: true)
    closingModels.insert(ObjectIdentifier(model))
    let expanded = model.macroWindows.reduce(0) { $0 + $1.expandedFolders.count }
    windowLog.info(
      "saved \(model.displayName) at its close: selection=\(Self.describe(model.selectionToSave)) expanded=\(expanded)"
    )
  }

  /// A selection in a word, for the log.
  static func describe(_ selection: MacroSpaceSettings.Selection?) -> String {
    guard let selection else { return "none" }
    if let place = selection.place { return "\(place)" }
    return selection.conversation == nil ? "microspace" : "conversation"
  }

  private func removeObservers(of part: MacroWindow) {
    for observer in windowObservers.removeValue(forKey: ObjectIdentifier(part)) ?? [] {
      NotificationCenter.default.removeObserver(observer)
    }
  }

  /// Records `model`'s window as the most recently key one: where the File menu's
  /// commands and a `macs` URL land.
  func noteBecameKey(_ model: AppModel) {
    lastKeyModel = model
  }

  /// Always a new, empty window (launch with nothing to reopen, and Dock reopen with no
  /// empty window); since 6 Nov ⌘N is New Macrospace…, not this.
  @discardableResult
  func newWindow() -> WindowEntry? {
    pruneStaleEntries()
    let model = makeModel()
    spawn(model, true)
    return entries.first { $0.model === model }
  }

  /// File › New Window (⌃⌘N, macs-19): another window on the key window's macrospace,
  /// opened from it (`AppModel.addWindow`); with no window open, or the key window empty
  /// (no macrospace), what Dock reopen does: it brings the empty window forward.
  @discardableResult
  func newWindowOnMacroSpace() -> WindowEntry? {
    pruneStaleEntries()
    guard let model = keyModel, !entries.isEmpty, model.hasMacroSpace else { return openWindow() }
    let part = model.addWindow()
    spawnAnother(model, part, true)
    return entries.first { $0.macroWindow === part }
  }

  /// Dock reopen: raises an empty window if one exists, else opens one.
  @discardableResult
  func openWindow() -> WindowEntry? {
    pruneStaleEntries()
    if let empty = entries.first(where: { !$0.model.hasMacroSpace }) {
      bringForward(empty)
      return empty
    }
    return newWindow()
  }

  /// Drops entries whose window has gone without a close notification, ending their
  /// sessions, so they can't be "reused" or answer the quit check invisibly.
  func pruneStaleEntries() {
    for stale in entries where !stale.isHeadless && stale.window == nil {
      unregister(model: stale.model, stale.macroWindow)
    }
  }

  private func observe(_ window: NSWindow, for model: AppModel, part: MacroWindow) {
    let key = ObjectIdentifier(part)
    guard windowObservers[key] == nil else { return }
    let center = NotificationCenter.default
    let closed = center.addObserver(
      forName: NSWindow.willCloseNotification, object: window, queue: .main
    ) { [weak self, weak model, weak window, weak part] _ in
      MainActor.assumeIsolated {
        guard let self else { return }
        if let model, let part { self.unregister(model: model, part) }
        if let window { self.sidebarKeepers[ObjectIdentifier(window)] = nil }
        // Release our reference after AppKit finishes closing it.
        DispatchQueue.main.async { self.spawnedWindows.removeAll { $0 === window } }
      }
    }
    let keyed = center.addObserver(
      forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main
    ) { [weak self, weak model, weak part, weak window] _ in
      MainActor.assumeIsolated {
        guard let model else { return }
        self?.noteBecameKey(model)
        guard let part else { return }
        model.activate(part)
        self?.clearStaleFullScreen(of: window, part)
        // The key window is the front one in the records (macs-22).
        if model.recordsWindows() { model.layouts.bringWindowToFront(id: part.id.uuidString) }
      }
    }
    // The frame and monitor, for the window's record (macs-22, macs-23).
    let moves = [
      NSWindow.didMoveNotification, NSWindow.didResizeNotification,
      NSWindow.didChangeScreenNotification,
    ]
    let placed = moves.map { name in
      center.addObserver(forName: name, object: window, queue: .main) {
        [weak self, weak window, weak part] _ in
        MainActor.assumeIsolated {
          guard let self, let window, let part else { return }
          self.recordFrame(of: window, into: part)
        }
      }
    }
    // Full screen (macs-23): kept as a flag; the frame stays the one it left.
    let entering = center.addObserver(
      forName: NSWindow.willEnterFullScreenNotification, object: window, queue: .main
    ) { [weak part] _ in
      MainActor.assumeIsolated { part?.fullScreen = true }
    }
    let left = center.addObserver(
      forName: NSWindow.didExitFullScreenNotification, object: window, queue: .main
    ) { [weak self, weak window, weak part] _ in
      MainActor.assumeIsolated {
        guard let self, let window, let part else { return }
        part.fullScreen = false
        self.recordFrame(of: window, into: part)
      }
    }
    windowObservers[key] = [closed, keyed, entering, left] + placed
    recordFrame(of: window, into: part)
  }

  /// Keeps `window`'s frame in `part` for its record (macs-22), with the monitor it is on
  /// and its frame there (macs-23); nothing in full screen, where the frame to keep is
  /// the one it left.
  func recordFrame(of window: NSWindow, into part: MacroWindow) {
    guard !part.fullScreen, !window.styleMask.contains(.fullScreen) else { return }
    let frame = window.frame
    let text = NSStringFromRect(frame)
    if part.frame != text { part.frame = text }
    let screen = WindowPlacement.screen(for: frame, in: screens())
    let relative = screen.map { NSStringFromRect(WindowPlacement.relative(frame, to: $0.visible)) }
    if part.display != screen?.display { part.display = screen?.display }
    if part.displayName != screen?.name { part.displayName = screen?.name }
    if part.relativeFrame != relative { part.relativeFrame = relative }
  }

  /// The full-screen flag set with the window not in full screen (macs-23): cleared, and
  /// the frame kept again. `willEnterFullScreen` sets it, and no exit follows an entry
  /// that fails. From the delegate's `windowDidFailToEnterFullScreen` (no notification
  /// says so), and on becoming key for anything else that leaves it set.
  func clearStaleFullScreen(of window: NSWindow?, _ part: MacroWindow) {
    guard part.fullScreen, window?.styleMask.contains(.fullScreen) != true else { return }
    part.fullScreen = false
    if let window { recordFrame(of: window, into: part) }
  }

  /// If a window other than `except`'s has the microspace open, selects it there, brings
  /// that window to the front and returns true: a microspace lives in at most one window.
  @discardableResult
  func raiseOwner(of id: MicroSpace.ID, except: AppModel?) -> Bool {
    guard
      let model = models.first(where: { $0 !== except && $0.store.microspace(id) != nil }),
      let owner = frontEntry(of: model)
    else { return false }
    bringForward(owner)
    owner.model.selectMicroSpace(id)
    return true
  }

  /// The quit that is waiting for agents' turns to end, if one is (its banner shows in
  /// every window).
  var quitWait: TurnsWait?

  /// True from a Restart click until its question is answered or dropped: a second click
  /// in that time does nothing (item 021610).
  @ObservationIgnored var restartInFlight = false

  /// The compaction before a quit or restart that is on (item 133819), and whether one
  /// has just ended for a quit that is going on (`compactBeforeQuit`).
  @ObservationIgnored var prepareColdRun: PrepareColdRun?
  @ObservationIgnored var prepareColdDone = false
  /// Set when a system quit ended the compaction (`endCompactionForSystemQuit`): the quit that
  /// was waiting for it is not asked again.
  @ObservationIgnored var prepareColdAbandoned = false
  /// Callers of `compactBeforeLeaving` that came while a run was on: they go with it.
  @ObservationIgnored var prepareColdWaiters: [CheckedContinuation<Void, Never>] = []

  /// The closes waiting for their macrospace's agents' turns to end, by model (each one's
  /// banner shows in its macrospace's windows only), and the stops each set.
  private(set) var closeWaits: [ObjectIdentifier: TurnsWait] = [:]
  @ObservationIgnored private var closeStops: [ObjectIdentifier: CloseStops] = [:]

  /// The wait whose banner `model`'s windows show: a quit's, else its own close's.
  func turnsWait(for model: AppModel) -> TurnsWait? {
    quitWait ?? closeWaits[ObjectIdentifier(model)]
  }

  /// Set when a wait has ended in a quit (the question is answered): by whom the quit was
  /// asked. The next `applicationShouldTerminate` takes it (`takeQuitAnswer`) and goes on
  /// without asking again.
  private(set) var quitAnswered: QuitSource?
  /// Who ended the wait that is on: the human (the banner, the limit) unless another app's quit
  /// did (`absorbQuit`).
  private var quitWaitEndedBy: QuitSource = .human

  /// The agents in the middle of a turn in any macrospace's harness, by microspace and
  /// conversation, sorted, no name twice: each agent once, however many windows its
  /// macrospace has (macs-21).
  func midTurnAgentNames() -> [String] {
    let names = Set(models.flatMap { $0.midTurnAgentNames() })
    return names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
  }

  /// The file agents (editors' and viewers') among them: their turns don't resume on
  /// relaunch, and the question says so (`ResumeQuitNote`).
  func midTurnFileAgentNames() -> [String] {
    let names = Set(models.flatMap { $0.midTurnFileAgentNames() })
    return names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
  }

  /// Quit's question: "Quit FXMacroscope?", naming each macrospace with an agent mid-turn
  /// (`EndQuestion.quit`); nil when none is.
  func quitQuestion() -> EndQuestion? {
    let spaces = models.map {
      EndQuestion.Space(name: $0.displayName, midTurn: $0.midTurnAgentNames())
    }
    return EndQuestion.quit(spaces, fileAgents: midTurnFileAgentNames())
  }

  /// Restart's question: Quit's, worded as Restart (`EndQuestion.restart`); nil when no
  /// agent is mid-turn.
  func restartQuestion() -> EndQuestion? {
    let spaces = models.map {
      EndQuestion.Space(name: $0.displayName, midTurn: $0.midTurnAgentNames())
    }
    return EndQuestion.restart(spaces, fileAgents: midTurnFileAgentNames())
  }

  /// What a quit does (fx-agents-arch's `docs/2026-12-06-quit-and-close-when-turns-end-design.md`):
  /// with an agent mid-turn, the human is asked once, whatever the number of windows; Quit Now
  /// goes on, Quit When Their Turns End waits, and Cancel stops the quit. With nothing to
  /// cut it goes on unasked. A quit another app sends asks nothing and waits for nothing:
  /// nobody is at the Mac. `ask` is the dialog (tests give their own); nil, the alert.
  func quitPlan(
    source: QuitSource, ask: (@MainActor (EndQuestion) -> EndAnswer)? = nil
  ) -> QuitPlan {
    guard source == .human, let question = quitQuestion() else { return .goOn }
    switch (ask ?? askEnd)(question) {
    case .now: return .goOn
    case .whenTurnsEnd: return .wait
    case .cancel: return .cancel
    }
  }

  /// Starts the wait of Quit When Their Turns End: `quit` is called when it ends in a
  /// quit (the question is then answered: `takeQuitAnswer`), `cancelled` when the human cancels.
  /// With `then` `.restart`, `quit` is the request to FXNanovisor and the question is never
  /// answered: a refused request leaves the next ⌘Q asking (item 021610).
  func startQuitWait(
    then: TurnsWait.Then = .quit, limit: Duration = ResumeQuitQuestion.waitLimit,
    poll: Duration = .seconds(1),
    quit: @escaping @MainActor () -> Void, cancelled: @escaping @MainActor () -> Void
  ) {
    quitWaitEndedBy = .human
    let names = midTurnAgentNames()
    let what = then == .restart ? "restart" : "quit"
    quitLog.info("\(what) waits for turns: \(names.joined(separator: ", "))")
    let wait = TurnsWait(
      then, names: names, limit: limit, poll: poll, look: { [weak self] in
        self?.midTurnAgentNames() ?? []
      }
    ) { [weak self] outcome in
      quitLog.info("\(what)'s wait ended: \(outcome)")
      guard let self else { return }
      self.quitWait = nil
      if outcome.goesOn {
        if then == .quit { self.quitAnswered = self.quitWaitEndedBy }
        quit()
      } else {
        cancelled()
      }
    }
    quitWait = wait
    wait.start()
  }

  /// A quit asked while a wait is on is not a second quit: true when it is dropped. One
  /// another app sends (FXNanovisor's restart) ends the wait with Quit Now, as nobody is at
  /// the Mac to press it.
  func absorbQuit(source: QuitSource) -> Bool {
    guard let waiting = quitWait, waiting.outcome == nil else { return false }
    // Another app's quit during a Restart wait (the phone's restart) is the quit itself:
    // the wait is dropped with no request sent, and the quit goes on.
    if waiting.then == .restart, source == .anotherApp {
      waiting.cancel()
      return false
    }
    if source == .anotherApp {
      quitWaitEndedBy = .anotherApp
      waiting.endNow()
    }
    return true
  }

  /// Starts the wait of Close When Their Turns End for `model`'s macrospace (item 040533):
  /// its active agents are stopped after their turns (`stops`, by default
  /// `stopAgentsForClose`), and the close comes when none of its agents is mid-turn (another
  /// macrospace's don't count), at the limit, or on Close Now. Then the stops of agents gone
  /// inactive are lifted and `close` runs (by default every window of the macrospace
  /// closes). Cancel lifts every stop it set, and the windows stay.
  func startCloseWait(
    _ model: AppModel, limit: Duration = ResumeQuitQuestion.waitLimit,
    poll: Duration = .seconds(1), stops: CloseStops? = nil,
    close: (@MainActor () -> Void)? = nil
  ) {
    let key = ObjectIdentifier(model)
    guard closeWaits[key] == nil else { return }
    let held = stops ?? model.stopAgentsForClose()
    let names = model.midTurnAgentNames(forClose: true)
    let name = model.displayName
    quitLog.info(
      "close of \(name) waits for turns: \(names.joined(separator: ", ")); stopped \(held.stopped.count)")
    let wait = TurnsWait(
      .close(name: name), names: names, limit: limit, poll: poll,
      look: { [weak model] in model?.midTurnAgentNames(forClose: true) ?? [] }
    ) { [weak self, weak model] outcome in
      quitLog.info("close of \(name)'s wait ended: \(outcome)")
      guard let self else { return }
      self.closeWaits[key] = nil
      let held = self.closeStops.removeValue(forKey: key)
      guard outcome.goesOn else {
        held?.liftAll()
        return
      }
      held?.liftGone()
      guard let model else { return }
      if let close { close() } else { self.closeAllWindows(of: model) }
    }
    closeWaits[key] = wait
    closeStops[key] = held
    wait.start()
  }

  /// What `applicationShouldTerminate` does with a quit: goes on when a finished wait left
  /// the question answered (`takeQuitAnswer`), else asks (`quitPlan`). Only a quit that goes
  /// on or waits ends the close waits (`cancelCloseWaits`): a cancelled one leaves
  /// everything as it was, the human's close waits included (arch/leadarch, 2026-12-06).
  func planQuit(
    source: QuitSource, ask: (@MainActor (EndQuestion) -> EndAnswer)? = nil
  ) -> QuitPlan {
    let plan: QuitPlan = takeQuitAnswer() != nil ? .goOn : quitPlan(source: source, ask: ask)
    if plan != .cancel { cancelCloseWaits() }
    // A compaction's second pass that doesn't go on leaves nothing to skip next time.
    if plan != .goOn { prepareColdDone = false }
    return plan
  }

  /// A quit that goes on first has the harnesses compact their agents (item 133819,
  /// `compactBeforeLeaving`): true when that is on, and the quit is cancelled; `quit` asks
  /// AppKit to quit again when it ends, with the question taken as answered. False when
  /// nothing is asked (no harness offers it) or the compaction has just ended.
  func compactBeforeQuit(
    source: QuitSource, systemQuit: Bool = false, harnesses: [any PrepareColdHarness]? = nil,
    sheet: (@MainActor () -> any PrepareColdSheeting)? = nil,
    quit: @escaping @MainActor () -> Void
  ) -> Bool {
    // A logout, restart or shut down never waits: macOS would call the app not responding.
    if systemQuit { return false }
    if prepareColdRun != nil { return true }
    if prepareColdDone {
      prepareColdDone = false
      return false
    }
    let harnesses = harnesses ?? models.compactMap(\.windowHarness)
    guard PrepareColdRun.offered(by: harnesses) else { return false }
    quitAnswered = source
    // A flag left by a Restart's run that a system quit ended is not this quit's.
    prepareColdAbandoned = false
    Task { @MainActor in
      await compactBeforeLeaving(
        restarting: false, harnesses: harnesses, sheet: sheet)
      if prepareColdAbandoned {
        prepareColdAbandoned = false
        return
      }
      prepareColdDone = true
      quit()
    }
    return true
  }

  /// A logout, restart or shut down arrives while the agents compact: the run ends as Quit Now
  /// does, and the system's quit goes on in its place, never held.
  func endCompactionForSystemQuit() {
    guard let run = prepareColdRun else { return }
    prepareColdAbandoned = true
    run.quitNow()
  }

  /// Ends every close's wait as its Cancel does, lifting its stops: a confirmed quit covers
  /// every macrospace instead.
  func cancelCloseWaits() {
    for wait in Array(closeWaits.values) { wait.cancel() }
  }

  /// Closes every window of `model`, the end of a close's wait: no question is asked
  /// (`close()`, not `performClose`), and the last one's `unregister` stops its agents
  /// (`shutDown(.windowClose)`).
  func closeAllWindows(of model: AppModel) {
    let windows = entries.filter { $0.model === model }.compactMap(\.window)
    guard !windows.isEmpty else { return unregister(model: model) }
    for window in windows { window.close() }
  }

  /// Takes the answer a finished wait left: who asked for the quit, once.
  func takeQuitAnswer() -> QuitSource? {
    defer { quitAnswered = nil }
    return quitAnswered
  }

  /// Readies every path that quits, just before anything ends: saves the open macrospaces,
  /// and each one's selection and window layouts (its columns and file views), while every
  /// window is still here; from then on the windows closing leave the list alone.
  func prepareToQuit() {
    recordOpenMacroSpaces()
    for model in models {
      recordSelection(of: model)
      model.flushLayouts(now: true)
    }
    isTerminating = true
  }

  /// Terminates every process in every window; called when the app quits. The pids of
  /// the processes ended, for `ChildReaper` to wait out. The harnesses' sessions are not
  /// detached first (see `AppModel.shutDown`): their agents resume after a relaunch.
  @discardableResult
  func shutDown() -> [pid_t] {
    models.flatMap { $0.shutDown(.quit) }
  }

  /// Aggregates the Dock badge across all windows; each model pings this after a change.
  func syncBadge() {
    guard let notifier else { return }
    notifier.setBadge(count: models.reduce(0) { $0 + $1.attentionCount })
  }

  /// Close's answers, kept between the sheet and the close it lets through, by model.
  private var closeAnswers: [ObjectIdentifier: EndAnswer] = [:]

  /// Close's question for `model`'s last window (`EndQuestion.close`); nil when it runs no
  /// agent.
  func closeQuestion(for model: AppModel) -> EndQuestion? {
    EndQuestion.close(
      model.displayName, activeAgents: model.activeAgentCount(forClose: true),
      midTurn: model.midTurnAgentNames(forClose: true))
  }

  /// The close flow for one window; true when it may close now. One of several windows on a
  /// macrospace closes without asking: its agents run on in the others (macs-19). The last
  /// one, with an agent running, is held: `ask` puts the question (a sheet on the window),
  /// and its answer is kept and the close asked again (`closeAgain`), which then goes
  /// through here with the answer (`closeNow`). Each step is logged (category `quit`), so a
  /// close that didn't happen can be read from the log (item 133305).
  func mayCloseWindow(
    _ model: AppModel?, _ part: MacroWindow? = nil,
    ask: @escaping @MainActor (EndQuestion, @escaping @MainActor (EndAnswer) -> Void) -> Void,
    closeAgain: @escaping @MainActor () -> Void
  ) -> Bool {
    guard let model else { return true }
    let key = ObjectIdentifier(model)
    // A sheet's answer is taken by the close it asked for, whichever way that goes, so
    // `closeNow` knows it came back here.
    let answered = closeAnswers.removeValue(forKey: key)
    if let part, entries.contains(where: { $0.model === model && $0.macroWindow !== part }) {
      return true
    }
    let name = model.displayName
    // While its close waits for turns, the banner's Close Now closes it.
    if closeWaits[key] != nil {
      quitLog.info("close of \(name) refused: it waits for turns, and the banner's Close Now closes it")
      return false
    }
    if let answered {
      quitLog.info("close of \(name) asked again with the answer \(answered)")
      guard answered == .now else { return false }
    } else if let question = closeQuestion(for: model) {
      let buttons = question.buttons.map(\.title).joined(separator: ", ")
      quitLog.info("close of \(name) asks \"\(question.title)\" (\(buttons))")
      ask(question) { [weak self, weak model] answer in
        quitLog.info("close of \(name) answered \(answer)")
        guard let self, let model else { return }
        switch answer {
        case .cancel: return
        case .whenTurnsEnd: self.startCloseWait(model)
        case .now: self.closeNow(model, closeAgain: closeAgain)
        }
      }
      return false
    }
    quitLog.info("close of \(name)'s last window goes through: its agents stop")
    saveBeforeStop(of: model)
    model.shutDown(.windowClose)
    return true
  }

  /// Close's answer was Close or Close Now: the close is asked again (`closeAgain`, the
  /// window's `performClose`) with the answer kept, and goes through `mayCloseWindow`. The
  /// answer is dropped once `closeAgain` returns, so none is left for a later close to slip
  /// through on.
  ///
  /// AppKit can refuse that close before the guard hears of it (item 133305: the window
  /// stayed open whatever the human answered). The answer is still here then, and the model's
  /// windows close directly, past the guard (`closeAllWindows`), as the human asked.
  private func closeNow(_ model: AppModel, closeAgain: @MainActor () -> Void) {
    let key = ObjectIdentifier(model)
    let name = model.displayName
    closeAnswers[key] = .now
    closeAgain()
    guard closeAnswers.removeValue(forKey: key) != nil else { return }
    // Closed another way meanwhile (a quit during the hop): nothing left to close, and its
    // unregistering is done.
    guard entries.contains(where: { $0.model === model }) else {
      quitLog.info("close of \(name) asked again: its windows were already gone")
      return
    }
    quitLog.error("close of \(name) asked again never reached the guard; closing its windows directly")
    closeAllWindows(of: model)
  }

  /// Puts `model` in a real window, key when `isKey` (a macrospace restoring a background
  /// window spawns it behind). Inert until `installRealSpawn` runs, so tests drive
  /// `register(model:window:)` with nil windows directly.
  var spawn: @MainActor (AppModel, Bool) -> Void = { _, _ in }
  /// Puts another of `model`'s windows, `part`'s, in a real window, key when asked (File ›
  /// New Window), else behind (a saved window put back, macs-22); inert until
  /// `installRealSpawn`, as `spawn` is.
  var spawnAnother: @MainActor (AppModel, MacroWindow, Bool) -> Void = { _, _, _ in }
  /// Puts another of `model`'s windows in a real window, key among the app's windows but
  /// without activating the app (095948, an agent's viewer window); inert until
  /// `installRealSpawn`, as `spawn` is.
  var spawnQuietly: @MainActor (AppModel, MacroWindow) -> Void = { _, _ in }

  /// Wires the real window builder; the app delegate calls this at launch.
  func installRealSpawn() {
    spawn = { [weak self] model, isKey in self?.spawnWindow(model: model, isKey: isKey) }
    spawnAnother = { [weak self] model, part, isKey in
      self?.spawnWindow(model: model, part: part, isKey: isKey)
    }
    spawnQuietly = { [weak self] model, part in
      self?.spawnWindow(model: model, part: part, isKey: true, activatesApp: false)
    }
  }

  /// Launch is over (every launch-time URL has been routed, each opening its own
  /// window as needed). The macrospaces open at the last quit open again; with none, the
  /// empty window offers to open one. A URL that arrives later still finds its window.
  func finishLaunching() {
    pruneStaleEntries()
    do {
      try ensureScratchMacroSpace()
    } catch {
      AppModel.log.error("scratch macrospace: \(error.localizedDescription)")
    }
    reopenMacroSpaces()
    if entries.isEmpty { newWindow() }
  }

  /// The frame the first window remembers across launches; later windows cascade from it.
  static let frameAutosaveName = "FXMacroscope Window"

  /// The one way a window is made: an AppKit window whose root is a split view controller
  /// (`MainSplitViewController`, macs-3: the navigation column and the detail, each
  /// hosted in its split item) with an AppKit toolbar and title (`MainWindowToolbar`) and
  /// AppKit sheets (`ModelSheets`),
  /// retained until it closes, registered at once (the hosted columns may not build their
  /// content until the first layout), and put on screen — frontmost and activated when
  /// it's to be key, ordered behind otherwise. The full-size content view lets the
  /// sidebar run under the title bar. A window on a macrospace already open keeps its
  /// columns' widths from the start (`keepSidebarWidth`, macs-22); the first window's
  /// keeper comes once its macrospace opens (`adoptFrame`).
  func spawnWindow(
    model: AppModel, part: MacroWindow? = nil, isKey: Bool = true, activatesApp: Bool = true
  ) {
    let part = part ?? model.macroWindow
    let window = windowMaker(
      NSRect(x: 0, y: 0, width: 1000, height: 640),
      [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView])
    window.isReleasedWhenClosed = false
    window.title = model.displayName
    window.toolbarStyle = .unified
    let root = MainSplitViewController(model: model, manager: self, window: part)
    window.contentViewController = root
    root.toolbar.install(in: window)
    root.sheets.install(in: window)
    root.updateMinimumSize()
    window.setContentSize(NSSize(width: 1000, height: 640))
    let anchor = NSApp?.keyWindow ?? entries.last?.window
    if let anchor, anchor.isVisible {
      let topLeft = NSPoint(x: anchor.frame.minX, y: anchor.frame.maxY)
      window.setFrameTopLeftPoint(window.cascadeTopLeft(from: topLeft))
    } else if !window.setFrameUsingName(Self.frameAutosaveName) {
      window.center()
    } else {
      fitOnScreen(window)
    }
    // Only one window can hold the autosave name; the first takes it, the rest cascade.
    takeAutosaveName(Self.frameAutosaveName, for: window)
    spawnedWindows.append(window)
    register(model: model, window: window, macroWindow: part)
    if let key = model.settingsKey { keepSidebarWidth(of: window, key: key, model: model) }
    windowLog.info("window opened: \(model.displayName)")
    if isKey {
      window.makeKeyAndOrderFront(nil)
      if activatesApp { activateApp() }
    } else {
      window.order(.below, relativeTo: NSApp?.keyWindow?.windowNumber ?? 0)
    }
  }

  /// Test visibility into retained windows.
  var spawnedWindowCount: Int { spawnedWindows.count }
}
