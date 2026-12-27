import FXLog
import Foundation
import MacroHarness
import MacsModel

private let log = FXLog.Logger(category: "audit")

/// The Audit trail (fx-agents-arch `docs/audit-trail-design.md`, UX wave 3; the audit log's
/// view since `docs/plans/2026-11-22-audit-log-design.md`, step F): the harness's audit log,
/// the one top-level row that replaced Reports. The row shows only while the window's harness
/// lists the `audit` kind (`offersAudit`): a log that is off, or a harness older than maha's
/// step D, leaves it out.
///
/// - **The light watch:** an `audit` session of the window's harness runs whenever it serves
///   the log, not only while the trail is open, so the badge (`AuditSession.unseen`) stays
///   true. It follows the notable set, so the alerts reach it (a watch with no follow hears
///   only the chain: a bare
///   `audit-appended` when a notable entry lands). Opening the trail shows a preset or a
///   filter (the follow and the newest page; Actions at first); closing it starts the watch
///   again, so the follow and the entries held go
/// - **Alerts** (macs-8, fx-agents-arch `docs/2026-11-27-audit-vs-logs-design.md`): each
///   entry heard as it lands that `isAlert` (an audit break, a refused remote token, a denial
///   at the audit fence), newer than the head when the watch first connected, gets one banner,
///   reported as `audit-notified` `alert`. While the trail is open, only the alerts its filter
///   shows are heard (one follow per watcher)
/// - **Seen:** while the trail is in front and shows all the badge counts (no filter, or the
///   notable set alone: `auditCoversUnseen`), the newest entry shown is marked seen
///   (`audit-seen`), so the badge clears on every client; under a narrower filter nothing is
///   marked, since the mark is shared and would clear entries never on screen. The rows above
///   the mark the trail opened with stay bold for that visit (`auditVisitMark`). No per-row
///   read
/// - **Reports:** every banner the app posts (an ask's, a held message's, mail waiting, the
///   "couldn't answer" note) is reported as `audit-notified`, fire and forget: a refusal is
///   logged and dropped, never shown or retried; nothing is sent while not connected
/// - **The anchor:** the app's one (`AuditAnchorKeeper`, kept in
///   `~/.local/state/fx-macroscope/audit-anchor.json`), shared by every window: each window's
///   session starts from it, and every change is merged into it and saved, so an alarm
///   outlives a relaunch. It is on the same disk as the log, so the phone's is the one that
///   counts; this one runs the same checks. A file that can't be read is left as it is, and
///   one deleted after a save is said until a human accepts
/// - **Refusals:** the harness's `audit-error` is `audit.refusal`, shown as it is; nothing
///   is retried
extension AppModel {
  /// The anchor's file: `$XDG_STATE_HOME/fx-macroscope/audit-anchor.json`, else under
  /// `~/.local/state/`. Not confirmed by the human (the default the design leaves open).
  static func defaultAuditAnchorURL(
    environment: [String: String] = ProcessInfo.processInfo.environment
  ) -> URL {
    let base =
      environment["XDG_STATE_HOME"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
      ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: ".local/state")
    return base.appending(path: "fx-macroscope/audit-anchor.json")
  }

  /// The harness's kinds changed: the row and the light watch follow `offersAudit`, and a
  /// trail open on a harness that no longer serves the log goes back to what was under it.
  /// A watch that ended while the harness still serves the log starts again at the next
  /// registry change (after `auditRetryAfter`, when it failed).
  func syncOffersAudit(_ offers: Bool) {
    guard offersAudit != offers else {
      if offers, auditHandle == nil, auditRetryAfter.map({ auditNow() >= $0 }) ?? true {
        openAudit()
      }
      return
    }
    offersAudit = offers
    if offers {
      openAudit()
      // The trail was the saved selection, waiting for the log (macs-7).
      for window in macroWindows where window.pendingPlace == .audit {
        within(window) {
          window.pendingPlace = nil
          if currentPlace == nil { selectAudit() }
        }
      }
    } else {
      closeAudit()
      for window in macroWindows where window.isAuditSelected {
        within(window) { select(store.selectedSessionID) }
      }
    }
  }

