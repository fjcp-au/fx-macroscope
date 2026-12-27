import FXLog
import Foundation
import MacroHarness
import MacsSharedCore
import MacsModel

private let rowLog = FXLog.Logger(category: "agent-rows")

/// Mail on the harness path (fx-macroharness 0.8, step 6a of fx-agents-arch's
/// `macro-harness-design.md`): the window's harness routes each waiting message to a
/// conversation, prompts its agent session through its on-idle queue, starts one for it
/// when there is none, and moves the recipient as the human starts and switches
/// conversations. What the human sees comes from the harness:
///
/// - the marks, notifications and Dock badge from its `mail-waiting` and `mail-cleared`
///   (`held-elsewhere` is "active in another app"), and a folder's mail from each agent
///   summary's `mail`
/// - the sessions it started for mail, on their conversations' rows
///
/// Every session the harness runs gets a pane of this window (the human, 7 Nov: a running
/// harness means its window is open, so none is left unwatched): one the harness started
/// for mail, or another client (the phone) started, is attached to as soon as the
/// registry shows it, never selected, as an ordinary live row. `Session.harnessRun`
/// (attach on open) remains as the fallback for a row whose session wasn't attached.
extension AppModel {
  /// The harness's sessions or its waiting mail changed.
  func harnessRegistryChanged() {
    guard let harness = windowHarness else { return }
    let viewers = harness.offersViewers
    let editors = harness.offersEditors
    if offersViewers != viewers {
      offersViewers = viewers
      if viewers {
        openColumnFiles()
        giveSidePanelViewers()
      }
    }
    // After the columns, so a file a column opened is selected, not opened twice.
    settlePendingFiles(answered: harness.hasSaidHello)
    if offersEditors != editors { offersEditors = editors }
    if offersEditors, !pendingEditorFiles.isEmpty { openPendingEditors() }
    syncOffersAudit(harness.offersAudit)
    // A new hello may drop `nav-tree` (an older harness, a restart): the copy goes with it.
    navTreeChanged()
    packagesOffered()
    // A hello that offers no packages ends the wait of a held window record (macs-3).
    settleHeldRecords()
    // And of an open that waited for a listing (085515).
    openPendingPath()
    applyHarnessRuns(harness)
    attachUnwatchedHarnessSessions(harness)
    applyHarnessMail(harness)
    syncAttention()
  }

  /// The microspace at a harness location, when this window lists it.
  func microspaceID(atHarnessLocation location: String, in harness: WindowHarness) -> MicroSpace.ID? {
    let id = MicroSpace(url: harness.directory(ofLocation: location)).id
    return store.microspace(id) == nil ? nil : id
  }

  /// Marks the rows of the conversations the harness runs with no pane of this window
  /// watching. A conversation not listed yet (a new one, just announced) has its
  /// microspace re-listed once, so its row appears.
  private func applyHarnessRuns(_ harness: WindowHarness) {
    var runs: [Session.ID: Session.HarnessRun] = [:]
    for info in harness.agents.values where !harness.isWatched(info.session) {
      guard let id = microspaceID(atHarnessLocation: info.location, in: harness) else { continue }
      // The row of the node that names this run (never a stamp: a copy shares it).
      var row = navRow(ofHarnessSession: info.session, in: id)
      if row == nil, relistedForHarness.insert(info.session).inserted {
        refreshConversations(in: [id])
        row = navRow(ofHarnessSession: info.session, in: id)
      }
      guard let row, row.state == .inactive else { continue }
      runs[row.id] = Session.HarnessRun(
        session: info.session, status: Self.status(info.summary),
        progress: info.summary?.progress, isStarred: info.summary?.isStarred,
        stop: info.summary?.stop, agentStatus: info.summary?.agentStatus,
        staysAwake: info.summary?.agentStaysAwake)
    }
    store.setHarnessRuns(runs)
  }

