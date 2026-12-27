import AppKit
import MacsModel
import Observation
import os

/// Runs the harness's Claude Code account commands for the Providers pane (macs-1 of
/// fx-agents-arch's `docs/2026-11-27-claude-accounts-design.md`; tour finding 46 moved what
/// the Claude Account menu showed into the pane, and the menu went).
///
/// - **The listing:** `fx-microharness --claude-accounts --json`, each account with its email
///   and a mark on the active one; read when the pane appears, and after every switch or add.
/// - **A switch:** `--claude-account NAME`; `switchingTo` names the account while it runs, and
///   a success keeps `lastSwitch` (the harness's last line, which `AccountSwitchLine` shows
///   under the accounts); only a failure shows in the key window (macs-b and macs-d of
///   fx-agents-arch's `docs/2026-11-30-macroscope-providers-screen-design.md`).
/// - **Add Account…:** asks a name, then shows a sheet ("Sign in in your browser…", Cancel)
///   while `--add-claude-account NAME` runs.
/// - **Every command** runs through a login shell, as the Provider menu's do
///   (`ProviderMenuOwner.runLogin`).
/// - **Nothing runs** until `probe()` finds `--claude-account` in `fx-microharness --help`
///   (at launch, and again when the app comes to the front, at most once a minute).
@MainActor
@Observable
final class ClaudeAccountRunner {
  @ObservationIgnored private weak var manager: WindowManager?
  /// How a short command (the list, a switch) runs; tests stand in their own.
  @ObservationIgnored var run: @Sendable (String) async -> ProviderMenuOwner.Report = {
    await ProviderMenuOwner.runLogin($0)
  }
  /// How the sign-in runs, cancellable; tests stand in their own.
  @ObservationIgnored var runSignIn: @Sendable (String, SignIn) async -> ProviderMenuOwner.Report = {
    await ClaudeAccountRunner.runCancellable($0, signIn: $1)
  }
  /// What `fx-microharness --help` says; tests stand in their own.
  @ObservationIgnored var help: @Sendable () async -> String = {
    await ProviderMenuOwner.runLogin("\(LaunchCommand.microAgentCommand) --help").output
  }
  /// The name Add Account… asks for; nil when cancelled. Tests stand in their own.
  @ObservationIgnored var askName: @MainActor () -> String? = { ClaudeAccountRunner.askNameModally() }
  /// The sign-in sheet; tests stand in their own (`showSheet` returns a closure that ends it).
  @ObservationIgnored var showSheet:
    @MainActor (_ name: String, _ cancel: @escaping @MainActor () -> Void) -> (@MainActor () -> Void) = {
      ClaudeAccountRunner.beginSignInSheet(name: $0, cancel: $1)
    }
  @ObservationIgnored var now: () -> Date = Date.init
  /// Where a failure's alert goes: the key window's model; tests stand in their own.
  @ObservationIgnored var raise: @MainActor (AppAlert) -> Void

  /// The accounts as the last listing gave them; nil before one, or when it failed.
  private(set) var accounts: ClaudeAccounts?
  /// Set while a switch or a sign-in runs: the pane's buttons are off until it ends.
  private(set) var running = false
  /// The account a switch is making active, while it runs; nil otherwise.
  private(set) var switchingTo: String?
  /// The last switch that succeeded, until the next switch, a listing whose active account
  /// is another (a switch made elsewhere), or a relaunch.
  private(set) var lastSwitch: AccountSwitch?
  /// Whether the installed harness has `--claude-account`: false until `probe()` says so.
  private(set) var canSwitch = false
  @ObservationIgnored private var lastProbe: Date?
  @ObservationIgnored private var probing = false
  private var listing = false
  /// Whether a listing has ended yet: before one, the note says it is being read.
  private var listed = false
  @ObservationIgnored private var activeObserver: NSObjectProtocol?

  static let addTitle = "Add Account…"
  static let unlistedTitle = "Couldn't list the accounts"
  static let listingTitle = "Reading the accounts…"
  static let signInTitle = "Sign in in your browser…"
  /// The harness gives the sign-in 10 minutes; a minute more before it is stopped here.
  nonisolated static let signInTimeout: TimeInterval = 11 * 60

  init(manager: WindowManager?) {
    self.manager = manager
    raise = { [weak manager] alert in manager?.lastKeyModel?.alert = alert }
  }

