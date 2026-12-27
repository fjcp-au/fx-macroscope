import Foundation
import MicroProtocol
import Testing
import MacsTestSupport

import MacsModel
@testable import fx_macroscope
import MacsTerminal

/// Stand-in `$` line runs for a `ProtocolPane`: each records how it was started, and
/// the test delivers its events (through the pane's own main-queue hop) by hand.
final class FakeShellEscapes: @unchecked Sendable {
  final class Run: ShellEscapeRun, @unchecked Sendable {
    let command: LaunchCommand
    let input: ShellEscape.Input
    let reportMarker: String?
    let deliver: @Sendable (ShellEscape.Event) -> Void
    private(set) var interrupted = false

    init(
      command: LaunchCommand, input: ShellEscape.Input, reportMarker: String?,
      deliver: @escaping @Sendable (ShellEscape.Event) -> Void
    ) {
      self.command = command
      self.input = input
      self.reportMarker = reportMarker
      self.deliver = deliver
    }

    func interrupt() { interrupted = true }
  }

  private(set) var started: [Run] = []
  /// When set, starting a run throws this instead.
  var failure: (any Error)?

  func start(
    _ launch: LaunchCommand.EscapeLaunch,
    _ deliver: @escaping @Sendable (ShellEscape.Event) -> Void
  ) throws -> any ShellEscapeRun {
    if let failure { throw failure }
    let run = Run(
      command: launch.command, input: launch.input, reportMarker: launch.reportMarker,
      deliver: deliver)
    started.append(run)
    return run
  }

  /// Delivers `event` from the latest run, as its reader thread would.
  func deliver(_ event: ShellEscape.Event) { started.last?.deliver(event) }
}

/// MICA's `shell` gate through a `ProtocolPane`, with no MICA attached: the pane runs the
/// `$`/`$$` line itself (a stand-in run here), draws it as MICA's own run was drawn, and
/// closes the gate with its answer. The reply on the wire is `ProtocolPaneProcessTests`'.
@MainActor
struct ShellEscapePaneTests {
  let pane = ProtocolPane(activityInterval: 3600)
  let runs = FakeShellEscapes()
  let directory = URL(fileURLWithPath: "/tmp/ws-a")
  let host = SSHHost(name: "laptop", destination: "user@laptop.local", port: 2222)

  init() {
    pane.startEscape = runs.start
    pane.transcript.started()
  }

  private func atPrompt(launch: LaunchCommand? = nil) {
    pane.launchCommand =
      launch ?? LaunchCommand.microAgent(in: directory, inheriting: ["PATH": "/usr/bin:/bin"])
    pane.receive(.message(.title(activity: .idle)))
    pane.receive(
      .message(.testPrompt()))
  }

  /// The main-queue hops the run's events take.
  private func settle() async {
    for _ in 0..<5 { await Task.yield() }
    try? await Task.sleep(for: .milliseconds(20))
  }

