import Foundation
import MamaProtocol
import Observation
import MacsModel

/// What the controller needs of a mover process: the window's harness's mover
/// (`HarnessMover`) in production, a fake in tests. Driven from the main actor.
@MainActor
protocol MacromailProcess: AnyObject {
  func start() throws
  func send(_ request: MacromailRequest)
  /// Closes stdin (the clean stop), with SIGTERM and SIGKILL as backstops.
  func end()
  var processID: pid_t? { get }
  /// Started, but the harness hasn't answered yet: nothing can be sent or restarted.
  var isAwaitingStart: Bool { get }
}

extension MacromailProcess {
  var isAwaitingStart: Bool { false }
}

/// One window's Macromail: the `fx-macromail` mover over the macrospace's folder, and
/// the `MacromailMonitor` its sidebar row and pane draw. The root is the window's
/// macrospace folder; the empty window has none, and so no mover.
@MainActor
@Observable
final class MacromailController {
  typealias MakeProcess =
    @MainActor (LaunchCommand, @escaping @Sendable (MacromailOutput) -> Void) -> any MacromailProcess

  let monitor = MacromailMonitor()
  /// The folder the mover walks; nil while the window has no macrospace.
  private(set) var root: URL?

  /// What `apply` couldn't do itself: notifications and the badge. Set by `AppModel`.
  @ObservationIgnored var onEffect: ((MacromailMonitor.Effect) -> Void)?
  /// The monitor's report of the microboxes was cleared (a fresh mover, or none).
  @ObservationIgnored var onReset: (() -> Void)?

  /// Makes the mover when the window has no harness: in production, a stand-in that
  /// never starts (the pane says why); tests hand in fakes.
  @ObservationIgnored private let makeProcess: MakeProcess
  /// The mover as a session of the window's harness (`HarnessMover`); nil (or a nil
  /// result) while the window has none. Asked at each launch. Set by `AppModel`.
  @ObservationIgnored var harnessMover:
    (@MainActor (@escaping @Sendable (MacromailOutput) -> Void) -> (any MacromailProcess)?)?
  @ObservationIgnored private var process: (any MacromailProcess)?
  /// The mover's session of the window's harness (`HarnessMover`): what the window's
  /// focus names while the Mailer's pane is shown.
  var harnessHandle: HarnessSessionHandle? { process as? HarnessSessionHandle }
  /// Which launch is current: outputs of an earlier one (a stopped mover winding down)
  /// are dropped.
  @ObservationIgnored private var token = UUID()
  /// The launch a Restart is replacing, while it winds down; nil otherwise.
  @ObservationIgnored private var respawning: UUID?
  /// A Restart or reload that came while the mover waited for the harness's answer (175510):
  /// done once it has answered.
  private enum Pending { case restart, reload }
  @ObservationIgnored private var pending: Pending?
  /// How long Restart waits for the old mover's exit before starting the new one anyway.
  @ObservationIgnored private let respawnTimeout: TimeInterval

  init(
    respawnTimeout: TimeInterval = 10,
    makeProcess: @escaping MakeProcess = { _, _ in UnavailableProcess() }
  ) {
    self.respawnTimeout = respawnTimeout
    self.makeProcess = makeProcess
  }

  /// Stands in while the window has no harness (a test run, `swift run`): it never
  /// starts.
  private final class UnavailableProcess: MacromailProcess {
    struct NoHarness: LocalizedError {
      var errorDescription: String? { "Macromail runs in the window's harness, and it has none" }
    }

    func start() throws { throw NoHarness() }
    func send(_ request: MacromailRequest) {}
    func end() {}
    var processID: pid_t? { nil }
  }

  /// The mover is alive, as far as MACS knows.
  var isRunning: Bool { process != nil && monitor.phase.isRunning }

  var processID: pid_t? { process?.processID }

  /// The window's macrospace is now `newRoot`: the mover walks it. The same folder
  /// changes nothing; a new one stops the old mover and starts one there; none stops it.
  func rootChanged(to newRoot: URL?) {
    let newRoot = newRoot?.standardizedFileURL
    guard newRoot?.path != root?.path else { return }
    stop()
    root = newRoot
    if newRoot == nil {
      monitor.turnedOff()
      onReset?()
    } else {
      launch()
    }
  }

  /// The pane's Restart: a new process, so a newly installed fx-macromail takes effect.
  /// A running mover's stdin is closed and it is heard out (it finishes the delivery in
  /// hand, releases its outbox locks, says bye); its exit starts the fresh one, so two
  /// never move at once. A stopped one is launched at once.
  func restart() {
    guard root != nil, respawning == nil else { return }
    if process?.isAwaitingStart == true {
      monitor.note("waiting for fx-macroharness to answer the mover's start; restarting then")
      pending = .restart
      return
    }
    guard isRunning, let process else { return launch() }
    let replaced = token
    respawning = replaced
    monitor.note("restart: stopping fx-macromail to start it afresh")
    process.end()
    DispatchQueue.main.asyncAfter(deadline: .now() + respawnTimeout) { [weak self] in
      MainActor.assumeIsolated { self?.respawnOverdue(replaced) }
    }
  }

