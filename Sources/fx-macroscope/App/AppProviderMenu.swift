import AppKit
import MacsModel
import os

/// The runner of the default provider's commands (macs-4, 150511): the Providers pane's list
/// and the Macroservices pane's list both run `fx-microharness --set-default-provider NAME`
/// and `--unset-default-provider` through a login shell, as the harness's own runs go, and
/// show what it said in the window that asked. (The Provider menu this once drove was never
/// in the menu bar, and is gone.)
/// A command runs in the window's macrospace root, else `$(user-config)`, so the harness has
/// a working directory when the app is launched from Finder.
/// The lists stay off, with a note, until `probe()` finds the flags in `fx-microharness
/// --help` (at launch, and again when asked while off, at most once a minute, so a harness
/// installed meanwhile turns them on): `--unset-default-provider` is the proof that the
/// harness knows the two levels.
@MainActor
final class ProviderMenuOwner {
  private weak var manager: WindowManager?
  /// MICA's config directory, `$(user-config)`; tests stand in their own.
  var userDirectory: URL = MacroSpaceConfig.userDirectory()
  /// How the command runs, in the directory; tests stand in their own.
  var run: @Sendable (String, URL) async -> ProviderMenuOwner.Report = {
    await ProviderMenuOwner.runLogin($0, directory: $1)
  }
  /// Set while a command runs: the lists are off until it ends.
  private(set) var running = false
  /// Whether the installed harness has the two default levels: false until `probe()` says so.
  private(set) var canSetDefault = false
  /// What `fx-microharness --help` says; tests stand in their own.
  var help: @Sendable () async -> String = {
    await ProviderMenuOwner.runLogin("\(LaunchCommand.microAgentCommand) --help").output
  }
  /// The clock the re-probe is paced by; tests stand in their own.
  var now: () -> Date = Date.init
  /// When the last probe began, and whether one runs now.
  private var lastProbe: Date?
  private var probing = false
  static let reprobeInterval: TimeInterval = 60

  struct Report: Sendable, Equatable {
    let output: String
    let succeeded: Bool
  }

  static let noneTitle = "No providers in the config files"
  nonisolated static let timeout: TimeInterval = 30
  static let needsNewerHarness = "Needs a newer fx-microharness"

  /// Whether a harness's `--help` lists the flag that brought the two levels.
  nonisolated static func offersSetDefault(help: String) -> Bool {
    help.contains("--unset-default-provider")
  }

  /// Asks the installed harness once whether it knows the levels, and turns the lists on
  /// when it does.
  func probe() async {
    guard !probing else { return }
    probing = true
    lastProbe = now()
    canSetDefault = Self.offersSetDefault(help: await help())
    probing = false
  }

  /// Probes again while the lists are off and the last probe is a minute old.
  func reprobeIfStale() async {
    guard !canSetDefault, !probing,
      lastProbe.map({ now().timeIntervalSince($0) >= Self.reprobeInterval }) ?? true
    else { return }
    await probe()
  }

  init(manager: WindowManager?) {
    self.manager = manager
  }

  /// Sets the default at `level` to `name`, or clears it (`name` nil), for the window `window`
  /// whose macrospace is `root` (nil for the scratch window): the report's alert goes to it.
  func setDefault(
    _ name: String?, level: ProviderChoices.Level, root: URL?, window: AppModel?
  ) async {
    guard !running else { return }
    // A macrospace click with no macrospace changes nothing, never the global level.
    if level == .macrospace && root == nil { return }
    running = true
    let space = level == .macrospace ? root : nil
    let command =
      name.map { ProviderChoices.setDefaultCommand($0, macrospace: space) }
      ?? ProviderChoices.unsetDefaultCommand(macrospace: space)
    let report = await run(command, root ?? userDirectory)
    running = false
    let scope =
      level == .macrospace ? "Default provider of this macrospace" : "Global default provider"
    let title =
      report.succeeded
      ? "\(scope): \(name ?? "follows the global default")"
      : "Couldn't change the \(scope.lowercased())"
    let output = report.output.isEmpty ? "(no output)" : report.output
    (window ?? manager?.lastKeyModel)?.alert = AppAlert(title: title, message: output)
  }

  /// Runs `command` through a login shell (`/bin/zsh +m -lic`, for the PATH a
  /// Finder-launched app lacks), in `directory` when given, its output and whether it exited 0;
  /// killed after `timeout`.
  nonisolated static func runLogin(_ command: String, directory: URL? = nil) async -> Report {
    await withCheckedContinuation { continuation in
      let process = Process()
      process.executableURL = URL(fileURLWithPath: "/bin/zsh")
      process.arguments = ["+m", "-lic", command]
      process.currentDirectoryURL = directory
      let pipe = Pipe()
      process.standardOutput = pipe
      process.standardError = pipe
      process.standardInput = FileHandle.nullDevice
      let finished = OSAllocatedUnfairLock(initialState: false)
      let finish: @Sendable (Report) -> Void = { report in
        let first = finished.withLock { done in
          defer { done = true }
          return !done
        }
        if first { continuation.resume(returning: report) }
      }
      process.terminationHandler = { process in
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        finish(Report(output: text, succeeded: process.terminationStatus == 0))
      }
      do {
        try process.run()
      } catch {
        finish(Report(output: "could not run: \(error.localizedDescription)", succeeded: false))
        return
      }
      DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
        if process.isRunning {
          process.terminate()
          finish(Report(output: "timed out after \(Int(timeout)) s", succeeded: false))
        }
      }
    }
  }
}
