import Foundation
import MacroHarness
import MamaProtocol

/// The window's mail mover reached through its harness (kind `mover`, at the macrospace
/// root; fx-macroharness 0.4.0): `MacromailController`'s process, in place of the
/// `fx-macromail run` it would spawn itself. The mover's lines arrive whole, as the
/// direct session's do, so the monitor and the mail views can't tell the difference.
///
/// One mover per harness: a start while one runs joins it (`attached`), and the
/// harness's catch-up (`hello`, the latest `microboxes`, each message still held)
/// brings this watcher up to date. Ending it stops it for every watcher, since the
/// controller only ends it to replace it (Restart) or to go; the harness never
/// restarts one itself, so an exit shows as an exit.
@MainActor
final class HarnessMover: HarnessSessionHandle, MacromailProcess {
  private let deliver: @Sendable (MacromailOutput) -> Void

  init(harness: WindowHarness, deliver: @escaping @Sendable (MacromailOutput) -> Void) {
    self.deliver = deliver
    super.init(harness: harness, kind: "mover", location: ".", payload: nil)
  }

  func start() throws { try open() }

  func send(_ request: MacromailRequest) {
    send(request.wireLine) { [weak self] message in
      self?.say(.diagnostic("fx-macroharness refused \(request.wireLine): \(message)"))
    }
  }

  func end() { close() }

  /// None: the mover is the harness's child, not the app's; the harness's own pid is
  /// what quit waits on.
  var processID: pid_t? { nil }

  override var closesByStopping: Bool { true }
  /// 175510: the hub may answer the start long after the app's timeout; the mover waits.
  override var failsOnTimeout: Bool { false }
  override var instanceName: String { "mover" }
  override var stillRunningRisk: String { "it may still be moving mail." }

  override func received(_ message: HarnessMessage) {
    switch message {
    case .event(_, let payload):
      say(MacromailEvent(line: payload).map(MacromailOutput.message) ?? .stray(payload))
    case .diagnostic(_, let text): say(.diagnostic(text))
    default: break
    }
  }

  override func failed(_ text: String) { say(.diagnostic(text)) }

  override func ended(code: Int32?) { deliver(.exited(code)) }

  private func say(_ output: MacromailOutput) {
    guard !isFinished else { return }
    deliver(output)
  }
}
