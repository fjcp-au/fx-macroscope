import Darwin
import Foundation
import os

/// One run of a command in a process group of its own, for the window starter (item
/// 033844): ending it ends everything it started, the harness under the login shell
/// included.
///
/// - **Why not `Process`:** it can't make a group, and its `terminate()` sent SIGTERM to the
///   shell alone, which an interactive zsh ignores. So a timed-out run, or one going at
///   quit, lived on for up to the timeout.
/// - **Output:** stdout and stderr share one pipe; stdin is `/dev/null`.
/// - **Signals:** reset to their defaults in the child (the app ignores SIGPIPE), as
///   scopekit's `ShellEscape` does.
final class HarnessRun: Sendable {
  /// How long an ended run's group has to go after SIGTERM before it gets SIGKILL.
  static let grace: Duration = .seconds(2)
  /// How long the output may stay open once the command has exited: what it left running
  /// may hold it.
  static let stragglerWait: TimeInterval = 0.2

  /// The command's pid, which is also its group's id.
  let pid: pid_t

  private struct State {
    var output: String?
    var waiters: [UUID: CheckedContinuation<String?, Never>] = [:]
    /// Each waiter's timer, cancelled once the output comes.
    var timers: [UUID: Task<Void, Never>] = [:]
  }

  private let state = OSAllocatedUnfairLock(initialState: State())

  /// Starts `command`, its executable (a full path) first. Throws when it can't start.
  init(_ command: [String]) throws {
    var fds: [Int32] = [0, 0]
    guard Darwin.pipe(&fds) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
    let (readEnd, writeEnd) = (fds[0], fds[1])
    _ = fcntl(readEnd, F_SETFD, FD_CLOEXEC)
    _ = fcntl(writeEnd, F_SETFD, FD_CLOEXEC)
    let started: pid_t
    do {
      started = try Self.spawn(command, output: writeEnd)
    } catch {
      close(readEnd)
      close(writeEnd)
      throw error
    }
    close(writeEnd)
    pid = started
    collect(readEnd)
  }

  private static func spawn(_ command: [String], output: Int32) throws -> pid_t {
    var actions: posix_spawn_file_actions_t?
    var attributes: posix_spawnattr_t?
    posix_spawn_file_actions_init(&actions)
    posix_spawnattr_init(&attributes)
    defer {
      posix_spawn_file_actions_destroy(&actions)
      posix_spawnattr_destroy(&attributes)
    }
    posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
    posix_spawn_file_actions_adddup2(&actions, output, 1)
    posix_spawn_file_actions_adddup2(&actions, output, 2)
    // A group of its own; only stdin, stdout and stderr cross.
    let flags = Int32(
      POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK
        | POSIX_SPAWN_CLOEXEC_DEFAULT)
    posix_spawnattr_setflags(&attributes, Int16(flags))
    posix_spawnattr_setpgroup(&attributes, 0)
    var defaults = sigset_t()
    sigemptyset(&defaults)
    for signal in [SIGPIPE, SIGINT, SIGQUIT, SIGTERM, SIGHUP] { sigaddset(&defaults, signal) }
    posix_spawnattr_setsigdefault(&attributes, &defaults)
    var mask = sigset_t()
    sigemptyset(&mask)
    posix_spawnattr_setsigmask(&attributes, &mask)

    let argv = command.map { strdup($0) } + [nil]
    let envp = ProcessInfo.processInfo.environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
    defer { for pointer in argv + envp { free(pointer) } }
    var pid: pid_t = 0
    let status = posix_spawn(&pid, command[0], &actions, &attributes, argv, envp)
    guard status == 0 else { throw POSIXError(.init(rawValue: status) ?? .EIO) }
    return pid
  }

  /// Reads the output, and reaps the command; the run is over once it has exited and the
  /// output has closed, or `stragglerWait` after the exit.
  private func collect(_ fd: Int32) {
    let output = OSAllocatedUnfairLock(initialState: Data())
    let readerDone = DispatchSemaphore(value: 0)
    Thread.detachNewThread {
      var buffer = [UInt8](repeating: 0, count: 8192)
      while true {
        let count = Darwin.read(fd, &buffer, buffer.count)
        if count > 0 {
          let chunk = Data(buffer[..<count])
          output.withLock { $0.append(chunk) }
        } else if count < 0, errno == EINTR {
          continue
        } else {
          break
        }
      }
      close(fd)
      readerDone.signal()
    }
    let pid = pid
    Thread.detachNewThread { [self] in
      var status: Int32 = 0
      while waitpid(pid, &status, 0) == -1, errno == EINTR {}
      _ = readerDone.wait(timeout: .now() + Self.stragglerWait)
      finish(String(decoding: output.withLock { $0 }, as: UTF8.self))
    }
  }

  private func finish(_ output: String) {
    let (waiting, timers) = state.withLock { state in
      state.output = output
      defer {
        state.waiters = [:]
        state.timers = [:]
      }
      return (Array(state.waiters.values), Array(state.timers.values))
    }
    for timer in timers { timer.cancel() }
    for waiter in waiting { waiter.resume(returning: output) }
  }

  /// All its output once the command has exited; nil if it hasn't within `limit`.
  func output(within limit: Duration) async -> String? {
    let id = UUID()
    return await withCheckedContinuation { continuation in
      let done: String? = state.withLock { state in
        if let output = state.output { return output }
        state.waiters[id] = continuation
        return nil
      }
      if let done {
        continuation.resume(returning: done)
        return
      }
      let timer = Task { [self] in
        do { try await Task.sleep(for: limit) } catch { return }
        expire(id)
      }
      // Kept to be cancelled, unless the output came meanwhile.
      let came = state.withLock { state in
        if state.output != nil { return true }
        state.timers[id] = timer
        return false
      }
      if came { timer.cancel() }
    }
  }

  private func expire(_ id: UUID) {
    let waiter = state.withLock { state in
      state.timers[id] = nil
      return state.waiters.removeValue(forKey: id)
    }
    waiter?.resume(returning: nil)
  }

  /// Whether anything in its group still runs.
  ///
  /// The signals here go to `-pid` even after the command itself has been reaped, while what
  /// it started may live on. Should the whole group have gone and its id been reused since,
  /// they would reach a stranger; the starter drops a finished run within a main-actor hop,
  /// so that window is tiny.
  var groupIsAlive: Bool { kill(-pid, 0) == 0 }

  /// Ends it and everything it started: SIGTERM to its group, then SIGKILL to what is left
  /// after `grace`. Returns once the group has gone.
  func end() async {
    guard groupIsAlive else { return }
    kill(-pid, SIGTERM)
    let clock = ContinuousClock()
    let deadline = clock.now + Self.grace
    while groupIsAlive, clock.now < deadline { try? await Task.sleep(for: .milliseconds(20)) }
    if groupIsAlive { kill(-pid, SIGKILL) }
    _ = await output(within: .seconds(1))
  }

  /// Quit's backstop, with no time to wait: SIGKILL to its group.
  func killGroup() {
    if groupIsAlive { kill(-pid, SIGKILL) }
  }
}