  /// Attaches a pane to each session the harness runs that no pane of this window
  /// watches, once each, without selecting it: an agent's conversation row (an inactive row
  /// with its run, or an ended row of that conversation). An agent with no row yet waits for
  /// its node, and joins that row then: a row comes only from the listing, so the app makes
  /// no placeholder row for it (macs-1, 142505, 142506). A session in a microspace this
  /// window doesn't list is left alone. A
  /// viewer gets a viewer's row (`attachViewer`), not a pane. A terminal (another client's
  /// shell) is never attached (macs-20): nothing starts one now, and MACS has no terminal
  /// pane to show it (item 163131).
  func attachUnwatchedHarnessSessions(_ harness: WindowHarness) {
    // After this message is fully handled: a session that ended takes its row with it first.
    defer { Task { @MainActor [weak self] in self?.reopenStaleViewers(in: harness) } }
    for info in harness.unwatched where !autoAttachedHarnessSessions.contains(info.session) {
      // A viewer (an agent's `/open-file`, another client's): a row of its own kind.
      if info.kind == HarnessKind.viewer || info.kind == HarnessKind.editor {
        if attachViewer(info, in: harness) { autoAttachedHarnessSessions.insert(info.session) }
        continue
      }
      if info.kind == HarnessKind.terminal {
        autoAttachedHarnessSessions.insert(info.session)
        continue
      }
      guard let id = microspaceID(atHarnessLocation: info.location, in: harness),
        let microspace = store.microspace(id)
      else { continue }
      let run = Session.HarnessRun(session: info.session, status: .starting)
      if info.kind == HarnessKind.agent {
        guard let row = navRow(ofHarnessSession: info.session, in: id) else {
          if loggedWaitingForNode.insert(info.session).inserted {
            rowLog.info(
              "agent session \(info.session) has no row yet in \(microspace.url?.lastPathComponent ?? "?"): waits for its node"
            )
          }
          continue
        }
        autoAttachedHarnessSessions.insert(info.session)
        if !row.state.isLive {
          if row.state != .inactive { store.markInactive(row.id) }
          store.attachHarnessRun(row.id, run)
          startConversation(row.id, quietly: true, selecting: false)
        }
        continue
      }
      autoAttachedHarnessSessions.insert(info.session)
      guard let row = store.addSession(to: id, kind: .microAgent, directory: nil, selecting: false)
      else { continue }
      store.attachHarnessRun(row.id, run)
      guard let ready = store.session(row.id) else { continue }
      attachPane(to: ready, in: microspace)
    }
  }

  /// An unwatched agent session's row status, from its summary: the shared reading of
  /// its state, activity, hold and stop, in the row's own words.
  nonisolated static func status(_ summary: HarnessSessionSummary?) -> Session.Status {
    let kind = SessionStatusKind(
      harnessState: summary?.state, activity: summary?.activity, held: summary?.paceHold,
      stop: summary?.stop)
    return switch kind {
    case .approval: .approval
    case .waiting: .waiting
    case .working: .working
    case .starting: .starting
    case .paused: .paused
    // The words come from the agent's `limit` (a file session's from its agent's); a
    // `limited` state with no `limit` object still says Limited.
    case .limited: .limited(summary?.agentLimitStatus ?? LimitStatus(kind: .other))
    // Held by the pacer (macs-1): the summary says `held`, idle or limited (scopekit
    // 20.2.0 reads a hold ahead of a limit), so the row says Waiting for a slot.
    case .idle, .held: summary?.paceHold.map { .held($0) } ?? .running
    // Stopped after a turn (as-macs-3): Carry On lets it go on.
    case .stopped: .stopped
    case .unknown, .failed, .exited, .elsewhere, .inactive: .running
    }
  }