  /// The trail opened or closed. Opening remembers the mark it opened with (the visit's
  /// bold) and shows the trail; closing drops the follow and the entries by starting a bare
  /// watch again.
  func auditSelectionChanged() {
    if macroWindow.isAuditSelected {
      auditVisitMark = audit.chain == nil ? nil : audit.seen
      // A watch that ended (the harness ended it, or it failed) starts again here; it shows
      // the trail once it begins.
      if auditHandle == nil { openAudit() }
      showAuditTrail()
      markAuditViewed()
    } else {
      macroWindow.selectedAuditSeq = nil
      // Another window still shows the trail (macs-19): its follow stays.
      guard !macroWindows.contains(where: \.isAuditSelected) else { return }
      auditVisitMark = nil
      if auditHandle != nil {
        closeAudit()
        openAudit()
      }
    }
  }

  /// Starts the audit session (the light watch), unless one runs or the harness doesn't
  /// serve the log.
  func openAudit() {
    guard auditHandle == nil, offersAudit, let harness = windowHarness else { return }
    auditAnchorKeeper?.refresh()
    makeAuditSession()
    let token = UUID()
    let handle = harness.audit(
      HarnessAudit.Callbacks(
        began: { [weak self] in
          guard let self, auditToken == token else { return }
          auditBegan()
        },
        event: { [weak self] payload in
          guard let self, auditToken == token else { return }
          auditReceived(payload)
        },
        ended: { [weak self] why in
          guard let self, auditToken == token else { return }
          auditEnded(why)
        }))
    auditHandle = handle
    auditToken = token
    do {
      try handle.open()
    } catch {
      auditHandle = nil
      auditToken = nil
      auditRetryAfter = auditNow().addingTimeInterval(Self.auditRetryDelay)
      auditProblem = "The audit log couldn't be opened: \(error.localizedDescription)"
    }
  }

  /// Closes the audit session (detaches); what it showed stays until the next opens.
  func closeAudit() {
    guard let handle = auditHandle else { return }
    auditHandle = nil
    auditToken = nil
    auditConnected = false
    audit.disconnect()
    handle.close()
  }

  /// The trail's entries are the model's, shown alike in every window (macs-19): a new
  /// filter clears the selected entry in each, not only in the window that set it.
  private func clearAuditSelections() {
    for window in macroWindows { window.selectedAuditSeq = nil }
  }

  /// Shows the trail through a preset (`AuditSession.show(_:)`, which picks the notable
  /// filter for Releases and installs when the harness has it): the follow and the newest
  /// page are asked for again.
  func showAuditPreset(_ preset: AuditPreset) {
    clearAuditSelections()
    auditPreset = preset
    audit.show(preset)
  }

  /// Shows the trail through a filter set by hand in the bar.
  func showAudit(_ filter: AuditFilter) {
    clearAuditSelections()
    auditPreset = nil
    auditFilter = filter
    audit.show(filter)
  }

  /// The preset the bar shows as chosen: the one whose filter is the one shown, if any.
  var shownAuditPreset: AuditPreset? { AuditPreset.matching(audit.filter) }

  /// Asks for the next older page.
  func loadMoreAudit() { audit.loadMore() }

  /// The trail's rows, folded as on the phone (scopekit's `AuditTrailRows`), from the entries
  /// as the filter means them seen (`visibleEntries`: an older harness's routine entries left
  /// out under Actions before the folding).
  var auditRows: [AuditTrailRow] { AuditTrailRows.rows(audit.visibleEntries) }

  /// Whether a row stays bold for this visit: it is above the mark the trail opened with.
  func isAuditRowNew(_ row: AuditTrailRow) -> Bool {
    guard let mark = auditVisitMark else { return false }
    return row.entry.seq > mark
  }

  /// Shows the preset or filter last chosen, while the trail is open and connected.
  private func showAuditTrail() {
    guard macroWindow.isAuditSelected, auditConnected else { return }
    if let auditPreset {
      audit.show(auditPreset)
    } else {
      audit.show(auditFilter)
    }
  }

  /// Marks the newest entry shown seen, while the trail is in front, its page has come and
  /// it shows all the badge counts (`markNewestSeen`): once per seq, until the harness's
  /// `audit-seen` moves the mark. `syncFocus` calls it too, so a trail left open while the
  /// app was behind is marked when it comes forward; and each page calls it, so going back
  /// to All (or the notable set) from a narrower filter marks once its page has come. While
  /// The human is away from the Mac (`isAway`, 140228) nothing is marked: his coming back syncs
  /// the focus, which marks then.
  func markAuditViewed() {
    guard macroWindow.isAuditSelected, auditConnected, frontView() == .window, !isAway(),
      !audit.isLoading,
      Self.auditCoversUnseen(audit.filter),
      let newest = audit.entries.first?.seq, newest > auditMarkSent
    else { return }
    if audit.markNewestSeen() { auditMarkSent = newest }
  }

