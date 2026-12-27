import Foundation
import MacroHarness
import MacsModel
import MacsSharedCore
import MicroProtocol

/// The navigation rows' states (fx-agents-arch's `docs/2026-12-01-navigation-states-design.md`):
/// each row that isn't an agent, a worker, a file or a folder gets the agents' three levels,
/// from scopekit's tables (`NavState`), and its icon's colour and fill from them.
///
/// - **The suite's rows:** Pacer, Auditor, Providers, Resumer and Mailer from
///   scopekit's tables; Locator from its own (`LocationRow.navState`); MCP Servers from
///   its servers' summary (`mcpServersNavState`); a declared process from its state
///   (`processNavState`).
/// - **The roll-ups:** a microspace takes the highest state of its agents, their workers and
///   its terminals; the macrospace the highest of its microspaces, Mailer and Resumer
///   (`NavRollUp`). The suite's other rows sit outside it, so they don't count. A Services
///   group takes the highest of its services (`servicesNavState`); neither group counts in
///   the macrospace's.
/// - **The words:** each state's words are its State column's (macs-4).
extension AppModel {
  /// The row's navigation state; nil for a row with none (an agent, a worker, a file, a
  /// folder, Notes, a plain folder, the "(no macrospace)" root).
  func navState(of kind: SidebarItem.Kind, now: Date = Date()) -> NavState? {
    switch kind {
    case .pacer: NavState.pacer(usage.pacing)
    case .audit: auditNavState
    case .providers: providersRow(now: now).navState
    case .mcpServers: mcpServersNavState
    case .resuming: resumingNavState
    case .defaultProvider: defaultProviderNavState
    case .location: LocationRow.navState(LocationSource.shared.state, asking: LocationSource.shared.asking != nil)
    case .macromail: macromailNavState(now: now)
    case .microspace(let id, _): isPlainFolder(id) ? nil : microspaceNavState(id, now: now)
    case .root: anonymous == nil ? macrospaceNavState(now: now) : nil
    case .services(let scope): servicesNavState(scope, now: now)
    case .reminder(let place): reminderNavState(place, now: now)
    case .process(let place): declaredProcess(place).map { Self.processNavState($0.state) }
    default: nil
    }
  }

  /// The Auditor's: scopekit's table, from the alarms held; the app's own chain check, or
  /// a deleted anchor, is Altered too (arch, 1 Dec). Altered is the table's only state
  /// waiting on you, so that, not its name, says the alarms have already made it Altered.
  var auditNavState: NavState {
    let state = NavState.auditTrail(kept: offersAudit, alarms: auditAlarms, unseen: auditBadge ?? 0)
    guard offersAudit, auditNeedsAttention, !state.waitingOnYou else { return state }
    return NavState(
      "Altered", .waitingOnYou, words: auditAlteredSeqs.first.map { "Altered at \($0)" } ?? "Altered")
  }

  /// The Resumer's: nothing to resume before the harness has sent a snapshot; then
  /// scopekit's, from the queue alone (item 051116): the snapshot's `resumed` list is
  /// dropped, so a done queue is "Nothing to resume" with any scopekit pin.
  var resumingNavState: NavState {
    guard let queue = resumeQueue, queue.hasSnapshot else { return NavState("Nothing to resume", .off) }
    var snapshot = queue.snapshot
    snapshot.resumed = []
    return NavState.resuming(snapshot)
  }

  /// The Mailer's: the tray alone shows it (no dot), Delivering with its halo for a moment
  /// after each delivery.
  func macromailNavState(now: Date = Date()) -> NavState {
    let monitor = macromail.monitor
    return NavState.macromail(
      phase: monitor.phase, heldCount: monitor.heldCount, lastDelivery: monitor.lastDelivery, now: now)
  }

  /// A microspace's roll-up: Starting until the harness has listed its agents, and Unknown
  /// if it still hasn't 30 s after connecting began, or the link failed (`HarnessLink`, item
  /// 103339); else the highest of its agents and their shells. The rule is scopekit's
  /// (`NavRollUp.microspace`, 074105).
  func microspaceNavState(_ id: MicroSpace.ID, now: Date = Date()) -> NavState {
    var levels: [(StateLevel2, Bool)] = []
    for session in store.sessions(in: id) {
      let status = session.agentState
      levels.append((status.level2(sessionRuns: session.agentSessionRuns), status.waitingOnYou))
      let statuses = shells(of: session.id)?.list.map(\.workerStatus) ?? []
      levels += statuses.map { ($0.level2, $0.waitingOnYou) }
    }
    return NavRollUp.microspace(levels: levels, unlisted: harnessUnlistedState(now: now))
  }

  /// The macrospace's roll-up: its microspaces, Mailer and Resumer, which sit inside it
  /// (the human, 1 Dec 12:51); Pacer, Auditor, Providers and Locator don't count. While the
  /// harness is Starting it says Starting, not the roll-up's Resting or Off, unless something
  /// under it is higher or needs the human (item 103339). The rule is scopekit's
  /// (`NavRollUp.macrospace`, 074105).
  func macrospaceNavState(now: Date = Date()) -> NavState {
    let microspaces = store.microspaces.filter { !isPlainFolder($0.id) }
      .map { microspaceNavState($0.id, now: now) }
    return NavRollUp.macrospace(
      parts: microspaces + [macromailNavState(now: now), resumingNavState],
      unlisted: harnessUnlistedState(now: now))
  }

  /// The state of a row that waits on the harness's list of agents, while it hasn't come;
  /// nil once it has, or with no harness. The rule is scopekit's (`NavRollUp.unlisted`); the
  /// wait's timer running out (`HarnessLink.waitOver`) counts as the wait being over.
  func harnessUnlistedState(now: Date = Date()) -> NavState? {
    guard let harness = windowHarness else { return nil }
    return NavRollUp.unlisted(
      listed: harness.registry.listedSinceOpen, connectingSince: harnessLink.connectingSince,
      failed: harnessLink.failed || harnessLink.waitOver, now: now)
  }
}

extension LocationRow {
  /// The Locator row's state (the design's own table for it, FXMacroscope only): the first
  /// match wins.
  static func navState(_ state: PlaceSourceState, asking: Bool) -> NavState {
    if asking { return NavState("Has a question", .waitingOnYou) }
    if state.source == nil { return NavState("No source", .off) }
    switch state.gone {
    case .off?: return NavState("Not sharing", .off)
    case .stale?: return NavState("Out of date", .resting)
    default: break
    }
    return NavState.locator(hasLocation: state.place != nil)
  }
}
