import Foundation
import MacroHarness
import Observation

/// A quit, or a macrospace's close, that waits for the agents in the middle of a turn to
/// finish theirs first (Quit When Their Turns End, Close When Their Turns End; fx-agents-arch's
/// `docs/2026-12-06-quit-and-close-when-turns-end-design.md`): the app stays up, a banner
/// says who it waits for (`TurnsWaitBanner`; a quit's in every window, a close's in its
/// macrospace's), and it goes ahead when no agent of its scope is mid-turn, when the limit
/// passes (`ResumeQuitQuestion.waitLimit`: never an unbounded wait), or when the human presses
/// Quit Now or Close Now. Cancel drops it.
@MainActor
@Observable
final class TurnsWait {
  /// What the wait ends in.
  enum Then: Equatable {
    case quit
    /// Restarting the app: a request to FXNanovisor ends it, not a quit (item 021610).
    case restart
    /// Closing the macrospace `name` (its every window).
    case close(name: String)
  }

  enum Outcome: Equatable {
    /// No agent is mid-turn any more.
    case turnsEnded
    /// The limit passed with some still mid-turn: go on anyway.
    case timedOut
    /// The human pressed Quit Now or Close Now (or asked to quit again).
    case endedNow
    case cancelled

    /// Whether the quit or close goes on.
    var goesOn: Bool { self != .cancelled }
  }

  let then: Then
  /// The agents still mid-turn, as of the last look (by microspace name).
  private(set) var names: [String]
  /// When the wait gives up and goes on anyway.
  let deadline: Date
  private(set) var outcome: Outcome?

  @ObservationIgnored private let look: @MainActor () -> [String]
  @ObservationIgnored private let poll: Duration
  @ObservationIgnored private let limit: Duration
  @ObservationIgnored private var done: (@MainActor (Outcome) -> Void)?
  @ObservationIgnored private var task: Task<Void, Never>?

  /// Waits for `look` (the agents of its scope mid-turn now) to come back empty, looking
  /// every `poll`, for at most `limit`; `done` hears how it ended, once.
  init(
    _ then: Then = .quit, names: [String], limit: Duration = ResumeQuitQuestion.waitLimit,
    poll: Duration = .seconds(1), now: Date = Date(), look: @escaping @MainActor () -> [String],
    done: @escaping @MainActor (Outcome) -> Void
  ) {
    self.then = then
    self.names = names
    self.limit = limit
    self.poll = poll
    self.look = look
    self.done = done
    let seconds = Double(limit.components.seconds) + Double(limit.components.attoseconds) / 1e18
    self.deadline = now.addingTimeInterval(seconds)
  }

  func start() {
    guard task == nil, outcome == nil else { return }
    task = Task { @MainActor [weak self] in
      guard let self else { return }
      let clock = ContinuousClock()
      let end = clock.now.advanced(by: self.limit)
      while self.outcome == nil {
        do { try await clock.sleep(for: self.poll) } catch { return }
        let now = self.look()
        self.names = now
        if now.isEmpty {
          self.finish(.turnsEnded)
        } else if clock.now >= end {
          self.finish(.timedOut)
        }
      }
    }
  }

  func endNow() { finish(.endedNow) }
  func cancel() { finish(.cancelled) }

  private func finish(_ outcome: Outcome) {
    guard self.outcome == nil else { return }
    self.outcome = outcome
    task?.cancel()
    task = nil
    let done = self.done
    self.done = nil
    done?(outcome)
  }

  /// The banner's button that ends the wait at once: Quit Now or Close Now.
  var nowTitle: String {
    switch then {
    case .quit: EndQuestion.quitNowTitle
    case .restart: EndQuestion.restartNowTitle
    case .close: EndQuestion.closeNowTitle
    }
  }

  /// "Quitting when maha and nano finish their turns. Quits anyway at 09:35.", or
  /// "Closing fx-agents when arch/comms finishes its turn. Closes anyway at 13:45."
  func message(timeZone: TimeZone = .current) -> String {
    let who = names.isEmpty ? "the agents" : EndQuestion.namesText(names)
    let verb = names.count == 1 ? "finishes its turn" : "finish their turns"
    let format = Date.FormatStyle(date: .omitted, time: .shortened, timeZone: timeZone)
    let at = deadline.formatted(format)
    switch then {
    case .quit:
      return "Quitting when \(who) \(verb). Quits anyway at \(at)."
    case .restart:
      return "Restarting when \(who) \(verb). Restarts anyway at \(at)."
    case .close(let name):
      return "Closing \(name) when \(who) \(verb). Closes anyway at \(at)."
    }
  }
}