  /// Whether `filter` shows every entry the badge counts: no filter, the notable set alone,
  /// or Actions (only routine entries hidden, and nothing routine is notable) (fx-agents-arch
  /// `docs/audit-trail-design.md`, "Marking"; as isos's `AuditVisit.coversUnseen`). Under any
  /// other, the shared mark is left alone.
  static func auditCoversUnseen(_ filter: AuditFilter) -> Bool {
    filter == AuditFilter() || filter == AuditFilter(notable: true)
      || filter == AuditFilter(hideRoutine: true)
  }

  /// The session is ours: connect the log to it, and show the trail if it is open.
  private func auditBegan() {
    guard auditHandle != nil else { return }
    auditProblem = nil
    auditRetryAfter = nil
    auditConnected = true
    connectAudit()
  }

  /// Connects the session to the running handle, and shows the trail if it is open; the
  /// light watch asks for nothing.
  private func connectAudit() {
    guard let handle = auditHandle else { return }
    audit.reset()
    auditMarkSent = 0
    auditAlertFollowSent = false
    auditLoggedRefusal = nil
    audit.connect { [weak self, weak handle] payload in
      handle?.send(payload) { message in
        self?.auditProblem = "The harness refused an audit request: \(message)"
      }
    }
    showAuditTrail()
  }

  /// A frame of the audit session: into the log, then the visit's mark (the first chain
  /// of a trail opened before the session began), the seen mark, and a refused report,
  /// which is logged and dropped.
  private func auditReceived(_ payload: String) {
    audit.receive(payload: payload)
    if let refusal = audit.reportRefusal, refusal != auditLoggedRefusal {
      auditLoggedRefusal = refusal
      log.warning("audit report refused (\(String(describing: refusal.kind))): \(refusal.detail)")
    }
    watchForAlerts(payload)
    guard macroWindow.isAuditSelected else { return }
    if auditVisitMark == nil, audit.chain != nil { auditVisitMark = audit.seen }
    markAuditViewed()
  }

  /// The session ended (`why`: the harness's words when it failed). The next registry change
  /// starts the watch again; one that failed waits `auditRetryDelay` first.
  private func auditEnded(_ why: String?) {
    audit.disconnect()
    auditHandle = nil
    auditToken = nil
    auditConnected = false
    if let why {
      auditProblem = "The audit log session ended: \(why)"
      auditRetryAfter = auditNow().addingTimeInterval(Self.auditRetryDelay)
    }
  }

  /// How long a failed watch waits before a registry change starts it again.
  static let auditRetryDelay: TimeInterval = 30

  // MARK: Alerts

  /// The alerts in a frame (macs-8): the first chain sets the mark (the log's alerts so far
  /// get no banner) and, with the trail closed, asks to follow the notable set, which every
  /// alert is in; then each alert entry above the mark that lands gets its banner, unless
  /// another window watching the same log has bannered it (`AlertBanners`).
  private func watchForAlerts(_ payload: String) {
    guard let chain = audit.chain else { return }
    if auditAlertMark == nil { auditAlertMark = chain.head?.seq ?? 0 }
    let log = AlertBanners.localLog
    if let head = chain.head?.seq { alertBanners.noteHead(log: log, seq: head) }
    if !auditAlertFollowSent, !macroWindow.isAuditSelected, let handle = auditHandle {
      auditAlertFollowSent = true
      handle.send(HarnessAuditInput.follow(filter: AuditFilter(notable: true)).payload) {
        [weak self] message in
        self?.auditProblem = "The harness refused an audit request: \(message)"
      }
    }
    guard payload.contains("audit-appended"),
      case .appended(let entries, _)? = HarnessAuditEvent(payload: payload)
    else { return }
    for entry in entries.sorted(by: { $0.seq < $1.seq }) where entry.isAlert {
      guard entry.seq > (auditAlertMark ?? 0) else { continue }
      auditAlertMark = entry.seq
      guard alertBanners.claim(log: log, seq: entry.seq) else { continue }
      postAlert(entry)
    }
  }

  /// One alert's banner, and its report (`audit-notified` `alert`, tied to the entry; sent
  /// only while connected, `AuditSession.report`).
  func postAlert(_ entry: AuditEntry) {
    let wording = Self.alertWording(entry)
    notifier?.notifyAlert(seq: entry.seq, title: wording.title, body: wording.body)
    reportAuditBanner(.alert(seq: entry.seq), what: .alert, title: wording.title, body: wording.body)
  }

