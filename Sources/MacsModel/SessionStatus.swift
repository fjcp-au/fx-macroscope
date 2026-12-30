import Foundation
import MacsSharedCore

extension Session {
  /// What a session is doing: one table over its process state and MICA's stated
  /// activity. The navbar row (`SessionRowPresentation`) maps it to
  /// its own words.
  package enum Status: Hashable, Sendable {
    /// A conversation with no session here, and none anywhere that MACS can tell.
    case inactive
    /// A conversation with no session here, held by another app's session.
    case elsewhere
    case starting
    /// MICA mid-turn.
    case working
    /// An open question for the user.
    case waiting
    /// A tool call waiting for approval.
    case approval
    /// The user paused MICA. Not an open ask (`TitleActivity.isAnOpenAsk`): the user
    /// typed it, so they know.
    case paused
    /// At its prompt, stopped by a usage limit (a window, credit or a cap;
    /// fx-microprotocol 6.6.0): the cut turn comes back when it lifts, or on Try now. An
    /// open question or approval decides first (the cold-resume gate is an approval).
    case limited(LimitStatus)
    /// Live and idle, held by the pacer until a slot is free (its summary's `held`; macs-1):
    /// `Waiting for a slot`, in the neutral tone, since it needs nothing from the user. It
    /// reads ahead of a usage limit, so a held, limited row carries no attention mark (the
    /// held-limited-row design).
    case held(PaceHold)
    /// At its prompt, stopped after a turn (its summary's `stop` is `stopped`; the agent-states
    /// design, as-macs-3): nothing wakes it until Carry On. It outranks a limit and a hold,
    /// and an asleep agent stopped reads Held too.
    case stopped
    /// Live and idle: MICA at its prompt. Its row says Idle.
    case running
    /// The process ended: `code` is its exit status, nil when it ended without one.
    case exited(code: Int32?)
    /// The process never started.
    case failed
  }

  package var status: Status {
    switch (state, activity) {
    // A listed stop mark, pending or done, reads Held ahead of Inactive (110258).
    case (.inactive, _):
      harnessRun?.status ?? (activeElsewhere ? .elsewhere : listedStop != nil ? .stopped : .inactive)
    case (.starting, _): .starting
    case (.running, .working?): .working
    case (.running, .waiting?): .waiting
    case (.running, .approval?): .approval
    case (.running, .paused?): stop?.state == .stopped ? .stopped : .paused
    case (.running, .idle?), (.running, nil):
      if stop?.state == .stopped {
        .stopped
      } else if let paceHold {
        .held(paceHold)
      } else if let limit {
        .limited(limit)
      } else {
        .running
      }
    case (.exited(let code), _): .exited(code: code)
    case (.startFailed, _): .failed
    }
  }

  /// Held by a usage limit, here or in a run the harness holds unwatched: the collapsed
  /// rows above it carry the attention mark, as for an open ask (macs-7).
  package var isLimited: Bool {
    if case .limited = status { true } else { false }
  }

  /// The agent stops once its current tool call ends (its summary's `stop` is `pending`): a working row
  /// says `Working · held after this turn`. Here, or in a run the harness holds unwatched.
  package var isStopping: Bool {
    SessionStatusKind.isStopping(stop: stop ?? harnessRun?.stop)
  }

  /// The agent was stopped after a turn: its menu offers Carry On in place of the stops.
  package var isStopped: Bool { status == .stopped }
}
