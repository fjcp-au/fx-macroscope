import Foundation
import MicroProtocol
import Testing

@testable import fx_macroscope
import MacsModel

/// The `$`/`$$` hand check, automated: a real `ProtocolPane` running the real installed
/// MICA in a throwaway microspace (under `tmp/`), whose `shell` gates the pane answers by
/// running the line in the human's real zsh, or over real ssh. Needs the host, a MICA on
/// the login `PATH` and, for the remote run, a host with key login and MICA there, so it
/// runs only on request:
///
///     FX_MACROSCOPE_E2E=1 [FX_MACROSCOPE_E2E_SSH=<destination>] swift test --filter ShellEscapeE2ETests
///
/// The remote run uses the same microspace path on the far host (so `localhost` works
/// as is; another host needs that path to exist there, as a microspace).
@MainActor
@Suite(
  .serialized,
  .enabled(
    if: ProcessInfo.processInfo.environment["FX_MACROSCOPE_E2E"] == "1",
    "runs the real MICA, zsh and ssh; set FX_MACROSCOPE_E2E=1"))
struct ShellEscapeE2ETests {
  nonisolated static let sshDestination = ProcessInfo.processInfo.environment["FX_MACROSCOPE_E2E_SSH"]

  /// A fresh microspace under the repo's `tmp/`, removed afterwards.
  private func microspace() throws -> URL {
    let repo = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let root = repo.appendingPathComponent("tmp/e2e-shell/ms-\(UUID().uuidString.prefix(8))")
    let config = root.appendingPathComponent(".microspace")
    try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
    // MICA checks a microspace's config at startup (providers, the sandbox's TMPDIR, …):
    // this repo's own passes, and no turn is ever sent, so its choices don't matter.
    try FileManager.default.copyItem(
      at: repo.appendingPathComponent(".microspace/config.toml"),
      to: config.appendingPathComponent("config.toml"))
    return root.resolvingSymlinksInPath()
  }

