import Foundation

/// Runs a command and collects its exit status and output: the seam everything that
/// runs ssh one-shot goes through (the remote browser's listing, `RemoteCwdShim.install`),
/// so tests can run the remote side locally or answer with canned results.
package protocol CommandRunner: Sendable {
  func run(_ executable: String, _ arguments: [String]) async -> CommandResult
}

package struct CommandResult: Equatable, Sendable {
  package init(status: Int32, stdout: String, stderr: String) {
    self.status = status
    self.stdout = stdout
    self.stderr = stderr
  }

  package var status: Int32
  package var stdout: String
  package var stderr: String
}

/// `Process`-backed runner. Stdin is closed, so nothing can wait on a prompt. Cancelling the
/// task running it terminates the process (the result is then whatever it had written, with its
/// signal status).
package struct ProcessRunner: CommandRunner {
  package init() {}

  package func run(_ executable: String, _ arguments: [String]) async -> CommandResult {
    let running = RunningProcess()
    return await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        DispatchQueue.global(qos: .utility).async {
          continuation.resume(returning: Self.runBlocking(executable, arguments, running))
        }
      }
    } onCancel: {
      running.terminate()
    }
  }

  private static func runBlocking(
    _ executable: String, _ arguments: [String], _ running: RunningProcess
  ) -> CommandResult {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = arguments
    process.standardInput = FileHandle.nullDevice
    let out = Pipe()
    let err = Pipe()
    process.standardOutput = out
    process.standardError = err
    do { try running.launch(process) } catch {
      return CommandResult(status: -1, stdout: "", stderr: error.localizedDescription)
    }
    // Drain both pipes before waiting, stderr on its own thread: a full pipe would
    // otherwise block the child forever.
    let stderrBox = DataBox()
    let group = DispatchGroup()
    DispatchQueue.global(qos: .utility).async(group: group) {
      stderrBox.data = err.fileHandleForReading.readDataToEndOfFile()
    }
    let stdout = out.fileHandleForReading.readDataToEndOfFile()
    group.wait()
    let stderr = stderrBox.data
    process.waitUntilExit()
    return CommandResult(
      status: process.terminationStatus, stdout: String(decoding: stdout, as: UTF8.self),
      stderr: String(decoding: stderr, as: UTF8.self))
  }
}

/// The process a `ProcessRunner` run started, so a cancellation can end it: one cancelled before
/// it starts never starts.
private final class RunningProcess: @unchecked Sendable {
  private let lock = NSLock()
  private var process: Process?
  private var cancelled = false

  struct Cancelled: LocalizedError {
    var errorDescription: String? { "The run was cancelled." }
  }

  func launch(_ process: Process) throws {
    try lock.withLock {
      if cancelled { throw Cancelled() }
      try process.run()
      self.process = process
    }
  }

  func terminate() {
    lock.withLock {
      cancelled = true
      if let process, process.isRunning { process.terminate() }
    }
  }
}

/// Hands one reader thread's bytes back; the dispatch group orders the accesses.
private final class DataBox: @unchecked Sendable {
  var data = Data()
}