  /// An alert's banner: what happened as the title, the row's words (and the agent, where the
  /// entry names one) as the body.
  static func alertWording(_ entry: AuditEntry) -> (title: String, body: String) {
    let title =
      switch entry.kind {
      case AuditKind.audit: "Audit log altered"
      case AuditKind.access: "Remote access refused"
      case AuditKind.sandbox: "Denied at the audit fence"
      default: "Security alert"
      }
    let words =
      entry.eventHeadline
      ?? (entry.kind == AuditKind.audit
        ? "The audit log's chain broke at entry \(entry.seq)" : "\(entry.kind) \(entry.event ?? "")")
    let body = entry.agent.map { "\(words) · \($0)" } ?? words
    return (title, body)
  }

  /// An alert's banner was clicked: the trail, at its row.
  func showAuditAlert(_ seq: Int) {
    selectAudit()
    macroWindow.selectedAuditSeq = seq
  }

  // MARK: Banners reported

  /// Reports a banner this window posted (`audit-notified`), with its real words: fire and
  /// forget. Nothing is sent without a target, or while the watch isn't connected.
  func reportAuditBanner(
    _ target: AuditNotified.Target?, what: AuditNotified.What, ask: String? = nil,
    title: String, body: String
  ) {
    guard let target else { return }
    let notified = AuditNotified(
      target: target, what: what, ask: ask, title: title, body: body,
      shownAt: Self.auditShownAt(Date()))
    if !audit.report(notified) {
      log.debug("audit report not sent (\(what.rawValue)): the watch isn't connected")
    }
  }

  /// The harness session of `id`'s pane, the target an ask's banner reports to.
  func auditTarget(ofSession id: Session.ID) -> AuditNotified.Target? {
    pane(for: id)?.harness?.session.map { .session($0) }
  }

  /// A "couldn't answer" note was posted for `id`'s ask `ask`.
  func reportNotAnswered(_ id: Session.ID, ask: String, title: String, body: String) {
    reportAuditBanner(auditTarget(ofSession: id), what: .notAnswered, ask: ask, title: title, body: body)
  }