  /// What stands in for the accounts while there are none to show: being read, or
  /// couldn't be listed; nil when the listing has accounts, or the harness can't list them.
  var listingNote: String? {
    guard canSwitch, accounts?.accounts.isEmpty ?? true else { return nil }
    return listed && !listing ? Self.unlistedTitle : Self.listingTitle
  }

  /// Re-probes when the app comes to the front, so a harness installed meanwhile is found
  /// with no release of the app.
  func watchActivation() {
    activeObserver = NotificationCenter.default.addObserver(
      forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
    ) { [weak self] _ in
      Task { @MainActor in await self?.reprobeIfStale() }
    }
  }

  /// Asks the installed harness once whether it can switch accounts, and reads the list
  /// when it can.
  func probe() async {
    guard !probing else { return }
    probing = true
    lastProbe = now()
    canSwitch = ClaudeAccounts.offersSwitch(help: await help())
    probing = false
    if canSwitch { await refresh() }
  }

  /// Probes again while the harness can't switch and the last probe is a minute old.
  func reprobeIfStale() async {
    guard !canSwitch, !probing,
      lastProbe.map({ now().timeIntervalSince($0) >= ProviderMenuOwner.reprobeInterval }) ?? true
    else { return }
    await probe()
  }

  /// Reads the list afresh, when the harness can list it and nothing else runs.
  func refresh() async {
    guard canSwitch, !listing else { return }
    listing = true
    let report = await run(ClaudeAccounts.listCommand)
    listing = false
    listed = true
    accounts = report.succeeded ? ClaudeAccounts.parse(report.output) : nil
    if let active = accounts?.active, let last = lastSwitch, last.name != active {
      lastSwitch = nil
    }
  }

  /// Runs `--claude-account NAME`: a success keeps the harness's last line in `lastSwitch`
  /// (it says what happens to held agents); a failure shows what it said in the key window.
  func switchTo(_ name: String) async {
    guard !running else { return }
    running = true
    switchingTo = name
    lastSwitch = nil
    let report = await run(ClaudeAccounts.switchCommand(name))
    switchingTo = nil
    running = false
    if report.succeeded {
      lastSwitch = AccountSwitch(name: name, at: now(), line: Self.lastLine(report.output))
    } else {
      show(title: "Couldn't switch the Claude account", report)
    }
    await refresh()
  }

  /// The last non-empty line of what the harness said: it comes after any noise a login
  /// shell's profile prints.
  nonisolated static func lastLine(_ output: String) -> String {
    output.split(whereSeparator: \.isNewline)
      .map { $0.trimmingCharacters(in: .whitespaces) }
      .last { !$0.isEmpty } ?? ""
  }

  /// Add Account…: asks a name, then signs in to it.
  func addAccount() {
    guard canSwitch, !running, let name = askName() else { return }
    Task { await add(name) }
  }

  /// Signs in to a new account as `name`: the sheet stays up while the harness waits for
  /// the browser, Cancel stops it, and its result shows when it ends.
  func add(_ name: String) async {
    guard !running else { return }
    guard ClaudeAccounts.isValidName(name) else {
      raise(AppAlert(
        title: "Couldn't add the account",
        message: "“\(name)” isn't a name the harness takes: 1 to 32 lowercase letters, digits and hyphens, starting with a letter or digit, not “default” or “anthropic”."))
      return
    }
    running = true
    let signIn = SignIn()
    let end = showSheet(name) { signIn.cancel() }
    let report = await runSignIn(ClaudeAccounts.addCommand(name), signIn)
    end()
    running = false
    if signIn.wasCancelled {
      show(title: "Sign-in cancelled", ProviderMenuOwner.Report(output: report.output, succeeded: false))
    } else {
      show(title: report.succeeded ? "Account added: \(name)" : "Couldn't add the account", report)
    }
    await refresh()
  }

  private func show(title: String, _ report: ProviderMenuOwner.Report) {
    let output = report.output.isEmpty ? "(no output)" : report.output
    raise(AppAlert(title: title, message: output))
  }

  typealias SignIn = ClaudeSignIn

