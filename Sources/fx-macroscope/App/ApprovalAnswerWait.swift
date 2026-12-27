import Foundation
import MacsTerminal

/// Waits on the harness's answer to an approval answered from a notification. A refusal,
/// or no answer within `timeout`, is told once to `notAnswered`, in the human's words; an
/// answer taken is told to nobody. Whichever comes first wins; a later one is ignored.
@MainActor
final class ApprovalAnswerWait {
  /// How long a notification's answer waits for the harness before its note says so.
  static let timeout: Duration = .seconds(10)
  /// The note's words when the harness hasn't answered in time.
  static let noAnswer = "The harness didn't answer."

  private let ask: String
  private let notAnswered: @MainActor (String) -> Void
  private var settled = false
  private var timer: Task<Void, Never>?

  init(
    ask: String, timeout: Duration = ApprovalAnswerWait.timeout,
    notAnswered: @escaping @MainActor (String) -> Void
  ) {
    self.ask = ask
    self.notAnswered = notAnswered
    timer = Task { @MainActor [weak self] in
      try? await Task.sleep(for: timeout)
      guard !Task.isCancelled else { return }
      self?.timedOut()
    }
  }

  /// The wait is over: answered, timed out or cancelled.
  var isSettled: Bool { settled }

  /// Ends the wait, telling nobody: the answer was never sent.
  func cancel() {
    settled = true
    timer?.cancel()
  }

  /// The harness answered: a refusal is said; a taken answer ends the wait quietly.
  func answered(_ outcome: ApprovalOutcome) {
    guard !settled else { return }
    settled = true
    timer?.cancel()
    if case .refused(let why) = outcome {
      notAnswered(Self.sentence(why))
    }
  }

  private func timedOut() {
    guard !settled else { return }
    settled = true
    AppModel.log.info("decide timed out: ask \(ask)")
    notAnswered(Self.noAnswer)
  }

  /// The harness's words as a sentence: a capital first, a full stop last.
  static func sentence(_ words: String) -> String {
    let trimmed = words.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let first = trimmed.first else { return "The harness refused it." }
    let capitalized = first.uppercased() + String(trimmed.dropFirst())
    if let last = capitalized.last, ".!?".contains(last) { return capitalized }
    return capitalized + "."
  }
}