  /// The harness's waiting mail as the window's marks: `held-elsewhere` marks the row as
  /// active elsewhere; `stopped` and `no-agent` as ended (the microspace's header when
  /// there's no row: mail for a new conversation). A key that is new or whose count rose
  /// notifies (a changed stage alone doesn't: an archive drops the row, 015351), unless
  /// `bannerWanted` says no; a microspace left with no marks has its notification
  /// withdrawn.
  private func applyHarnessMail(_ harness: WindowHarness) {
    var stages: [MailAlerts.Key: MailAlerts.Stage] = [:]
    var counts: [MailAlerts.Key: Int] = [:]
    // Each key's harness location, the target its banner is reported to.
    var locations: [MailAlerts.Key: String] = [:]
    var wanted: Set<MailAlerts.Key> = []
    for (waiting, entry) in harness.mailBoard.waiting {
      guard let id = microspaceID(atHarnessLocation: waiting.microspace, in: harness) else {
        continue
      }
      let row = waiting.conversation.flatMap { store.conversationRow($0, in: id) }?.id
      let target: MailAlerts.Target =
        waiting.conversation.map { .conversation($0) } ?? .newConversation
      let key = MailAlerts.Key(microspace: id, target: target)
      stages[key] =
        if entry.reason == .heldElsewhere, let row { .elsewhere(row) } else { .ended(row) }
      counts[key] = entry.count
      locations[key] = waiting.microspace
      let isRecipient =
        waiting.conversation.map { mailRecipientMark(conversation: $0, in: id) != nil } ?? false
      if Self.bannerWanted(
        reason: entry.reason, conversation: waiting.conversation, isRecipient: isRecipient)
      {
        wanted.insert(key)
      }
    }
    var posted: Set<MicroSpace.ID> = []
    for info in harness.agents.values where (info.summary?.mail ?? 0) > 0 {
      if let id = microspaceID(atHarnessLocation: info.location, in: harness) { posted.insert(id) }
    }
    let before = mail
    mail.stages = stages
    mail.waitingCounts = counts
    mail.harnessMailMicrospaces = posted
    for (key, stage) in stages
    where wanted.contains(key)
      && (!bannerKeys.contains(key)
        || Self.countRose(from: before.waitingCounts[key], to: counts[key]))
    {
      notifyHarnessMail(key, stage, location: locations[key])
    }
    bannerKeys = wanted
    let microspaces = Set(before.stages.keys.map(\.microspace))
    for id in microspaces where !mail.hasMarks(in: id) { notifier?.withdrawMail(id) }
  }

  /// Whether mail waiting for this reason is worth a banner (015351). Never for a stopped
  /// agent (its mail waits for a carry-on, not for the human), nor for an agent the harness
  /// couldn't start unless it is the microspace's mail recipient. Mail for a conversation
  /// that doesn't exist yet (no agent to be finished) and mail held elsewhere still notify.
  nonisolated static func bannerWanted(
    reason: HarnessMailReason, conversation: String?, isRecipient: Bool
  ) -> Bool {
    switch reason {
    case .stopped: false
    case .noAgent: conversation == nil || isRecipient
    case .heldElsewhere, .other: true
    }
  }

  /// A key's first report, or a higher count; the same count is no news.
  nonisolated static func countRose(from before: Int?, to now: Int?) -> Bool {
    guard let now else { return false }
    guard let before else { return true }
    return now > before
  }

  /// Posts the microspace's mail banner, and reports it to the audit trail by the harness's
  /// `location` for it (mail waiting has no session).
  private func notifyHarnessMail(
    _ key: MailAlerts.Key, _ stage: MailAlerts.Stage, location: String?
  ) {
    guard let microspace = store.microspace(key.microspace), let notifier else { return }
    let conversation: String? =
      if case .elsewhere(let row) = stage { store.session(row)?.title } else { nil }
    let wording = MailAlerts.notification(
      microspace: microspace.title, conversation: conversation, count: mail.count(key))
    notifier.notifyMail(key.microspace, title: wording.title, body: wording.body)
    reportAuditBanner(
      location.map { .location($0) }, what: .mail, title: wording.title, body: wording.body)
  }
}
