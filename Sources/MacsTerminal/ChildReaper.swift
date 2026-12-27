import Darwin
import Foundation

/// Makes sure no child outlives the app (review 2026-10-20 ISSUE-011). macOS holds the
/// app responsible for the processes it spawned — MICA through `Process`, shells through
/// SwiftTerm's forkpty — and when any is still alive after ⌘Q, the Dock keeps the icon
/// with "running in the background" and a Stop item. A pane's `terminate()` only starts
/// an ending (MICA saves once stdin closes; zsh ignores SIGTERM), and both panes'
/// SIGKILL backstops are timers that die with the app. So quit waits here: up to `grace`
/// for the children to go, then SIGKILL for whatever is left.
package enum ChildReaper {
  /// Waits until none of `pids` is still a live child of this process, polling every
  /// `interval`; after `grace`, SIGKILLs the survivors. Returns the pids it had to kill.
  @discardableResult
  package static func waitForExit(
    _ pids: [pid_t], grace: Duration = .seconds(2), interval: Duration = .milliseconds(50),
    isLiveChild: (pid_t) -> Bool = isLiveChild
  ) async -> [pid_t] {
    let clock = ContinuousClock()
    let deadline = clock.now + grace
    var waiting = pids.filter { $0 > 0 && isLiveChild($0) }
    while !waiting.isEmpty, clock.now < deadline {
      try? await Task.sleep(for: interval)
      waiting = waiting.filter(isLiveChild)
    }
    for pid in waiting { kill(pid, SIGKILL) }
    return waiting
  }

  /// Whether `pid` is still running as this process's child. A zombie (exited, not yet
  /// reaped) counts as gone, and so does a pid now held by some other process's child,
  /// so a recycled number is never signalled.
  package static func isLiveChild(_ pid: pid_t) -> Bool {
    guard pid > 0, let state = state(of: pid) else { return false }
    return state.parent == getpid() && !state.zombie
  }

  private static func state(of pid: pid_t) -> (parent: pid_t, zombie: Bool)? {
    var info = kinfo_proc()
    var size = MemoryLayout<kinfo_proc>.stride
    var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
    guard sysctl(&mib, u_int(mib.count), &info, &size, nil, 0) == 0, size > 0 else {
      return nil
    }
    return (info.kp_eproc.e_ppid, Int32(info.kp_proc.p_stat) == SZOMB)
  }
}