  @Test func aLocalLineRunsInZshWhereMICARunsAndIsDrawnAsBefore() async throws {
    var events: [SessionEvent] = []
    pane.onEvent = { events.append($0) }
    atPrompt()
    pane.submit("$git status")
    pane.receive(.message(.shell(command: "git status", shared: false, cwd: ".")))

    let run = try #require(runs.started.first)
    let marker = try #require(run.reportMarker, "it reports where its shell finished")
    #expect(run.command.executable == "/bin/zsh")
    #expect(
      run.command.arguments
        == ["+m", "-ic", LaunchCommand.reportingScript(marker: marker), "zsh", "git status", "/tmp/ws-a"])
    #expect(run.command.currentDirectory == directory)
    #expect(run.command.environment["PATH"] == "/usr/bin:/bin", "the session's own environment")
    #expect(run.input == .none, "stdin is /dev/null")
    #expect(
      pane.transcript.gate == .shell(command: "git status", shared: false, cwd: "."), "MICA waits")
    #expect(pane.transcript.isWorking, "Stop shows while it runs")
    #expect(events.contains(.activityChanged(.working)), "the row says working")

    runs.deliver(.output("on branch main\n"))
    runs.deliver(.finished(output: "on branch main\n", code: 0))
    await settle()
    #expect(
      pane.transcript.entries.last?.content
        == .shell(command: "git status", shared: false, output: "on branch main\n", code: 0),
      "the line itself is drawn from MICA's `entry`, as any message is")
    #expect(pane.transcript.gate == nil, "answered: MICA files it and returns to its prompt")
    #expect(
      !events.contains { if case .notificationReceived = $0 { true } else { false } },
      "a `$` line never notifies")
  }

  @Test func aRemoteLineRunsOverSSHInTheMicrospaceThere() throws {
    atPrompt(
      launch: LaunchCommand.remote(
        .microAgent, on: host, in: "/srv/it's here", inheriting: ["PATH": "/usr/bin:/bin"]))
    pane.receive(.message(.shell(command: "ls -l", shared: true, cwd: "docs")))

    let run = try #require(runs.started.first)
    #expect(run.command.executable == "/usr/bin/ssh")
    #expect(run.input == .held, "the far end's watcher reads it")
    #expect(run.command.currentDirectory == nil)
    let arguments = run.command.arguments
    #expect(Array(arguments.prefix(3)) == ["-T", "-o", "BatchMode=yes"])
    #expect(arguments.contains("2222"), "the host's port")
    let marker = try #require(run.reportMarker, "it reports where its shell finished")
    let separator = try #require(arguments.firstIndex(of: "--"))
    #expect(arguments[separator + 1] == "user@laptop.local")
    #expect(
      arguments[separator + 2]
        == #"cd '/srv/it'\''s here' && exec /bin/sh -c "#
        + ShellQuote.quote(LaunchCommand.remoteShellEscapeInDirectoryScript) + #" sh 'ls -l' 'docs' "#
        + ShellQuote.quote(LaunchCommand.reportingScript(marker: marker)))
  }

  @Test func stopInterruptsTheRunWhoseAnswerClosesTheGate() async throws {
    atPrompt()
    pane.receive(.message(.shell(command: "sleep 30", shared: false, cwd: ".")))
    let run = try #require(runs.started.first)
    #expect(pane.interrupt())
    #expect(run.interrupted)
    #expect(
      pane.transcript.gate == .shell(command: "sleep 30", shared: false, cwd: "."),
      "until it ends")
    #expect(
      !pane.transcript.entries.contains { $0.content == .status("Interrupted.") },
      "the run's own row says how it ended")
    runs.deliver(.finished(output: "", code: 130))
    await settle()
    #expect(pane.transcript.gate == nil)
    #expect(
      pane.transcript.entries.last?.content
        == .shell(command: "sleep 30", shared: false, output: "", code: 130))
  }

  @Test(arguments: ["\u{1B}", "\u{03}"])
  func thePhonesStopKeysInterruptTheRunToo(key: String) throws {
    atPrompt()
    pane.receive(.message(.shell(command: "sleep 30", shared: false, cwd: ".")))
    pane.send(key)
    #expect(try #require(runs.started.first).interrupted)
  }

  @Test func aBareDollarShowsMICAsUsageAndRunsNothing() {
    atPrompt()
    pane.receive(.message(.shell(command: "", shared: true, cwd: ".")))
    #expect(runs.started.isEmpty)
    #expect(
      pane.transcript.entries.last?.content
        == .notice(MicaTranscript.shellUsage, .harness))
    #expect(pane.transcript.gate == nil, "answered at once")
  }

  @Test func aRunThatCannotStartSaysSoAndAnswers127() {
    runs.failure = POSIXError(.ENOENT)
    atPrompt()
    pane.receive(.message(.shell(command: "ls", shared: false, cwd: ".")))
    // As MICA's own run had it: the row opens, the notice follows, the row closes.
    let contents = pane.transcript.entries.suffix(2).map(\.content)
    #expect(contents.first == .shell(command: "ls", shared: false, output: "", code: 127))
    guard case .notice(let text, .harness, .error) = contents.last else {
      Issue.record("expected an error notice, got \(contents)")
      return
    }
    #expect(text.hasPrefix("[could not run zsh: "))
    #expect(pane.transcript.gate == nil)
  }

  @Test func aRunWhoseMICAEndedIsStoppedAndForgotten() async throws {
    atPrompt()
    pane.receive(.message(.shell(command: "make", shared: false, cwd: ".")))
    let run = try #require(runs.started.first)
    pane.receive(.exited(0))
    #expect(run.interrupted)
    runs.deliver(.output("late\n"))
    runs.deliver(.finished(output: "late\n", code: 130))
    await settle()
    #expect(
      !pane.transcript.entries.contains {
        if case .shell(_, _, let output, _) = $0.content { output.contains("late") } else { false }
      }, "nothing lands after the exit")
  }

  /// The far end's script, run here with a stand-in `zsh` on `PATH` (it runs the line in
  /// sh, ignoring the reporting script): the line's output and exit code come back, and
  /// the watcher never holds the output open. (Its interrupt path signals processes,
  /// which the sandbox denies.)
  @Test func theRemoteScriptRunsTheLineAndReportsItsCode() async throws {
    let bin = FileManager.default.temporaryDirectory.appendingPathComponent(
      "fake-zsh-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: bin) }
    let zsh = bin.appendingPathComponent("zsh")
    // zsh +m -lic <script> zsh <line> <root>: the line is the fifth argument
    try "#!/bin/sh\nshift 4\nexec /bin/sh -c \"$1\"\n".write(to: zsh, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: zsh.path)

    let events = Events()
    let escape = ShellEscape(
      executable: "/bin/sh",
      arguments: [
        "-c", LaunchCommand.remoteShellEscapeInDirectoryScript, "sh", "echo hi; echo err >&2; exit 3",
        ".", "unused",
      ],
      environment: ["PATH": "\(bin.path):/usr/bin:/bin"], currentDirectory: nil, input: .held,
      deliver: events.add)
    try escape.start()
    let (output, code) = try await events.finished()
    #expect(output == "hi\nerr\n")
    #expect(code == 3)
  }

  /// A run's events, gathered from its threads.
  final class Events: @unchecked Sendable {
    private let lock = NSLock()
    private var events: [ShellEscape.Event] = []

    @Sendable func add(_ event: ShellEscape.Event) { lock.withLock { events.append(event) } }

    /// The finished run's final-directory report, if it made one.
    var report: String? {
      lock.withLock {
        events.lazy.compactMap { event -> String? in
          if case .finished(_, _, let report) = event { report } else { nil }
        }.first
      }
    }

    var isFinished: Bool {
      lock.withLock { events.contains { if case .finished = $0 { true } else { false } } }
    }

    func finished(timeout: Duration = .seconds(10)) async throws -> (output: String, code: Int) {
      let deadline = ContinuousClock.now + timeout
      while ContinuousClock.now < deadline {
        let done = lock.withLock {
          events.lazy.compactMap { event -> (String, Int)? in
            if case .finished(let output, let code, _) = event { (output, code) } else { nil }
          }.first
        }
        if let done { return done }
        try await Task.sleep(for: .milliseconds(10))
      }
      Issue.record("timed out waiting for the run's end")
      throw CancellationError()
    }
  }
}

