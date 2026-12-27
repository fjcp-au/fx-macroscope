import AppKit
import FXLog
import Foundation
import MicroProtocol
import os
import MacsModel

private let log = FXLog.Logger(category: "start-window")

/// Opens the next five-hour window of the Claude subscription (arch's backlog
/// `20261114012459-start-the-next-window`): the window starts at the first request after the
/// last one reset, so time with none open is allowance lost. `fx-microharness --start-window`
/// (miha 1.94.0) is the one-shot that opens it, and decides for itself whether it should
/// (its switch, a window still open, the hours); this only calls it at the right moments:
/// at the five-hour `resets_at` (plus a few seconds), on launch and on wake from sleep. After
/// each run it re-reads `usage-limits.json` and reschedules. Never two at once, a
/// three-minute timeout, no UI: the harness's one output line goes to the log. A run is a
/// process group of its own (`HarnessRun`): the timeout and a quit end it, and everything
/// it started, so it never outlives the app (item 033844).
@MainActor
final class WindowStarter {
  /// Seconds after the reset, so the harness sees it has passed.
  static let settle: TimeInterval = 5
  /// When no reset is known (no file, or the harness did nothing and the figures still read
  /// as past): try again after this long.
  static let retry: TimeInterval = 30 * 60
  nonisolated static let timeout: TimeInterval = 180

  /// The five-hour window's reset, from the file; nil when unknown.
  var readReset: () -> Date? = { WindowStarter.fiveHourReset(in: WindowStarter.defaultFile) }
  /// Runs `fx-microharness --start-window`; its output line.
  var run: @MainActor (WindowStarter) async -> String = { await $0.runHarness() }
  var now: () -> Date = { Date() }

  private(set) var isRunning = false
  /// The run going, if any, so a quit can end it.
  private(set) var current: HarnessRun?
  /// Set by `stop`: a run that ends afterwards schedules no other.
  private var isStopped = false
  private var timer: Task<Void, Never>?
  private var wakeObserver: (any NSObjectProtocol)?

  /// Starts on launch: one run now, and on each wake.
  func start() {
    isStopped = false
    wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
    ) { [weak self] _ in
      Task { @MainActor in await self?.runNow() }
    }
    Task { await runNow() }
  }

  func stop() {
    isStopped = true
    timer?.cancel()
    timer = nil
    if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
    wakeObserver = nil
  }

  /// One run (skipped while one is going), then the next scheduled.
  func runNow() async {
    guard !isRunning else { return }
    isRunning = true
    let line = await run(self)
    isRunning = false
    log.info("start-window: \(line)")
    schedule()
  }

  /// Sleeps until the next reset and runs again; replaces any earlier schedule.
  func schedule() {
    timer?.cancel()
    guard !isStopped else { return }
    let delay = Self.delay(reset: readReset(), now: now())
    timer = Task { [weak self] in
      try? await Task.sleep(for: .seconds(delay))
      guard !Task.isCancelled else { return }
      await self?.runNow()
    }
  }

  /// How long to wait: until `settle` after a reset still ahead, else `retry`.
  static func delay(reset: Date?, now: Date) -> TimeInterval {
    guard let reset, reset > now else { return retry }
    return reset.timeIntervalSince(now) + settle
  }

  static var defaultFile: URL {
    AnonymousMacroSpace.stateDirectory().appending(path: "usage-limits.json")
  }

  /// `claude-subscription`'s `five_hour` `resets_at` in the file; nil when absent.
  static func fiveHourReset(in file: URL) -> Date? {
    guard let data = try? Data(contentsOf: file) else { return nil }
    return fiveHourReset(json: data)
  }

  static func fiveHourReset(json data: Data) -> Date? {
    guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
      let sub = root[MicaUsageLimits.claudeSubscription] as? [String: Any],
      let windows = sub["windows"] as? [[String: Any]],
      let five = windows.first(where: { $0["name"] as? String == "five_hour" }),
      let seconds = (five["resets_at"] as? NSNumber)?.doubleValue
    else { return nil }
    return Date(timeIntervalSince1970: seconds)
  }

  /// The harness, through a login shell for the PATH `claude` needs (a Finder-launched
  /// app's is minimal); the executable first.
  nonisolated static var harnessCommand: [String] {
    ["/bin/zsh", "+m", "-lic", "\(LaunchCommand.microAgentCommand) --start-window"]
  }

  /// Runs `command` (the harness's, unless a test's), held in `current` so a quit can end
  /// it; ended after `timeout`, with everything it started. Its last line.
  func runHarness(
    _ command: [String] = WindowStarter.harnessCommand,
    timeout: TimeInterval = WindowStarter.timeout
  ) async -> String {
    let run: HarnessRun
    do {
      run = try HarnessRun(command)
    } catch {
      return "could not run: \(error.localizedDescription)"
    }
    current = run
    defer { if current === run { current = nil } }
    if let output = await run.output(within: .seconds(timeout)) {
      // Whatever it left running goes with it, so nothing is left for the quit to miss.
      if run.groupIsAlive { await run.end() }
      return Self.lastLine(of: output)
    }
    await run.end()
    return "timed out after \(Int(timeout)) s"
  }

  /// Quit: no more runs, and the one going ended with everything it started. Returns once
  /// they have gone.
  func shutDown() async {
    stop()
    await current?.end()
  }

  /// Quit's backstop, with no time to wait: the run's group is killed.
  func killNow() {
    stop()
    current?.killGroup()
  }

  /// The last non-empty line: the harness's one line, after any shell start-up chatter.
  nonisolated static func lastLine(of text: String) -> String {
    text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
      .last { !$0.isEmpty } ?? "(no output)"
  }
}
