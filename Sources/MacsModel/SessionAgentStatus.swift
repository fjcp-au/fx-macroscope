import Foundation
import MacroHarness
import MacsSharedCore

/// What the harness's `conversations` listing says of an agent's state (macs-2): its `status`
/// and how many messages wait for it (`mail`). Both nil from an older harness.
package struct ListedAgentState: Hashable, Sendable {
  package var status: AgentStatus?
  package var mail: Int?
  /// The listing's `roleName` (133221): what an inactive agent's Role column shows.
  package var role: String?

  package init(status: AgentStatus? = nil, mail: Int? = nil, role: String? = nil) {
    self.role = role
    self.status = status
    self.mail = mail
  }

  package init(listing item: HarnessConversation) {
    self.init(status: item.status, mail: item.mail, role: item.roleName)
  }
}

/// A row's Level 3 state, by the agent and worker states design (fx-agents-arch
/// `docs/2026-12-01-agent-states-design.md`; macs-1): an agent's `AgentStatus`, a shell's
/// `WorkerStatus`. The icon and the State column read these, so both say the same.
extension Session {
  /// The agent's state: maha's `status` while a session runs it, here or in a run the harness
  /// holds unwatched; the listing's for a session that exited or failed here (M2-1); else
  /// the fallback worked out from `status`, the exit code included.
  package var agentState: AgentStatus {
    switch state {
    case .starting, .running:
      if let agentStatus { return agentStatus }
      // No status from maha and no stated activity yet: still starting, even after the
      // first output (104435). The pane states its activity from MICA's first `title`, sent
      // at its first prompt by every MICA (`entry.rs:906`), so this ends with no maha status
      // too (`recordActivity(_:stated:)`).
      if state == .running, kind == .microAgent, activity == nil { return .starting }
    case .inactive:
      if let harnessRun {
        if let status = harnessRun.agentStatus { return status }
      } else {
        return offState
      }
    case .exited, .startFailed:
      if let status = listedState.status { return status }
    }
    return Self.agentState(status, stopping: isStopping, inToolCall: toolCall.shown)
  }

  /// An Off row's state (no session here or in the harness; macs-2): the listing's `status`,
  /// else the fallback from what the app knows, its listed stop and mail included.
  package var offState: AgentStatus {
    if let status = listedState.status { return status }
    return AgentStatus(
      noSession: activeElsewhere ? .elsewhere : .inactive, stop: listedStop,
      mail: listedState.mail)
  }

  /// A session runs the agent, here or in the harness: Held is Resting then, and Off with
  /// none (drawn as an outline).
  package var agentSessionRuns: Bool { state.isLive || harnessRun != nil }

  /// The agent is idle (the state table's Resting group, nothing waiting on the human): what
  /// Active hides unless Show Idle Agents is on (003050).
  package var isIdle: Bool { agentState.isIdle(sessionRuns: agentSessionRuns) }

  /// The agent's row icon: its state's look.
  package var agentLook: RowIconLook {
    agentState.look(sessionRuns: agentSessionRuns, inToolCall: toolCall.shown)
  }

  /// The fallback, for a maha that sends no `status`: the design's rule over what the row
  /// already knows. A stop pending on a working agent is Holding after turn; an open tool call is
  /// Tool running (`waitingOnWorker`); a hold other than the pacer's is Idle.
  package static func agentState(
    _ status: Status, stopping: Bool = false, inToolCall: Bool = false
  ) -> AgentStatus {
    switch status {
    case .inactive: .inactive
    case .elsewhere: .activeElsewhere
    case .starting: .starting
    case .working: stopping ? .stopsAfterTurn : inToolCall ? .waitingOnWorker : .waitingOnAI
    case .waiting: .hasQuestion
    case .approval: .needsApproval
    case .paused: .asleep
    case .limited(let limit): limit.kind == .window ? .pausedTillReset : .pausedForCredit
    case .held(let hold): hold == .pace ? .pausedByPacer : .idle
    case .stopped: .stopped
    case .running: .idle
    case .exited(let code): AgentStatus(noSession: SessionStatusKind(exitCode: code.map(Int.init)))
    case .failed: .failed
    }
  }
}

/// A folder shell's Level 3 state: a worker's (`WorkerStatus`), or Asleep (the agent states
/// design's workers table; macs-1's review, F5).
package enum ShellState: Hashable, Sendable {
  case worker(WorkerStatus)
  case asleep

  /// The State column's words; `spinning` turns Running into Output.
  package func displayName(spinning: Bool = false) -> String {
    switch self {
    case .worker(let status): status.displayName(spinning: spinning)
    case .asleep: AgentStatus.asleep.name
    }
  }

  /// The cog: a worker's look, or the agents' Asleep look on a cog (a moon on a blue cog).
  package var look: RowIconLook {
    switch self {
    case .worker(let status): status.look
    case .asleep:
      RowIconLook(shape: .cog, tone: .idle, fill: .solid, badge: .disc("moon.fill", .idle))
    }
  }

  /// The worker's status; nil when Asleep.
  package var worker: WorkerStatus? {
    if case .worker(let status) = self { status } else { nil }
  }
}