/// `ShellEscape`'s interrupts, which signal the run's process group: the sandbox denies
/// that, so they run on the host (the `swift-test` safe script).
@Suite(.enabled(if: outsideTestsEnabled, "signals child processes; run via swift-test-outside"))
struct OutsideShellEscapeTests {
  private func run(
    _ script: String, input: ShellEscape.Input = .none
  ) throws -> (ShellEscape, ShellEscapePaneTests.Events) {
    let events = ShellEscapePaneTests.Events()
    let escape = ShellEscape(
      executable: "/bin/sh", arguments: ["-c", script], environment: ["PATH": "/usr/bin:/bin"],
      currentDirectory: nil, input: input, deliver: events.add)
    try escape.start()
    return (escape, events)
  }

  @Test func anInterruptStopsTheWholeGroupWith130() async throws {
    let (escape, events) = try run("sleep 30 | cat; echo never")
    try await Task.sleep(for: .milliseconds(200))
    let start = ContinuousClock.now
    escape.interrupt()
    let (output, code) = try await events.finished()
    #expect(code == 130)
    #expect(!output.contains("never"))
    #expect(ContinuousClock.now - start < .seconds(1.5), "SIGINT was enough")
  }

  @Test func aRunThatIgnoresSIGINTGetsSIGKILLAfterTheGrace() async throws {
    let (escape, events) = try run("trap '' INT; sleep 30")
    try await Task.sleep(for: .milliseconds(200))
    let start = ContinuousClock.now
    escape.interrupt()
    let (_, code) = try await events.finished()
    let took = ContinuousClock.now - start
    #expect(code == 130)
    #expect(took >= .seconds(ShellEscape.interruptGrace - 0.1) && took < .seconds(5))
  }

  /// Over ssh the input is held open: closing it is what tells the far end to stop.
  @Test func heldInputStaysOpenUntilTheInterrupt() async throws {
    let (escape, events) = try run("read line; echo \"read: $line\"", input: .held)
    try await Task.sleep(for: .milliseconds(300))
    #expect(!events.isFinished, "still waiting on its input")
    escape.interrupt()
    #expect(try await events.finished().code == 130)
  }
}