  /// Runs `command` through a login shell, as `ProviderMenuOwner.runLogin` does, but with
  /// the sign-in's longer timeout and a handle Cancel stops it by.
  nonisolated static func runCancellable(_ command: String, signIn: SignIn) async -> ProviderMenuOwner.Report {
    await withCheckedContinuation { continuation in
      let process = Process()
      process.executableURL = URL(fileURLWithPath: "/bin/zsh")
      process.arguments = ["+m", "-lic", command]
      let pipe = Pipe()
      process.standardOutput = pipe
      process.standardError = pipe
      process.standardInput = FileHandle.nullDevice
      let finished = OSAllocatedUnfairLock(initialState: false)
      let finish: @Sendable (ProviderMenuOwner.Report) -> Void = { report in
        let first = finished.withLock { done in
          defer { done = true }
          return !done
        }
        if first { continuation.resume(returning: report) }
      }
      process.terminationHandler = { process in
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        finish(ProviderMenuOwner.Report(output: text, succeeded: process.terminationStatus == 0))
      }
      do {
        try process.run()
      } catch {
        finish(ProviderMenuOwner.Report(output: "could not run: \(error.localizedDescription)", succeeded: false))
        return
      }
      signIn.started(process)
      DispatchQueue.global().asyncAfter(deadline: .now() + signInTimeout) {
        if process.isRunning {
          process.terminate()
          finish(ProviderMenuOwner.Report(output: "timed out after \(Int(signInTimeout / 60)) minutes", succeeded: false))
        }
      }
    }
  }

  /// Asks for the new account's name, app-modal.
  static func askNameModally() -> String? {
    let alert = NSAlert()
    alert.messageText = "Add a Claude Code account"
    alert.informativeText =
      "A name for it: up to 32 lowercase letters, digits and hyphens. Next, Claude Code opens your browser to sign in."
    let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
    field.placeholderString = "work"
    alert.accessoryView = field
    alert.addButton(withTitle: "Continue")
    alert.addButton(withTitle: "Cancel")
    alert.window.initialFirstResponder = field
    guard alert.runModal() == .alertFirstButtonReturn else { return nil }
    let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    return name.isEmpty ? nil : name
  }

  /// The sign-in sheet on the key window (or a free-standing alert window when none is
  /// open); its Cancel calls `cancel`. Returns what takes it down.
  static func beginSignInSheet(name: String, cancel: @escaping @MainActor () -> Void) -> @MainActor () -> Void {
    let alert = NSAlert()
    alert.messageText = signInTitle
    alert.informativeText =
      "Claude Code has opened your browser to sign in to the account “\(name)”. This waits up to 10 minutes."
    alert.addButton(withTitle: "Cancel")
    let ended = Flag()
    let end: @MainActor () -> Void = {
      guard !ended.on else { return }
      ended.on = true
      if let parent = alert.window.sheetParent {
        parent.endSheet(alert.window)
      } else {
        alert.window.orderOut(nil)
      }
    }
    let host = NSApp.keyWindow ?? NSApp.mainWindow
    if let host {
      alert.beginSheetModal(for: host) { response in
        guard !ended.on, response == .alertFirstButtonReturn else { return }
        ended.on = true
        cancel()
      }
    } else {
      let button = alert.buttons[0]
      button.target = SheetCancel.shared
      button.action = #selector(SheetCancel.cancel(_:))
      SheetCancel.shared.handler = {
        end()
        cancel()
      }
      alert.window.center()
      alert.window.makeKeyAndOrderFront(nil)
    }
    return end
  }

  /// Whether the sheet has been taken down, by the sign-in's end or by Cancel.
  @MainActor
  final class Flag {
    var on = false
  }

  /// The free-standing sign-in alert's Cancel target.
  @MainActor
  final class SheetCancel: NSObject {
    static let shared = SheetCancel()
    var handler: (@MainActor () -> Void)?
    @objc func cancel(_ sender: Any?) { handler?() }
  }
}

/// A switch that succeeded: the account, when, and the harness's last line.
struct AccountSwitch: Equatable {
  let name: String
  let at: Date
  let line: String
}

/// A running sign-in, for Cancel: it stops the process and remembers that it did.
/// Top-level, so it takes no main-actor isolation from the runner.
final class ClaudeSignIn: Sendable {
  private struct State {
    var process: Process?
    var cancelled = false
  }
  private let state = OSAllocatedUnfairLock<State>(uncheckedState: State())

  var wasCancelled: Bool { state.withLockUnchecked { $0.cancelled } }

  func started(_ process: Process) {
    let cancelled = state.withLockUnchecked { state in
      state.process = process
      return state.cancelled
    }
    if cancelled { process.terminate() }
  }

  func cancel() {
    let process = state.withLockUnchecked { state in
      state.cancelled = true
      return state.process
    }
    if let process, process.isRunning { process.terminate() }
  }
}