  /// A config changed (a recipient was set): a running mover redoes its startup in
  /// place (settings, configs, walk); a stopped one is launched afresh.
  func reload() {
    guard root != nil, respawning == nil else { return }
    if process?.isAwaitingStart == true {
      if pending == nil { pending = .reload }
      return
    }
    if isRunning {
      process?.send(.restart)
      monitor.note("restart requested")
    } else {
      launch()
    }
  }

  /// The window's microspaces changed: a running mover walks again, so a microbox just
  /// set up (or gone) is noticed. A mover being replaced is left be: the new one walks.
  func microspacesChanged() {
    guard isRunning, respawning == nil else { return }
    if process?.isAwaitingStart == true {
      if pending == nil { pending = .reload }
      return
    }
    process?.send(.restart)
    monitor.note("the window's microspaces changed: restart requested")
  }

  /// The pane's Deliver Now: scan at once rather than at the next interval.
  func deliverNow() {
    guard isRunning, respawning == nil, process?.isAwaitingStart != true else { return }
    process?.send(.collectDeliver)
  }

  /// Ends the mover (the window is closing, or the app quitting): stdin closes and it
  /// says bye. Its held messages are released at once, since nobody will watch the
  /// exit. The pid, for quit to wait out.
  @discardableResult
  func shutDown() -> pid_t? {
    let pid = processID
    stop()
    return pid
  }

  /// Which of `microspaces` the mover can't see: remote ones, and local ones outside the
  /// root. Empty without a root (nothing is covered, and the pane says so instead).
  func uncovered(_ microspaces: [MicroSpace]) -> [MicroSpace] {
    guard let root else { return [] }
    return microspaces.filter { !Self.covers(root, $0) }
  }

  static func covers(_ root: URL, _ microspace: MicroSpace) -> Bool {
    guard let url = microspace.url else { return false }
    let base = root.standardizedFileURL.resolvingSymlinksInPath().path
    let path = url.standardizedFileURL.resolvingSymlinksInPath().path
    return path == base || path.hasPrefix(base == "/" ? "/" : base + "/")
  }

  // MARK: The process

  private func launch() {
    guard let root else { return }
    stop()
    let command = LaunchCommand.macromail(root: root)
    let launch = UUID()
    token = launch
    // Outputs arrive on the session's reader threads; the main queue keeps their order.
    let deliver: @Sendable (MacromailOutput) -> Void = { [weak self] output in
      DispatchQueue.main.async {
        MainActor.assumeIsolated {
          guard let self, self.token == launch else { return }
          self.receive(output)
        }
      }
    }
    let process: any MacromailProcess
    if let mover = harnessMover?(deliver) {
      monitor.started(note: "starting the mover in fx-macroharness --root \(root.path)")
      onReset?()
      process = mover
    } else {
      monitor.started(note: "starting fx-macromail run -r \(root.path)")
      onReset?()
      process = makeProcess(command, deliver)
    }
    self.process = process
    do {
      try process.start()
    } catch {
      self.process = nil
      perform(monitor.failedToStart("\(command.executable): \(error.localizedDescription)"))
    }
  }

  /// The old mover never exited (its exit is the respawn's cue, and the session's
  /// SIGKILL comes well before this): start the new one regardless. Its outbox locks
  /// keep the two from moving the same message.
  private func respawnOverdue(_ replaced: UUID) {
    guard respawning == replaced else { return }
    respawning = nil
    monitor.note("fx-macromail didn't exit in time: starting a new one anyway")
    launch()
  }

  /// Stops the current mover, if any, and forgets it.
  private func stop() {
    respawning = nil
    pending = nil
    guard let process else { return }
    token = UUID()
    self.process = nil
    process.end()
    perform(monitor.stopped())
  }

  func receive(_ output: MacromailOutput) {
    guard case .exited = output else {
      perform(monitor.apply(output))
      runPending()
      return
    }
    process = nil
    // A Restart that waited for the answer launches even if the answer was a refusal, as
    // `restart` does for a stopped mover; a waiting reload is dropped, since a stopped
    // mover's reload is a fresh launch anyway.
    let restartWaited = pending == .restart
    pending = nil
    perform(monitor.apply(output))
    if respawning != nil {
      respawning = nil
      launch()
    } else if restartWaited {
      launch()
    }
  }

  /// The mover has answered: do the Restart or reload that waited for it.
  private func runPending() {
    guard let wanted = pending, let process, !process.isAwaitingStart else { return }
    pending = nil
    switch wanted {
    case .restart: restart()
    case .reload:
      process.send(.restart)
      monitor.note("restart requested")
    }
  }

  private func perform(_ effects: [MacromailMonitor.Effect]) {
    for effect in effects {
      if case .stop = effect {
        process?.end()
      } else {
        onEffect?(effect)
      }
    }
  }
}