  private func waitFor(seconds: Double = 30, _ condition: () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
      if condition() { return true }
      try? await Task.sleep(for: .milliseconds(50))
    }
    return condition()
  }

  /// The row a `$` line drew, once it has ended.
  private func shellRow(_ pane: ProtocolPane, _ command: String) -> (output: String, code: Int)? {
    for entry in pane.transcript.entries.reversed() {
      if case .shell(command, _, let output, let code?) = entry.content { return (output, code) }
    }
    return nil
  }

  private func notices(_ pane: ProtocolPane) -> [String] {
    pane.transcript.entries.compactMap {
      if case .notice(let text, _, _) = $0.content { text } else { nil }
    }
  }

  /// Runs `line` at MICA's prompt and waits for its row and the prompt's return.
  private func run(
    _ pane: ProtocolPane, _ line: String, interruptAfter: Duration? = nil
  ) async throws -> (output: String, code: Int) {
    #expect(await waitFor { pane.transcript.gate == .prompt }, "MICA at its prompt before \(line)")
    let command = String(line.drop { $0 == "$" })
    #expect(pane.submit(line))
    if let interruptAfter {
      #expect(
        await waitFor {
          // MICA 1.65.0's gate also carries the working directory; any will do.
          if case .shell(command, false, _) = pane.transcript.gate { true } else { false }
        })
      try await Task.sleep(for: interruptAfter)
      #expect(pane.interrupt(), "Stop reaches the run")
    }
    #expect(await waitFor { shellRow(pane, command) != nil }, "the row for \(line) ended")
    #expect(await waitFor { pane.transcript.gate == .prompt }, "MICA back at its prompt after \(line)")
    return try #require(shellRow(pane, command))
  }

  private func exercise(_ pane: ProtocolPane, directory: String) async throws {
    let started = await waitFor(seconds: 60) { pane.transcript.gate == .prompt }
    #expect(started, "MICA started")
    guard started else {
      print("MICA never reached its prompt; the transcript:")
      for entry in pane.transcript.entries { print("  \(entry.content)") }
      return
    }
    print("MICA \(pane.transcript.micaVersion ?? "?") at its prompt")

    let here = try await run(pane, "$pwd -P; echo \"$ZSH_NAME\"; [[ -o interactive ]] && echo interactive")
    print("$pwd …: \(here)")
    #expect(here.code == 0)
    #expect(here.output.contains(directory), "runs in the session's directory")
    #expect(here.output.contains("zsh"))
    #expect(here.output.contains("interactive"), "~/.zshrc is loaded")

    let failed = try await run(pane, "$exit 3")
    #expect(failed.code == 3)

    let start = Date()
    let cat = try await run(pane, "$cat")
    #expect(cat.code == 0)
    #expect(Date().timeIntervalSince(start) < 15, "stdin is /dev/null: cat ends at once")

    let stopped = try await run(pane, "$sleep 30", interruptAfter: .milliseconds(800))
    print("$sleep 30, stopped: \(stopped)")
    #expect(stopped.code == 130)

    let noticesBefore = notices(pane).count
    #expect(pane.submit("$$echo filed-\(directory.count)"))
    #expect(
      await waitFor {
        notices(pane).dropFirst(noticesBefore).contains { $0.contains("added to the conversation") }
      }, "MICA filed the $$ line")
    #expect(await waitFor { pane.transcript.gate == .prompt })
    print("$$ notices: \(notices(pane).dropFirst(noticesBefore))")

    #expect(pane.submit("$"))
    #expect(await waitFor { notices(pane).last == MicaTranscript.shellUsage }, "a bare $ shows the usage")
    #expect(await waitFor { pane.transcript.gate == .prompt })

    try await workingDirectory(pane, directory: directory)
  }

  /// The conversation's working directory (MICA 1.65.0): a `cd` in a `$` line moves it,
  /// the next line runs there, and a `cd` out of the microspace isn't followed.
  private func workingDirectory(_ pane: ProtocolPane, directory: String) async throws {
    guard pane.transcript.micaVersion.map({ $0.compare("1.65.0", options: .numeric) != .orderedAscending }) == true
    else {
      print("MICA older than 1.65.0: no working directory to check")
      return
    }
    let moved = try await run(pane, "$mkdir -p docs && cd docs")
    #expect(moved.code == 0)
    #expect(await waitFor { pane.transcript.workingDirectory == "docs" }, "MICA moved to docs")
    let there = try await run(pane, "$pwd -P")
    #expect(there.output.contains(directory + "/docs"), "the next line runs in docs")
    let outside = try await run(pane, "$cd /")
    #expect(outside.code == 0)
    try await Task.sleep(for: .milliseconds(500))
    #expect(pane.transcript.workingDirectory == "docs", "out of the microspace isn't followed")
    let back = try await run(pane, "$cd ..")
    #expect(back.code == 0)
    #expect(await waitFor { pane.transcript.workingDirectory == "." }, "back at the root")
  }

  private func end(_ pane: ProtocolPane) async {
    pane.terminate()
    #expect(await waitFor { !pane.isRunning }, "MICA ended")
  }

  @Test func localLinesRunInTheHumansZsh() async throws {
    let directory = try microspace()
    defer { try? FileManager.default.removeItem(at: directory) }
    let pane = ProtocolPane(activityInterval: 0)
    pane.start(LaunchCommand.microAgent(in: directory))
    try await exercise(pane, directory: directory.path)
    await end(pane)
  }

  @Test(.enabled(if: sshDestination != nil, "set FX_MACROSCOPE_E2E_SSH to a destination"))
  func remoteLinesRunOverSSH() async throws {
    let destination = try #require(Self.sshDestination)
    let directory = try microspace()
    defer { try? FileManager.default.removeItem(at: directory) }
    let host = SSHHost(name: "e2e", destination: destination)
    let pane = ProtocolPane(activityInterval: 0)
    pane.start(LaunchCommand.remote(.microAgent, on: host, in: directory.path))
    try await exercise(pane, directory: directory.path)

    // Stop must leave nothing behind on the far host: the watcher's job.
    let tag = Int.random(in: 100...999)
    let marker = "sleep 31.\(tag)"
    _ = try await run(pane, "$\(marker)", interruptAfter: .milliseconds(1500))
    try await Task.sleep(for: .seconds(3))
    let check = Process()
    check.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
    check.arguments = ["-o", "BatchMode=yes", destination, "pgrep -f 'slee[p] 31.\(tag)' || true"]
    let pipe = Pipe()
    check.standardOutput = pipe
    try check.run()
    check.waitUntilExit()
    let left = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    print("left on the far host: '\(left)'")
    #expect(left.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "no \(marker) left")
    await end(pane)
  }
}