  /// `shown_at`: the moment, with this Mac's offset (`2026-11-24 07:14:42+11:00`).
  static func auditShownAt(_ date: Date, timeZone: TimeZone = .current) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.timeZone = timeZone
    formatter.dateFormat = "yyyy-MM-dd HH:mm:ssxxx"
    return formatter.string(from: date)
  }

  // MARK: The anchor

  /// Shares the app's anchor (the `WindowManager` calls it as it makes the window): the
  /// session starts from it now, so a held alarm marks the row before the watch begins.
  func attachAuditAnchor(_ keeper: AuditAnchorKeeper) {
    auditAnchorKeeper = keeper
    keeper.listen(self) { [weak self] in self?.auditAnchorReplaced() }
    makeAuditSession()
  }

  /// Makes the session again from the app's anchor; each change goes back to it (merged, or,
  /// for the human's accept, as it is). Without a keeper the session is left as it is.
  private func makeAuditSession() {
    guard let keeper = auditAnchorKeeper else { return }
    audit = AuditSession(
      anchor: keeper.anchor,
      anchorChanged: { [weak self, weak keeper] anchor in
        guard let self, let keeper else { return }
        if self.auditAccepting {
          keeper.replace(with: anchor, from: self)
        } else {
          keeper.merge(anchor)
        }
      })
  }

  /// Another window accepted the log: start again from the anchor it left, reconnecting a
  /// watch that is running.
  private func auditAnchorReplaced() {
    audit.disconnect()
    makeAuditSession()
    if auditConnected { connectAudit() }
  }

  /// The human accepts the log as it is now: the anchor starts again from the latest chain,
  /// and replaces the app's (every window's).
  func acceptAuditLog() {
    auditAccepting = true
    defer { auditAccepting = false }
    audit.acknowledgeAlarms()
  }

  /// The human accepts that the anchor's file was deleted: saving resumes.
  func startAuditAnchorAgain() { auditAnchorKeeper?.startAgain() }

  /// Why the anchor's file couldn't be read or saved; nil while all is well.
  var auditAnchorProblem: String? { auditAnchorKeeper?.problem }

  /// The anchor's file was saved once and is gone now.
  var isAuditAnchorMissing: Bool { auditAnchorKeeper?.isMissing ?? false }

  static let auditUnverifiedNotice =
    "Couldn't check this log against the anchor: the harness refused the check."

  /// The trail's notices, as they are: the log left unchecked (it stays, whatever the
  /// alarms, until a check is answered), the latest refusal, and trouble with the session or
  /// the anchor's file. A refused report is not among them (it is only logged).
  var auditNotices: [String] {
    var lines: [String] = []
    if audit.isUnverified { lines.append(Self.auditUnverifiedNotice) }
    lines += [audit.refusal?.detail, auditProblem, auditAnchorProblem].compactMap { $0 }
    return lines
  }

  /// The row `seq` stands on, among those shown.
  func auditRow(_ seq: Int?) -> AuditTrailRow? {
    guard let seq else { return nil }
    return auditRows.first { $0.id == seq }
  }

  /// The conversation row an entry's `conversation` names, in its `microspace`, when this
  /// window lists it.
  func auditConversationRow(_ entry: AuditEntry) -> Session? {
    guard let stamp = entry.conversation, let path = entry.microspace else { return nil }
    let id = MicroSpace(url: URL(fileURLWithPath: path, isDirectory: true)).id
    guard store.microspace(id) != nil else { return nil }
    return store.conversationRow(stamp, in: id)
  }

  /// Opens the entry's conversation (its transcript), when this window lists it; with a
  /// call id, its transcript then shows that call (a pending reveal, taken by the
  /// transcript as it is built or seen: `TranscriptPlaces`).
  @discardableResult
  func openAuditTranscript(_ entry: AuditEntry, places: TranscriptPlaces = .shared) -> Bool {
    guard let row = auditConversationRow(entry) else { return false }
    if let callID = entry.callID, let key = layoutKey(of: row.id) {
      places.reveal(callID, in: TranscriptPlaces.key(key))
    }
    select(row.id)
    reveal(row)
    return true
  }

  /// The Auditor's "Show in Tool Calls" (design 133730): the entry's conversation opens,
  /// and its agent's Tool Calls tab shows the call. A call the transcript holds opens at
  /// once; else the transcript's reveal looks for it, loading earlier entries, and opens the
  /// tab when it finds it. Not found: the reveal's note, and no tab.
  @discardableResult
  func openAuditToolCalls(_ entry: AuditEntry, places: TranscriptPlaces = .shared) -> Bool {
    guard let callID = entry.callID, let row = auditConversationRow(entry) else { return false }
    showInToolCalls(callID, of: row, places: places)
    return true
  }

  /// Opens the agent's Tool Calls tab at the call `callID`, in the row's conversation: the
  /// one way the Auditor's "Show in Tool Calls" and the State column's click (item 114833)
  /// both do it.
  func showInToolCalls(_ callID: String, of row: Session, places: TranscriptPlaces) {
    if let found = agentPane(of: row.id)?.transcript.entryID(forCall: callID) {
      reveal(row)
      showToolCalls(of: row.id, entry: found)
      return
    }
    if let key = layoutKey(of: row.id) {
      places.reveal(callID, in: TranscriptPlaces.key(key), toolCalls: true)
    }
    select(row.id)
    reveal(row)
  }

  /// The seqs the banner names: the anchor's alarms, and the chain's own breaks that say
  /// it was altered (a torn last line is not an alteration).
  var auditAlteredSeqs: [Int] {
    let alarms = auditAlarms.map(\.seq)
    let breaks = audit.chain?.breaks.filter(\.isAlteration).map(\.seq) ?? []
    return Array(Set(alarms + breaks)).sorted()
  }

  /// Whether the red "Audit log altered" banner shows: an alarm is held, or the chain the
  /// harness sent is not ok.
  var isAuditAltered: Bool { !auditAlarms.isEmpty || audit.chain?.ok == false }

  /// The alarms held: this window's session's, and the app's anchor's (another window may
  /// have raised one since this session began), each once.
  var auditAlarms: [AuditAlarm] {
    var alarms = audit.alarms
    for alarm in auditAnchorKeeper?.anchor.alarms ?? [] where !alarms.contains(alarm) {
      alarms.append(alarm)
    }
    return alarms
  }

  /// Whether the sidebar row is marked red: the log looks altered, or the anchor was deleted.
  var auditNeedsAttention: Bool { isAuditAltered || isAuditAnchorMissing }

  /// The row's badge: the notable entries above the seen mark; nil at 0, and while the watch
  /// isn't connected (the count held may be stale, and nothing would raise it).
  var auditBadge: Int? {
    guard auditConnected else { return nil }
    let unseen = audit.unseen
    return unseen > 0 ? unseen : nil
  }
}
