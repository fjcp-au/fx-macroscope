import Foundation
import MacsSharedCore

/// When a row first saw its agent's tool call open (its summary's `tool`, item 140832), and
/// whether the row shows it: the sparkle ticks once the call has run a second (scopekit's
/// `WorkingToolLook`), so a short call changes nothing.
///
/// - The time is set on the first `tool` true, kept while it stays true, cleared on false.
/// - Each change returns when to look again (`lookAgainAt`): the moment the call reaches
///   the second, while it hasn't; nil otherwise.
/// - The times are the caller's clock, in seconds (`clock()`, which a change of the wall
///   clock doesn't move).
package struct ToolCallSeen: Equatable, Hashable, Sendable {
  /// When the open call was first seen; nil when none is open.
  package private(set) var startedAt: Double?
  /// Whether the row shows the call now: open a second or more.
  package private(set) var shown = false
  /// The oldest open call the summary names (`open_call`, item 114833); nil when none, and
  /// never kept past a closed call.
  package private(set) var openCall: OpenCall?

  package init() {}

  /// Takes the summary's `tool` at `now`; returns when to look again, or nil.
  @discardableResult
  package mutating func take(open: Bool, now: Double) -> Double? {
    if !open {
      startedAt = nil
      openCall = nil
    } else if startedAt == nil {
      startedAt = now
    }
    return lookAgain(now: now)
  }

  /// Takes the summary's `open_call`: the words and the click name it. Dropped with the call.
  package mutating func take(openCall: OpenCall?) {
    self.openCall = startedAt == nil ? nil : openCall
  }

  /// Looks again at `now`; returns when to look again, or nil.
  @discardableResult
  package mutating func lookAgain(now: Double) -> Double? {
    shown = WorkingToolLook.look(toolStartedAt: startedAt, now: now) == .tool
    return WorkingToolLook.lookAgainAt(toolStartedAt: startedAt, now: now)
  }

  /// A monotonic clock, in seconds since the Mac started: a wall-clock change (a time-zone
  /// move, a network time fix) can't make a call look longer or shorter.
  package static func clock() -> Double { ProcessInfo.processInfo.systemUptime }
}
